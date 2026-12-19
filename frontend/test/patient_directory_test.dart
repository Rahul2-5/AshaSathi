import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/localization/app_localizations.dart';
import 'package:frontend/patient/patient_model.dart';
import 'package:frontend/patient/patients_list_page.dart';
import 'package:frontend/providers/login_provider.dart';
import 'package:frontend/providers/patient_provider.dart';
import 'package:frontend/services/auth_service.dart';
import 'package:frontend/services/patient_service.dart';

class _Auth extends Fake implements AuthService {}

class _Login extends LoginNotifier {
  _Login() : super(_Auth());

  @override
  Future<String?> getValidToken() async => 'fixture';
}

class _Service extends Fake implements PatientService {
  _Service(this.records);

  List<Patient> records;
  bool fail = false;
  int calls = 0;

  @override
  Future<PatientRoster> getPatients(String token) async {
    calls++;
    if (fail) throw StateError('private server details');
    return PatientRoster(records);
  }
}

Patient _patient(int id, String name, String gender, int age, {int? updated}) =>
    Patient(
      id: id,
      uuid: 'record-$id',
      name: name,
      gender: gender,
      age: age,
      phoneNumber: '00000$id',
      address: '',
      dateOfBirth: '',
      updatedAt: updated,
    );

final _fixtures = [
  _patient(7, 'Zara', 'F', 18),
  _patient(8, 'Aarav', 'Male', 35),
  _patient(9, 'Sam', 'Other', 36),
];

ProviderContainer _container(_Service service) {
  final scope = ProviderContainer(
    overrides: [
      patientServiceProvider.overrideWithValue(service),
      loginProvider.overrideWith((ref) => _Login()),
    ],
  );
  addTearDown(scope.dispose);
  return scope;
}

Future<ProviderContainer> _open(
  WidgetTester tester,
  _Service service, {
  double width = 390,
  double height = 820,
  double scale = 1,
  Brightness brightness = Brightness.light,
  Locale locale = const Locale('en'),
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, height);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  final scope = _container(service);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: scope,
      child: MaterialApp(
        locale: locale,
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        theme: ThemeData(
          colorSchemeSeed: const Color(0xff14a7a0),
          brightness: brightness,
          fontFamily: 'Outfit',
        ),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: const PatientsListPage(),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return scope;
}

class _CountedPatient extends Patient {
  _CountedPatient(int number)
    : super(
        id: number,
        uuid: 'sample-$number',
        name: 'Example $number',
        gender: 'F',
        age: 30,
        phoneNumber: '',
        address: '',
        dateOfBirth: '',
      );

  int reads = 0;

  @override
  String get name {
    reads++;
    return super.name;
  }
}

void main() {
  group('Directory providers', () {
    test(
      'both optional filters clear independently, including at age boundaries',
      () async {
        final scope = _container(_Service(_fixtures));
        await scope.read(patientListProvider.notifier).loadPatients('fixture');
        final filter = scope.read(patientFilterProvider.notifier);
        List<String> names() => scope
            .read(searchedAndFilteredPatientsProvider)
            .map((p) => p.name)
            .toList();
        filter.updateSort('nameAZ');
        filter.updateAgeRange('18-35');
        filter.updateGender('female');
        expect(names(), ['Zara']);
        filter.updateGender(null);
        expect(names(), ['Aarav', 'Zara']);
        filter.updateAgeRange(null);
        expect(names(), ['Aarav', 'Sam', 'Zara']);
        filter.updateSort('oldest');
        expect(names(), ['Zara', 'Aarav', 'Sam']);
      },
    );

    test(
      'matches both IDs, case-insensitive names and phone numbers',
      () async {
        final scope = _container(_Service(_fixtures));
        await scope.read(patientListProvider.notifier).loadPatients('fixture');
        for (final term in [' ReCoRd-7 ', 'zAra', '7', '000007']) {
          scope.read(patientSearchProvider.notifier).updateSearch(term);
          expect(scope.read(searchedAndFilteredPatientsProvider).single.id, 7);
        }
      },
    );

    test(
      'typing and filtering reuse sorted names; record mutations invalidate them',
      () async {
        final records = List.generate(2000, _CountedPatient.new);
        final scope = _container(_Service(records));
        await scope.read(patientListProvider.notifier).loadPatients('fixture');
        scope.read(patientFilterProvider.notifier).updateSort('nameAZ');
        final sub = scope.listen(
          searchedAndFilteredPatientsProvider,
          (_, _) {},
          fireImmediately: true,
        );
        addTearDown(sub.close);
        int reads() => records.fold<int>(0, (n, p) => n + p.reads);
        final initial = reads();
        expect(initial, greaterThan(0));
        for (final query in ['ex', 'example 1', 'example 1234']) {
          scope.read(patientSearchProvider.notifier).updateSearch(query);
          expect(sub.read(), isNotEmpty);
        }
        scope.read(patientFilterProvider.notifier).updateAgeRange('18-35');
        expect(sub.read().single.id, 1234);
        expect(
          reads(),
          initial,
          reason: 'Search must not normalize or sort names again.',
        );
        scope
            .read(patientListProvider.notifier)
            .removePatientByUuid('sample-1234');
        expect(sub.read(), isEmpty);
      },
    );

    test(
      'dashboard returns five latest by timestamp with ID fallback and stable ties',
      () async {
        final records = [
          for (int i = 0; i < 2000; i++) _patient(i, 'Example', 'F', 30),
          _patient(2000, 'First', 'M', 23, updated: 3000),
          _patient(2001, 'Second', 'M', 23, updated: 3000),
          _patient(2002, 'Third', 'F', 22, updated: 2999),
        ];
        final scope = _container(_Service(records));
        await scope.read(patientListProvider.notifier).loadPatients('fixture');
        expect(scope.read(recentPatientsProvider).map((p) => p.id), [
          2000,
          2001,
          2002,
          1999,
          1998,
        ]);
        expect(records.first.id, 0);
      },
    );
  });

  testWidgets('reset during debounce cannot restore the cleared query', (
    tester,
  ) async {
    final scope = await _open(tester, _Service(_fixtures));
    await tester.enterText(find.byType(TextField), 'Zara');
    await tester.pump();
    await tester.tap(find.byKey(const Key('reset-directory')));
    await tester.pump(const Duration(milliseconds: 350));
    expect(scope.read(patientSearchProvider), '');
    expect(find.text('Aarav'), findsOneWidget);
    expect(find.text('Records (3)'), findsOneWidget);
  });

  testWidgets(
    'select gender, age, sort, then remove restrictions independently',
    (tester) async {
      final scope = await _open(tester, _Service(_fixtures));
      Future<void> tap(String text) async {
        final menuItem = find.widgetWithText(
          CheckedPopupMenuItem<String>,
          text,
        );
        await tester.tap(
          menuItem.evaluate().isNotEmpty ? menuItem : find.text(text).last,
        );
        await tester.pumpAndSettle();
      }

      await tap('All genders');
      await tap('Female');
      expect(find.text('Sam'), findsNothing);
      await tap('Age: 18-35');
      await tap('Female');
      await tap('All genders');
      expect(find.text('Aarav'), findsOneWidget);
      expect(find.text('Sam'), findsNothing);
      await tap('Age: 18-35');
      await tap('Newest');
      await tap('Name (A-Z)');
      expect(
        scope.read(searchedAndFilteredPatientsProvider).first.name,
        'Aarav',
      );
      expect(find.text('Sam'), findsOneWidget);
    },
  );

  testWidgets(
    'no matches offer a reset and clear button preserves active filters',
    (tester) async {
      await _open(tester, _Service(_fixtures));
      await tester.tap(find.byType(FilterChip));
      await tester.enterText(find.byType(TextField), 'missing');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(find.text('No matching patients'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.close_rounded));
      await tester.pumpAndSettle();
      expect(find.text('Records (2)'), findsOneWidget);
      expect(find.text('Sam'), findsNothing);
    },
  );

  testWidgets(
    'failure does not show raw errors or a false empty state and supports retry',
    (tester) async {
      final service = _Service(_fixtures)..fail = true;
      await _open(tester, service);
      expect(find.textContaining('private'), findsNothing);
      expect(find.text('No patients found'), findsNothing);
      expect(find.text('Could not refresh patient records.'), findsOneWidget);
      service.fail = false;
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(service.calls, 2);
      expect(find.text('Zara'), findsOneWidget);
      service.fail = true;
      await tester.drag(find.byType(CustomScrollView), const Offset(0, 350));
      await tester.pumpAndSettle();
      expect(find.text('Retry'), findsOneWidget);
      expect(find.text('Zara'), findsOneWidget);
    },
  );

  testWidgets('empty list supports pull to refresh', (tester) async {
    final service = _Service([]);
    await _open(tester, service);
    expect(find.text('No patients found'), findsOneWidget);
    service.records = _fixtures;
    await tester.drag(find.byType(CustomScrollView), const Offset(0, 350));
    await tester.pumpAndSettle();
    expect(find.text('Records (3)'), findsOneWidget);
  });

  testWidgets(
    'narrow screen, keyboard, long names and enlarged text can still scroll',
    (tester) async {
      final service = _Service(
        List.generate(
          200,
          (i) => _patient(i, 'Very long sample record name $i', 'F', 35),
        ),
      );
      await _open(
        tester,
        service,
        width: 320,
        height: 540,
        scale: 1.6,
        brightness: Brightness.dark,
      );
      await tester.showKeyboard(find.byType(TextField));
      tester.view.viewInsets = const FakeViewPadding(bottom: 240);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('record-1')), findsNothing);
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -480));
      await tester.pumpAndSettle();
      expect(find.textContaining('Very long sample'), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );

  for (final locale in AppLocalizations.supportedLocales) {
    testWidgets('directory fits compact landscape in $locale', (tester) async {
      await _open(
        tester,
        _Service(_fixtures),
        width: 568,
        height: 300,
        scale: 1.3,
        locale: locale,
      );
      expect(tester.takeException(), isNull);
      await tester.scrollUntilVisible(
        find.text('Zara'),
        160,
        scrollable: find
            .descendant(
              of: find.byType(CustomScrollView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Zara'), findsOneWidget);
    });
  }
}
