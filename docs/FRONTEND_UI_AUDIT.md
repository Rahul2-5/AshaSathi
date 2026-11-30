# AshaSathi Frontend — Production UI Audit

**Date:** 2026-07-11 · **Scope:** `frontend/lib/` (Flutter, Riverpod, offline-first)
**Goal:** issues and improvements needed for production-level UI quality and smoothness.

Severity legend: 🔴 Must fix before production · 🟠 Should fix · 🟡 Polish / nice-to-have

> **Remediation status (2026-07-11):** items **#1, #2 (partial — TappableCard semantics + key labels; full TalkBack pass still pending), #3 (all flagged strings; native translations for hi/bn/te/mr/ta/gu still needed — new keys fall back to English), #4, #5, #6, #7, #8, #9 (safe area; back-stack fallback unchanged — only used with callback), #11, #12, #13 (nav bar tokens), #14, #17 (Gemini label)** have been fixed in code. Still open: **#10** (god-widget split — deferred as a standalone refactor), **#15** (undo for deletes), **#16** (empty-state consistency sweep), full l10n of the vision detail sheet internals, and the on-device verification checklist below. `flutter analyze` is clean; the 4 failing tests in `offline_integration_test.dart` are a pre-existing sqflite desktop-test-setup issue unrelated to these changes.

---

## What's already good (keep doing this)

The codebase shows real performance awareness — several common Flutter mistakes are already handled:

- **`GlassContainer` gates live blur behind `enableBlur` (off by default)** with an explicit comment about keeping list cards at 60fps ([glass_widgets.dart:192](frontend/lib/widgets/glass_widgets.dart#L192)). The sticky app bar keeps one `BackdropFilter` inside a `RepaintBoundary` ([glass_widgets.dart:409](frontend/lib/widgets/glass_widgets.dart#L409)).
- **Fonts are bundled, runtime fetching disabled** to avoid first-paint jank ([main.dart](frontend/lib/main.dart)).
- **Skeleton/shimmer loading states** on dashboard, patients list, families, PHC dashboard — no blocking spinners for list content.
- **Reduced motion respected** in `GradientScaffold` via `MediaQuery.disableAnimations` ([glass_widgets.dart:45](frontend/lib/widgets/glass_widgets.dart#L45)).
- **Auth forms are solid**: `autofillHints`, validators, password show/hide, disabled button + spinner during submit ([login_page.dart:187-202](frontend/lib/auth/login_page.dart#L187-L202)).
- **`PopScope` guards the add-patient wizard** against accidental dismissal ([add_patient_page_new.dart:24](frontend/lib/patient/add_patient_page_new.dart#L24)).
- Material 3, custom page transitions with correct enter/exit easing, floating snackbars, `Slivers` on the home scroll view.

The issues below are what stands between this and a production-grade experience.

---

## 🔴 P0 — Must fix

### 1. No network image caching — patient photos re-download constantly

`NetworkImage` / `Image.network` is used everywhere for patient photos; `cached_network_image` is **not** in `pubspec.yaml`.

- [home_page.dart:1635](frontend/lib/home/home_page.dart#L1635) — recent-patient avatars
- [patients_list_page.dart:792](frontend/lib/patient/patients_list_page.dart#L792) — list avatars
- [patient_detail_page.dart:299](frontend/lib/patient/patient_detail_page.dart#L299) — detail header

**Impact:** every rebuild/scroll can re-fetch photos over the network (this is an offline-first app for field workers on poor connectivity — photos will just be blank), images "pop in" with no fade, and full-resolution uploads are decoded at full size (memory spikes, dropped frames while decoding).

**Fix:**
- Add `cached_network_image` and replace all avatar/photo `NetworkImage`s with `CachedNetworkImage(fadeInDuration: 200ms, placeholder: …, errorWidget: …)`.
- Always downscale decodes: `memCacheWidth` (or `cacheWidth` / `ResizeImage` for `Image.file`) sized to the widget (e.g. 2× the 48px avatar).
- The photo-URL normalization logic is copy-pasted in 3 files with slight differences — extract one `patientPhotoProvider(path)` helper so caching and auth headers are consistent.

### 2. Zero accessibility semantics in the entire app

`grep` for `Semantics(`, `semanticLabel`, `tooltip:` across `frontend/lib` returns **0 hits**. Combined with `GestureDetector`-based tap targets (see #7), the app is effectively unusable with TalkBack — a real problem for a healthcare app and for Play Store review quality.

**Fix (minimum bar):**
- `tooltip:` on every `IconButton` (they get read by screen readers automatically).
- `semanticLabel` on meaningful icons/images (patient photo → patient name).
- `Semantics(label: …, button: true)` or switch to `InkWell` for custom tappable cards (patient rows, wizard chips).
- Verify focus order on the login and add-patient wizard with TalkBack once.

### 3. Localization is half-applied — core flows are English-only

A full l10n system exists (`app_localizations.dart`, 1413 lines) and is used on the dashboard/nav, but large user-facing areas are hardcoded English:

- Entire **Medical Vision** module: "Medical Vision", "Tap to capture or upload medical document", "Analyze with AI", "Whose report is this?", "Scan History", "Delete all scans?" ([medical_document_screen.dart:393-1285](frontend/lib/screens/medical_vision/medical_document_screen.dart#L393), [medical_vision_history_screen.dart](frontend/lib/screens/medical_vision/medical_vision_history_screen.dart), [patient_assign_sheet.dart](frontend/lib/screens/medical_vision/patient_assign_sheet.dart))
- **Family management** in main navigation: "Go to Add Patient", "Refresh families", "Delete family", "Name A-Z" ([main_navigation.dart:450-968](frontend/lib/navigation/main_navigation.dart#L450))
- **Patient detail** snackbars and section titles: "Patient details updated successfully", "Demographics" ([patient_detail_page.dart:1632](frontend/lib/patient/patient_detail_page.dart#L1632))
- Bottom-nav **"Family" label is a raw string** while its 3 siblings use `l10n.tr(…)` ([custom_bottom_nav_bar.dart:99](frontend/lib/widgets/custom_bottom_nav_bar.dart#L99))

**Impact:** ASHA workers who switch to Hindi/regional language get a mixed-language app in exactly the flows (document scanning, family management) they use most. Route every string through `l10n.tr(…)` and add the keys.

### 4. No text-scaling strategy — large system fonts will break layouts

No `textScaler` clamping or `MediaQuery.withClampedTextScaling` anywhere, while the UI relies on fixed heights: `NavigationBar height: 64`, 12px nav labels, fixed-height skeletons and chips. Many field workers use large system font sizes; at 1.5–2.0× scale the nav bar labels will clip and dense cards will overflow (yellow/black stripes in debug, clipped text in release).

**Fix:**
- Wrap the app (or the dense shells: bottom nav, chips, stat tiles) in `MediaQuery.withClampedTextScaling(maxScaleFactor: 1.3)` as a stopgap.
- Longer term: remove fixed heights on text-bearing containers; test at 2.0× scale on a 375px-wide device.

### 5. No pull-to-refresh on the two primary screens

`RefreshIndicator` exists only in sync-conflicts and vision history. The **Home dashboard** and **Patients list** — the screens where stale offline data matters most — have no manual refresh gesture. Data reloads only on tab-switch ([main_navigation.dart:245-252](frontend/lib/navigation/main_navigation.dart#L245)).

**Fix:** wrap home's `CustomScrollView` in `RefreshIndicator.adaptive` (or a `CupertinoSliverRefreshControl`) triggering `loadPatients` + `loadTasks` + sync; same for the patients list.

---

## 🟠 P1 — Smoothness & interaction quality

### 6. All four tab pages are built eagerly at startup

`MainNavigation` passes `children: pages` to a `PageView` ([main_navigation.dart:255](frontend/lib/navigation/main_navigation.dart#L255)), so HomePage (2158 lines), Add Patient wizard, Family list, and PHC dashboard all build on first frame — including their shimmer `AnimationController`s, which keep animating while offscreen (`shimmer` has no visibility gating). This costs startup time and steady-state CPU/battery.

**Fix:** since swiping is disabled (`NeverScrollableScrollPhysics`), replace `PageView` with an `IndexedStack`-style lazy loader (build page on first visit, keep alive after), or gate each page's shimmer with `TickerMode(enabled: isCurrentTab)` — `PageView` normally does this, but verify offscreen shimmers are actually paused; with `allowImplicitScrolling` off they should be, so the main win here is deferring the initial build of tabs 2–4.

### 7. `GestureDetector` used for tappable cards — no press feedback

Patient rows, wizard selection chips, and detail-page actions use bare `GestureDetector` (13 UI call sites, e.g. [patients_list_page.dart:572](frontend/lib/patient/patients_list_page.dart#L572), [step2_patient_details.dart:287](frontend/lib/patient/widgets/step2_patient_details.dart#L287), [step3_medical_info.dart:127](frontend/lib/patient/widgets/step3_medical_info.dart#L127), [patient_detail_page.dart:757](frontend/lib/patient/patient_detail_page.dart#L757)). Taps give zero visual response — a top signal of "unfinished" UI, and it also removes button semantics for screen readers.

**Fix:** use `InkWell` inside a transparent `Material` (ripple), or add a pressed-state scale (0.97) via `AnimatedScale` + `Listener`. Feedback must land within ~100ms of touch-down. A small `TappableCard` wrapper widget would fix all 13 sites consistently.

### 8. Raw exception text shown to users in snackbars

Error snackbars interpolate exceptions directly: `Text('Unable to update patient details: $e')` ([patient_detail_page.dart:1637](frontend/lib/patient/patient_detail_page.dart#L1637)), `Text('Could not save: $e')` ([patient_assign_sheet.dart:64](frontend/lib/screens/medical_vision/patient_assign_sheet.dart#L64)), `Text('Failed to delete: $e')`. Users can see `SocketException: Failed host lookup…`.

**Fix:** map errors to friendly localized messages ("No internet — saved offline, will sync later" / "Something went wrong, try again") and add a `SnackBarAction(label: 'Retry')` where the operation is retryable. Error snackbars should also use the theme's error color so success/failure are visually distinct (currently both are default-styled — color-blind users get no differentiation, and there's no icon either).

### 9. Bottom nav fallback resets the entire back stack

`CustomBottomNavBar`'s default handler calls `pushNamedAndRemoveUntil('/main', (route) => false)` ([custom_bottom_nav_bar.dart:76](frontend/lib/widgets/custom_bottom_nav_bar.dart#L76)) — tapping a tab from any pushed page destroys navigation history and any in-progress state. Also verify the floating pill (margin `bottom: 6`) clears the Android gesture bar on devices without `extendBody` + `SafeArea` — 6px under the pill is inside the system gesture area on most gesture-nav phones.

**Fix:** prefer popping to `/main` if it's already in the stack; wrap the bar's margin in `SafeArea(top: false)` or add `MediaQuery.viewPadding.bottom` to the bottom margin.

### 10. Monolithic page widgets cause whole-screen rebuilds

`home_page.dart` (2158 lines), `patient_detail_page.dart` (1862), `main_navigation.dart` (1197 — it contains the whole Family list UI inline) are single stateful widgets. Every `setState` (e.g. the online/offline flag at [home_page.dart:79](frontend/lib/home/home_page.dart#L79)) rebuilds the entire page tree.

**Fix:** extract sections into `const`-constructible child widgets (hero, sync banner, task list, recent patients) and move Family UI out of `main_navigation.dart` into its own page file. This is also the single biggest maintainability win in the frontend.

### 11. Animation durations exceed guidelines in a few places

- Theme switch: 820ms (`themeAnimationDuration` + reveal at [main_navigation.dart:33](frontend/lib/navigation/main_navigation.dart#L33)) — it's a deliberate hero moment, acceptable, **but verify the circular reveal respects `disableAnimations`** (GradientScaffold does; the reveal overlay doesn't appear to).
- Login/signup entrance: 700ms ([login_page.dart:42](frontend/lib/auth/login_page.dart#L42)) — trim to ≤450ms; first impressions should feel snappy.
- Splash: 900ms animation on top of app init — make sure it never *adds* wait time beyond actual initialization.

Micro-interactions should stay 150–300ms; keep 500ms+ only for full-screen transitions.

### 12. Search field filters with no debounce

Patients list search fires the provider on every keystroke ([patients_list_page.dart:121](frontend/lib/patient/patients_list_page.dart#L121)). Fine if the filter is purely in-memory; if it grows to hit SQLite or the network, add a 250–300ms debounce. Worth adding now as cheap insurance, plus a clear (×) button in the field if not present.

---

## 🟡 P2 — Visual consistency & polish

### 13. 200+ hardcoded color literals outside the token file

`Colors.*` and raw hex values appear ~207 times across screens (e.g. the nav bar's unselected greys `0xFF9AA7B3`/`0xFF6A7480` at [custom_bottom_nav_bar.dart:44-46](frontend/lib/widgets/custom_bottom_nav_bar.dart#L44), per-screen `Color(0xFF…)` in theme-sensitive spots). `AppColors` exists but isn't enforced.

**Fix:** move recurring values into `AppColors` / `ColorScheme` extensions (`textSecondary`, `surfaceGlass`, `shimmerBase` already shows the right pattern). This is what keeps dark/light modes from drifting apart screen by screen.

### 14. Contrast risks on glass surfaces (verify, don't guess)

- Hint text `0xFF8A9BB0` at 80% alpha on a near-white input fill ([app_theme.dart:58](frontend/lib/app/app_theme.dart#L58)) is roughly 2.5–3:1 — below the 4.5:1 target for meaningful text.
- Light-mode glass cards are `white α0.45→0.28` over an animated gradient — secondary/grey text on these needs a contrast pass, since the effective background shifts with the orbs behind it.
- Dark-mode secondary text `white α0.35` similarly needs checking against ≥3:1.

**Fix:** run both themes through a contrast check on the 3–4 worst text/background pairs; bump alphas or darken text tokens where they fail.

### 15. Delete flows confirm but don't offer Undo

Confirmation dialogs exist ("Delete scan?", "Delete Family") — good. For sync-safe deletions, an "Undo" `SnackBarAction` after the delete is friendlier than a blocking confirm for frequent actions, and the patient "marked for deletion" flow already suggests soft delete is possible.

### 16. Empty states exist but are inconsistent

Patients list has `_emptyState()` ([patients_list_page.dart:733](frontend/lib/patient/patients_list_page.dart#L733)); verify home task list, family list, and vision history all have an equivalent (message + primary action, e.g. "No patients yet → Add patient"), not just a blank area.

### 17. Misc polish

- `Text('Gemini 2.5', …)` in the scan screen ([medical_document_screen.dart:444](frontend/lib/screens/medical_vision/medical_document_screen.dart#L444)) — showing the model name to end users is developer-facing copy; consider "AI-assisted".
- Two `shrinkWrap: true` lists ([step3_medical_info.dart:111](frontend/lib/patient/widgets/step3_medical_info.dart#L111), [patient_assign_sheet.dart:215](frontend/lib/screens/medical_vision/patient_assign_sheet.dart#L215)) — fine at current sizes, but the assign sheet's patient list should become a bounded `ListView.builder` if patient counts grow.
- Icon set is Material only — good consistency; keep the outlined/filled pairing convention used in the nav bar everywhere.
- Add `flutter_native_splash` (or align the Android 12 splash) so the launch → `SplashPage` handoff doesn't flash a white frame.

---

## Suggested order of attack

| Phase | Items | Effort | User-visible payoff |
|-------|-------|--------|---------------------|
| 1. Quick wins | #1 image caching, #7 tap feedback wrapper, #5 pull-to-refresh, #8 friendly errors | ~1–2 days | Photos stop flashing/blanking, app "feels" responsive, offline errors make sense |
| 2. Reach | #3 finish l10n, #2 semantics pass, #4 text-scale clamp + test | ~2–3 days | Works for the actual ASHA-worker audience (language, large fonts, TalkBack) |
| 3. Structure | #10 split god-widgets, #6 lazy tabs, #13 color tokens | ~3–5 days | Sustained 60fps, faster startup, consistent theming going forward |
| 4. Polish | #11 timings, #14 contrast pass, #15–17 | ~1–2 days | Production sheen |

### Verification checklist before release

- [ ] Profile-mode run on a low-end Android device: scroll home + patients list at 60fps, no frame > 16ms during shimmer/blur
- [ ] Airplane mode: photos load from cache, errors are friendly, pull-to-refresh shows offline messaging
- [ ] System font at max size, 375px-wide device, portrait + landscape: no clipped/overflowing text
- [ ] TalkBack: can log in, add a patient, open a patient — all controls announced
- [ ] Hindi (or any non-English locale): no English strings in nav, medical vision, family, snackbars
- [ ] Dark and light themes both pass the contrast spot-check on glass cards
