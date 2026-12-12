# Life Tracker

Life Tracker is an offline-first course project for tracking mood, energy, productivity, and sleep. It turns a week of check-ins into a report using a locally running language model.

| Branch | Status |
| --- | --- |
| [`main`](https://github.com/Ex1zed/life-tracker/tree/main) | Current iOS development; debug build launched on iOS Simulator. |
| [`android-preview`](https://github.com/Ex1zed/life-tracker/tree/android-preview) | Separate Android preview. It does not include the latest account changes from `main`. |

<img src="docs/checkin-screen.png" alt="Check-in screen" width="300">

## What works on `main`

- Daily mood, energy, and productivity scores (1–10), with an optional note. A check-in becomes read-only 24 hours after creation.
- Sleep entries, a 1–10 sleep quality scale, and a configurable sleep goal.
- Weekly Insights compare days against the sleep goal, use check-in notes for context, and suggest what to try next. Reports are saved on the device and can be reopened without rerunning the model. The comparisons show patterns, not causes. See [local Ollama and Qwen setup](docs/local-ai.md).
- Local SQLite storage and sync with a FastAPI/MySQL server.
- Nickname and password registration and sign-in. Email confirmation, password recovery, email-code sign-in, and manually sending a note-free summary require a configured sender. Real sign-in codes have arrived in Gmail and Mail.ru using the Apps Script sender. Live delivery for account confirmation, password recovery, and weekly summaries has not yet been verified. See [email setup](docs/email-login.md).

## Tech stack

| Layer | Technology |
| --- | --- |
| Mobile app | Flutter (Dart), Riverpod, `material_ui` |
| Local database | drift (SQLite) with code generation |
| Backend | FastAPI (Python 3.12), Uvicorn, Pydantic v2 |
| ORM and migrations | SQLAlchemy 2.0, Alembic |
| Database | MySQL 8.4 in Docker Compose |
| Tests | flutter_test with in-memory drift, pytest with FastAPI TestClient |

## Architecture

- **Offline-first.** Every action is written to the local database first; the server is for sync and analytics.
- **Layered app.** UI never touches the database directly: screens → Riverpod providers → repositories → drift.
- **Sync-ready schema.** Synced records carry a client-generated UUID, `updated_at` for last-write-wins conflict resolution, `deleted_at` for soft deletes, and a server-side `server_updated_at` so sync can pick up changes made offline.
- **API and services.** FastAPI handles authentication, sync, report generation, and mail delivery. The backend calls Ollama on the same host; mail is a separate, optional transport.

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
├── docs/       # diagrams, screenshots, and setup guides
├── integrations/apps-script/  # optional HTTPS mail relay
└── docker-compose.yml
```

## Run on iOS Simulator

Install Flutter with Dart compatible with `app/pubspec.yaml`, Xcode, Python 3.12, and Docker Compose. Install Ollama if you want to generate reports.

From the repository root, copy `.env.example` to `.env` if you do not already have one. Set the database passwords and a unique server secret in `.env`. Do not commit this file. Then run:

```bash
docker compose up -d db
cd backend
python3.12 -m venv .venv
source .venv/bin/activate
pip install -r requirements.txt
alembic upgrade head
uvicorn app.main:app --reload
```

FastAPI serves [interactive API docs](http://127.0.0.1:8000/docs). For report generation, start Ollama and follow the [model setup](docs/local-ai.md) before launching FastAPI.

In another terminal, from the repository root:

```bash
open -a Simulator
cd app
flutter pub get --enforce-lockfile
dart run build_runner build
flutter run
```

iOS Simulator uses `http://127.0.0.1:8000/api/v1` by default. For Android, use the [preview branch instructions](https://github.com/Ex1zed/life-tracker/tree/android-preview#android-review-build).

## Tests

From the repository root, after installing dependencies:

```bash
(cd backend && .venv/bin/python -m pytest)
(cd app && flutter analyze && flutter test --no-pub)
```
