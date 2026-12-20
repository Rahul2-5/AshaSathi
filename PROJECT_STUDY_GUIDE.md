# AshaSathi — Complete Project Study Guide

> A from‑scratch learning guide that teaches **every concept actually used in this codebase**.
> Read top to bottom to revise fundamentals; jump to a section to drill a topic before an interview.
> Nothing here is invented — every concept is tied to a real file in the repo.

---

## Table of Contents

1. [The Big Picture — What AshaSathi Is](#1-the-big-picture)
2. [System Architecture (3 services)](#2-system-architecture)
3. [Dart Language Revision](#3-dart-language-revision)
4. [Flutter Framework Concepts](#4-flutter-framework-concepts)
5. [State Management with Riverpod](#5-state-management-with-riverpod)
6. [Immutable Models: Freezed + json_serializable](#6-immutable-models-freezed--json_serializable)
7. [Networking & JSON](#7-networking--json)
8. [Authentication on the Client (JWT, Secure Storage, OAuth)](#8-authentication-on-the-client)
9. [Offline‑First & the Sync Engine](#9-offline-first--the-sync-engine)
10. [Localization & Theming](#10-localization--theming)
11. [Frontend Dependencies (pubspec.yaml)](#11-frontend-dependencies)
12. [Backend — Spring Boot Architecture](#12-backend--spring-boot-architecture)
13. [Spring Security + JWT (Server Side)](#13-spring-security--jwt-server-side)
14. [JPA / Hibernate / Database](#14-jpa--hibernate--database)
15. [The Async AI Pipeline (Medical Vision)](#15-the-async-ai-pipeline)
16. [Backend Dependencies (pom.xml)](#16-backend-dependencies)
17. [OCR Microservice — Python / FastAPI](#17-ocr-microservice)
18. [Design Patterns Used](#18-design-patterns-used)
19. [End‑to‑End API Flows](#19-end-to-end-api-flows)
20. [Cross‑Cutting Interview Rapid‑Fire](#20-cross-cutting-interview-rapid-fire)

---

## 1. The Big Picture

**AshaSathi** is a healthcare‑companion app for **ASHA workers** (India's community health workers). It lets a worker register families and patients, manage tasks, and scan medical documents (prescriptions/lab reports) that are read by AI and turned into structured data + a plain‑language summary.

The signature engineering challenge is that ASHA workers operate **in the field with poor or no connectivity**. So the app is **offline‑first**: everything works on the device and syncs to the cloud when a connection appears.

It is built as **three cooperating services**:

| Service | Tech | Responsibility |
|---|---|---|
| **Frontend** | Flutter / Dart (`frontend/lib/`) | Mobile UI, local SQLite DB, sync engine |
| **Backend** | Spring Boot / Java 21 (`Backend/src/main/java/...`) | REST API, auth, PostgreSQL persistence, AI orchestration |
| **OCR service** | Python / FastAPI (`ocr-service/`) | PaddleOCR text extraction + Gemini medical parsing |

---

## 2. System Architecture

```mermaid
flowchart TB
    subgraph Device["📱 Flutter App (offline-first)"]
        UI[Widgets / Pages]
        RP[Riverpod Providers]
        SQL[(SQLite - sqflite)]
        SYNC[Sync Services]
        UI --> RP --> SYNC --> SQL
    end

    subgraph Cloud["☁️ Spring Boot Backend (Heroku)"]
        CTRL[Controllers]
        SVC[Services]
        REPO[JPA Repositories]
        PG[(PostgreSQL)]
        CTRL --> SVC --> REPO --> PG
    end

    subgraph AI["🧠 OCR Service (FastAPI)"]
        OCR[PaddleOCR]
        GEM[Gemini 2.5 Flash client]
    end

    SYNC -- "HTTPS + JWT (REST/JSON)" --> CTRL
    SVC -- "server-to-server + X-API-Key" --> OCR
    OCR --> GEM
```

**Why three services instead of one?**
- **Separation of concerns**: the Python ML ecosystem (PaddleOCR, OpenCV, NumPy) is unmatched for OCR, but Java is a better fit for transactional business logic and JPA. Splitting lets each layer use the best tool.
- **Independent scaling**: OCR is CPU‑heavy and slow; it can be scaled/deployed separately without touching the API.
- **Fault isolation**: if the OCR service is down, the rest of the API keeps serving patients and tasks.

---

## 3. Dart Language Revision

Dart is the language Flutter uses. Below is **every Dart feature that appears in this project**, taught from the ground up with the exact place it shows up.

### 3.1 Variables: `var`, `final`, `const`, `late`

- **`var`** — type is inferred, value can change.
  `var allPendingSynced = true;` in `patient_sync_service.dart`.
- **`final`** — a **run‑time** constant: assigned once, computed when the line runs.
  `final PatientOfflineDao _dao = PatientOfflineDao();`
- **`const`** — a **compile‑time** constant: the value must be known before the app runs. Const objects are canonicalized (shared in memory).
  `const supportedLanguageCodes = ['en','hi','bn',...];` in `app_settings_controller.dart`.
- **`late`** — declares a non‑nullable variable initialized *after* declaration (lazy). Used when you promise Dart “this will be set before it’s read.”

**`final` vs `const` (classic interview question):**
`const` is frozen at compile time (`const Locale('en')`); `final` is frozen at first assignment but can be a runtime value (`final now = DateTime.now();` — legal as `final`, illegal as `const`).

**Common mistake:** using `const` on a widget whose children aren’t const → compile error. Using `final` where `const` would let Flutter skip rebuilds → minor perf loss.

### 3.2 Null Safety & Nullable Types

Dart is **sound null‑safe**. A type is non‑nullable by default; add `?` to allow null.

- Nullable field: `final String? error;` (`LoginState`), `final String? lastError;`.
- **`??`** null‑coalescing: `prefs.getString(_localeKey) ?? 'en'`.
- **`?.`** null‑aware access: `clientId?.trim()`.
- **`!`** null assertion (“I know it’s not null”): `patient.localId!` in the sync loop.
- **`??=`** and default parameters also appear (`this.isLoading = false`).

**Why it exists:** eliminates the “billion‑dollar mistake” (null pointer exceptions) at compile time.
**Common mistake:** overusing `!` — it converts a compile‑time guarantee back into a runtime crash. The sync code guards `if (patient.localId == null) continue;` *before* using `!`.

**Interview Q:** *What’s the difference between `late` and `?`* → `late` is still non‑nullable (guarantees a value exists by first use, throws if not); `?` genuinely allows null.

### 3.3 Classes, Constructors, Named & Factory Constructors

- **Plain class + constructor:**
  `LoginState({this.isLoading = false, this.error, this.token});` — named parameters with defaults.
- **Initializer list / `super`:** `LoginNotifier(this.authService) : super(LoginState());` calls the parent constructor.
- **Named constructor:** `AppDatabaseOffline._internal();` and `PatientDataModel.empty()`.
- **Factory constructor:** returns an instance but may return a cached/other object instead of always creating new.
  ```dart
  factory AppDatabaseOffline() => _instance;   // always returns the singleton
  ```
  Also `factory FamilyInfo.fromJson(...)` (generated by json_serializable).

**Factory vs normal constructor (interview):** a normal constructor *must* create a new instance; a `factory` can return an existing one (singleton), a subtype, or a cached value. That’s exactly why the SQLite DB and the OCR/Gemini singletons use it.

### 3.4 Getters, `copyWith`, and Immutability

- **Computed getter:** `bool get isLoggedIn => token != null && token!.isNotEmpty;`
- **`copyWith`** — the immutable‑update idiom. Instead of mutating, you create a new object with some fields replaced:
  ```dart
  state = state.copyWith(isLoading: true, error: null);
  ```
  This is everywhere (`LoginState`, `PatientListState`, `PatientSyncStatusSnapshot`). It pairs perfectly with Riverpod, whose state must be replaced (not mutated) to trigger rebuilds.

### 3.5 Collections: List, Map, Set + operators

- **List:** `List<Patient> patients`, `[PatientDataModel.empty()]`.
- **Map:** `Map<String, bool> diseases`, `Map<String, dynamic>` for JSON.
- **Set:** `{".jpg", ".jpeg", ".png"}` allowed extensions (Python side; Dart uses sets too e.g. literal `{}`).
- **Spread operator `...`:** `final sorted = [...allPatients]` (copy list) in `recentPatientsProvider`.
- **Collection‑if:** building a payload conditionally:
  ```dart
  final payload = <String, dynamic>{
    if (idToken != null && idToken.isNotEmpty) 'idToken': idToken,
    if (accessToken != null && accessToken.isNotEmpty) 'accessToken': accessToken,
  };
  ```
- **Cascade `..`:** call several methods on the same object:
  ```dart
  final sorted = [...allPatients]..sort((a,b) => ...);
  ```

### 3.6 Functions, Closures, Higher‑Order Functions

- **Arrow functions:** `factory AppDatabaseOffline() => _instance;`
- **Closures as callbacks:** `.where((p) => ...)`, `.map(...)`, `.sort((a,b)=>...)`, `.indexWhere(...)`.
- **Generic function:** `String normalizeGender(String raw)`.
- **Named + required params:** `Future<void> login({required String email, required String password})`.

### 3.7 async / await / Future / Streams

- **`Future<T>`** — a promise of a value that arrives later. Almost every I/O method returns one: `Future<Database> get database async`, `Future<String> login(...)`.
- **`async`/`await`** — write asynchronous code that reads like synchronous code:
  ```dart
  final token = await authService.login({...});
  await _saveToken(token);
  ```
- **`try/catch/finally` with async:** the sync loop uses `finally { _syncing = false; }` to always release the lock.
- **Streams (`ValueNotifier`):** the sync layer exposes reactive values via `ValueNotifier<int> syncRevision` and `ValueNotifier<PatientSyncStatusSnapshot> syncStatus`. A `ValueNotifier` is a lightweight observable — the UI listens and rebuilds when `.value` changes (Observer pattern).

**Interview Q:** *Future vs Stream?* → A `Future` yields **one** value once; a `Stream` yields **many** values over time (events). This app uses Futures for requests and `ValueNotifier`/Riverpod for continuous UI state.

**Common mistake:** forgetting `await`, so code continues before the async result is ready. Also blocking the UI isolate with heavy work (avoided here by keeping OCR off‑device).

### 3.8 Generics

`JpaRepository<Patient, Long>` (Java) and Dart `Provider<AuthService>`, `StateNotifierProvider<LoginNotifier, LoginState>`, `Map<String, int>`. Generics give **type safety without duplication** — one `copyWith`/provider definition works for any type parameter.

### 3.9 Enums & switch / pattern matching

- **Built‑in enum:** `ThemeMode.light / dark / system` used in `AppThemeModeNotifier`.
- **`switch` on enum** (exhaustive — compiler warns if a case is missing):
  ```dart
  switch (mode) {
    case ThemeMode.light: return 'light';
    case ThemeMode.dark:  return 'dark';
    case ThemeMode.system:return 'system';
  }
  ```

### 3.10 Imports, Libraries, `part` / `part of`, `export`

- **Package import with alias:** `import 'package:http/http.dart' as http;` then `http.post(...)`.
- **`part` files:** `part 'add_patient_models.freezed.dart';` — generated code lives in a sibling file that is *part of* the same library (so it can see private members).
- **`export`:** `export 'app/app_shell.dart' show MyApp;` re‑exposes a symbol from another file.

### 3.11 Annotations

`@override`, `@freezed`, `@Default(true)`, `@JsonProperty("uuid")` (Java). Annotations are metadata read by tools/compilers or code generators (here: freezed & json_serializable).

**Interview Q:** *What does `@override` actually do?* → It’s an assertion for the analyzer that this method overrides a superclass member; if it doesn’t, you get a warning. It has no runtime effect.

---

## 4. Flutter Framework Concepts

Flutter builds UIs from a **tree of Widgets**. A widget is an **immutable description** of part of the UI; Flutter diffs the tree each frame and updates only what changed.

### 4.1 StatelessWidget vs StatefulWidget vs ConsumerWidget

- **StatelessWidget** — no mutable state; rebuilds only when inputs change. `MyApp` is effectively the root.
- **StatefulWidget** — has a `State` object that survives rebuilds; used for local UI state (form controllers, animations). The wizard steps (`step1_family_info.dart`, `_AddPatientFormState`) use state + `didUpdateWidget`.
- **ConsumerWidget / ConsumerStatefulWidget** (Riverpod) — a widget with a `WidgetRef ref` so it can `ref.watch(...)` providers.

**Widget lifecycle (Stateful):** `createState()` → `initState()` → `didChangeDependencies()` → `build()` → (`didUpdateWidget` on parent rebuild) → `dispose()`.
**Common mistake:** doing async work or `ref.read` side‑effects directly in `build()` (should be in `initState`/event handlers).

### 4.2 BuildContext & the Widget Tree

`BuildContext` is a handle to a widget’s location in the tree. It’s how you reach inherited data: `Theme.of(context)`, `MediaQuery.of(context)`, `Navigator.of(context)`. The graph’s “god node” `of` (19 edges) reflects how central `.of(context)` lookups are.

### 4.3 MaterialApp, Scaffold, Navigator, Routes

- **`MaterialApp`** (in `app_shell.dart` / `app_theme.dart`) — configures theme, locale, localization delegates, and the home widget. It’s wired to Riverpod so theme/locale come from providers.
- **`Scaffold`** — the standard page skeleton (app bar, body, bottom nav, drawer). Present on every page.
- **`Navigator` + `MaterialPageRoute`** — imperative navigation stack: `Navigator.push(context, MaterialPageRoute(builder: ...))`. `main_navigation.dart` and `custom_bottom_nav_bar.dart` manage tab switching.

### 4.4 Layout Widgets

Seen throughout `home_page.dart`, `patient_detail_page.dart`, `glass_widgets.dart`:
`Container`, `Padding`, `Row`, `Column`, `Expanded`, `Flexible`, `Center`, `Stack`, `SizedBox`, `ListView`, `GridView` (disease selection grid), `SingleChildScrollView`.

- **`Expanded` vs `Flexible`:** `Expanded` forces a child to fill remaining space (`flex: 1` mandatory fill); `Flexible` lets it take *up to* that space. Both only work inside `Row`/`Column`.

### 4.5 Theming & Material 3

`app_theme.dart` defines `buildLightTheme()` / `buildDarkTheme()`, a custom `AppPageTransitionsBuilder`, and `AppScrollBehavior` (with `BouncingScrollPhysics`). `app_colors.dart` and `app_dimensions.dart` (`AppSpacing`, `AppRadius`) centralize the design system so styling isn’t duplicated.

### 4.6 Custom / Reusable Widgets

The **glassmorphism** design system lives in `glass_widgets.dart`: `GlassAppBar`, `GlassButton`, `_AnimatedGlowOrb` (implicit/explicit animations), plus `tappable.dart` (ripple wrapper) and `custom_bottom_nav_bar.dart`. This is composition — building complex UI from small reusable widgets rather than one giant `build`.

### 4.7 Assets & Fonts

Declared in `pubspec.yaml`: images (`AshaIcon.png`, `google.png`, `github.png`, `splash1.png`) and the bundled **Outfit** font. Note the deliberate optimization in `main.dart`:
```dart
GoogleFonts.config.allowRuntimeFetching = false;
```
The font is shipped in assets instead of fetched at first paint (fetching blocked text layout and dropped frames at startup).

**Interview Q:** *Why is everything a widget in Flutter, even padding and themes?* → Uniform composition model: layout, styling, and structure are all just nodes in one tree Flutter can diff efficiently.

---

## 5. State Management with Riverpod

`flutter_riverpod` is the **god node** of this codebase (32 edges, bridges 15 communities). It’s the app’s state‑management spine. Riverpod is a **compile‑safe, testable** evolution of Provider that doesn’t depend on `BuildContext`.

### 5.1 Core Concepts

- **`ProviderScope`** — wraps the whole app in `main.dart` (`runApp(const ProviderScope(child: MyApp()))`). It stores every provider’s state.
- **Providers** are global, lazily‑created, cached objects. Reading a provider with `ref.watch` subscribes; when its value changes, dependents rebuild.

### 5.2 The Provider Types Actually Used

| Provider | Where | Purpose |
|---|---|---|
| `Provider<T>` | `authServiceProvider`, `patientServiceProvider` | Expose a stateless dependency (a service). Enables **dependency injection** + easy mocking in tests. |
| `StateNotifierProvider<N, S>` | `loginProvider`, `patientListProvider`, `addPatientFormProvider` | Mutable state driven by a `StateNotifier` with methods. |
| `AsyncNotifierProvider<N, T>` | `appLocaleProvider`, `appThemeModeProvider` | State whose initial value is loaded **asynchronously** (from `SharedPreferences`). |
| Computed `Provider` | `searchedAndFilteredPatientsProvider`, `recentPatientsProvider`, `filteredPatientsProvider` | Derived state built by watching other providers. |

### 5.3 StateNotifier pattern (the app’s MVVM ViewModel)

```dart
class LoginNotifier extends StateNotifier<LoginState> {
  LoginNotifier(this.authService) : super(LoginState());
  Future<void> login({required String email, required String password}) async {
    state = state.copyWith(isLoading: true, error: null); // triggers rebuild
    try {
      final token = await authService.login({...});
      await _saveToken(token);
      state = state.copyWith(isLoading: false, token: token);
    } catch (e) { state = state.copyWith(isLoading: false, error: ...); }
  }
}
final loginProvider = StateNotifierProvider<LoginNotifier, LoginState>((ref) {
  final authService = ref.watch(authServiceProvider);   // DI here
  return LoginNotifier(authService);
});
```

Key ideas:
- **State is immutable**; you *replace* it via `copyWith`, never mutate. Riverpod compares old vs new and rebuilds listeners.
- **`ref.watch` inside a provider = dependency injection**: `loginProvider` gets its `AuthService` from `authServiceProvider`. Swap it in a test with an override.

### 5.4 AsyncNotifier

```dart
class AppLocaleNotifier extends AsyncNotifier<Locale> {
  @override
  Future<Locale> build() async {                    // async initial state
    final prefs = await SharedPreferences.getInstance();
    return Locale(prefs.getString('selected_language_code') ?? 'en');
  }
  Future<void> setLocale(Locale locale) async {
    state = AsyncData(locale);                        // optimistic update
    (await SharedPreferences.getInstance()).setString(...);
  }
}
```
`AsyncNotifier`’s state is an `AsyncValue<T>` = one of `AsyncLoading` / `AsyncData` / `AsyncError`. The UI can render a spinner/data/error branch without manual bool flags.

### 5.5 `ref.watch` vs `ref.read`

- **`ref.watch`** — subscribe & rebuild on change (use in `build`/providers).
- **`ref.read`** — one‑shot read, no subscription (use in callbacks/event handlers, e.g. calling `loginProvider.notifier.login(...)` on button tap).

**Interview Q:** *Why Riverpod over `setState` or plain Provider?*
- `setState` only rebuilds one widget and couples state to UI.
- Provider needs `BuildContext` and can throw `ProviderNotFoundException` at runtime.
- Riverpod is **context‑independent, compile‑safe, easily testable (overrides), and supports derived/async state** natively.

**Common mistakes:** mutating state in place (no rebuild); using `ref.watch` in a tap handler (rebuild storms); heavy computation in a computed provider without memoization.

---

## 6. Immutable Models: Freezed + json_serializable

`add_patient_models.dart` uses **`@freezed`** with generated `part` files (`.freezed.dart`, `.g.dart`). This is **code generation** via `build_runner`.

```dart
@freezed
class FamilyInfo with _$FamilyInfo {
  const factory FamilyInfo({
    required String headOfFamily,
    required String numberOfMembers,
    required String familyAddress,
    @Default(true) bool sameAddressForAll,
  }) = _FamilyInfo;
  factory FamilyInfo.fromJson(Map<String, dynamic> json) => _$FamilyInfoFromJson(json);
}
```

**What Freezed generates for you:** the constructor, `copyWith`, value‑equality (`==`/`hashCode`), `toString`, and (with json_serializable) `fromJson`/`toJson`. `@Default(true)` supplies a default value.

**Why use it here:** the Add‑Patient wizard state (`AddPatientFormState`) is complex and must be immutable so Riverpod can diff it. Hand‑writing `copyWith`/equality for 15‑field classes is error‑prone; Freezed removes that boilerplate.

**How the generation works:** you run
```
dart run build_runner build --delete-conflicting-outputs
```
`build_runner` reads the annotations and writes the `part` files. The `part` directive lets generated code access private constructors like `_FamilyInfo`.

**Interview Q:** *Difference between Freezed models and the hand‑written `LoginState`?*
`LoginState`/`PatientListState` are **manual** immutable classes (manual `copyWith`, no value equality). Freezed classes get equality + JSON + unions for free. The project uses manual classes for simple states and Freezed for the complex wizard payloads.

**Common mistakes:** forgetting to re‑run `build_runner` after editing a model (stale generated code); editing generated `.g.dart`/`.freezed.dart` by hand (overwritten on next build).

**Alternatives:** `equatable` (also in this project — value equality without full codegen), plain classes, `built_value`.

---

## 7. Networking & JSON

The app talks to the backend over **REST/JSON** using the `http` package.

### 7.1 HTTP requests

```dart
final response = await http.post(
  Uri.parse('$baseUrl/login'),
  headers: {'Content-Type': 'application/json'},
  body: jsonEncode(data),
);
if (response.statusCode == 200) {
  final body = jsonDecode(response.body) as Map<String, dynamic>;
  return body['token'] as String;
}
```
- **`Uri.parse`** builds the endpoint.
- **`jsonEncode` / `jsonDecode`** (from `dart:convert`) serialize/deserialize.
- **Status‑code handling** maps HTTP codes to typed exceptions (`401 + "INVALID_PASSWORD"` → “Invalid password”).

### 7.2 Multipart upload (photos, documents)

```dart
final req = http.MultipartRequest("POST", Uri.parse("$baseUrl/api/patients/$serverId/photo"));
req.headers["Authorization"] = "Bearer $token";
req.files.add(await http.MultipartFile.fromPath("photo", localPhotoPath));
final streamed = await req.send();
```
Used in `patient_sync_service.dart` to push a patient photo after the record is created.

### 7.3 Base‑URL configuration (`AppConfig`)

```dart
static const String apiBaseUrl = String.fromEnvironment(
  'API_BASE_URL', defaultValue: productionApiBaseUrl);
```
`String.fromEnvironment` reads a **compile‑time** value from `--dart-define`. Default points at the Heroku backend so a plain `flutter run` works; override for a local backend (`10.0.2.2:8080` for the Android emulator).

**Interview Q:** *Why compile‑time config instead of a `.env` at runtime?* → `--dart-define` values are baked into the build (no secret file to ship), and being `const` they’re tree‑shakeable and available before `main()` runs.

**Common mistakes:** not setting `Content-Type: application/json`; forgetting the `Bearer ` prefix; not handling non‑200 responses.

**Alternatives:** `dio` (interceptors, retries), `chopper`/`retrofit` (codegen clients). This project keeps it simple with `http`.

---

## 8. Authentication on the Client

`login_provider.dart` + `auth_service.dart` implement three login paths and JWT session handling.

### 8.1 JWT lifecycle on device

A **JWT** (JSON Web Token) is `header.payload.signature`, base64url‑encoded. The client:
1. Sends email/password → backend returns `{ token }`.
2. **Stores it in the OS keystore/keychain** (encrypted at rest) via `flutter_secure_storage`, *not* plain `SharedPreferences`:
   ```dart
   static const FlutterSecureStorage _secureStorage =
       FlutterSecureStorage(aOptions: AndroidOptions(encryptedSharedPreferences: true));
   ```
   There’s even a one‑time migration that moves any legacy plain‑text token into secure storage and deletes the insecure copy.
3. **Decodes & checks expiry locally** without a server round‑trip:
   ```dart
   final decoded = utf8.decode(base64Url.decode(payload)); // middle segment
   final exp = (jsonDecode(decoded) as Map)['exp'];
   return DateTime.now().isAfter(DateTime.fromMillisecondsSinceEpoch(exp * 1000));
   ```
4. Every protected request sends `Authorization: Bearer <token>`.

### 8.2 Google Sign‑In & GitHub OAuth

- **Google** (`google_sign_in`): opens the native account picker, gets `idToken`/`accessToken`, POSTs them to `/api/auth/google`; the backend validates them with Google and returns its own JWT.
- **GitHub** (`url_launcher`): launches the browser OAuth authorize URL (`LaunchMode.externalApplication`) with a redirect back to the backend callback.

`PlatformException` handling gives detailed, actionable errors (missing `google-services.json`, SHA mismatch, etc.).

**Interview Q:** *Why not store the JWT in SharedPreferences?* → SharedPreferences is plain text (readable on rooted devices/backups). Secure storage uses Android Keystore / iOS Keychain, encrypting the credential at rest.

**Common mistakes:** trusting `exp` from an unsigned client decode for *security* decisions (client‑side expiry is only a UX optimization — the server still verifies the signature); not clearing the token on logout.

---

## 9. Offline‑First & the Sync Engine

This is the most sophisticated part of the app (the graph’s largest community, “Offline Data Sync Layer”). Files: `app_database_offline.dart`, `patient_offline_dao.dart`, `patient_offline_entity.dart`, `patient_sync_service.dart`, `connectivity_service.dart`, plus task/family variants.

### 9.1 Local SQLite via `sqflite`

`AppDatabaseOffline` is a **singleton** (factory constructor returns `_instance`) that opens a versioned DB:
```dart
factory AppDatabaseOffline() => _instance;
return openDatabase(path, version: 7, onCreate: _onCreate, onUpgrade: _onUpgrade);
```
- **Schema**: `patients` table stores `localId` (autoincrement PK), `uuid` (client‑generated, unique), `serverId` (nullable — null until synced), business fields, plus **sync metadata**: `syncStatus`, `updatedAt`, `retryCount`, `lastError`, `baseHash`, `conflictServerPayload`.
- **Migrations**: `_onUpgrade` runs incremental `ALTER TABLE`/`CREATE TABLE IF NOT EXISTS` guarded by `if (oldVersion < N)`, plus a helper `_addColumnIfMissing`. This is how you evolve a shipped DB without wiping user data.

**DAO pattern:** `PatientOfflineDao` wraps all SQL (`getPending`, `markSynced`, `markConflict`, `markRetryFailure`, `hardDeleteByUuid`), so the sync service never writes raw SQL. The **entity** (`PatientOfflineEntity`) maps a row to a Dart object.

### 9.2 Connectivity awareness

`connectivity_service.dart` uses `connectivity_plus` to check `isOnline()` before attempting network work — the sync no‑ops when offline.

### 9.3 The sync algorithm (`PatientSyncService.sync`)

```mermaid
flowchart TD
    A[sync token] --> B{already syncing?}
    B -- yes --> Z[return false]
    B -- no --> C{online?}
    C -- no --> Z
    C -- yes --> D[GET /api/patients build server index]
    D --> E[for each PENDING local patient]
    E --> F{has serverId?}
    F -- yes --> G[UPDATE with conflict check on baseHash]
    F -- no --> H[reconcile by uuid / fingerprint / phone+dob / phone]
    H --> I{matched?}
    I -- yes --> J[markSynced link serverId]
    I -- no --> K[POST create then upload photo]
    E --> L[process DELETES]
    L --> M{all succeeded?}
    M -- yes --> N[save lastSync, bump syncRevision]
```

The clever bits — each is a real interview talking point:

1. **Idempotent creates via `clientTempId` (UUID).** Every offline record has a `uuid`. On create the client sends it as `clientTempId`; the backend `savePatient` checks `findByClientTempIdAndUserId` and **updates the existing row instead of duplicating** if the same UUID arrives twice (offline retry safety).
2. **Multi‑strategy reconciliation.** If a create response was lost, the client re‑matches a local record to a server record by UUID → **fingerprint** (name|phone|dob|gender|age) → phone+dob → phone. This heals duplicates after flaky networks.
3. **Optimistic concurrency / conflict detection via `baseHash`.** When a record is synced, the client stores a normalized hash of the server state (`baseHash`). Before pushing an update it recomputes the server’s current hash; if it differs from `baseHash`, the server changed underneath → mark **conflict** (`markConflict`) and let the user resolve (`patient_sync_conflicts_page.dart`: *keep local* re‑PUTs, *keep server* overwrites local).
4. **Retry queue with backoff bookkeeping** (`retryCount`, `lastError`, `markRetryFailure`).
5. **Soft delete then hard delete**: deletes are queued locally, DELETE’d on the server, then `hardDeleteByUuid` locally.
6. **Reactive status**: `ValueNotifier<PatientSyncStatusSnapshot> syncStatus` and `syncRevision` let the UI show pending/conflict counts live (Observer pattern).

**Interview Q:** *How do you prevent duplicate records when the network is unreliable?* → Client‑generated idempotency key (`uuid`/`clientTempId`) + server‑side upsert‑by‑key + post‑hoc reconciliation by fingerprint.

**Interview Q:** *How do you handle two‑way edit conflicts?* → Store a baseline hash at sync time (optimistic concurrency); compare before writing; surface a manual resolution UI. This is a hash‑based variant of a version/ETag check.

**Common mistakes offline‑first tends to hit (and this code addresses):** duplicate inserts on retry, lost updates (last‑writer‑wins clobbering), unbounded retry loops, and treating “no connectivity” as “error.”

---

## 10. Localization & Theming

### 10.1 Localization (`flutter_localizations` + `intl`)

`app_localizations.dart` provides a custom `AppLocalizations` + `_AppLocalizationsDelegate` supporting **7 Indian languages** (`en, hi, bn, te, mr, ta, gu` — see `supportedLanguageCodes`). The chosen locale is persisted in `SharedPreferences` and exposed via `appLocaleProvider` (an `AsyncNotifier<Locale>`), then fed into `MaterialApp`’s `locale` + `localizationsDelegates` + `supportedLocales`.

`intl` also formats dates/numbers per locale.

### 10.2 Theming persistence

`appThemeModeProvider` (`AsyncNotifier<ThemeMode>`) loads the saved mode (`light/dark/system`) from prefs and writes it back on change. `MaterialApp` receives `themeMode`, `theme` (light), and `darkTheme` (dark) built in `app_theme.dart`.

**Interview Q:** *How do you switch language/theme at runtime without restarting?* → Store the choice in a provider; `MaterialApp` watches it; changing the provider rebuilds `MaterialApp` with the new locale/theme.

---

## 11. Frontend Dependencies

Every entry in `pubspec.yaml`, why it exists, and the alternative you’d mention in an interview.

| Package | Problem it solves | Where used | Alternative |
|---|---|---|---|
| `flutter_riverpod` / `riverpod` | App‑wide, testable state management + DI | Everywhere (`providers/`, controllers) | Bloc, Provider, GetX |
| `freezed_annotation` + `freezed` (dev) | Immutable models, `copyWith`, equality, unions | `add_patient_models.dart` | `built_value`, manual classes |
| `json_annotation` + `json_serializable` (dev) | `fromJson`/`toJson` codegen | Freezed models | manual `dart:convert` mapping |
| `build_runner` (dev) | Runs the code generators | build step | — |
| `equatable` | Value equality for simple classes | model equality | Freezed |
| `http` + `http_parser` | REST calls + multipart | all services (`auth_service`, sync) | `dio`, `chopper` |
| `google_sign_in` | Native Google OAuth | `auth_service.dart` | Firebase Auth |
| `url_launcher` | Open GitHub OAuth in browser | `auth_service.dart` | `flutter_web_auth` |
| `sqflite` | On‑device SQL database (offline‑first) | `app_database_offline.dart` | `drift`, `hive`, `isar` |
| `path` + `path_provider` | Build DB/file paths cross‑platform | DB init, photo cache | — |
| `connectivity_plus` | Detect online/offline | `connectivity_service.dart` | `internet_connection_checker` |
| `uuid` | Client‑side idempotency keys | offline entities | server IDs (not offline‑safe) |
| `shared_preferences` | Small key‑value prefs (locale, theme, last‑sync) | settings, sync | `hive` |
| `flutter_secure_storage` | Encrypted JWT storage (Keystore/Keychain) | `login_provider.dart` | encrypted SQLite |
| `image_picker` | Capture/pick patient photo | add‑patient flow | camera plugin |
| `cached_network_image` | Cache server images, show placeholders | patient photos | `Image.network` |
| `shimmer` | Skeleton loading states | dashboard/list skeletons | custom shimmer |
| `intl` | i18n date/number formatting | localization | — |
| `google_fonts` | Typography (Outfit) | theme; runtime fetch disabled | bundled TTF only |
| `flutter_launcher_icons` (dev) | Generate app icons | build tooling | manual icon sets |
| `cupertino_icons` | iOS‑style icons | UI | Material icons |
| `flutter_lints` (dev) | Static analysis rules | analyzer | `very_good_analysis` |

---

## 12. Backend — Spring Boot Architecture

The backend (`Backend/src/main/java/com/Rahul/AshaSathi/`) is a classic **layered Spring Boot** app. Use the repository-root `pom.xml` on Java 21 to build it and run tests; the archived backend is historical only. Entry point:

```java
@SpringBootApplication
public class AshaSathiApplication { public static void main(String[] a){ SpringApplication.run(...);} }
```
`@SpringBootApplication` = `@Configuration` + `@EnableAutoConfiguration` + `@ComponentScan`.

### 12.1 The layers

```mermaid
flowchart LR
    Client -->|HTTP+JWT| C[Controller @RestController]
    C --> S[Service @Service]
    S --> R[Repository JpaRepository]
    R --> DB[(PostgreSQL)]
    C -. DTO .- S
    S -. Entity .- R
```

- **Controller** (`AuthController`, `PatientController`, `TaskController`, `Health_Check`, `MedicalDocumentController`) — maps HTTP to methods, no business logic. Returns `ResponseEntity`.
- **Service** (`AuthService`, `PatientService`, `TaskService`, `MedicalDocumentService`) — business logic + `@Transactional` boundaries.
- **Repository** (`PatientRepository`, `UserRepository`, …) — data access via Spring Data JPA.
- **Entity** (`User`, `Patient`, `Task`, `MedicalDocument`, …) — JPA‑mapped tables.
- **DTO** (`LoginRequestDTO`, `AuthResponse`, `PatientRequest`, `TaskResponse`, …) — request/response shapes decoupled from entities.
- **Config** (`SecurityConfig`, `WebConfig`, `CryptoConfig`, `AsyncConfig`, `GeminiConfig`) — beans & cross‑cutting setup.

### 12.2 Dependency Injection

Spring instantiates and wires beans. This project uses **constructor injection** (the recommended form — immutable, testable, no field reflection):
```java
public PatientController(PatientService patientService,
                         PatientRepository patientRepository,
                         UserRepository userRepository) { ... }
```
`@Value("${app.jwt.secret}")` injects config properties. `@Bean` methods in `@Configuration` classes register beans (`JwtUtil` filter, CORS source, `AuthenticationManager`, `PasswordEncoder`).

**Interview Q:** *Constructor vs field (`@Autowired`) injection?* → Constructor injection makes dependencies explicit and final, allows immutability, and lets you construct the class in a unit test without Spring. Field injection hides dependencies and needs reflection.

### 12.3 REST annotations

`@RestController`, `@RequestMapping("/api/patients")`, `@PostMapping`, `@GetMapping("/recent")`, `@PutMapping("/{id}")`, `@DeleteMapping("/{id}")`, `@PathVariable`, `@RequestBody`. Responses use `ResponseEntity.ok(...)`, `.status(HttpStatus.UNAUTHORIZED)`, `.noContent()`, `.notFound()`.

### 12.4 Error handling

Controllers catch `RuntimeException` and translate to status codes + a code string the client understands:
```java
catch (RuntimeException e) {
    return ResponseEntity.status(HttpStatus.UNAUTHORIZED).body(e.getMessage()); // "INVALID_PASSWORD"
}
```
The Flutter `AuthService` maps `"INVALID_PASSWORD"`/`"EMAIL_NOT_FOUND"` to friendly messages — a deliberate contract between layers.

**Interview follow‑up:** *Better approach?* → A `@RestControllerAdvice` global exception handler + typed error DTOs instead of try/catch in every method. Good thing to mention as an improvement.

---

## 13. Spring Security + JWT (Server Side)

### 13.1 The filter chain (`SecurityConfig`)

```java
http.csrf(disable)                                  // stateless JWT → no CSRF
    .cors(cfg -> cfg.configurationSource(corsConfigurationSource()))
    .sessionManagement(s -> s.sessionCreationPolicy(STATELESS))  // no HTTP session
    .authorizeHttpRequests(auth -> auth
        .requestMatchers(POST, "/api/auth/login","/api/auth/signup","/api/auth/google").permitAll()
        .requestMatchers("/","/error","/health",...).permitAll()
        .anyRequest().authenticated())
    .addFilterBefore(jwtAuthenticationFilter(), UsernamePasswordAuthenticationFilter.class);
```
- **Stateless**: no server session; identity comes from the token on every request. This is what makes the API horizontally scalable.
- **CORS** is restricted to configured origins (never `*`), methods/headers allow‑listed, credentials off.
- **Public vs protected**: auth + health endpoints are open; everything else needs a valid token.

### 13.2 The JWT filter (`JWTAuthenticationFilter extends OncePerRequestFilter`)

Runs once per request, before the username/password filter:
1. Skip `/api/auth/**`.
2. Read `Authorization: Bearer <token>`.
3. `jwtUtil.validateToken(token)` (signature + expiry, **no DB hit**).
4. Extract email, build a `UsernamePasswordAuthenticationToken` with `ROLE_USER`, and put it in the `SecurityContextHolder`.

Downstream, `PatientController.getCurrentUser()` reads the authenticated principal (email) from `SecurityContextHolder` and loads the `User` — and every query is scoped to that user (`findByUserId`), which is how the app enforces **per‑user data isolation** (fixing IDOR: you can’t read another worker’s patients).

### 13.3 Token creation & validation (`JwtUtil`)

Uses the **jjwt** library:
```java
Jwts.builder().subject(email).issuedAt(now).expiration(now+ttl).signWith(key).compact();
Jwts.parser().verifyWith(key).build().parseSignedClaims(token);
```
- Key is HMAC‑SHA from `app.jwt.secret`; the constructor **refuses to boot** on Heroku (`DYNO` env present) if the insecure default secret is used, and requires ≥32 bytes.
- Generic claim extraction: `<T> T extractClaim(token, Function<Claims,T> resolver)` — higher‑order function reuse for subject/expiration.

### 13.4 Password hashing & UserDetails

- `CryptoConfig`/`SecurityConfig` expose a `PasswordEncoder` (BCrypt). `AuthService.signup` stores `passwordEncoder.encode(...)`; `login` uses `passwordEncoder.matches(raw, hash)`.
- `User implements UserDetails` — email is the username; `getAuthorities()` returns `ROLE_USER`. `CustomUserDetailsService implements UserDetailsService` loads users for Spring Security.

**Interview Q:** *Why stateless JWT over server sessions?* → No session store to replicate; any node can serve any request; scales horizontally. Trade‑off: you can’t easily revoke a token before expiry (mitigations: short TTL, denylist, rotation).

**Interview Q:** *Why BCrypt and not SHA‑256?* → BCrypt is a slow, salted adaptive hash designed for passwords; plain SHA is fast and brute‑forceable. `matches()` handles the per‑hash salt.

**Common mistakes:** shipping a default/committed JWT secret (explicitly guarded here), disabling CORS/CSRF without understanding statelessness, and IDOR (not scoping queries by user — avoided via `findByUserId`).

---

## 14. JPA / Hibernate / Database

**JPA** is the spec; **Hibernate** is the implementation Spring Boot auto‑configures. The DB is **PostgreSQL** in production (`application.properties`), with SQLite used only for a one‑time import (`SqliteToPostgresMigration`, `sqlite-jdbc` runtime scope).

### 14.1 Entities

```java
@Entity @Table(name = "patients")
public class Patient {
  @Id @GeneratedValue(strategy = GenerationType.IDENTITY) private Long id;
  @Column(nullable=false) private String patientName;
  @Column(columnDefinition="TEXT") private String diseases;
  @Column(name="client_temp_id") @JsonProperty("uuid") private String clientTempId;
  @ManyToOne(fetch=FetchType.LAZY) @JoinColumn(name="user_id") @JsonIgnore private User user;
  @PrePersist void onCreate(){ createdAt=updatedAt=now(); }
  @PreUpdate  void onUpdate(){ updatedAt=now(); }
}
```
- **`@Entity`/`@Table`** — maps class↔table.
- **`@Id` + `@GeneratedValue(IDENTITY)`** — auto‑increment PK.
- **`@Column`** — column constraints (`nullable`, `length`, `columnDefinition=TEXT`).
- **`@ManyToOne(LAZY)` + `@JoinColumn`** — the Patient→User relationship; **lazy** means the User isn’t loaded until accessed (avoids N+1 / heavy joins). `@JsonIgnore` stops the user from being serialized back to the client; `spring.jpa.open-in-view=false` keeps lazy loading disciplined.
- **`@PrePersist`/`@PreUpdate`** — JPA lifecycle callbacks that stamp `createdAt`/`updatedAt`.
- **`@JsonProperty("uuid")`** — the DB column is `client_temp_id` but the JSON field is `uuid`, matching the Flutter side.

### 14.2 Repositories (Spring Data JPA)

```java
public interface PatientRepository extends JpaRepository<Patient, Long> {
  List<Patient> findTop5ByUserIdOrderByUpdatedAtDesc(Long userId);
  List<Patient> findByUserId(Long userId);
  Optional<Patient> findByIdAndUserId(Long id, Long userId);
  Optional<Patient> findByClientTempIdAndUserId(String clientTempId, Long userId);
}
```
You write **no SQL** — Spring **derives the query from the method name** (`findTop5By...OrderBy...Desc`). `JpaRepository` already supplies `save`, `findById`, `delete`, `saveAll`, etc. (CRUD).

### 14.3 Transactions & the EntityManager

`@Service @Transactional` on `PatientService` wraps each public method in a DB transaction (commit on success, rollback on exception). For a legacy cleanup it drops to a **native query** via `EntityManager`:
```java
entityManager.createNativeQuery("DELETE FROM patient_disease WHERE patient_id = :patientId")...
```

### 14.4 Schema management

`spring.jpa.hibernate.ddl-auto=update` lets Hibernate evolve the schema from entities. HikariCP is the connection pool (`maximum-pool-size=10`).

**Interview Q:** *`FetchType.LAZY` vs `EAGER`?* → LAZY loads the association on first access (a proxy); EAGER always joins. LAZY is safer for performance but can throw `LazyInitializationException` outside a transaction — which is why `open-in-view=false` + `@Transactional` boundaries matter.

**Interview Q:** *How does `findByClientTempIdAndUserId` become SQL?* → Spring Data parses the method name into `WHERE client_temp_id = ? AND user_id = ?` at startup and generates the implementation.

**Common mistakes:** `ddl-auto=update` in real production (prefer Flyway/Liquibase migrations); serializing entities directly (leaks relations/lazy proxies — mitigated with DTOs + `@JsonIgnore`); N+1 queries with EAGER collections.

---

## 15. The Async AI Pipeline

The **Medical Vision** feature is the backend’s showcase. A worker uploads a document photo; the backend orchestrates OCR + Gemini **in the background** and the client polls for status.

### 15.1 `@Async` non‑blocking processing (`MedicalDocumentService.processDocument`)

The upload endpoint saves a `MedicalDocument` with status `PENDING` and returns immediately; the heavy pipeline runs on a separate thread pool (`AsyncConfig`, configured in `application.properties`: `spring.task.execution.pool.*`, prefix `medical-ai-`). This keeps the HTTP request fast.

Pipeline steps (a **state machine** over `ProcessingStatus`: PENDING→PROCESSING→COMPLETED/FAILED):
1. Mark `PROCESSING`.
2. Call OCR service `/extract-text` (multipart) → `raw_text`, `confidence`, `segments`.
3. Persist `OcrLine` rows.
4. `geminiService.extractMedicalData(rawText)` → structured JSON.
5. `ResponseParser.parse(...)` → `MedicalExtractionDTO`.
6. `DrugValidationService` / `LabValidationService` validate meds & labs against master data.
7. `geminiService.generateSummary(...)` → ASHA‑friendly summary.
8. Persist `Medicine`, `LabResult`; mark `COMPLETED`. Any exception → `failDocument(...)` = `FAILED` + truncated error.

### 15.2 `WebClient` (Spring WebFlux) for outbound calls

```java
this.ocrWebClient = WebClient.builder()
    .baseUrl(ocrServiceUrl)
    .codecs(c -> c.defaultCodecs().maxInMemorySize(5*1024*1024))
    .defaultHeader("X-API-Key", ocrApiKey)   // shared-secret auth to OCR
    .build();
...
ocrWebClient.post().uri("/extract-text")
   .contentType(MULTIPART_FORM_DATA)
   .body(BodyInserters.fromMultipartData(body))
   .retrieve().bodyToMono(...).block();
```
`WebClient` is the modern non‑blocking HTTP client (from `spring-boot-starter-webflux`). `.block()` is used because this already runs on an async worker thread. `X-API-Key` authenticates the backend to the OCR service.

### 15.3 Lombok & Jackson

- **Lombok** `@Slf4j` gives the `log` field; `@Builder` on entities (`Medicine.builder()...build()`) gives fluent construction. Lombok is an annotation processor (configured in `pom.xml`), excluded from the fat jar.
- **Jackson** `ObjectMapper` serializes the summary input map to JSON.

**Interview Q:** *Why `@Async` here?* → OCR + two Gemini calls can take several seconds; blocking the request thread would exhaust the pool and time out the client. Fire‑and‑forget + status polling is the standard pattern for long‑running work.

**Common mistakes:** calling `@Async` methods from within the same bean (self‑invocation bypasses the proxy); not sizing the executor; forgetting a `@Transactional` boundary so partial writes leak on failure.

---

## 16. Backend Dependencies

Every `pom.xml` dependency and its role.

| Dependency | Why it’s here | Alternative |
|---|---|---|
| `spring-boot-starter-web` | REST controllers, embedded Tomcat, Jackson | Micronaut, Quarkus |
| `spring-boot-starter-webflux` | `WebClient` for OCR/Gemini calls | `RestTemplate`, OkHttp |
| `spring-boot-starter-data-jpa` | JPA/Hibernate repositories | JOOQ, MyBatis, JDBC |
| `spring-boot-starter-security` | Auth, filter chain, `PasswordEncoder` | Apache Shiro |
| `spring-boot-starter-validation` | Bean Validation (`@Valid`, constraints) | manual checks |
| `postgresql` (runtime) | Production JDBC driver | MySQL driver |
| `sqlite-jdbc` (runtime) | One‑time SQLite→Postgres import | — |
| `jjwt-api/impl/jackson` (0.12.5) | Create/verify JWTs | Spring Authorization Server, Auth0 |
| `lombok` | Cut boilerplate (`@Slf4j`, `@Builder`, getters) | Java records, hand‑written |
| `spring-boot-devtools` | Hot reload in dev | — |
| `spring-boot-starter-test` + `spring-security-test` | JUnit, Mockito, MockMvc | — |

Build/runtime facts worth quoting: **Java 21**, Spring Boot **3.5.7**, `spring-boot-maven-plugin` builds the runnable jar (Lombok excluded from the artifact), and the Maven compiler plugin registers Lombok as an annotation processor.

---

## 17. OCR Microservice

`ocr-service/` is a **FastAPI** app that does two jobs: run **PaddleOCR** on an image and call **Gemini** to structure/summarize the text.

### 17.1 FastAPI app (`main.py`)

- **App + CORS**: `FastAPI(...)`, CORS restricted to an env allow‑list (server‑to‑server only, no `*` + credentials).
- **Shared‑secret auth** as a **dependency**:
  ```python
  async def require_api_key(x_api_key: str = Header(default="")):
      if not _OCR_API_KEY: return           # open in local dev, with a loud warning
      if not secrets.compare_digest(x_api_key, _OCR_API_KEY):
          raise HTTPException(401, "Invalid or missing API key.")
  ```
  `secrets.compare_digest` is a **constant‑time** comparison (prevents timing attacks). Every endpoint declares `_: None = Depends(require_api_key)` — that’s FastAPI **Dependency Injection**.
- **Endpoints**: `/health`, `/extract-text` (upload→OCR), `/parse-text` (text→Gemini JSON), `/parse-and-summarize` (text→data + summary + ASHA actions). Request/response bodies are **Pydantic** models (`OCRExtractionResponse`, `GeminiParseResponse`, …) → automatic validation + OpenAPI docs.
- **Startup warm‑up**: `@app.on_event("startup")` initializes both singletons so the first request isn’t slow.
- **Port pinning**: binds 8001 (the backend’s `ocr.service.url`), never uvicorn’s default 8000.

### 17.2 OCR engine (`services/ocr_service.py`)

- **Singleton via `__new__`**: one PaddleOCR instance for the whole process (model loading is expensive — ~2.8s). This is the Python idiom for a singleton.
- **Image preprocessing pipeline** (OpenCV + Pillow + NumPy): EXIF auto‑rotate → resize to ≤1280px → grayscale → **CLAHE** contrast → **bilateral filter** denoise (preserves text edges). Tuned settings dropped a full‑page scan from ~94s to ~10s.
- **Extraction**: `self.ocr.predict(path)` → per‑line `text`, `confidence`, bounding `box`; numpy boxes converted with `.tolist()` for JSON. Temp files cleaned in `finally`.

### 17.3 Gemini client (`services/gemini_service.py`)

- **Singleton**, async, `httpx.AsyncClient`.
- **Prompt caching**: four prompt files loaded once at startup (`_load_prompt`) — never re‑read per request.
- **Resilient calls**: model **fallback list** (`gemini-2.5-flash` → `gemini-2.0-flash`), **exponential backoff** on retryable statuses (`429/5xx`), timeouts, and non‑retryable errors that break early.
- **Structured output**: `responseMimeType: application/json` (JSON mode) + `thinkingBudget: 0` for fast extraction (reasoning left on for summaries).
- **Defensive parsing**: `_strip_markdown` (removes ```` ```json ```` fences, keeps `{...}`), `_repair_json` (trailing commas), `_loads_lenient` (tolerant `json.loads(strict=False)`), and `_normalize_extraction` (guarantees the schema). LLM output is untrusted text, so this hardening matters.

### 17.4 Key Python concepts used

`async`/`await` + `asyncio.sleep`, type hints (`Optional`, `dict[str,str]`, `tuple[...]`), `pathlib.Path`, decorators (`@app.post`, `@staticmethod`, `@app.on_event`), context managers (`with open(...)`), f‑strings, regex (`re`), and env‑var config (`os.environ.get`).

**Dependencies** (`requirements.txt` community in the graph): `fastapi`, `uvicorn`, `paddleocr`/`paddlepaddle`, `opencv-python`, `numpy`, `pillow`, `httpx`, `google-generativeai`, `pydantic`.

**Interview Q:** *Why a separate Python service instead of doing OCR in Java?* → PaddleOCR/OpenCV/NumPy are Python‑native and best‑in‑class; wrapping them in Java would be painful. Microservice boundary also isolates the slow, CPU‑heavy work.

**Interview Q:** *How do you make LLM output safe to persist?* → Force JSON mode, strip/repair fences, parse leniently, and normalize to a fixed schema before it touches the DB — never trust raw model text.

---

## 18. Design Patterns Used

| Pattern | Where in AshaSathi | Why |
|---|---|---|
| **Layered architecture** | Controller→Service→Repository (backend) | Separation of concerns, testability |
| **Repository** | `*Repository` (JPA) + `PatientOfflineDao` (Flutter) | Abstract data access away from logic |
| **DAO** | `patient_offline_dao.dart` | Encapsulate all SQL |
| **Dependency Injection** | Spring constructor injection; Riverpod `ref.watch` | Loose coupling, easy mocking |
| **Singleton** | `AppDatabaseOffline` (factory), `OCRService`/`GeminiService` (`__new__`), Spring `@Bean`s | One expensive instance |
| **Factory** | Freezed `factory`, named ctors, `factory FamilyInfo.fromJson` | Controlled construction |
| **Observer / Publish‑Subscribe** | Riverpod providers, `ValueNotifier` sync status | Reactive UI updates |
| **State machine** | `MedicalDocument.ProcessingStatus` PENDING→…→COMPLETED/FAILED | Model long‑running work |
| **Strategy** | Reconciliation strategies (uuid/fingerprint/phone), validation services | Interchangeable algorithms |
| **DTO** | `*DTO`, `*Request`, `*Response` | Decouple API from entities |
| **MVVM‑ish** | `StateNotifier` = ViewModel, widgets = View, services/repos = Model | Clean UI/state boundary |
| **Optimistic concurrency** | `baseHash` conflict detection in sync | Safe two‑way sync |
| **Idempotency key** | `clientTempId`/`uuid` upsert | Duplicate‑safe offline writes |

---

## 19. End‑to‑End API Flows

### 19.1 Email/Password Login

```
User taps Login (login_page.dart)
  → ref.read(loginProvider.notifier).login(email, password)
  → LoginNotifier: state = copyWith(isLoading:true)
  → AuthService.login() → http.post /api/auth/login {email,password}
        ↓ (Spring)
        AuthController.login(@RequestBody LoginRequestDTO)
          → AuthService.login(): userRepository.findByEmail()
                               passwordEncoder.matches()
                               jwtUtil.generateToken(email)
          → 200 { token }  (or 401 "INVALID_PASSWORD" / "EMAIL_NOT_FOUND")
        ↑
  → save token in FlutterSecureStorage
  → state = copyWith(isLoading:false, token)
  → UI reacts (isLoggedIn == true) → navigate to home
```

### 19.2 Create Patient Offline → Sync

```
Add Patient wizard (3 steps, Freezed AddPatientFormState)
  → save locally: PatientOfflineDao.insert(uuid, syncStatus=PENDING)   [works offline]
  → UI updates instantly from local SQLite

Later, connectivity returns → PatientSyncService.sync(token):
  GET /api/patients  → build server index (byUuid/fingerprint/phone)
  for each PENDING:
     POST /api/patients { ..., clientTempId: uuid }
        ↓ PatientController.createPatient → PatientService.savePatient
          (upsert by clientTempId → no duplicate on retry)  → PostgreSQL
        ↑ 200 { id }
     POST /api/patients/{id}/photo  (multipart)  → cache original locally
     DAO.markSynced(localId, serverId, baseHash)
  bump syncRevision → UI refreshes
```

### 19.3 Medical Document → AI Result

```
Upload document image → MedicalDocumentController (save doc, status=PENDING) → 202 returns fast
  @Async processDocument():
     status=PROCESSING
     WebClient → OCR /extract-text  (X-API-Key)   → PaddleOCR raw_text + segments
     GeminiService.extractMedicalData(raw_text)   → structured JSON
     ResponseParser → DrugValidationService / LabValidationService
     GeminiService.generateSummary()              → ASHA summary
     persist Medicine/LabResult/OcrLine; status=COMPLETED  (or FAILED)
Client polls GET status → renders diagnosis, meds, labs, summary, confidence badges
```

---

## 20. Cross‑Cutting Interview Rapid‑Fire

**Q: Walk me through the architecture in 30 seconds.**
Flutter offline‑first app → Spring Boot REST API (JWT, PostgreSQL) → Python FastAPI OCR/AI service. The client stores everything in SQLite and syncs opportunistically; the backend orchestrates a Python OCR service + Gemini for medical document understanding.

**Q: Hardest problem you solved?**
Offline‑first sync: idempotent creates with client UUIDs, multi‑strategy reconciliation after lost responses, and hash‑based optimistic‑concurrency conflict detection with a manual resolution UI.

**Q: How is security handled end‑to‑end?**
Passwords hashed with BCrypt; stateless JWT (HMAC, ≥32‑byte secret, boot‑time guard against the default); per‑user data scoping (`findByUserId`) to prevent IDOR; CORS allow‑lists (no `*`); JWT stored in the device Keychain/Keystore; the OCR service protected by a constant‑time shared‑secret check.

**Q: How do you keep the UI responsive?**
Riverpod immutable state + `copyWith`; heavy AI work off the request thread via `@Async`; OCR off‑device entirely; bundled fonts and shimmer skeletons to avoid startup jank.

**Q: What would you improve?**
Global `@RestControllerAdvice` error handling with typed error DTOs; Flyway migrations instead of `ddl-auto=update`; token refresh/rotation; return DTOs (not entities) from every endpoint; automated tests around the sync engine; server‑side push (WebSocket/FCM) instead of status polling.

**Q: Biggest trade‑offs?**
Three services = operational complexity vs. clean separation & independent scaling. Offline‑first = huge sync complexity vs. usability in low‑connectivity field work — the core product requirement.

---

### How to use this guide next
Feed this file to an interview‑notes generator, or drill section‑by‑section: read a section, then close the file and re‑explain each **What / Why / How / Where** out loud. If you can teach it, you can defend it in an interview.
