import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/app/app_theme.dart';
import 'package:frontend/localization/app_localizations.dart';
import 'package:frontend/offline/patient_offline_entity.dart';
import 'package:frontend/offline/patient_sync_conflicts_page.dart';

PatientOfflineEntity _copy({int serverId = 81}) => PatientOfflineEntity(
  localId: 1,
  serverId: 81,
  uuid: 'synthetic-demo',
  name: 'Demo Patient',
  gender: 'Female',
  age: 31,
  dateOfBirth: '1995-01-01',
  address: 'On-device demo lane',
  phoneNumber: '0000000081',
  conflictServerPayload: jsonEncode({
    'id': serverId,
    'patientName': 'Demo Patient',
    'age': 31,
    'gender': 'Female',
    'dateOfBirth': '1995-01-01',
    'address': 'Server demo lane',
    'phoneNumber': '0000000081',
  }),
);

class _Records implements PatientConflictRepository {
  _Records(this.records);

  List<PatientOfflineEntity> records;
  final calls = <(int, PatientConflictVersion)>[];
  bool fail = false;

  @override
  Future<List<PatientOfflineEntity>> load() async => [...records];

  @override
  Future<void> resolve(PatientOfflineEntity reviewed, PatientConflictVersion version) async {
    calls.add((reviewed.localId!, version));
    if (fail) throw StateError('private transport details');
    records = [];
  }
}

Future<void> _mount(WidgetTester tester, _Records data) async {
  tester.view.physicalSize = const Size(320, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [patientConflictRepositoryProvider.overrideWithValue(data)],
      child: MaterialApp(
        theme: buildLightTheme(),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        builder: (context, page) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(1.8)),
          child: ColoredBox(color: Colors.white, child: page!),
        ),
        home: const PatientSyncConflictsPage(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    for (final name in ['Outfit', 'Ahem', 'Roboto']) {
      await (FontLoader(
        name,
      )..addFont(rootBundle.load('assets/fonts/Outfit.ttf'))).load();
    }
  });

  const server = Key('choose-server-version');
  const device = Key('choose-device-version');
  const confirm = Key('confirm-patient-conflict');

  testWidgets('compare both versions, cancel without writing, then confirm', (
    tester,
  ) async {
    final records = _Records([_copy()]);
    await _mount(tester, records);
    expect(
      find.textContaining('On-device demo lane', findRichText: true),
      findsOneWidget,
    );
    expect(
      find.textContaining('Server demo lane', findRichText: true),
      findsOneWidget,
    );
    await tester.ensureVisible(find.byKey(device));
    await tester.tap(find.byKey(device));
    await tester.pumpAndSettle();
    expect(records.calls, isEmpty);
    expect(find.textContaining('Replace the server’s version'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(records.calls, isEmpty);
    await tester.ensureVisible(find.byKey(server));
    await tester.tap(find.byKey(server));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('offline edits will be discarded'),
      findsOneWidget,
    );
    expect(records.calls, isEmpty);
    await tester.tap(find.byKey(confirm));
    await tester.pumpAndSettle();
    expect(records.calls, [(1, PatientConflictVersion.server)]);
    expect(find.text('No sync conflicts'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('wrong-record snapshot offers no destructive choices', (
    tester,
  ) async {
    final records = _Records([_copy(serverId: 82)]);
    await _mount(tester, records);
    expect(find.textContaining('Neither version was replaced'), findsOneWidget);
    expect(find.byKey(server), findsNothing);
    expect(find.byKey(device), findsNothing);
    expect(records.calls, isEmpty);
  });

  testWidgets('failed confirmed action leaves both comparisons available', (
    tester,
  ) async {
    final records = _Records([_copy()])..fail = true;
    await _mount(tester, records);
    await tester.ensureVisible(find.byKey(device));
    await tester.tap(find.byKey(device));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(confirm));
    await tester.pumpAndSettle();
    expect(records.calls, [(1, PatientConflictVersion.device)]);
    expect(find.textContaining('Could not finish'), findsOneWidget);
    expect(find.textContaining('private transport'), findsNothing);
    expect(find.byKey(device), findsOneWidget);
  });
}
