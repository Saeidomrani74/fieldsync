# FieldSync

[![CI](https://github.com/Saeidomrani74/fieldsync/actions/workflows/ci.yml/badge.svg)](https://github.com/Saeidomrani74/fieldsync/actions/workflows/ci.yml)

## Overview

FieldSync is a Flutter app being built as an offline-first team app for field work. Development began on 21 October 2026.

## Features

- Sync status UI with Idle, Syncing, Offline, and Failed states.
- Sync requests are handled through `SyncStatusBloc`.
- Dependency injection through `get_it`.
- A fake sync repository used while the backend and persistence architecture are being decided.

## Architecture

The app uses Bloc for explicit sync events and state transitions. `main.dart` creates the `SyncStatusBloc` with a `SyncRepository` obtained from the application dependency-injection setup. `app/di.dart` currently registers `FakeSyncRepository` as the implementation of that contract.

The UI sends `SyncRequested` events to the Bloc and reads the resulting `SyncState` through `BlocSelector`. The repository contract exposes a status stream and a sync operation. `FakeSyncRepository` implements that contract and can publish `SyncStatus` values through its stream. `WatchStarted` is implemented by the Bloc, but the current main screen does not dispatch it, so status watching is not started there. `SyncRequested` uses `droppable()`: while one sync handler runs, the Bloc ignores additional requests, and dropping a second tap is safe because the running sync is already performing the work that tap requested.

```mermaid
flowchart LR
    Main["Widget in main.dart"] -->|"add SyncRequested"| Bloc["SyncStatusBloc"]
    Bloc -->|"emits SyncState"| Main
    DI["app/di.dart: get_it"] -->|"registers"| Fake["FakeSyncRepository"]
    Bloc -->|"calls watchStatus() / sync()"| Contract["SyncRepository contract"]
    Fake -.->|"implements"| Contract
    Fake -.->|"push() feeds watchStatus() stream (after WatchStarted, not dispatched yet)"| Bloc
```

See [ADR-001: State management](docs/adr/001-state-management.md).

## Stack

- **Client:** Flutter 3.47.7, Dart 3.13.5, Bloc (`flutter_bloc`), `bloc_concurrency`, `get_it`, Equatable, Dio, Drift, `go_router`, SignalR client (`signalr_hub`)
- **Server:** ASP.NET Core (.NET 10 LTS), SignalR, PostgreSQL 18
- **Infrastructure & CI:** Docker Compose (`db` + `api`), GitHub Actions

## Setup

### Server (Docker Compose)

Copy `.env.example` to `.env` and set `JWT_SIGNING_KEY` to a local development key of at least 32 characters. `JWT_ISSUER` and `JWT_AUDIENCE` are optional; Compose provides defaults.

```powershell
Copy-Item .env.example .env
```

```powershell
docker compose up -d --build
```

Starts PostgreSQL 18 (`db`) and the API (`api`). Verify health at `/health` (HTTP 200).

### Client

```powershell
flutter pub get
flutter run
```

## Status (as of 2026-12-28)

| Feature | Status |
| --- | --- |
| Login + refresh | implemented and tested (JWT + SHA-256 refresh token hashing, single-flight refresh) |
| Offline create/edit via outbox | implemented and tested (Drift persistence, coalescing, baseVersion chaining) |
| Delta sync + conflicts | implemented and tested (field versions, Idempotency-Key, per-entity FIFO push worker) |
| Sync status UI | implemented (live Drift stream watcher + presentation-only form sheet) |
| Realtime | implemented (SignalR SyncHint wake-up + delta pull catch-up from seq) |

## Known limits

- Android only (tested manually on a Poco F5, Android 15); iOS has not been tested.
- The v0.1.0 APK on the Releases page predates the server and sync integration work (PR #26–#37).
- Production hosting, TLS termination, and secret management are out of scope for this local Compose setup.

## Not built

- iOS build and testing
- Production deployment / managed database setup
- Push notifications and file/photo attachments

## Docs

- [ADR-001: State management](docs/adr/001-state-management.md)
- [ADR-002: Server architecture](docs/adr/002-server-architecture.md)
- [Sync protocol](docs/SYNC.md)
- [Performance notes](docs/PERF.md)

## Testing

- Client: 85/85 unit and widget tests passing (`flutter test`).
- Server: 9/9 integration tests passing (`dotnet test` with `WebApplicationFactory`).
- Manual: Smoke-tested on a Poco F5 with Android 15. CI builds and runs tests on a clean machine. iOS is not tested.
