import json

import httpx
import pytest

from app.routers import insights

BASE = "/api/v1/insights"
CHOICE = '{"focus":"energy","highlight_day":1,"next_focus":"quality"}'


def days_for(length):
    return [{"day": day} for day in range(1, length + 1)]


def observed(day, *, energy=6, sleep=480):
    return {
        "day": day, "mood": 8, "energy": energy, "productivity": 7,
        "sleep_minutes": sleep,
    }


@pytest.fixture
def model(monkeypatch):
    monkeypatch.setenv("OLLAMA_INSIGHTS_MODEL", "qwen2.5-coder:3b")
    captured = []
    real_client = httpx.Client

    def respond(request):
        assert request.url.host == "127.0.0.1"
        if request.url.path == "/api/show":
            return httpx.Response(200, json={
                "details": {"format": "gguf"}, "model_info": {"general.architecture": "qwen2"},
            })
        payload = json.loads(request.content)
        assert payload["options"]["num_ctx"] == 4096
        captured.append(payload["prompt"])
        choice = json.loads(CHOICE)
        if '"days": 30' in payload["prompt"]:
            choice["note_observation"] = {"day": 30, "excerpt": "Фрагмент 30"}
        return httpx.Response(200, json={"done": True, "response": json.dumps(choice)})

    monkeypatch.setattr(
        insights.httpx, "Client",
        lambda *args, **kwargs: real_client(*args, transport=httpx.MockTransport(respond), **kwargs),
    )
    return captured


def test_reports_use_the_selected_period_and_are_authenticated(client, auth_headers, model):
    single = {"first_weekday": 7, "days": [observed(1) | {"note": "Синтетическая заметка"}]}
    assert client.post(BASE + "/period", json=single).status_code == 401
    assert not model

    def report(endpoint, days):
        response = client.post(
            BASE + endpoint, headers=auth_headers,
            json={"first_weekday": 7, "days": days, "sleep_goal_minutes": 480},
        )
        assert response.status_code == 200, response.text
        result = response.json()
        assert result["model_used"] is True
        return result

    daily = report("/period", single["days"])
    week = days_for(7)
    week[:3] = [observed(day) for day in range(1, 4)]
    weekly = report("/weekly", week)
    month = days_for(30)
    for day in range(1, 31):
        month[day - 1] = observed(day, energy=4 if day <= 15 else 8, sleep=420 if day <= 15 else 480)
        month[day - 1]["note"] = f"Фрагмент {day}. " + "синтетическая запись " * 18
    month[14] = {"day": 15}
    monthly = report("/period", month)
    assert daily["period_days"] == 1
    assert "Сон: 8 ч" in daily["headline"]
    assert daily["comparison"] is None
    assert "Синтетическая заметка" in daily["note_context"]
    assert "period_days" not in weekly
    assert weekly["comparison"] is None
    assert monthly["period_days"] == 30
    assert monthly["comparison"]["short_days"] == 14
    assert monthly["comparison"]["long_days"] == 15
    energy = next(row for row in monthly["comparison"]["metrics"] if row["metric"] == "energy")
    assert (energy["short_average"], energy["long_average"]) == (4, 8)
    assert len({daily["headline"], weekly["headline"], monthly["headline"]}) == 3
    assert len(model[2]) < 3000
    prompt_data = json.loads(model[2].rsplit("\nДанные: ", 1)[1])
    assert set(prompt_data["notes"]) == {"28", "29", "30"}
    assert all(len(value) == 160 for value in prompt_data["notes"].values())
    totals = prompt_data["totals"]
    assert (totals["days"], totals["checkins"], totals["nights"]) == (30, 29, 29)
    assert totals["means"]["energy"] == 6.1
    assert monthly["note_context"] == "День 30: «Фрагмент 30»"



def test_three_observed_days_do_not_produce_a_monthly_trend(client, auth_headers, model):
    days = days_for(30)
    days[3] = observed(4, sleep=390)
    days[16] = observed(17, sleep=480)
    days[29] = {"day": 30, "sleep_minutes": 510}
    response = client.post(
        BASE + "/period", headers=auth_headers,
        json={"first_weekday": 1, "days": days, "sleep_goal_minutes": 480},
    )
    assert response.status_code == 200
    report = response.json()
    assert report["model_used"] is True
    assert "Дней с записями — 3 из 30" in report["headline"]
    assert "Сон и оценки — в 2 из 30 дней" in report["headline"]
    assert "тенденциях за месяц пока сделать нельзя" in report["headline"]
    assert "Средняя длительность сна: 7 ч 40 мин" in report["summary"]
    assert report["comparison"] is None

def test_empty_or_misaligned_period_is_rejected(client, auth_headers, model):
    for days in (days_for(30), [observed(2)], [observed(1), observed(2)]):
        response = client.post(
            BASE + "/period", headers=auth_headers, json={"first_weekday": 1, "days": days},
        )
        assert response.status_code == 422
    assert not model


def test_incomplete_model_response_is_explicit_fallback(client, auth_headers, monkeypatch):
    monkeypatch.setenv("OLLAMA_INSIGHTS_MODEL", "local:3b")
    real_client = httpx.Client
    transport = httpx.MockTransport(lambda request: httpx.Response(200, json={"done": False}))
    monkeypatch.setattr(
        insights.httpx, "Client",
        lambda *args, **kwargs: real_client(*args, transport=transport, **kwargs),
    )
    response = client.post(
        BASE + "/period", headers=auth_headers,
        json={"first_weekday": 1, "days": [{"day": 1, "sleep_minutes": 470}]},
    )
    assert response.status_code == 200
    assert response.json()["model_used"] is False
    assert response.json()["comparison"] is None
