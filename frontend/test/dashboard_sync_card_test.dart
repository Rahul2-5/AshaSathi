import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/home/widgets/dashboard_sync_card.dart';
import 'package:frontend/localization/app_localizations.dart';
import 'package:frontend/offline/patient_sync_service.dart';

Widget _screen(
  PatientSyncStatusSnapshot snapshot, {
  required bool online,
  VoidCallback? retry,
  VoidCallback? review,
  Locale locale = const Locale('en'),
}) => MaterialApp(
  locale: locale,
  supportedLocales: AppLocalizations.supportedLocales,
  localizationsDelegates: const [
    AppLocalizations.delegate,
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ],
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(
      textScaler: const TextScaler.linear(1.9),
      disableAnimations: true,
    ),
    child: child!,
  ),
  home: Scaffold(
    body: SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: DashboardSyncCard(
        snapshot: snapshot,
        online: online,
        onRetry: retry ?? () {},
        onReview: review ?? () {},
        onReset: () {},
      ),
    ),
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    for (final name in ['Outfit', 'Ahem', 'Roboto']) {
      await (FontLoader(
        name,
      )..addFont(rootBundle.load('assets/fonts/Outfit.ttf'))).load();
    }
  });

  const retryButton = Key('dashboard-retry-sync');
  const reviewButton = Key('dashboard-review-sync');

  testWidgets(
    'offline queue is visible with a conflict review, not raw errors',
    (tester) async {
      tester.view.physicalSize = const Size(320, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      var reviews = 0;
      await tester.pumpWidget(
        _screen(
          const PatientSyncStatusSnapshot(
            isSyncing: false,
            pendingCount: 3,
            deletedCount: 1,
            conflictCount: 2,
            retryQueueCount: 1,
            lastError: 'never display internal server payloads',
          ),
          online: false,
          review: () => reviews++,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Waiting: 4'), findsOneWidget);
      expect(find.text('To review: 2'), findsOneWidget);
      expect(find.text('To retry: 1'), findsOneWidget);
      expect(find.byKey(retryButton), findsNothing);
      expect(find.textContaining('internal server'), findsNothing);
      await tester.tap(find.byKey(reviewButton));
      expect(reviews, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('active upload prevents duplicate retry and conflict actions', (
    tester,
  ) async {
    await tester.pumpWidget(
      _screen(
        const PatientSyncStatusSnapshot(
          isSyncing: true,
          pendingCount: 1,
          deletedCount: 0,
          conflictCount: 1,
          retryQueueCount: 0,
        ),
        online: true,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Sync in progress'), findsOneWidget);
    expect(
      tester.widget<OutlinedButton>(find.byKey(retryButton)).onPressed,
      isNull,
    );
    expect(
      tester.widget<FilledButton>(find.byKey(reviewButton)).onPressed,
      isNull,
    );
  });

  testWidgets(
    'shows stored successful sync, without inventing one from an empty queue',
    (tester) async {
      await tester.pumpWidget(
        _screen(PatientSyncStatusSnapshot.empty, online: true),
      );
      await tester.pumpAndSettle();
      expect(find.text('No offline changes waiting'), findsOneWidget);
      expect(find.textContaining('Last successful sync:'), findsNothing);

      var retries = 0;
      await tester.pumpWidget(
        _screen(
          const PatientSyncStatusSnapshot(
            isSyncing: false,
            pendingCount: 1,
            deletedCount: 0,
            conflictCount: 0,
            retryQueueCount: 0,
            lastSuccessAtMillis: 1797498000000,
          ),
          online: true,
          retry: () => retries++,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Last successful sync:'), findsOneWidget);
      expect(find.text('Waiting to sync'), findsOneWidget);
      await tester.tap(find.byKey(retryButton));
      expect(retries, 1);
    },
  );
}
