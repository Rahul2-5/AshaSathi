# AshaSathi — Project Overview

AshaSathi is an offline-first mobile app that helps ASHA (Accredited Social Health Activist) workers manage patient and family health records in low-connectivity rural areas.

## How It Works

1. **Capture** — ASHA worker enters family/patient data (including scanned medical documents) on their phone.
2. **Store locally** — Data is saved instantly to a local SQLite database and marked `pending`, so nothing is lost without internet.
3. **OCR + AI extraction** — Uploaded medical documents/prescriptions are processed by a Python FastAPI service (PaddleOCR + Gemini AI) to auto-extract drug names, dosages, and lab results.
4. **Sync** — When connectivity returns, a sync engine pushes pending records to the Spring Boot backend via REST APIs; records flip to `synced`.
5. **Access** — Data is persisted in a remote database and available across devices/sessions.

## Architecture

```
Flutter App (UI) ──offline writes──> SQLite (local DB)
                                         │
                                   Sync Manager (queue + retry)
                                         │
                                   Spring Boot REST API ──> Remote DB
                                         │
                              OCR Service (FastAPI + PaddleOCR + Gemini)
```

## Tech Stack

| Layer     | Technology |
|-----------|------------|
| Frontend  | Flutter (Dart), Riverpod for state management |
| Backend   | Spring Boot (Java), JWT auth |
| OCR/AI    | Python FastAPI, PaddleOCR, Gemini AI |
| Local DB  | SQLite (offline-first) |
| Auth      | JWT + Google OAuth |

## Key Features

- **Family & patient management** — household-based records with unique IDs, demographics, medical history.
- **Pregnancy & child care tracking** — expected delivery dates, vaccination schedules and dosage tracking.
- **Patient photo capture** — for identification accuracy.
- **Medical document scanning** — OCR + AI extraction of prescriptions, drug names, dosages, and lab results, with confidence scoring.
- **Offline-first storage** — full functionality without internet using local SQLite.
- **Smart sync** — automatic background sync with `pending`/`synced` state tracking and retry on reconnect.
- **Secure auth** — JWT-based login/signup with Google OAuth, IDOR protections on patient/document access.
- **Multi-language UI** — localization support for ASHA workers across regions.

## Project Structure

- `frontend/` — Flutter app (UI, providers, offline sync, widgets)
- `Backend/src/main/` — active Spring Boot API (auth, patients, families, medical documents)
- `src/test/` — Java tests for the repository-root Maven project
- [`archive/legacy-spring-backend/`](../archive/legacy-spring-backend/README.md) — previous implementation, not compiled or deployed
- `ocr-service/` — Python FastAPI service for document OCR and Gemini-based extraction

## Status

Actively under development — current focus areas include security hardening (CORS, auth on OCR endpoints, IDOR fixes) and porting features into a consolidated backend module.
