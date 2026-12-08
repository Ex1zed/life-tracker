import smtplib
from unittest.mock import MagicMock

import pytest

from app.config import get_settings
from app.services import auth, email


@pytest.mark.parametrize(("security", "client_name", "port"), [
    ("starttls", "SMTP", 587), ("ssl", "SMTP_SSL", 465),
])
def test_configured_mail_uses_tls(monkeypatch, capsys, security, client_name, port):
    settings = get_settings().model_copy(update={
        "smtp_host": "smtp.example.net", "smtp_from": "tracker@example.net",
        "smtp_security": security,
    })
    monkeypatch.setattr(email, "get_settings", lambda: settings)
    transport = MagicMock()
    server = transport.return_value.__enter__.return_value
    monkeypatch.setattr(email.smtplib, client_name, transport)
    email.send_login_code("student@example.net", "123456")
    assert transport.call_args.args == ("smtp.example.net", port)
    if security == "starttls":
        assert [call[0] for call in server.method_calls] == ["starttls", "send_message"]
    else:
        assert transport.call_args.kwargs["context"] is not None
        server.starttls.assert_not_called()
    message = server.send_message.call_args.args[0]
    assert message["From"].addresses[0].display_name == "Life Tracker"
    assert message["From"].addresses[0].addr_spec == "tracker@example.net"
    assert message["To"] == "student@example.net"
    assert "123456" in message.get_content()
    assert "123456" not in capsys.readouterr().out


def test_smtp_failure_does_not_log_code(monkeypatch, capsys):
    settings = get_settings().model_copy(update={
        "smtp_host": "smtp.example.net", "smtp_from": "tracker@example.net",
    })
    monkeypatch.setattr(email, "get_settings", lambda: settings)
    monkeypatch.setattr(smtplib, "SMTP", MagicMock(side_effect=smtplib.SMTPException("private")))
    with pytest.raises(email.EmailDeliveryError) as failure:
        email.send_login_code("student@example.net", "123456")
    assert "private" not in str(failure.value)
    assert "123456" not in capsys.readouterr().out


def test_failed_delivery_gets_retryable_status(client, monkeypatch):
    monkeypatch.setattr(auth, "send_login_code", MagicMock(side_effect=email.EmailDeliveryError))
    response = client.post("/api/v1/auth/email/request", json={"email": "student@example.net"})
    assert response.status_code == 503

def test_unconfigured_public_server_never_prints_a_code(client, monkeypatch, capsys):
    settings = get_settings().model_copy(update={
        "smtp_host": None, "auth_dev_print_codes": False,
    })
    monkeypatch.setattr(email, "get_settings", lambda: settings)
    response = client.post("/api/v1/auth/email/request", json={"email": "student@example.net"})
    assert response.status_code == 503
    assert "Login code" not in capsys.readouterr().out
