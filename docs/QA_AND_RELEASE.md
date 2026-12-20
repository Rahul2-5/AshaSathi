# AshaSathi QA and Android releases

## Work locally without contacting production

A plain `flutter run` and profile builds use `http://127.0.0.1:8080`, not Heroku.
Run the backend against a separate local database with fabricated records and a
local test account. Do not point the local backend at a production database,
enable production OCR credentials, or copy production data into QA.

From the repository root:

1. Configure the backend's local database variables, then run
   `bash ./mvnw spring-boot:run` (Windows: `.\mvnw.cmd spring-boot:run`).
2. On an Android emulator or USB-connected phone, use Android SDK platform tools
   to bridge the local port: `adb reverse tcp:8080 tcp:8080`. If multiple devices
   are connected, add `adb -s <device-id>`. Alternatively, run on an Android
   emulator with `--dart-define=API_BASE_URL=http://10.0.2.2:8080`.
3. Run `cd frontend`, then `flutter run`. Use the local test account.

For a hosted QA server use its actual HTTPS origin:
`flutter run --dart-define=API_BASE_URL=<QA_HTTPS_ORIGIN>`.
The value is an origin, not a URL ending in `/api`. Android debug/profile
only permit cleartext traffic to local addresses; release uses HTTPS.

Google sign-in uses the selected API origin unless
`GOOGLE_AUTH_BASE_URL` is explicitly supplied. It does not inherit the
production Google client ID in QA. Use password sign-in on local QA until
your QA OAuth client is configured. If needed, set the QA **public** web
client ID with `--dart-define=GOOGLE_WEB_CLIENT_ID=<QA_PUBLIC_CLIENT_ID>`
and configure the matching Android package/certificate in the QA OAuth
project. No OAuth secrets belong in Flutter or in any `--dart-define`.
Debug/profile cannot point at the existing live backend. Production release
builds still use the established production origin by default; test a
release build only with an explicit QA HTTPS origin.

Saved sign-in tokens are scoped to the selected API and Google origins.
When you change either origin, sign in with an account for that QA
environment. Unscoped tokens from older builds are only readable by the
original production configuration; QA leaves them alone. Offline record
storage is not changed, so use a fresh emulator or separate QA device profile
if an existing installation contains real records.

## Verify a change

GitHub Actions runs Flutter analysis and all Flutter tests, and runs Maven
`verify` with a disposable PostgreSQL database, on pull requests and pushes to
`master`. The jobs do not deploy or use production or signing credentials.
Flutter SDK: 3.47.9; Java: Temurin 21. Use the names **Flutter analyze and
test** and **Java verify** if a repository maintainer independently chooses
to make passing checks mandatory. This change does not modify repository
rules or branch protection.

Run corresponding checks manually with `flutter pub get --enforce-lockfile`,
`flutter analyze --no-pub` and `flutter test --no-pub` from `frontend`, and
`bash ./mvnw verify` at the root with the test database variables. Linux Flutter
tests require system SQLite (`libsqlite3-dev` on Debian/Ubuntu).

## Sign a release with the owner's existing key

Release APKs/app bundles no longer fall back to the Android debug key. Keep
your existing matching release or Play upload keystore outside the checkout.
Set these private environment variables on the signing machine:

- `ASHASATHI_SIGNING_STORE_FILE`: path to the existing keystore (prefer an absolute path).
- `ASHASATHI_SIGNING_STORE_PASSWORD`: keystore password.
- `ASHASATHI_SIGNING_KEY_ALIAS`: release/upload alias.
- `ASHASATHI_SIGNING_KEY_PASSWORD`: key password.

Alternatively, copy `frontend/android/key.properties.example` to the ignored
`frontend/android/key.properties` and enter those values only on the signing
machine. Relative `storeFile` paths are resolved from `frontend/android`; in
properties files on Windows, use forward slashes. Never send values in chat or
commit the keystore or properties file. The Android application ID remains
`com.ashasathi.frontend`.

From `frontend` use `flutter build apk --release` for APK distribution, or
`flutter build appbundle --release` for Play distribution; specify the next
release build number through normal Android release procedure. Verify the
signature matches the existing release certificate before distributing.
An APK signed by a different key cannot update an existing install in place;
do not uninstall an existing copy with unsynced data just to resolve a
signature mismatch.

Before releasing, test a signed build on a representative Android device:
update over the current build without removing existing data; verify limited
photo access, camera and Google sign-in; switch to airplane mode and back;
confirm patient/task sync and the safe lab labels in the QA backend. The
standard PR checks do not exercise native camera or Google sign-in.
