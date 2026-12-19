import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/app/app_theme.dart';
import 'package:frontend/localization/app_localizations.dart';
import 'package:frontend/navigation/account_drawer.dart';
import 'package:frontend/navigation/main_navigation.dart';
import 'package:frontend/patient/family_model.dart';
import 'package:frontend/patient/patient_detail_page.dart';
import 'package:frontend/patient/patient_model.dart';
import 'package:frontend/patient/patients_list_page.dart';
import 'package:frontend/providers/family_provider.dart';
import 'package:frontend/providers/login_provider.dart';
import 'package:frontend/providers/patient_provider.dart';
import 'package:frontend/screens/medical_vision/medical_vision_api.dart';
import 'package:frontend/services/auth_service.dart';
import 'package:frontend/services/patient_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Auth extends Fake implements AuthService {}

class _Login extends LoginNotifier {
  _Login() : super(_Auth());
  int calls = 0;
  bool fail = false;
  Completer<void>? pending;

  @override
  Future<String?> getValidToken() async => 'fixture';

  @override
  Future<void> logout() async {
    calls++;
    if (fail) throw StateError('private details');
    await pending?.future;
  }
}

Patient _record(int id, String name, {String gender = 'Female'}) => Patient(
  id: id,
  uuid: 'sample-$id',
  name: name,
  gender: gender,
  age: 32,
  dateOfBirth: '1994-03-12',
  phoneNumber: '00000000$id',
  address: '12 Demo Lane, Sample Ward',
  description: 'Training example only.',
  diseases: id == 31
      ? {'bp': true, 'asthma': true, 'diabetes': true, 'kidney': false}
      : {},
);

class _Patients extends Fake implements PatientService {
  @override
  Future<List<FamilyRecord>> getFamilies(String token) async => [];
  @override
  Future<PatientRoster> getPatients(String token) async => PatientRoster([
    _record(31, 'Meera Joshi'),
    _record(30, 'Aarav Joshi', gender: 'Male'),
    _record(29, 'Aditi Rao'),
    for (int i = 28; i >= 10; i--) _record(i, 'Sample record $i'),
  ]);
}

const _scan = PatientDocHighlight(
  id: 1,
  processingStatus: 'COMPLETED',
  createdAt: '2026-10-18T10:10:00',
  aiSummary:
      'Synthetic training example. This long description must not be cut off when reading the patient’s record with large text enabled.',
  medicineNames: [],
  abnormalLabs: [
    LabHighlight(
      testName: 'Long example lab field name',
      value: '23',
      unit: 'sample units',
      severity: 'HIGH',
    ),
  ],
);

Future<_Login> _open(
  WidgetTester t, {
  Widget home = const MainNavigation(initialIndex: 2),
  Size size = const Size(390, 844),
  double scale = 1,
  Locale locale = const Locale('en'),
  bool dark = false,
  Future<List<PatientDocHighlight>> Function(int)? load,
}) async {
  SharedPreferences.setMockInitialValues({});
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = size;
  addTearDown(t.view.resetDevicePixelRatio);
  addTearDown(t.view.resetPhysicalSize);
  final login = _Login();
  final patients = _Patients();
  await t.pumpWidget(
    ProviderScope(
      overrides: [
        loginProvider.overrideWith((_) => login),
        familyPatientServiceProvider.overrideWithValue(patients),
        patientServiceProvider.overrideWithValue(patients),
        patientMedicalDocsProvider.overrideWith(
          (ref, id) async => load == null ? [_scan, _scan] : await load(id),
        ),
      ],
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        locale: locale,
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        theme: dark ? buildDarkTheme() : buildLightTheme(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        routes: {
          '/login': (_) => const Scaffold(body: Text('Signed out')),
          '/medical-vision': (ctx) => Scaffold(
            body: Text('Linked to ${ModalRoute.of(ctx)!.settings.arguments}'),
          ),
        },
        home: home,
      ),
    ),
  );
  await t.pumpAndSettle();
  return login;
}

Future<void> _tap(WidgetTester t, String key) async {
  final button = find.byKey(Key(key));
  await t.ensureVisible(button);
  await t.pumpAndSettle();
  await t.tap(button);
  await t.pumpAndSettle();
}

void main() {
  testWidgets(
    'opening and cancelling the menu never log out; repeated taps submit once',
    (t) async {
      final login = await _open(t);
      await _tap(t, 'open-account-menu');
      expect(find.byType(Drawer), findsOneWidget);
      expect(
        t.getSize(find.byKey(const Key('drawer-logout'))).height,
        greaterThanOrEqualTo(48),
      );
      await _tap(t, 'drawer-logout');
      expect(find.text('Log out of AshaSathi?'), findsOneWidget);
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      expect(login.calls, 0);
      await _tap(t, 'drawer-logout');
      login.pending = Completer<void>();
      final submit = find.byKey(const Key('confirm-logout'));
      await t.tap(submit);
      await t.tap(submit);
      await t.pump();
      expect(login.calls, 1);
      login.pending!.complete();
      await t.pumpAndSettle();
      expect(find.text('Signed out'), findsOneWidget);
      expect(find.byType(MainNavigation, skipOffstage: false), findsNothing);
    },
  );

  testWidgets(
    'failed logout stays on screen without disclosing the exception',
    (t) async {
      final login = await _open(t, dark: true);
      login.fail = true;
      await _tap(t, 'open-account-menu');
      await _tap(t, 'drawer-logout');
      await _tap(t, 'confirm-logout');
      expect(find.text('Could not log out. Please try again.'), findsOneWidget);
      expect(find.textContaining('private'), findsNothing);
      expect(find.text('Signed out'), findsNothing);
      login.fail = false;
      await _tap(t, 'confirm-logout');
      expect(find.text('Signed out'), findsOneWidget);
    },
  );

  testWidgets(
    'menu opens directory, pinned search finds a patient, Back preserves query',
    (t) async {
      await _open(t);
      await _tap(t, 'open-account-menu');
      await _tap(t, 'drawer-patients');
      expect(find.byType(PatientsListPage), findsOneWidget);
      expect(find.text('Hypertension'), findsOneWidget);
      expect(find.text('+1'), findsOneWidget);
      await t.drag(find.byType(CustomScrollView), const Offset(0, -650));
      await t.pumpAndSettle();
      final field = find.byType(TextField);
      expect(field.hitTestable(), findsOneWidget);
      await t.enterText(field, 'Meera');
      await t.testTextInput.receiveAction(TextInputAction.search);
      await t.pumpAndSettle();
      expect(find.text('Records (1)'), findsOneWidget);
      await _tap(t, 'sample-31');
      expect(find.byType(PatientDetailPage), findsOneWidget);
      expect(find.text('Diabetes'), findsOneWidget);
      expect(find.text('Kidney'), findsNothing);
      await t.pageBack();
      await t.pumpAndSettle();
      expect(find.text('Meera'), findsOneWidget);
      await t.pageBack();
      await t.pumpAndSettle();
      expect(find.text('No family registered yet'), findsOneWidget);
    },
  );

  testWidgets(
    'compact dark record wraps fields, long labs and notes; cancel leaves record intact',
    (t) async {
      final patient = _record(
        31,
        'Long synthetic name that wraps across several lines',
        gender: 'F',
      );
      await _open(
        t,
        home: PatientDetailPage(patient: patient),
        size: const Size(320, 540),
        dark: true,
        scale: 1.65,
      );
      expect(t.takeException(), isNull);
      expect(t.widget<Text>(find.text(patient.address)).maxLines, isNull);
      expect(t.widget<Text>(find.text(_scan.aiSummary!)).maxLines, isNull);
      expect(find.textContaining('Long example lab'), findsOneWidget);
      await t.tap(find.byTooltip('Edit Patient'));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      await t.ensureVisible(find.text('Cancel'));
      await t.pumpAndSettle();
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      await t.ensureVisible(find.text('Delete Patient'));
      await t.pumpAndSettle();
      await t.tap(find.text('Delete Patient'));
      await t.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      expect(find.text(patient.name), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'scan retry and scanner both reference this record, not an unlinked patient',
    (t) async {
      final reads = <int>[];
      await _open(
        t,
        home: PatientDetailPage(patient: _record(31, 'Meera Joshi')),
        load: (id) async {
          reads.add(id);
          if (reads.length == 1) throw StateError('private details');
          return [];
        },
      );
      expect(find.textContaining('private'), findsNothing);
      await t.ensureVisible(find.text('Retry'));
      await t.pumpAndSettle();
      await t.tap(find.text('Retry'));
      await t.pumpAndSettle();
      expect(reads, [31, 31]);
      expect(find.text('No completed scans to display.'), findsOneWidget);
      await t.ensureVisible(find.text('Scan medical document'));
      await t.pumpAndSettle();
      await t.tap(find.text('Scan medical document'));
      await t.pumpAndSettle();
      expect(find.text('Linked to 31'), findsOneWidget);
    },
  );

  testWidgets(
    'record actions meet Android accessibility target and label guidelines',
    (t) async {
      await _open(
        t,
        home: PatientDetailPage(patient: _record(31, 'Synthetic example')),
      );
      await expectLater(t, meetsGuideline(androidTapTargetGuideline));
      await expectLater(t, meetsGuideline(labeledTapTargetGuideline));
      await t.ensureVisible(find.text('Delete Patient'));
      await t.pumpAndSettle();
      expect(find.textContaining('HIGH · Long example'), findsOneWidget);
      await expectLater(t, meetsGuideline(androidTapTargetGuideline));
      await expectLater(t, meetsGuideline(labeledTapTargetGuideline));
    },
  );

  testWidgets(
    'short Marathi drawer scrolls to logout and cancel leaves the session intact',
    (t) async {
      const locale = Locale('mr');
      final login = await _open(
        t,
        home: Scaffold(
          drawer: AccountDrawer(currentIndex: 0, onSelectTab: (_) {}),
          appBar: AppBar(),
        ),
        size: const Size(568, 300),
        scale: 1.3,
        locale: locale,
      );
      t.state<ScaffoldState>(find.byType(Scaffold)).openDrawer();
      await t.pumpAndSettle();
      await t.drag(find.byType(CustomScrollView), const Offset(0, -360));
      await t.pumpAndSettle();
      await _tap(t, 'drawer-logout');
      final cancel = find.text(AppLocalizations(locale).tr('common.cancel'));
      await t.tap(cancel);
      await t.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(login.calls, 0);
      expect(t.takeException(), isNull);
    },
  );

  for (final locale in AppLocalizations.supportedLocales) {
    testWidgets('detail fits compact landscape at 1.3x in $locale', (t) async {
      await _open(
        t,
        home: PatientDetailPage(patient: _record(31, 'Meera Joshi')),
        size: const Size(568, 300),
        scale: 1.3,
        locale: locale,
      );
      final delete = find.text(AppLocalizations(locale).tr('patient.delete'));
      await t.ensureVisible(delete);
      await t.pumpAndSettle();
      expect(delete.hitTestable(), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }
}
