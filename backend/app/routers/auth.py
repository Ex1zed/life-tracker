from typing import Annotated

from fastapi import APIRouter, Depends, HTTPException, Request, status
from sqlalchemy.orm import Session

from app.db import get_db
from app.deps import CurrentUser
from app.services.email import EmailDeliveryError
from app.schemas.auth import (
    EmailCodeRequest,
    EmailCodeVerify,
    MessageResponse,
    PasswordRegister,
    AccountCode,
    RecoveryComplete,
    RecoveryRequest,
    PasswordSignIn,
    TokenResponse,
)
from app.services import auth as auth_service
from app.services import account_mail, passwords
from app.services.email import EmailDeliveryError

router = APIRouter(prefix="/auth", tags=["auth"])


@router.post(
    "/email/request",
    response_model=MessageResponse,
    status_code=status.HTTP_202_ACCEPTED,
)
def request_email_code(
    body: EmailCodeRequest,
    request: Request,
    db: Annotated[Session, Depends(get_db)],
) -> MessageResponse:
    """Send a 6-digit sign-in code to the given email."""
    _password_budget(request, db, mail=True)
    try:
        auth_service.request_login_code(db, body.email)
    except auth_service.CodeRequestTooSoon:
        raise HTTPException(
            status.HTTP_429_TOO_MANY_REQUESTS,
            detail="Wait a minute before requesting a new code",
        ) from None
    except EmailDeliveryError:
        raise HTTPException(
            status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="Could not send code. Try again later.",
        ) from None
    return MessageResponse(detail="Code sent")


@router.post("/email/verify", response_model=TokenResponse)
def verify_email_code(
    body: EmailCodeVerify,
    db: Annotated[Session, Depends(get_db)],
) -> TokenResponse:
    """Check the code; create the user on first sign-in; return an access token."""
    try:
        token = auth_service.sign_in_with_code(db, body.email, body.code)
    except auth_service.InvalidCode:
        raise HTTPException(
            status.HTTP_400_BAD_REQUEST, detail="Invalid or expired code"
        ) from None
    except auth_service.TooManyAttempts:
        raise HTTPException(
            status.HTTP_429_TOO_MANY_REQUESTS,
            detail="Too many attempts, request a new code",
        ) from None
    return TokenResponse(access_token=token)

def _password_budget(request: Request, db: Session, *, mail: bool = False) -> None:
    try:
        passwords.spend_budget(db, request.client.host if request.client else "unknown", mail=mail)
    except passwords.PasswordRateLimited:
        raise HTTPException(429, "Too many requests", headers={"Retry-After": "60"}) from None


@router.post("/password/register", response_model=TokenResponse, status_code=201)
def register_password(
    body: PasswordRegister, request: Request, db: Annotated[Session, Depends(get_db)],
) -> TokenResponse:
    _password_budget(request, db)
    try:
        token = passwords.register(db, body.username, body.password, body.email)
    except passwords.UsernameTaken:
        raise HTTPException(409, "Username unavailable") from None
    return TokenResponse(access_token=token)


@router.post("/password/login", response_model=TokenResponse)
def login_password(
    body: PasswordSignIn, request: Request, db: Annotated[Session, Depends(get_db)],
) -> TokenResponse:
    _password_budget(request, db)
    try:
        token = passwords.sign_in(db, body.username, body.password)
    except passwords.InvalidCredentials:
        raise HTTPException(401, "Invalid username or password") from None
    return TokenResponse(access_token=token)



@router.post("/password/email/request", response_model=MessageResponse, status_code=202)
def email_confirmation_request(
    request: Request, user: CurrentUser, db: Annotated[Session, Depends(get_db)],
) -> MessageResponse:
    _password_budget(request, db, mail=True)
    try:
        account_mail.send_confirmation(db, user)
    except account_mail.CannotConfirmEmail:
        raise HTTPException(409, "Email confirmation unavailable") from None
    except account_mail.MailCooldown:
        raise HTTPException(429, "Wait before requesting another code") from None
    except EmailDeliveryError:
        raise HTTPException(503, "Email delivery is unavailable") from None
    return MessageResponse(detail="Code sent")


@router.post("/password/email/verify", response_model=MessageResponse)
def email_confirmation_verify(
    body: AccountCode, request: Request, user: CurrentUser,
    db: Annotated[Session, Depends(get_db)],
) -> MessageResponse:
    _password_budget(request, db)
    try:
        account_mail.confirm_email(db, user, body.code)
    except account_mail.InvalidChallenge:
        raise HTTPException(400, "Invalid or expired code") from None
    except account_mail.CannotConfirmEmail:
        raise HTTPException(409, "Email confirmation unavailable") from None
    return MessageResponse(detail="Email confirmed")


@router.post("/password/recovery/request", response_model=MessageResponse, status_code=202)
def recovery_request(
    body: RecoveryRequest, request: Request, db: Annotated[Session, Depends(get_db)],
) -> MessageResponse:
    _password_budget(request, db, mail=True)
    try:
        account_mail.send_recovery(db, body.username)
    except (account_mail.MailCooldown, EmailDeliveryError):
        pass
    return MessageResponse(detail="If recovery is available, a code will be sent")


@router.post("/password/recovery/complete", response_model=MessageResponse)
def recovery_complete(
    body: RecoveryComplete, request: Request, db: Annotated[Session, Depends(get_db)],
) -> MessageResponse:
    _password_budget(request, db)
    try:
        account_mail.reset_password(db, body.username, body.code, body.password)
    except account_mail.InvalidChallenge:
        raise HTTPException(400, "Invalid or expired code") from None
    return MessageResponse(detail="Password updated")
