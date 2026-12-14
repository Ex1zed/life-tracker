import pytest
from fastapi.testclient import TestClient
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker
from sqlalchemy.pool import StaticPool

from app import models  # noqa: F401  registers all tables on Base.metadata
from app.db import Base, get_db
from app.main import app
from app.models import User
from app.services import email
from app.services.security import create_access_token


@pytest.fixture
def db_session():
    """A fresh in-memory SQLite database for every test: fast, no Docker needed."""
    # StaticPool keeps a single connection, so all sessions see the same memory DB.
    engine = create_engine(
        "sqlite://",
        connect_args={"check_same_thread": False},
        poolclass=StaticPool,
    )
    Base.metadata.create_all(engine)
    testing_session = sessionmaker(bind=engine, autoflush=False, expire_on_commit=False)
    with testing_session() as session:
        yield session
    engine.dispose()


@pytest.fixture
def client(db_session, monkeypatch):
    """Test client whose endpoints use the in-memory database."""
    settings = email.get_settings().model_copy(update={
        "smtp_host": None, "auth_dev_print_codes": True,
    })
    monkeypatch.setattr(email, "get_settings", lambda: settings)
    app.dependency_overrides[get_db] = lambda: db_session
    with TestClient(app) as test_client:
        yield test_client
    app.dependency_overrides.clear()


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


@pytest.fixture
def user(db_session):
    """A user who already exists in the database."""
    user = User(email="egor@gmail.com")
    db_session.add(user)
    db_session.commit()
    return user


@pytest.fixture
def auth_headers(user):
    """Headers of a signed-in request for `user`."""
    return {"Authorization": f"Bearer {create_access_token(user.id)}"}