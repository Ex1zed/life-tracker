import smtplib
import ssl
from email.headerregistry import Address
from email.message import EmailMessage

from app.config import get_settings
from app.services import apps_script


class EmailDeliveryError(Exception):
    """The configured transport could not send a sign-in code."""


def send_login_code(email: str, code: str) -> None:
    settings = get_settings()
    if settings.mail_transport == 'smtp' and not settings.smtp_host:
        if not settings.auth_dev_print_codes:
            raise EmailDeliveryError("Email delivery is not configured")
        print(f"[DEV] Login code for {email}: {code}", flush=True)
        return
    send_account_email(
        email,
        "Life Tracker: код входа",
        f"Код входа в Life Tracker: {code}\n\n"
        "Код действует 10 минут. Если вы не запрашивали код, ничего делать не нужно.",
    )


def send_account_email(email: str, subject: str, body: str) -> None:
    settings = get_settings()
    if settings.mail_transport == "apps_script":
        if not apps_script.deliver(settings, email, subject, body):
            raise EmailDeliveryError("Email delivery unavailable")
        return
    if not settings.smtp_host:
        raise EmailDeliveryError("Email delivery is not configured")
    message = EmailMessage()
    message["Subject"] = subject
    message["From"] = Address(display_name="Life Tracker", addr_spec=str(settings.smtp_from))
    message["To"] = email
    message.set_content(body)
    tls = ssl.create_default_context()
    try:
        if settings.smtp_security == "ssl":
            connection = smtplib.SMTP_SSL(
                settings.smtp_host, settings.smtp_port or 465, context=tls, timeout=8
            )
        else:
            connection = smtplib.SMTP(settings.smtp_host, settings.smtp_port or 587, timeout=8)
        with connection as smtp:
            if settings.smtp_security == "starttls":
                smtp.starttls(context=tls)
            if settings.smtp_username is not None and settings.smtp_password is not None:
                smtp.login(settings.smtp_username, settings.smtp_password.get_secret_value())
            smtp.send_message(message)
    except OSError:
        # SMTPException also inherits OSError. Provider details may be sensitive.
        raise EmailDeliveryError from None
