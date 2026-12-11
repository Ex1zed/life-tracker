import hashlib
import secrets
import time
from functools import lru_cache

from cryptography.exceptions import InvalidKey
from cryptography.hazmat.primitives.kdf.argon2 import Argon2id
from sqlalchemy import select
from sqlalchemy.dialects.mysql import insert as mysql_insert
from sqlalchemy.dialects.sqlite import insert as sqlite_insert
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from app.models import PasswordAccount, PasswordBudget, User
from app.services.security import create_access_token


class UsernameTaken(Exception):
    pass


class InvalidCredentials(Exception):
    pass


class PasswordRateLimited(Exception):
    pass


def hash_password(password: str) -> str:
    return Argon2id(
        salt=secrets.token_bytes(16), length=32, iterations=2,
        lanes=1, memory_cost=19456,
    ).derive_phc_encoded(password.encode())


@lru_cache(maxsize=1)
def _missing_account_hash() -> str:
    return hash_password(secrets.token_hex(32))


def spend_budget(db: Session, source: str, *, mail: bool = False) -> None:
    # Bound both Argon2 work and the number of rate-limit rows. Ignore forwarded
    # headers here; a deployment behind a trusted proxy must configure Uvicorn.
    bucket = "s" + hashlib.sha256(source.encode()).hexdigest()[:3]
    window = int(time.time()) // 60
    table = PasswordBudget.__table__
    limits = (
        (("mail-day", 50, int(time.time()) // 86400), (bucket + "m", 3, window))
        if mail else (("global", 90, window), (bucket, 15, window))
    )
    try:
        for key, limit, window in limits:
            row = {"bucket": key, "window_start": window, "attempts": 0}
            if db.get_bind().dialect.name == "sqlite":
                stmt = sqlite_insert(table).values(**row).on_conflict_do_nothing()
            else:
                stmt = mysql_insert(table).values(**row).on_duplicate_key_update(bucket=table.c.bucket)
            db.execute(stmt)
            state = db.scalar(
                select(PasswordBudget).where(PasswordBudget.bucket == key).with_for_update()
            )
            if state.window_start != window:
                state.window_start = window
                state.attempts = 0
            if state.attempts >= limit:
                raise PasswordRateLimited
            state.attempts += 1
        db.commit()
    except Exception:
        db.rollback()
        raise


def register(db: Session, username: str, password: str, email: str) -> str:
    digest = hash_password(password)
    try:
        user = User()
        db.add(user)
        db.flush()
        db.add(PasswordAccount(
            user_id=user.id, username=username.lower(), password_hash=digest,
            pending_email=email.strip().lower(),
        ))
        user_id = user.id
        db.commit()
    except IntegrityError:
        db.rollback()
        raise UsernameTaken from None
    return create_access_token(user_id)


def sign_in(db: Session, username: str, password: str) -> str:
    record = db.execute(
        select(PasswordAccount.password_hash, User.id, User.session_version)
        .join(User, User.id == PasswordAccount.user_id)
        .where(PasswordAccount.username == username.lower())
    ).one_or_none()
    target = record.password_hash if record else _missing_account_hash()
    try:
        Argon2id.verify_phc_encoded(password.encode(), target)
    except InvalidKey:
        raise InvalidCredentials from None
    if record is None:
        raise InvalidCredentials
    return create_access_token(record.id, record.session_version)
