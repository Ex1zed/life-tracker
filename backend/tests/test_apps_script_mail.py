import hashlib
import hmac
import json

import pytest
from pydantic import SecretStr
from sqlalchemy import select

from app.models import AuthCode
from app.services import apps_script, email


@pytest.fixture
def relay(monkeypatch):
    key = "a" * 64
    settings = email.get_settings().model_copy(update={
        "mail_transport": "apps_script",
        "apps_script_url": SecretStr("https://script.google.com/macros/s/test/exec"),
        "apps_script_key": SecretStr(key),
    })
    monkeypatch.setattr(email, "get_settings", lambda: settings)
    calls = []

    def request(_client, method, url, body):
        if method == "POST":
            envelope = json.loads(body)
            payload = envelope["payload"]
            assert hmac.compare_digest(
                envelope["signature"],
                hmac.new(key.encode(), payload.encode(), hashlib.sha256).hexdigest(),
            )
            calls.append(json.loads(payload))
            return 302, "https://script.googleusercontent.com/macros/echo?fixture=1", b""
        assert method == "GET" and body is None
        _, nonce, _, subject, _ = calls[-1]
        return 200, None, json.dumps({"ready" if subject == "health" else "sent": nonce}).encode()

    monkeypatch.setattr(apps_script, "_request", request)
    return settings, calls


def test_each_template_and_distinct_domains(relay, capsys):
    settings, calls = relay
    assert apps_script.ready(settings)
    assert calls[-1][2:] == ["", "health", ""]
    for i, subject in enumerate(sorted(apps_script.SUBJECTS)):
        address = f"synthetic{i}@example." + ("ru" if i % 2 else "com")
        email.send_account_email(address, subject, "Тестовое письмо")
        assert calls[-1][2:] == [address, subject, "Тестовое письмо"]
    assert email.send_login_code("test@example.ru", "654321") is None
    assert "654321" in calls[-1][4] and "654321" not in capsys.readouterr().out


@pytest.mark.parametrize("reply,requests", [
    ((302, "https://example.invalid/macros/echo", b""), 1),
    ((200, None, b"<html>not a receipt</html>"), 1),
    ((200, None, b'{"sent":"wrong"}'), 1),
])
def test_failure_cannot_create_login_code(client, db_session, relay, monkeypatch, reply, requests):
    seen = []
    def request(_client, method, url, body):
        seen.append(method)
        return reply
    monkeypatch.setattr(apps_script, "_request", request)
    response = client.post("/api/v1/auth/email/request", json={"email": "sample@example.com"})
    assert response.status_code == 503
    assert len(seen) == requests
    assert db_session.scalar(select(AuthCode)) is None
