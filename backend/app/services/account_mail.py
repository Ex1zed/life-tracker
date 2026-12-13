import hmac
import secrets
from datetime import timedelta

from sqlalchemy import select
from sqlalchemy.exc import IntegrityError

from app.models import AccountChallenge, PasswordAccount, User
from app.models.common import utc_now
from app.services.auth import hash_code
from app.services.email import EmailDeliveryError, send_account_email
from app.services.passwords import hash_password


class InvalidChallenge(Exception):
    pass


class CannotConfirmEmail(Exception):
    pass


class MailCooldown(Exception):
    pass


def _digest(user_id, purpose, code):
    return hash_code(f"account:{user_id}:{purpose}:{code}")


def _locked_account(db, user_id):
    return db.scalar(
        select(PasswordAccount).where(PasswordAccount.user_id == user_id).with_for_update()
    )


def _challenge(db, user_id, purpose):
    return db.get(AccountChallenge, (user_id, purpose))


def _send(db, account, purpose, email):
    now = utc_now()
    row = _challenge(db, account.user_id, purpose)
    if row and now - row.issued_at < timedelta(minutes=1):
        raise MailCooldown
    if row is None:
        row = AccountChallenge(user_id=account.user_id, purpose=purpose)
        db.add(row)
    code = f"{secrets.randbelow(100_000_000):08d}"
    row.code_hash = _digest(account.user_id, purpose, code)
    row.issued_at = now
    row.attempts = 0
    operation = "подтверждение почты" if purpose == "confirm" else "восстановление пароля"
    try:
        send_account_email(
            email, f"Life Tracker: {operation}",
            f"Код: {code}\n\nКод действует 10 минут. Если вы не запрашивали код, ничего делать не нужно.",
        )
        db.commit()
    except EmailDeliveryError:
        db.rollback()
        raise


def send_confirmation(db, user):
    account = _locked_account(db, user.id)
    if account is None or not account.pending_email or user.email:
        raise CannotConfirmEmail
    _send(db, account, "confirm", account.pending_email)


def send_recovery(db, username):
    user_id = db.scalar(select(PasswordAccount.user_id).where(PasswordAccount.username == username.lower()))
    if user_id is None:
        return
    account = _locked_account(db, user_id)
    user = db.get(User, user_id)
    if account and user and user.email and not account.pending_email:
        _send(db, account, "reset", user.email)


def _verify(db, user_id, purpose, code):
    row = _challenge(db, user_id, purpose)
    if row is None or row.attempts >= 5 or utc_now() - row.issued_at >= timedelta(minutes=10):
        raise InvalidChallenge
    if not hmac.compare_digest(row.code_hash, _digest(user_id, purpose, code)):
        row.attempts += 1
        db.commit()
        raise InvalidChallenge
    db.delete(row)


def confirm_email(db, user, code):
    account = _locked_account(db, user.id)
    if account is None or not account.pending_email or user.email:
        raise CannotConfirmEmail
    _verify(db, user.id, "confirm", code)
    user.email = account.pending_email
    account.pending_email = None
    try:
        db.commit()
    except IntegrityError:
        db.rollback()
        raise CannotConfirmEmail from None


def reset_password(db, username, code, new_password):
    user_id = db.scalar(select(PasswordAccount.user_id).where(PasswordAccount.username == username.lower()))
    if user_id is None:
        raise InvalidChallenge
    account = _locked_account(db, user_id)
    user = db.get(User, user_id)
    if account is None or user is None or not user.email or account.pending_email:
        raise InvalidChallenge
    _verify(db, user_id, "reset", code)
    account.password_hash = hash_password(new_password)
    user.session_version += 1
    db.commit()
