from typing import Annotated

from fastapi import APIRouter, Depends, Query
from pydantic import AwareDatetime
from sqlalchemy.orm import Session

from app.db import get_db
from app.deps import CurrentUser
from app.models import DailyCheckin
from app.schemas.sync import (
    CheckinOut,
    SleepEntryOut,
    SyncPullResult,
    SyncPushRequest,
    SyncPushResult,
)
from app.services import sync as sync_service

router = APIRouter(prefix="/sync", tags=["sync"])


def _checkin_out(row: DailyCheckin) -> CheckinOut:
    return CheckinOut(
        id=row.id,
        date=row.date,
        mood=row.mood,
        energy=row.energy,
        productivity=row.productivity,
        note=row.note,
        created_at=sync_service.from_db_time(row.created_at),
        updated_at=sync_service.from_db_time(row.updated_at),
        deleted_at=sync_service.from_db_time(row.deleted_at),
    )


@router.post("/push", response_model=SyncPushResult, response_model_exclude_defaults=True)
def push(
    body: SyncPushRequest,
    user: CurrentUser,
    db: Annotated[Session, Depends(get_db)],
) -> SyncPushResult:
    """Upload records changed on the device, except expired check-in edits."""
    checkins = sync_service.push_checkins(db, user.id, body.checkins)
    sleep_entries = sync_service.push_sleep_entries(db, user.id, body.sleep_entries)
    return SyncPushResult(
        applied=checkins.applied + sleep_entries.applied,
        skipped=checkins.skipped + sleep_entries.skipped,
        locked_checkins=[_checkin_out(row) for row in checkins.locked_checkins.values()],
    )


@router.get("/pull", response_model=SyncPullResult)
def pull(
    user: CurrentUser,
    db: Annotated[Session, Depends(get_db)],
    since: Annotated[
        AwareDatetime | None,
        Query(description="Cursor from the previous pull; omit to get everything"),
    ] = None,
) -> SyncPullResult:
    """Download records changed on the server after `since`."""
    result = sync_service.pull_changes(db, user.id, since)
    return SyncPullResult(
        checkins=[_checkin_out(row) for row in result.checkins],
        sleep_entries=[
            SleepEntryOut(
                id=row.id,
                sleep_start=sync_service.from_db_time(row.sleep_start),
                sleep_end=sync_service.from_db_time(row.sleep_end),
                source=row.source,
                quality=row.quality,
                note=row.note,
                created_at=sync_service.from_db_time(row.created_at),
                updated_at=sync_service.from_db_time(row.updated_at),
                deleted_at=sync_service.from_db_time(row.deleted_at),
            )
            for row in (result.sleep_entries or [])
        ],
        cursor=sync_service.from_db_time(result.cursor),
        has_more=result.has_more,
    )
