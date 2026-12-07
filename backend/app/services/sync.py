from dataclasses import dataclass, field
from datetime import UTC, datetime, timedelta

from sqlalchemy import select
from sqlalchemy.orm import Session

from app.models import DailyCheckin, SleepEntry
from app.models.common import utc_now
from app.schemas.sync import CheckinIn, SleepEntryIn

PULL_LIMIT = 500
CHECKIN_EDIT_WINDOW = timedelta(hours=24)


@dataclass
class PushResult:
    applied: int = 0
    skipped: int = 0
    locked_checkins: dict[str, DailyCheckin] = field(default_factory=dict)


@dataclass
class PullResult:
    checkins: list[DailyCheckin]
    cursor: datetime | None  # naive UTC, as stored in the database
    has_more: bool
    sleep_entries: list[SleepEntry] | None = None


def to_db_time(value: datetime | None) -> datetime | None:
    """Timezone-aware time from the API -> naive UTC, as we store it in MySQL."""
    if value is None:
        return None
    return value.astimezone(UTC).replace(tzinfo=None)


def from_db_time(value: datetime | None) -> datetime | None:
    """Naive UTC from the database -> timezone-aware time for the API."""
    if value is None:
        return None
    return value.replace(tzinfo=UTC)


def push_checkins(db: Session, user_id: str, items: list[CheckinIn]) -> PushResult:
    """Saves check-ins from a device; existing entries lock after 24 hours."""
    result = PushResult()

    for item in items:
        updated_at = to_db_time(item.updated_at)
        # A check-in is identified by (user, date), not by id: two devices can
        # create a check-in for the same day offline, each with its own UUID.
        existing = db.scalar(
            select(DailyCheckin).where(
                DailyCheckin.user_id == user_id,
                DailyCheckin.date == item.date,
            )
        )

        now = utc_now()
        if existing is None:
            if db.get(DailyCheckin, item.id) is not None:
                # This id already belongs to another user's row: never touch it.
                result.skipped += 1
                continue
            db.add(
                DailyCheckin(
                    id=item.id,
                    user_id=user_id,
                    date=item.date,
                    mood=item.mood,
                    energy=item.energy,
                    productivity=item.productivity,
                    note=item.note,
                    # Never let a device with a fast clock extend the window.
                    created_at=min(to_db_time(item.created_at), now),
                    updated_at=min(updated_at, now),
                    deleted_at=to_db_time(item.deleted_at),
                )
            )
            # Write now, so a second item with the same date in this batch finds it.
            db.flush()
            result.applied += 1
            continue

        deadline = existing.created_at + CHECKIN_EDIT_WINDOW
        if max(now, updated_at) >= deadline:
            # Never use the incoming created_at to extend the original window.
            # Return the saved row even when the pull cursor already passed it.
            result.skipped += 1
            if (
                item.mood != existing.mood
                or item.energy != existing.energy
                or item.productivity != existing.productivity
                or item.note != existing.note
                or to_db_time(item.deleted_at) != existing.deleted_at
            ):
                result.locked_checkins[existing.id] = existing
        elif (updated_at := min(updated_at, now)) > existing.updated_at:
            existing.mood = item.mood
            existing.energy = item.energy
            existing.productivity = item.productivity
            existing.note = item.note
            existing.updated_at = updated_at
            existing.deleted_at = to_db_time(item.deleted_at)
            result.applied += 1
        else:
            # The server already has this change or a newer one.
            result.skipped += 1

    db.commit()
    return result


def pull_checkins(
    db: Session,
    user_id: str,
    since: datetime | None,
    limit: int | None = None,
) -> PullResult:
    """Check-ins written on the server after `since`, oldest first, one page at a time."""
    limit = limit or PULL_LIMIT

    query = select(DailyCheckin).where(DailyCheckin.user_id == user_id)
    if since is not None:
        query = query.where(DailyCheckin.server_updated_at > to_db_time(since))
    # Ask for one extra row: if it exists, there is another page.
    rows = db.scalars(
        query.order_by(DailyCheckin.server_updated_at).limit(limit + 1)
    ).all()

    has_more = len(rows) > limit
    rows = list(rows[:limit])
    cursor = rows[-1].server_updated_at if rows else to_db_time(since)
    return PullResult(checkins=rows, cursor=cursor, has_more=has_more)


def push_sleep_entries(
    db: Session, user_id: str, items: list[SleepEntryIn]
) -> PushResult:
    """Saves sleep entries by id; the latest change from the owner wins."""
    result = PushResult()

    for item in items:
        updated_at = to_db_time(item.updated_at)
        existing = db.get(SleepEntry, item.id)

        if existing is None:
            db.add(
                SleepEntry(
                    id=item.id,
                    user_id=user_id,
                    sleep_start=to_db_time(item.sleep_start),
                    sleep_end=to_db_time(item.sleep_end),
                    source=item.source,
                    quality=item.quality,
                    note=item.note,
                    created_at=to_db_time(item.created_at),
                    updated_at=updated_at,
                    deleted_at=to_db_time(item.deleted_at),
                )
            )
            db.flush()
            result.applied += 1
        elif existing.user_id != user_id:
            # A device may never overwrite another user's id.
            result.skipped += 1
        elif updated_at > existing.updated_at:
            existing.sleep_start = to_db_time(item.sleep_start)
            existing.sleep_end = to_db_time(item.sleep_end)
            existing.source = item.source
            existing.quality = item.quality
            existing.note = item.note
            existing.updated_at = updated_at
            existing.deleted_at = to_db_time(item.deleted_at)
            result.applied += 1
        else:
            result.skipped += 1

    db.commit()
    return result


def pull_changes(
    db: Session,
    user_id: str,
    since: datetime | None,
    limit: int | None = None,
) -> PullResult:
    """Pull check-ins and sleep entries through one shared server cursor."""
    limit = limit or PULL_LIMIT
    db_since = to_db_time(since)

    checkin_query = select(DailyCheckin).where(DailyCheckin.user_id == user_id)
    sleep_query = select(SleepEntry).where(SleepEntry.user_id == user_id)
    if db_since is not None:
        checkin_query = checkin_query.where(DailyCheckin.server_updated_at > db_since)
        sleep_query = sleep_query.where(SleepEntry.server_updated_at > db_since)

    rows = list(
        db.scalars(
            checkin_query.order_by(DailyCheckin.server_updated_at).limit(limit + 1)
        ).all()
    )
    rows.extend(
        db.scalars(
            sleep_query.order_by(SleepEntry.server_updated_at).limit(limit + 1)
        ).all()
    )
    rows.sort(key=lambda row: row.server_updated_at)

    has_more = len(rows) > limit
    page = rows[:limit]
    cursor = page[-1].server_updated_at if page else db_since
    if has_more and rows[limit].server_updated_at == cursor:
        # A timestamp-only cursor must never split writes at the same instant.
        # Either table may have more tied rows than its initial query fetched.
        page = [row for row in page if row.server_updated_at < cursor]
        has_more = False
        for model, query in ((DailyCheckin, checkin_query), (SleepEntry, sleep_query)):
            tied = query.where(model.server_updated_at == cursor).order_by(model.id)
            page.extend(db.scalars(tied))
            later = query.where(model.server_updated_at > cursor).exists()
            has_more = has_more or bool(db.scalar(select(later)))
    return PullResult(
        checkins=[row for row in page if isinstance(row, DailyCheckin)],
        sleep_entries=[row for row in page if isinstance(row, SleepEntry)],
        cursor=cursor,
        has_more=has_more,
    )
