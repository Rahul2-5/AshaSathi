class AppConfig {
  static const String productionApiBaseUrl =
      'https://ashasathi-backend-44448212683b.herokuapp.com';
  static const String localQaApiBaseUrl = 'http://127.0.0.1:8080';

  static const _productionGoogleWebClientId =
      '343345849482-6tepsl4rnfr2st7jlea7qh79q2j56no3.apps.googleusercontent.com';
  static const _isRelease = bool.fromEnvironment('dart.vm.product');
  static const _apiOverride = String.fromEnvironment('API_BASE_URL');
  static const _googleOverride = String.fromEnvironment('GOOGLE_AUTH_BASE_URL');
  static const _googleClientOverride = String.fromEnvironment(
    'GOOGLE_WEB_CLIENT_ID',
  );

  static final _origins = resolveOrigins(
    releaseBuild: _isRelease,
    apiOverride: _apiOverride,
    googleOverride: _googleOverride,
  );

  static String get apiBaseUrl => _origins.api;
  static String get googleAuthBaseUrl => _origins.google;

  /// Resolves the compile-time configuration without performing network I/O.
  static ({String api, String google}) resolveOrigins({
    required bool releaseBuild,
    String apiOverride = '',
    String googleOverride = '',
  }) {
    final api = _baseUrl(
      apiOverride,
      releaseBuild ? productionApiBaseUrl : localQaApiBaseUrl,
      'API_BASE_URL',
      releaseBuild: releaseBuild,
    );

    // Discovery and token exchange default to the selected backend, even in a
    // release build pointed explicitly at staging.
    final google = _baseUrl(
      googleOverride,
      api,
      'GOOGLE_AUTH_BASE_URL',
      releaseBuild: releaseBuild,
    );
    final productionHost = Uri.parse(productionApiBaseUrl).host;
    if ((Uri.parse(google).host == productionHost) !=
        (Uri.parse(api).host == productionHost)) {
      throw StateError(
        'The API and Google sign-in must both use QA or both use production.',
      );
    }
    return (api: api, google: google);
  }

  static bool get usesProductionGoogleAuth =>
      Uri.parse(googleAuthBaseUrl).host == Uri.parse(productionApiBaseUrl).host;

  static String get googleWebClientId => _googleClientOverride.trim().isNotEmpty
      ? _googleClientOverride.trim()
      : usesProductionGoogleAuth
      ? _productionGoogleWebClientId
      : '';

  static String get authBaseUrl => '$apiBaseUrl/api/auth';
  static String get patientsBaseUrl => '$apiBaseUrl/api/patients';
  static String get tasksBaseUrl => '$apiBaseUrl/api/tasks';

  static const String githubClientId = String.fromEnvironment(
    'GITHUB_CLIENT_ID',
  );

  /// Resolves both origins before the app can issue a request.
  static void validate() {
    // Access triggers lazy initializer validation for both URL definitions.
    if (apiBaseUrl.isEmpty || googleAuthBaseUrl.isEmpty) {
      throw StateError('API origin configuration is missing.');
    }
  }

  static String _baseUrl(
    String configured,
    String fallback,
    String name, {
    required bool releaseBuild,
  }) {
    final value = configured.trim().isEmpty ? fallback : configured.trim();
    final uri = Uri.tryParse(value);
    if (uri == null ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        (uri.path.isNotEmpty && uri.path != '/')) {
      throw StateError(
        '$name must be a bare API origin, without a path or credentials.',
      );
    }
    final loopback = const {'localhost', '127.0.0.1', '::1', '10.0.2.2'};
    if (uri.scheme != 'https' &&
        !(!releaseBuild &&
            uri.scheme == 'http' &&
            loopback.contains(uri.host))) {
      throw StateError(
        '$name must use HTTPS except for local QA in debug/profile.',
      );
    }
    final productionHost = Uri.parse(productionApiBaseUrl).host;
    if (!releaseBuild && uri.host == productionHost) {
      throw StateError(
        '$name cannot point to the live backend from debug/profile.',
      );
    }
    return uri.origin;
  }
}
