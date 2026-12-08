# Life Tracker

An offline-first personal app for tracking quality of life: daily check-ins of mood, energy and productivity, sleep data, and insights based on your own history.

<img src="docs/checkin-screen.png" alt="Check-in screen" width="300">

## What works

- Daily check-ins with mood, energy, productivity, and optional notes. Editing locks 24 hours after creation.
- Sleep entries and a 1–10 quality scale, Apple Health import on iOS, and a configurable sleep goal.
- Dashboard trends and local weekly Insights. Compare two non-overlapping rolling weeks, review recommendations and note context, and reopen saved reports without the model. [Local Ollama setup](docs/local-ai.md).
- Email-code sign-in, offline storage, and two-way sync. Email delivery uses SMTP over TLS.
- Scheduled reminders and an Android home-screen widget showing whether today's check-in is complete. It doesn't show scores, notes, or sleep.

Google and Apple sign-in and the iOS home-screen widget are not implemented.

## Tech stack

| Layer | Technology |
| --- | --- |
| Mobile app | Flutter 3.47 (Dart), Riverpod, `material_ui` |
| Local database | drift (SQLite) with code generation |
| Backend | FastAPI (Python 3.12), Uvicorn, Pydantic v2 |
| ORM and migrations | SQLAlchemy 2.0, Alembic |
| Database | MySQL 8.4 in Docker Compose |
| Tests | flutter_test with in-memory drift, pytest with FastAPI TestClient |

## Architecture

- **Offline-first.** Every action is written to the local database first; the server is for sync and analytics.
- **Layered app.** UI never touches the database directly: screens → Riverpod providers → repositories → drift.
- **Sync-ready schema.** Synced records carry a client-generated UUID, `updated_at` for last-write-wins conflict resolution, `deleted_at` for soft deletes, and a server-side `server_updated_at` so pull requests never miss changes made offline.
- **Thin routers.** FastAPI routers only parse requests and call services, so the same service functions can later be exposed to an AI assistant as tools.

### Data model

![ER diagram](docs/er-diagram.png)

## Project structure

```
life-tracker/
├── app/        # Flutter app
│   └── lib/
│       ├── core/       # app shell, utilities
│       ├── data/       # drift database, repositories, providers
│       └── features/   # one folder per feature: checkin, sleep, dashboard, insights
├── backend/    # FastAPI
│   ├── app/    # models, schemas, routers, services
│   ├── alembic/
│   └── tests/
├── docs/       # ER diagram, screenshots
└── docker-compose.yml
```

## Getting started

**Requirements:** Flutter 3.50.2, Python 3.12, Docker Compose, and Xcode for iOS or JDK 21 and Android SDK 37 for Android.

### Backend

```bash
cp .env.example .env            # then set your own passwords
docker compose up -d            # start MySQL

cd backend
python3.12 -m venv .venv
source .venv/bin/activate
pip install -r requirements.txt
alembic upgrade head            # create tables
uvicorn app.main:app --reload   # API docs at http://127.0.0.1:8000/docs
```

### App

```bash
cd app
flutter pub get --enforce-lockfile
flutter run
```

### Android review build

With the backend running on the computer connected to the phone or emulator:

```bash
adb reverse tcp:8000 tcp:8000
adb install life-tracker-android.apk
```

This debug APK points to the local backend and is not a Play Store release.
Use `flutter build apk --debug` from `app/` to reproduce a local debug build.
For real email delivery, set `SMTP_HOST`, `SMTP_FROM`, and optionally
`SMTP_USERNAME` and `SMTP_PASSWORD` in the untracked `.env`; the default
is STARTTLS on port 587. Use `SMTP_SECURITY=ssl` for implicit TLS on port 465.
For a local-only smoke test without SMTP, start the backend with
`AUTH_DEV_PRINT_CODES=true`. With no SMTP and no explicit development opt-in,
requests fail instead of printing login codes. See [email setup](docs/email-login.md).
The release will need separate signing and server configuration.

### Tests

```bash
(cd backend && pytest)
(cd app && dart analyze && flutter test --no-pub)
```