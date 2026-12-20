# Heroku Deployment Guide — ASHA Sathi Backend & Medical Vision Agent

This guide outlines the production deployment procedure for the ASHA Sathi Spring Boot backend and the OCR Python microservice on Heroku.

---

## 1. Deployment Architecture

To ensure high performance, scalability, and system stability, the application is split into two deployable units:
1. **Primary Backend (Spring Boot)**: Connects to PostgreSQL, manages auth, patient records, sync, and coordinates the Medical Vision async pipeline.
2. **Medical Vision OCR Service (Python FastAPI + PaddleOCR)**: A high-memory compute service that executes OCR text extraction.
   > [!IMPORTANT]
   > Due to the memory requirements of PaddleOCR and NumPy/Pandas, the OCR Python service should be deployed as a **separate Heroku App** (or on a cloud provider like Railway or Render with at least 1–2 GB RAM) rather than colocated with the Spring Boot server.

---

## 2. Heroku Configuration (Config Vars)

Configure the following environment variables (Config Vars) in your Heroku Dashboard under **Settings → Reveal Config Vars**:

### Spring Boot Backend App
| Config Var | Description | Example Value |
| :--- | :--- | :--- |
| `GEMINI_API_KEY` | Google Gemini API Key (for 2.5 Flash extraction and summary) | `AIzaSyB...` |
| `OCR_SERVICE_URL` | Base URL of the separately deployed Python OCR service | `https://ashasathi-ocr-service.herokuapp.com` |
| `JWT_SECRET` | Secret key used for signing and verifying JSON Web Tokens | `a-long-random-alphanumeric-string-for-security` |
| `JDBC_DATABASE_URL` | Automatically set by the Heroku Postgres add-on. If manually configured, the JDBC URL | `jdbc:postgresql://<host>:<port>/<db>` |
| `JDBC_DATABASE_USERNAME` | Username for PostgreSQL database | `postgres` |
| `JDBC_DATABASE_PASSWORD` | Password for PostgreSQL database | `password` |
| `UPLOAD_DIR` | Directory path where uploaded medical images are stored temporarily | `uploads` |

### Python OCR Service App
| Config Var | Description | Example Value |
| :--- | :--- | :--- |
| `GEMINI_API_KEY` | Google Gemini API Key (needed if executing LLM calls directly from OCR service) | `AIzaSyB...` |

---

## 3. Database Changes

The old Medical Vision SQL formerly under the root `src/main/resources/` is
[archived](archive/legacy-spring-backend/README.md) and is **not a supported
migration**: it creates `medical_document`, while the active backend maps
`medical_documents`. Do not run it against a deployed database. Validate
database changes and any approved reference data for a fresh environment against
the current entities in `Backend/src/main/` on a disposable QA database. This
archival change does not provide new schema migrations or reference seed data.

## 4. Spring Boot Build and Release Entry Point

Heroku's Java build uses the repository-root `pom.xml`, which compiles
`Backend/src/main/java/` and includes `Backend/src/main/resources/`. The root
`system.properties` configures Java 21. The root `Procfile` starts
`target/AshaSathi-0.0.1-SNAPSHOT.jar` with the platform's port. Import the root
POM locally and run the [QA checks](docs/QA_AND_RELEASE.md) against isolated
test data. The nested `Backend/pom.xml` is for compatibility and does not run
the repository-root Java test suite. The archived root tree is not deployed.

---

## 5. Deploying the Python OCR Service (Optional/Separate App)

Create a separate Heroku App for the Python code under `ocr-service/`.

### Step 1: Create the OCR App
```bash
heroku create ashasathi-ocr-service --buildpack heroku/python
```

### Step 2: Set Build Directory
If deploying from a subdirectory of a monorepo, use the Heroku Multi-Procfile or Subdirectory buildpack, or initialize a separate git repository in `ocr-service/`:
```bash
cd ocr-service
git init
git add .
git commit -m "Initial OCR service deployment"
heroku git:remote -a ashasathi-ocr-service
git push heroku master
```

Uvicorn will automatically run on the `$PORT` provided by Heroku, launching `main:app`.
