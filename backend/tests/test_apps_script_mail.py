import hashlib
import hmac
import json
import re

import pytest
from pydantic import SecretStr
from sqlalchemy import select

from app.models import AuthCode
from app.routers import insights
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


def test_account_confirmation_and_recovery_through_signed_relay(password_client, relay):
    client = password_client
    _, calls = relay
    base = "/api/v1/auth/password"
    account = {"username": "relay_tester", "password": "old-test-password", "email": "new@example.ru"}
    registered = client.post(base + "/register", json=account)
    assert registered.status_code == 201
    headers = {"Authorization": f"Bearer {registered.json()['access_token']}"}
    assert client.post(base + "/email/request", headers=headers).status_code == 202
    assert calls[-1][2:4] == [account["email"], "Life Tracker: подтверждение почты"]
    confirmation = re.search(r"Код: (\d{8})\b", calls[-1][4])
    assert confirmation is not None
    assert client.post(base + "/email/verify", headers=headers, json={"code": confirmation[1]}).status_code == 200

    request = client.post(base + "/recovery/request", json={"username": account["username"]})
    assert request.status_code == 202
    assert calls[-1][2:4] == [account["email"], "Life Tracker: восстановление пароля"]
    reset = re.search(r"Код: (\d{8})\b", calls[-1][4])
    assert reset is not None
    assert reset[1] not in request.text
    assert len(calls) == 2

    updated = {"username": account["username"], "password": "new-test-password"}
    assert client.post(base + "/recovery/complete", json=updated | {"code": reset[1]}).status_code == 200
    assert client.post(base + "/login", json={k: account[k] for k in updated}).status_code == 401
    assert client.post(base + "/login", json=updated).status_code == 200


def test_weekly_summary_through_signed_relay(client, user, auth_headers, relay, monkeypatch):
    _, calls = relay
    note = "Заметка, которую нельзя отправлять"
    monkeypatch.setenv("OLLAMA_INSIGHTS_MODEL", "fake:1")
    choice = insights.AnalysisChoice(focus="energy", highlight_day=1, next_focus="quality")
    monkeypatch.setattr(
        insights, "generate_weekly_analysis",
        lambda model, stats: insights.render_weekly_analysis(stats, choice),
    )
    days = [{"day": i} for i in range(1, 8)]
    days[0].update(note=note, mood=5, energy=6, productivity=7, sleep_minutes=430)
    weekly = client.post(
        "/api/v1/insights/weekly", headers=auth_headers, json={"first_weekday": 1, "days": days},
    )
    assert weekly.status_code == 200
    report = weekly.json()
    assert note in report["note_context"]
    assert not calls
    payload = {key: report[key] for key in ("headline", "recommendations", "email_signature")}
    assert client.post("/api/v1/insights/weekly/email", headers=auth_headers, json=payload).status_code == 204
    assert len(calls) == 1
    _, _, address, subject, body = calls[0]
    assert address == user.email
    assert subject == "Life Tracker — Итоги недели"
    assert body.splitlines() == [
        subject, "", "Вывод", report["headline"], "", "Рекомендации",
        *[f"{i}. {item}" for i, item in enumerate(report["recommendations"], 1)],
    ]
    assert note not in body
