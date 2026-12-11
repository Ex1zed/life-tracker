import pytest
from app.db import get_db
from app.main import app
from app.models import PasswordAccount
from sqlalchemy import select

BASE = "/api/v1/auth/password"
PASSWORD = "very-long-test-phrase"


@pytest.fixture
def password_client(client, db_session):
    def session():
        db_session.rollback()
        try:
            yield db_session
        finally:
            db_session.rollback()
    app.dependency_overrides[get_db] = session
    return client


def register(client, address="new@example.com"):
    return client.post(BASE + "/register", json={
        "username": "Egor_123", "password": PASSWORD, "email": address,
    })


def test_register_login_and_keep_unverified_email_separate(password_client, db_session, user):
    client = password_client
    created = register(client, user.email)
    assert created.status_code == 201
    token = created.json()["access_token"]
    me = client.get("/api/v1/me", headers={"Authorization": f"Bearer {token}"}).json()
    assert me["id"] != user.id and me["email"] is None
    account = db_session.scalar(select(PasswordAccount))
    assert account.password_hash.startswith("$argon2id$")
    assert PASSWORD not in account.password_hash
    assert account.pending_email == user.email
    signed_in = client.post(BASE + "/login", json={"username": "EGOR_123", "password": PASSWORD})
    assert signed_in.status_code == 200
    assert register(client).status_code == 409


def test_bad_password_and_unknown_username_have_same_response(password_client):
    client = password_client
    assert register(client).status_code == 201
    wrong = client.post(BASE + "/login", json={"username": "egor_123", "password": "no"})
    absent = client.post(BASE + "/login", json={"username": "absent", "password": "no"})
    assert wrong.status_code == absent.status_code == 401
    assert wrong.json() == absent.json()


def test_requests_are_limited(password_client):
    client = password_client
    for _ in range(15):
        assert client.post(BASE + "/login", json={"username": "absent", "password": "no"}).status_code == 401
    limited = client.post(BASE + "/login", json={"username": "absent", "password": "no"})
    assert limited.status_code == 429
    assert limited.headers["Retry-After"] == "60"


def test_validation_never_echoes_password(password_client):
    response = password_client.post(BASE + "/register", json={
        "username": "Egor_123", "password": "secret123", "email": "new@example.com",
    })
    assert response.status_code == 422
    assert "secret123" not in response.text


def test_verify_recover_and_revoke_old_sessions(password_client, monkeypatch):
    from app.services import account_mail
    sent = []
    monkeypatch.setattr(account_mail, "send_account_email", lambda *args: sent.append(args))
    client = password_client
    token = register(client).json()["access_token"]
    auth = {"Authorization": f"Bearer {token}"}
    assert client.post(BASE + "/recovery/request", json={"username": "Egor_123"}).status_code == 202
    assert not sent
    assert client.post(BASE + "/email/request", headers=auth).status_code == 202
    confirmation = sent[-1][2].split()[1]
    assert client.post(BASE + "/email/verify", json={"code": confirmation}, headers=auth).status_code == 200
    assert client.get("/api/v1/me", headers=auth).json()["email"] == "new@example.com"
    assert client.post(BASE + "/recovery/request", json={"username": "Egor_123"}).status_code == 202
    assert len(sent) == 2 and sent[-1][0] == "new@example.com"
    reset = sent[-1][2].split()[1]
    request = {"username": "Egor_123", "code": reset, "password": "replacement-test-pass"}
    assert client.post(BASE + "/recovery/complete", json=request).status_code == 200
    assert client.post(BASE + "/recovery/complete", json=request).status_code == 400
    assert client.get("/api/v1/me", headers=auth).status_code == 401
    assert client.post(BASE + "/login", json={"username": "egor_123", "password": PASSWORD}).status_code == 401
    assert client.post(BASE + "/login", json={"username": "egor_123", "password": request["password"]}).status_code == 200
