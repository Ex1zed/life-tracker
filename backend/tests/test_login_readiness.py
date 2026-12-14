import logging
import smtplib
from datetime import timedelta
from unittest.mock import MagicMock

import pytest

from app.services import auth, email

REQUEST = "/api/v1/auth/email/request"
VERIFY = "/api/v1/auth/email/verify"
FIRST = "one@example.ru"
SECOND = "two@example.com"


@pytest.fixture
def mailbox(client, monkeypatch):
    settings = email.get_settings().model_copy(update={
        "smtp_host": "smtp.example.net",
        "smtp_from": "tracker@example.net",
        "auth_dev_print_codes": False,
    })
    monkeypatch.setattr(email, "get_settings", lambda: settings)
    smtp = MagicMock()
    monkeypatch.setattr(smtplib, "SMTP", smtp)
    numbers = iter([12345, 654321])
    monkeypatch.setattr(auth.secrets, "randbelow", lambda limit: next(numbers))
    return smtp.return_value.__enter__.return_value.send_message


def verify(client, address, code):
    return client.post(VERIFY, json={"email": address, "code": code})


def test_pending_logins_are_isolated(client, mailbox):
    for address in (FIRST, SECOND):
        assert client.post(REQUEST, json={"email": address}).status_code == 202
    assert [call.args[0]["To"] for call in mailbox.call_args_list] == [FIRST, SECOND]
    assert verify(client, SECOND, "012345").status_code == 400
    for address, code in [(FIRST, "012345"), (SECOND, "654321")]:
        result = verify(client, address, code)
        assert result.status_code == 200
        token = result.json()["access_token"]
        profile = client.get("/api/v1/me", headers={"Authorization": f"Bearer {token}"})
        assert profile.json()["email"] == address


def test_resend_replaces_previous_code(client, mailbox, monkeypatch):
    now = auth.utc_now()
    monkeypatch.setattr(auth, "utc_now", lambda: now)
    assert client.post(REQUEST, json={"email": FIRST}).status_code == 202
    now += timedelta(seconds=61)
    assert client.post(REQUEST, json={"email": FIRST.upper()}).status_code == 202
    assert mailbox.call_count == 2
    assert verify(client, FIRST, "012345").status_code == 400
    assert verify(client, FIRST, "654321").status_code == 200


@pytest.mark.parametrize("failure", [False, True])
def test_codes_stay_out_of_logs_and_responses(client, mailbox, caplog, capsys, failure):
    caplog.set_level(logging.DEBUG)
    if failure:
        mailbox.side_effect = smtplib.SMTPException("private diagnostic 012345")
    response = client.post(REQUEST, json={"email": FIRST})
    assert response.status_code == (503 if failure else 202)
    assert "012345" in mailbox.call_args.args[0].get_content()
    replies = [response.text]
    if not failure:
        result = verify(client, FIRST, "012345")
        assert result.status_code == 200
        replies.append(result.text)
    captured = capsys.readouterr()
    for output in [*replies, captured.out, captured.err, caplog.text]:
        assert "012345" not in output
        assert "private diagnostic" not in output


def test_failed_delivery_does_not_authorize_login(client, mailbox):
    mailbox.side_effect = smtplib.SMTPException("delivery failed")
    assert client.post(REQUEST, json={"email": FIRST}).status_code == 503
    result = verify(client, FIRST, "012345")
    assert result.status_code == 400
