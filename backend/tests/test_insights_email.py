from unittest.mock import Mock

import pytest

from app.models import User
from app.routers import insights
from app.services import email
from app.services.security import create_access_token

URL = "/api/v1/insights/weekly/email"


@pytest.fixture
def outbox(monkeypatch):
    send = Mock()
    monkeypatch.setattr(email, "send_account_email", send)
    return send


@pytest.fixture
def payload(client, auth_headers, monkeypatch, outbox):
    monkeypatch.setenv("OLLAMA_INSIGHTS_MODEL", "fake:1")
    choice = insights.AnalysisChoice(focus="energy", highlight_day=1, next_focus="quality")
    monkeypatch.setattr(
        insights, "generate_weekly_analysis",
        lambda model, stats: insights.render_weekly_analysis(stats, choice),
    )
    days = [{"day": i} for i in range(1, 8)]
    days[0].update(note="Секретная запись", mood=5, energy=6, productivity=7, sleep_minutes=430)
    response = client.post(
        "/api/v1/insights/weekly", headers=auth_headers, json={"first_weekday": 1, "days": days},
    )
    assert response.status_code == 200
    report = response.json()
    assert "Секретная запись" in report["note_context"]
    outbox.assert_not_called()
    return {key: report[key] for key in ("headline", "recommendations", "email_signature")}


def test_only_verified_owner_and_safe_sections(client, user, auth_headers, payload, outbox):
    assert client.post(URL, headers=auth_headers, json=payload).status_code == 204
    title = "Life Tracker — Итоги недели"
    first, second = payload["recommendations"]
    outbox.assert_called_once_with(
        user.email, title,
        f"{title}\n\nВывод\n{payload['headline']}\n\nРекомендации\n1. {first}\n2. {second}",
    )
    assert "Секретная запись" not in outbox.call_args.args[2]


def test_requires_verified_account(client, db_session, user, auth_headers, payload, outbox):
    assert client.post(URL, json=payload).status_code == 401
    user.email = None
    db_session.commit()
    assert client.post(URL, headers=auth_headers, json=payload).status_code == 403
    other = User(email="other@example.org")
    db_session.add(other)
    db_session.commit()
    headers = {"Authorization": f"Bearer {create_access_token(other.id)}"}
    assert client.post(URL, headers=headers, json=payload).status_code == 422
    outbox.assert_not_called()


@pytest.mark.parametrize("change", [
    {"email": "other@example.org"}, {"note_context": "private"},
    {"headline": "«Цитата»"}, {"recommendations": ["private"]},
])
def test_rejects_extra_fields_or_modified_content(client, auth_headers, payload, outbox, change):
    assert client.post(URL, headers=auth_headers, json=payload | change).status_code == 422
    outbox.assert_not_called()


def test_mail_budget_and_transport_failure(client, auth_headers, payload, outbox, monkeypatch):
    monkeypatch.setattr(insights.passwords, "time", Mock(time=lambda: 1800000000))
    outbox.side_effect = email.EmailDeliveryError("private SMTP details")
    for status in (503, 503, 503, 429):
        response = client.post(URL, headers=auth_headers, json=payload)
        assert response.status_code == status
        assert "private SMTP details" not in response.text
    assert outbox.call_count == 3
