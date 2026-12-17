import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/app/app_theme.dart';
import 'package:frontend/auth/login_page.dart';
import 'package:frontend/auth/signup_page.dart';
import 'package:frontend/constants/app_colors.dart';
import 'package:frontend/localization/app_localizations.dart';
import 'package:frontend/patient/add_patient_page_new.dart';
import 'package:frontend/providers/add_patient_provider.dart';
import 'package:frontend/screens/medical_vision/medical_document_screen.dart';
import 'package:frontend/widgets/glass_widgets.dart';

Widget _app(Widget child, {Locale locale = const Locale('en')}) {
  return MaterialApp(
    theme: buildLightTheme(),
    locale: locale,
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
      ).copyWith(textScaler: const TextScaler.linear(2)),
      child: page!,
    ),
    home: child,
  );
}

void _compact(WidgetTester tester) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(320, 844);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

void _centered(
  WidgetTester tester, {
  required Finder control,
  required Finder content,
}) {
  final rect = tester.getRect(control);
  final group = tester.getRect(content);
  expect(rect.contains(group.topLeft), isTrue);
  expect(rect.inflate(.5).contains(group.bottomRight), isTrue);
  expect(group.center.dx, closeTo(rect.center.dx, .5));
  expect(group.center.dy, closeTo(rect.center.dy, .5));
  expect(rect.height, greaterThanOrEqualTo(44));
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

  test('white primary labels keep contrast across the gradient and shine', () {
    for (var sample = 0; sample <= 20; sample++) {
      final stop = Color.lerp(
        AppColors.primaryActionGradient.first,
        AppColors.primaryActionGradient.last,
        sample / 20,
      )!;
      final brightest = Color.alphaBlend(
        Colors.white.withValues(alpha: .08),
        stop,
      );
      final contrast = 1.05 / (brightest.computeLuminance() + .05);
      expect(contrast, greaterThanOrEqualTo(4.5));
    }
  });

  testWidgets('a long glass label wraps and stays centered with its icon', (
    tester,
  ) async {
    _compact(tester);
    const text = 'Confirm and save all patient details';
    var calls = 0;
    await tester.pumpWidget(
      _app(
        Scaffold(
          body: Center(
            child: SizedBox(
              width: 144,
              child: GlassButton(
                icon: Icons.check_rounded,
                label: text,
                onPressed: () => calls++,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    final label = find.text(text);
    final child = find.ancestor(of: label, matching: find.byType(Row)).first;
    _centered(tester, control: find.byType(GlassButton), content: child);
    final paragraph = tester.renderObject<RenderParagraph>(label);
    expect(paragraph.didExceedMaxLines, isFalse);
    expect(tester.getSize(label).height, greaterThan(68));
    await tester.tap(label);
    expect(calls, 1);
    expect(tester.takeException(), isNull);
  });

  for (final (name, view, footer) in [
    ('login', const LoginView(), 'auth.createAccount'),
    ('signup', const SignUpView(), 'auth.alreadyHaveAccount'),
  ]) {
    testWidgets('$name actions fit 320px at 200% in Bengali', (tester) async {
      _compact(tester);
      await tester.pumpWidget(
        ProviderScope(child: _app(view, locale: const Locale('bn'))),
      );
      await tester.pump(const Duration(milliseconds: 800));
      final l10n = AppLocalizations.of(
        tester.element(find.byType(view.runtimeType)),
      );
      final action = find.text(l10n.tr(footer));
      await tester.ensureVisible(action);
      await tester.pump(const Duration(milliseconds: 300));
      expect(action.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      final google = find.text(l10n.tr('auth.google'));
      await tester.ensureVisible(google);
      final button = find
          .ancestor(of: google, matching: find.byType(OutlinedButton))
          .first;
      _centered(
        tester,
        control: button,
        content: find.ancestor(of: google, matching: find.byType(Row)).first,
      );
    });
  }

  testWidgets('registration Back and Save align when Bengali Save wraps', (
    tester,
  ) async {
    _compact(tester);
    final scope = ProviderContainer();
    addTearDown(scope.dispose);
    final form = scope.read(addPatientFormProvider.notifier);
    form.updateFamilyInfo(
      headOfFamily: 'Demo Head',
      numberOfMembers: '1',
      familyAddress: 'Example Lane',
    );
    form.updatePatient(patientName: 'Sample User', gender: 'Female', age: '32');
    form.goToStep(3);
    const view = AddPatientPageNew();
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: scope,
        child: _app(view, locale: const Locale('bn')),
      ),
    );
    await tester.pump();
    final l10n = AppLocalizations.of(
      tester.element(find.byType(AddPatientPageNew)),
    );
    final save = find.text(l10n.tr('patient.saveData'));
    final back = find.text(l10n.tr('common.back'));
    final primary = find
        .ancestor(of: save, matching: find.byType(GlassButton))
        .first;
    final secondary = find
        .ancestor(of: back, matching: find.byType(ElevatedButton))
        .first;
    final primaryRect = tester.getRect(primary);
    final secondaryRect = tester.getRect(secondary);
    expect(primaryRect.top, closeTo(secondaryRect.top, .5));
    expect(primaryRect.bottom, closeTo(secondaryRect.bottom, .5));
    for (final (button, label) in [(primary, save), (secondary, back)]) {
      _centered(
        tester,
        control: button,
        content: find.ancestor(of: label, matching: find.byType(Row)).first,
      );
      expect(
        tester.renderObject<RenderParagraph>(label).didExceedMaxLines,
        isFalse,
      );
    }
    await tester.tap(back);
    await tester.pump();
    expect(scope.read(addPatientFormProvider).step, 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('compact scanner gallery and camera labels stay aligned', (
    tester,
  ) async {
    _compact(tester);
    await tester.pumpWidget(
      ProviderScope(child: _app(const MedicalDocumentScreen())),
    );
    await tester.pump(const Duration(milliseconds: 400));
    final gallery = find.text('Gallery');
    final camera = find.text('Camera');
    final controls = [
      for (final label in [gallery, camera])
        find.ancestor(of: label, matching: find.byType(InkWell)).first,
    ];
    expect(
      tester.getSize(controls[0]).height,
      tester.getSize(controls[1]).height,
    );
    for (final (button, label) in [
      (controls[0], gallery),
      (controls[1], camera),
    ]) {
      _centered(
        tester,
        control: button,
        content: find.ancestor(of: label, matching: find.byType(Row)).first,
      );
    }
    expect(tester.takeException(), isNull);
  });
}
