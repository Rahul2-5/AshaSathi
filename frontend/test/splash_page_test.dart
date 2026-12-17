import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/localization/app_localizations.dart';
import 'package:frontend/providers/login_provider.dart';
import 'package:frontend/services/auth_service.dart';
import 'package:frontend/splash/splash_page.dart';

class _Auth extends Fake implements AuthService {}

class _Login extends LoginNotifier {
  _Login() : super(_Auth());

  final initialized = Completer<void>();
  final token = Completer<String?>();
  int checks = 0;

  @override
  Future<void> initializeAuth() => initialized.future;

  @override
  Future<String?> getValidToken() {
    checks++;
    return token.future;
  }
}

Widget _start(_Login login, {bool reduceMotion = false}) => ProviderScope(
  overrides: [loginProvider.overrideWith((ref) => login)],
  child: MaterialApp(
    theme: reduceMotion ? ThemeData.dark() : ThemeData.light(),
    locale: const Locale('hi'),
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: const [
      AppLocalizations.delegate,
      ...GlobalMaterialLocalizations.delegates,
    ],
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(
        disableAnimations: reduceMotion,
        textScaler: const TextScaler.linear(2),
      ),
      child: child!,
    ),
    routes: {
      '/main': (_) => const Text('Home'),
      '/login': (_) => const Text('Sign in'),
    },
    home: const SplashPage(),
  ),
);

void main() {
  for (final authenticated in [true, false]) {
    final destination = authenticated ? 'Home' : 'Sign in';
    testWidgets(
      'waits for validation, then replaces splash with $destination immediately',
      (tester) async {
        final login = _Login();
        await tester.pumpWidget(_start(login));
        await tester.pump();
        expect(login.checks, 0);

        login.initialized.complete();
        await tester.pump();
        expect(login.checks, 1);
        expect(find.byType(SplashPage), findsOneWidget);

        login.token.complete(authenticated ? 'fixture' : null);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 16));
        expect(find.text(destination), findsOneWidget);
        await tester.pumpAndSettle();
        expect(find.byType(SplashPage), findsNothing);
        expect(
          Navigator.canPop(tester.element(find.text(destination))),
          isFalse,
        );
      },
    );
  }

  testWidgets(
    'localized splash stays still and fits a short display with reduced motion',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(640, 270);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final login = _Login();
      await tester.pumpWidget(_start(login, reduceMotion: true));
      await tester.pump();
      await tester.pump();
      expect(find.bySemanticsLabel('आशासाथी'), findsOneWidget);
      expect(tester.takeException(), isNull);
      expect(tester.binding.transientCallbackCount, 0);

      tester.view.physicalSize = const Size(320, 560);
      await tester.pump();
      expect(find.bySemanticsLabel('आशासाथी'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      login.initialized.complete();
      await tester.pump();
      expect(login.checks, 0);
      expect(tester.takeException(), isNull);
    },
  );
}
