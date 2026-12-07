import datetime as dt

from pydantic import AwareDatetime, BaseModel, Field, model_validator

from app.models.sleep import SleepSource


class CheckinIn(BaseModel):
    """A daily check-in as the device sends it."""

    id: str = Field(min_length=36, max_length=36, description="UUID generated on the device")
    date: dt.date = Field(description="Local calendar date of the check-in")
    mood: int = Field(ge=1, le=10, description="Mood, 1-10")
    energy: int = Field(ge=1, le=10, description="Energy, 1-10")
    productivity: int = Field(ge=1, le=10, description="Productivity, 1-10")
    note: str | None = Field(default=None, max_length=5000, description="Optional note")
    created_at: AwareDatetime = Field(description="When created on the device (with timezone)")
    updated_at: AwareDatetime = Field(description="Last change on the device; latest wins")
    deleted_at: AwareDatetime | None = Field(default=None, description="Set if deleted")


class CheckinOut(BaseModel):
    """A daily check-in as the server returns it. Times are UTC."""

    id: str = Field(description="Server id of the check-in")
    date: dt.date = Field(description="Local calendar date of the check-in")
    mood: int = Field(description="Mood, 1-10")
    energy: int = Field(description="Energy, 1-10")
    productivity: int = Field(description="Productivity, 1-10")
    note: str | None = Field(description="Optional note")
    created_at: AwareDatetime = Field(description="When created, UTC")
    updated_at: AwareDatetime = Field(description="Last change, UTC")
    deleted_at: AwareDatetime | None = Field(description="Set if deleted, UTC")


class SleepEntryIn(BaseModel):
    """A sleep interval as the device sends it."""

    id: str = Field(min_length=36, max_length=36, description="UUID generated on the device")
    sleep_start: AwareDatetime = Field(description="When the sleep interval started")
    sleep_end: AwareDatetime = Field(description="When the sleep interval ended")
    source: SleepSource = Field(description="Where the interval came from")
    quality: int | None = Field(default=None, ge=1, le=10, description="Sleep quality, 1-10")
    note: str | None = Field(default=None, max_length=5000, description="Optional note")
    created_at: AwareDatetime = Field(description="When created on the device")
    updated_at: AwareDatetime = Field(description="Last change on the device; latest wins")
    deleted_at: AwareDatetime | None = Field(default=None, description="Set if deleted")

    @model_validator(mode="after")
    def end_must_follow_start(self):
        if self.sleep_end <= self.sleep_start:
            raise ValueError("sleep_end must be later than sleep_start")
        return self


class SleepEntryOut(BaseModel):
    """A sleep interval as returned by the server. Times are UTC."""

    id: str = Field(description="UUID of the sleep entry")
    sleep_start: AwareDatetime = Field(description="When the sleep interval started, UTC")
    sleep_end: AwareDatetime = Field(description="When the sleep interval ended, UTC")
    source: SleepSource = Field(description="Where the interval came from")
    quality: int | None = Field(description="Sleep quality, 1-10")
    note: str | None = Field(description="Optional note")
    created_at: AwareDatetime = Field(description="When created, UTC")
    updated_at: AwareDatetime = Field(description="Last change, UTC")
    deleted_at: AwareDatetime | None = Field(description="Set if deleted, UTC")


class SyncPushRequest(BaseModel):
    checkins: list[CheckinIn] = Field(
        default_factory=list, max_length=500, description="Changed check-ins"
    )
    sleep_entries: list[SleepEntryIn] = Field(
        default_factory=list, max_length=500, description="Changed sleep entries"
    )


class SyncPushResult(BaseModel):
    applied: int = Field(description="Records saved on the server")
    skipped: int = Field(description="Records ignored because they are stale or locked")
    locked_checkins: list[CheckinOut] = Field(
        default_factory=list, description="Saved versions of check-ins whose edits were rejected"
    )


class SyncPullResult(BaseModel):
    checkins: list[CheckinOut] = Field(description="Check-ins changed after `since`")
    sleep_entries: list[SleepEntryOut] = Field(
        default_factory=list, description="Sleep entries changed after `since`"
    )
    cursor: AwareDatetime | None = Field(
        description="Send as `since` next time; null if there is nothing yet"
    )
    has_more: bool = Field(description="True if there are more changes: pull again with the cursor")
