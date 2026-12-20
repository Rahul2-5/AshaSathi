import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/app_config.dart';

/// Account proof is accepted only from the app API's successful sign-in
/// response. Never derive it from patient/family data or unsigned JWT claims.
class DraftSessionProvenance {
  static const _blocked = '!';
  static final _revokedSessions = <String>{};
  static String _digest(String value) =>
      sha256.convert(utf8.encode(value)).toString();
  static String _origin(String? apiOrigin) =>
      Uri.parse(apiOrigin ?? AppConfig.apiBaseUrl).origin;

  // Version 2 scopes the exact token to the actual server environment. Old
  // token-only cache markers remain on disk but are not a v2 proof.
  static String? scopeId(String? token, {String? apiOrigin}) =>
      token == null || token.isEmpty
      ? null
      : _digest('${_origin(apiOrigin)}\u0000$token');

  static String patientKey(String uuid) => 'patient:$uuid';
  static String patientDeletionKey(String uuid) => 'patient-delete:$uuid';
  static String familyKey(int localId, {String? requestId}) =>
      requestId == null ? 'family:$localId' : 'family:$localId:$requestId';
  static String _key(String row) => 'ashasathi_offline_owner_2_${_digest(row)}';
  static String _legacyKey(String row) =>
      'ashasathi_offline_owner_1_${_digest(row)}';
  static String _accountKey(String session) => 'draft_account_v2.$session';

  static Future<void> rememberVerifiedAccount(
    String token,
    Object? userId, {
    required String verifiedOrigin,
    String? apiOrigin,
  }) async {
    final origin = _origin(apiOrigin);
    if (Uri.parse(verifiedOrigin).origin != origin) return;
    final session = scopeId(token, apiOrigin: origin);
    final raw = userId?.toString() ?? '';
    if (session == null || !RegExp(r'^[1-9][0-9]*$').hasMatch(raw)) return;
    final account = _digest('$origin\u0000$raw');

    final prefs = await SharedPreferences.getInstance();
    final key = _accountKey(session);
    final previous = prefs.getString(key);
    if (previous != null && previous != account) {
      await reject(token, apiOrigin: origin);
      return;
    }
    await prefs.setString(key, account);
  }

  static Future<bool> isRejected(String token, {String? apiOrigin}) async {
    final session = scopeId(token, apiOrigin: apiOrigin);
    if (session == null || _revokedSessions.contains(session)) return true;
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString(_accountKey(session)) == _blocked;
    } catch (_) {
      return true;
    }
  }

  static Future<void> reject(String token, {String? apiOrigin}) async {
    final session = scopeId(token, apiOrigin: apiOrigin);
    if (session == null) return;
    _revokedSessions.add(session);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_accountKey(session), _blocked);
  }

  static Future<bool> owns(
    String token,
    String row, {
    bool allowAccountRecovery = true,
    String? apiOrigin,
  }) async {
    final session = scopeId(token, apiOrigin: apiOrigin);
    if (session == null || _revokedSessions.contains(session)) return false;
    try {
      final prefs = await SharedPreferences.getInstance();
      final account = prefs.getString(_accountKey(session));
      if (account == _blocked) return false;
      final proof = prefs.getStringList(_key(row));
      return proof != null &&
          proof.isNotEmpty &&
          (proof.first == session ||
              (allowAccountRecovery &&
                  !row.startsWith('patient-delete:') &&
                  account != null &&
                  proof.length == 2 &&
                  proof[1] == account));
    } catch (_) {
      return false;
    }
  }

  static Future<bool> record(
    String token,
    String row, {
    bool replace = false,
    String? apiOrigin,
  }) async {
    final session = scopeId(token, apiOrigin: apiOrigin);
    if (session == null || _revokedSessions.contains(session)) return false;
    try {
      final prefs = await SharedPreferences.getInstance();
      final account = prefs.getString(_accountKey(session));
      if (account == _blocked) return false;
      final key = _key(row);
      final previous = prefs.getStringList(key);
      if (!replace) {
        if (previous == null && prefs.containsKey(_legacyKey(row))) {
          return false;
        }
        if (previous != null && !await owns(token, row, apiOrigin: apiOrigin)) {
          return false;
        }
      }
      final proof = [session, if (account != null) account];
      return await prefs.setStringList(key, proof);
    } catch (_) {
      return false;
    }
  }
}
