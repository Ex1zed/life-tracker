import json

import httpx
import pytest
from fastapi import FastAPI
from fastapi.testclient import TestClient

from app.deps import get_current_user
from app.routers import insights

STATS = {
    "first_weekday": 2,
    "days": [
        {"day": 1, "mood": 6, "energy": 4, "productivity": 5, "sleep_minutes": 380},
        {"day": 2, "mood": 7, "energy": 6, "productivity": 5, "sleep_minutes": 405},
        {"day": 3, "mood": 8, "energy": 8, "productivity": 8, "sleep_minutes": 420,
         "sleep_quality": 7},
        {"day": 4, "mood": 8, "energy": 6, "productivity": 8, "sleep_minutes": 480},
        {"day": 5, "mood": 8, "energy": 9, "productivity": 8},
        {"day": 6, "sleep_minutes": 500},
        {"day": 7},
    ],
}


@pytest.fixture
def client():
    app = FastAPI()
    app.include_router(insights.router, prefix="/api/v1")
    app.dependency_overrides[get_current_user] = lambda: object()
    with TestClient(app) as client:
        yield client


def test_sends_only_week_metrics_to_loopback(monkeypatch, client):
    monkeypatch.setenv("OLLAMA_INSIGHTS_MODEL", "qwen2.5:1.5b")
    real_client = httpx.Client
    seen = []

    def respond(request):
        seen.append(str(request.url))
        body = json.loads(request.content)
        assert body["model"] == "qwen2.5:1.5b"
        assert body["stream"] is False
        assert body["format"]["additionalProperties"] is False
        data = json.loads(body["prompt"].split("\nДанные: ")[-1])
        assert data == insights.WeeklyStats.model_validate(STATS).model_dump()
        assert '"paired_days": 4' in body["prompt"]
        assert '"below_goal_mean": 5.0, "goal_met_mean": 7.0' in body["prompt"]
        return httpx.Response(200, json={
            "done": True,
            "response": '{"focus":"energy","highlight_day":1,"next_focus":"duration"}',
        })

    def mock_client(*args, **kwargs):
        assert kwargs["trust_env"] is False
        return real_client(*args, transport=httpx.MockTransport(respond), **kwargs)

    monkeypatch.setattr(insights.httpx, "Client", mock_client)
    response = client.post("/api/v1/insights/weekly", json=STATS)
    assert response.status_code == 200
    summary = response.json()["summary"]
    assert "Вторник: сон 6 ч 20 мин, энергия — 4 из 10." in summary
    assert "ниже: 5 против 7" in summary
    report = response.json()
    assert report["headline"] == "После ночей короче 7 ч все три оценки были ниже."
    assert report["sleep_goal_minutes"] == 420  # older clients omit the goal
    comparison = report["comparison"]
    assert (comparison["short_days"], comparison["long_days"]) == (2, 2)
    assert comparison["metrics"] == [
        {"metric": "mood", "short_average": 6.5, "long_average": 8.0},
        {"metric": "energy", "short_average": 5.0, "long_average": 7.0},
        {"metric": "productivity", "short_average": 5.0, "long_average": 8.0},
    ]
    assert len(report["recommendations"]) == 2
    assert "30 минут" in report["recommendations"][0]
    assert report["day_example"].startswith("Вторник:")
    assert seen == ["http://127.0.0.1:11434/api/generate"]


def test_keeps_numeric_summary_if_model_answer_is_incomplete(monkeypatch, client):
    monkeypatch.setenv("OLLAMA_INSIGHTS_MODEL", "qwen2.5-coder:3b")
    real_client = httpx.Client
    transport = httpx.MockTransport(
        lambda request: httpx.Response(200, json={"done": False, "response": "{"}),
    )
    monkeypatch.setattr(insights.httpx, "Client", lambda *a, **kw: real_client(
        *a, transport=transport, **kw
    ))
    response = client.post("/api/v1/insights/weekly", json=STATS)
    assert response.status_code == 200
    assert response.json()["model_used"] is False
    assert "5 против 7" in response.json()["summary"]


def test_rejects_notes_without_a_checkin_and_duplicate_days(client):
    rows = STATS["days"]
    with_notes = {**STATS, "days": [*rows[:5], {**rows[5], "note": "private"}, rows[6]]}
    assert client.post("/api/v1/insights/weekly", json=with_notes).status_code == 422
    duplicate = {**STATS, "days": [rows[0], rows[0], *rows[2:]]}
    assert client.post("/api/v1/insights/weekly", json=duplicate).status_code == 422


def test_comparison_ignores_missing_scores_and_requires_two_in_each_group():
    rows = STATS["days"]
    with_one_short = {**STATS, "days": [{"day": 1}, *rows[1:]]}
    evidence = insights.sleep_evidence(insights.WeeklyStats.model_validate(with_one_short))
    assert evidence["paired_days"] == 3
    assert evidence["below_goal_days"] == [2]
    assert evidence["goal_met_days"] == [3, 4]
    assert evidence["group_comparison"] is None
    choice = insights.AnalysisChoice(focus="energy", highlight_day=2, next_focus="quality")
    report = insights.render_weekly_analysis(insights.WeeklyStats.model_validate(with_one_short), choice)
    assert report.comparison is None
    assert "Пока мало дней" in report.headline
    assert "ближайшие три дня" in report.recommendations[0]


def test_model_cannot_name_an_unmeasured_day():
    stats = insights.WeeklyStats.model_validate(STATS)
    choice = insights.AnalysisChoice(focus="energy", highlight_day=7, next_focus="quality")
    response = insights.render_weekly_analysis(stats, choice)
    assert response.summary.startswith("Вторник:")
    assert "понедельник" not in response.summary.lower()


def test_notes_reach_only_verified_local_model_and_are_quoted_exactly(monkeypatch, client):
    monkeypatch.setenv("OLLAMA_INSIGHTS_MODEL", "qwen2.5-coder:3b")
    real_client = httpx.Client
    seen = []
    excerpt = "Работал над курсовой допоздна"
    payload = {**STATS, "days": [{**STATS["days"][0], "note": excerpt + ". Днём устал."}] + [
        {"day": n} for n in range(2, 8)
    ]}

    def respond(request):
        seen.append(request.url.path)
        body = json.loads(request.content)
        if request.url.path.endswith("/show"):
            assert body == {"model": "qwen2.5-coder:3b"}
            return httpx.Response(200, json={
                "details": {"format": "gguf"},
                "model_info": {"general.architecture": "qwen2"},
            })
        parsed = json.loads(body["prompt"].split("\nДанные: ")[-1])
        assert parsed["days"][0]["note"] == payload["days"][0]["note"]
        return httpx.Response(200, json={"done": True, "response": json.dumps({
            "focus": "energy", "highlight_day": 1, "next_focus": "quality",
            "note_observation": {"day": 1, "excerpt": excerpt},
        })})

    monkeypatch.setattr(insights.httpx, "Client", lambda *args, **kw: real_client(
        *args, transport=httpx.MockTransport(respond), **kw
    ))
    response = client.post("/api/v1/insights/weekly", json=payload)
    assert response.status_code == 200
    assert seen == ["/api/show", "/api/generate"]
    assert f"«{excerpt}»" in response.json()["note_context"]
    assert "энергия — 4, продуктивность — 5" in response.json()["note_context"]


def test_rejects_remote_model_before_forwarding_notes(monkeypatch, client):
    monkeypatch.setenv("OLLAMA_INSIGHTS_MODEL", "apparently-local:3b")
    real_client = httpx.Client
    rows = STATS["days"]
    payload = {**STATS, "days": [{**rows[0], "note": "private"}, *rows[1:]]}

    def respond(request):
        assert request.url.path == "/api/show"
        assert b"private" not in request.content
        return httpx.Response(200, json={"remote_host": "example.org"})
    monkeypatch.setattr(insights.httpx, "Client", lambda *args, **kw: real_client(
        *args, transport=httpx.MockTransport(respond), **kw
    ))
    assert client.post("/api/v1/insights/weekly", json=payload).status_code == 503


def test_model_cannot_invent_a_note():
    rows = STATS["days"]
    payload = {**STATS, "days": [{**rows[0], "note": "Было много работы."}, *rows[1:]]}
    choice = insights.AnalysisChoice(
        focus="energy", highlight_day=7, next_focus="quality",
        note_observation=insights.NoteChoice(day=1, excerpt="Текст, которого нет"),
    )
    text = insights.render_weekly_analysis(insights.WeeklyStats.model_validate(payload), choice)
    assert "Было много работы." in text.note_context
    assert "Текст, которого нет" not in text.note_context


@pytest.mark.parametrize("model", ["", "qwen:cloud", "qwen-cloud:latest"])
def test_disabled_and_cloud_models_are_rejected(monkeypatch, client, model):
    monkeypatch.setenv("OLLAMA_INSIGHTS_MODEL", model)
    assert client.post("/api/v1/insights/weekly", json=STATS).status_code == 503

@pytest.mark.parametrize("goal", [0, 239, 470, 721, "480"])
def test_weekly_stats_rejects_an_invalid_goal(client, goal):
    assert client.post("/api/v1/insights/weekly", json={
        **STATS, "sleep_goal_minutes": goal,
    }).status_code == 422


def test_goal_groups_include_exact_goal_and_exclude_missing_nights():
    stats = insights.WeeklyStats.model_validate({
        **STATS,
        "sleep_goal_minutes": 450,
        "days": [
            {"day": 1, "mood": 5, "energy": 4, "productivity": 5, "sleep_minutes": 449},
            {"day": 2, "mood": 4, "energy": 6, "productivity": 5, "sleep_minutes": 420},
            {"day": 3, "mood": 8, "energy": 9, "productivity": 8, "sleep_minutes": 450},
            {"day": 4, "mood": 9, "energy": 7, "productivity": 8, "sleep_minutes": 480},
            *STATS["days"][4:],
        ],
    })
    evidence = insights.sleep_evidence(stats)
    assert evidence["below_goal_days"] == [1, 2]
    assert evidence["goal_met_days"] == [3, 4]
    report = insights.render_weekly_analysis(
        stats, insights.AnalysisChoice(focus="energy", highlight_day=1, next_focus="duration"),
    )
    assert report.sleep_goal_minutes == 450
    assert "короче 7 ч 30 мин" in report.headline
    assert "5 против 8" in report.summary
    assert "от 7 ч 30 мин" in report.summary
