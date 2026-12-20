import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/config/app_config.dart';

void main() {
  test(
    'default Flutter tests use loopback QA for every API and Google auth',
    () {
      AppConfig.validate();
      expect(AppConfig.apiBaseUrl, 'http://127.0.0.1:8080');
      expect(AppConfig.authBaseUrl, 'http://127.0.0.1:8080/api/auth');
      expect(AppConfig.patientsBaseUrl, 'http://127.0.0.1:8080/api/patients');
      expect(AppConfig.tasksBaseUrl, 'http://127.0.0.1:8080/api/tasks');
      expect(AppConfig.googleAuthBaseUrl, AppConfig.apiBaseUrl);
      expect(AppConfig.usesProductionGoogleAuth, isFalse);
      expect(AppConfig.googleWebClientId, isEmpty);
    },
  );

  test(
    'explicit QA origin is shared by API and OAuth, even for release QA',
    () {
      const qa = 'https://qa.example.invalid';
      for (final release in [false, true]) {
        expect(
          AppConfig.resolveOrigins(releaseBuild: release, apiOverride: '$qa/'),
          (api: qa, google: qa),
        );
      }
    },
  );

  test('existing production origin is retained only by default in release', () {
    final live = AppConfig.productionApiBaseUrl;
    expect(AppConfig.resolveOrigins(releaseBuild: true), (
      api: live,
      google: live,
    ));
    expect(
      () => AppConfig.resolveOrigins(releaseBuild: false, apiOverride: live),
      throwsStateError,
    );
    expect(
      () => AppConfig.resolveOrigins(releaseBuild: false, googleOverride: live),
      throwsStateError,
    );
  });

  test('release QA and production OAuth cannot be mixed', () {
    expect(
      () => AppConfig.resolveOrigins(
        releaseBuild: true,
        apiOverride: 'https://qa.example.invalid',
        googleOverride: AppConfig.productionApiBaseUrl,
      ),
      throwsStateError,
    );
  });

  test('local cleartext is limited to development loopback', () {
    const emulator = 'http://10.0.2.2:8080';
    expect(
      AppConfig.resolveOrigins(releaseBuild: false, apiOverride: emulator).api,
      emulator,
    );
    for (final origin in [
      'http://qa.example.invalid',
      'https://qa.example.invalid/api',
      'https://username:password@qa.example.invalid',
      'https://qa.example.invalid/#fragment',
    ]) {
      expect(
        () =>
            AppConfig.resolveOrigins(releaseBuild: false, apiOverride: origin),
        throwsStateError,
      );
    }
    expect(
      () => AppConfig.resolveOrigins(releaseBuild: true, apiOverride: emulator),
      throwsStateError,
    );
  });
}
