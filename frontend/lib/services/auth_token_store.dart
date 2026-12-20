import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/app_config.dart';

/// A token is usable only in the exact API and sign-in environment where
/// it was saved. This is local storage isolation, not server authorization.
class AuthTokenStore {
  AuthTokenStore({required String apiOrigin, required String googleOrigin})
    : _key =
          'auth_token_v2_${sha256.convert(utf8.encode(jsonEncode([apiOrigin, googleOrigin])))}',
      _ownsLegacySlot =
          apiOrigin == AppConfig.productionApiBaseUrl &&
          googleOrigin == AppConfig.productionApiBaseUrl;

  factory AuthTokenStore.current() => AuthTokenStore(
    apiOrigin: AppConfig.apiBaseUrl,
    googleOrigin: AppConfig.googleAuthBaseUrl,
  );

  static const _legacyKey = 'auth_token';
  static const _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );

  final String _key;
  // Unscoped tokens predate the QA default. Keep compatibility for the
  // original production environment only; QA never reads the legacy slot.
  final bool _ownsLegacySlot;

  Future<void> write(String token) async {
    await _storage.write(key: _key, value: token);
    if (_ownsLegacySlot) await _clearLegacy();
  }

  Future<String?> read() async {
    final token = await _storage.read(key: _key);
    if (token != null || !_ownsLegacySlot) return token;

    final secureLegacy = await _storage.read(key: _legacyKey);
    final prefs = await SharedPreferences.getInstance();
    final legacy = secureLegacy?.isNotEmpty == true
        ? secureLegacy
        : prefs.getString(_legacyKey);
    if (legacy == null || legacy.isEmpty) return null;

    // Only clear the legacy slot after the scoped secure write succeeds.
    await write(legacy);
    return legacy;
  }

  Future<void> clear() async {
    await _storage.delete(key: _key);
    if (_ownsLegacySlot) await _clearLegacy();
  }

  Future<void> _clearLegacy() async {
    await _storage.delete(key: _legacyKey);
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_legacyKey);
  }
}
