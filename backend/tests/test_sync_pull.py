from datetime import datetime, timedelta

import pytest
from sqlalchemy import update

from app.models import DailyCheckin, SleepEntry, User
from app.models.common import utc_now
from app.services import sync as sync_service

PUSH_URL = "/api/v1/sync/push"
PULL_URL = "/api/v1/sync/pull"


def checkin(day: int, **overrides) -> dict:
    data = {
        "id": f"00000000-0000-0000-0000-0000000000{day:02d}",
        "date": f"2026-11-{day:02d}",
        "mood": 7,
        "energy": 5,
        "productivity": 8,
        "note": None,
        "created_at": "2026-11-20T10:00:00Z",
        "updated_at": "2026-11-20T10:00:00Z",
        "deleted_at": None,
    }
    data.update(overrides)
    return data


def push(client, headers, *items):
    client.post(PUSH_URL, json={"checkins": list(items)}, headers=headers)


def pull(client, headers, since=None):
    params = {"since": since} if since else {}
    return client.get(PULL_URL, params=params, headers=headers).json()


def test_first_pull_returns_everything(client, auth_headers):
    push(client, auth_headers, checkin(1), checkin(2))

    body = pull(client, auth_headers)

    assert [c["date"] for c in body["checkins"]] == ["2026-11-01", "2026-11-02"]
    assert body["cursor"] is not None
    assert body["has_more"] is False


def test_pull_with_cursor_returns_only_newer_changes(client, auth_headers):
    push(client, auth_headers, checkin(1))
    cursor = pull(client, auth_headers)["cursor"]

    push(client, auth_headers, checkin(2))
    body = pull(client, auth_headers, since=cursor)

    assert [c["date"] for c in body["checkins"]] == ["2026-11-02"]


def test_nothing_new_keeps_the_same_cursor(client, auth_headers):
    push(client, auth_headers, checkin(1))
    cursor = pull(client, auth_headers)["cursor"]

    body = pull(client, auth_headers, since=cursor)

    assert body["checkins"] == []
    assert body["cursor"] == cursor


def test_deletions_are_pulled(client, auth_headers):
    push(client, auth_headers, checkin(1, deleted_at="2026-11-20T10:00:00Z"))

    body = pull(client, auth_headers)

    assert body["checkins"][0]["deleted_at"] is not None


def test_other_users_checkins_are_not_returned(client, db_session, auth_headers):
    stranger = User(email="stranger@gmail.com")
    db_session.add(stranger)
    db_session.flush()
    now = utc_now()
    db_session.add(
        DailyCheckin(
            user_id=stranger.id,
            date=now.date(),
            mood=1,
            energy=1,
            productivity=1,
            created_at=now,
            updated_at=now,
        )
    )
    db_session.commit()

    assert pull(client, auth_headers)["checkins"] == []


def test_large_pull_is_split_into_pages(client, auth_headers, monkeypatch):
    monkeypatch.setattr(sync_service, "PULL_LIMIT", 2)
    push(client, auth_headers, checkin(1), checkin(2), checkin(3))

    first = pull(client, auth_headers)
    second = pull(client, auth_headers, since=first["cursor"])

    assert len(first["checkins"]) == 2 and first["has_more"] is True
    assert len(second["checkins"]) == 1 and second["has_more"] is False


def test_pull_requires_sign_in(client):
    assert client.get(PULL_URL).status_code == 401


@pytest.mark.parametrize("with_later_entry", [True, False])
def test_shared_cursor_keeps_all_entries_at_page_boundary(
    client, db_session, auth_headers, monkeypatch, with_later_entry
):
    monkeypatch.setattr(sync_service, "PULL_LIMIT", 2)
    entries = [
        {
            "id": f"10000000-0000-0000-0000-00000000000{i}",
            "sleep_start": "2026-11-19T23:00:00+07:00",
            "sleep_end": "2026-11-20T07:00:00+07:00",
            "created_at": "2026-11-20T00:00:00Z",
            "updated_at": "2026-11-20T00:00:00Z",
            "source": "manual",
        }
        for i in range(4)
    ]
    checkins = [checkin(1), checkin(2)] if with_later_entry else [checkin(1)]
    response = client.post(
        PUSH_URL, headers=auth_headers, json={"checkins": checkins, "sleep_entries": entries}
    )
    assert response.status_code == 200
    # Force identical server write times without depending on clock resolution.
    boundary = datetime(2026, 11, 20, 12)
    db_session.execute(update(SleepEntry).values(server_updated_at=boundary))
    db_session.execute(update(DailyCheckin).values(server_updated_at=boundary))
    if with_later_entry:
        db_session.execute(
            update(DailyCheckin)
            .where(DailyCheckin.id == checkin(2)["id"])
            .values(server_updated_at=boundary + timedelta(microseconds=1))
        )
    db_session.commit()

    first = pull(client, auth_headers)
    assert [row["id"] for row in first["checkins"]] == [checkin(1)["id"]]
    assert sorted(row["id"] for row in first["sleep_entries"]) == [row["id"] for row in entries]
    assert first["has_more"] is with_later_entry
    second = pull(client, auth_headers, since=first["cursor"])
    expected_ids = [checkin(2)["id"]] if with_later_entry else []
    assert [row["id"] for row in second["checkins"]] == expected_ids
    assert second["sleep_entries"] == []
    assert second["has_more"] is False
