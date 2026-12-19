import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Queue rows without a verified writer session remain on disk, but never
/// get uploaded or rebound to the next account that signs into this device.
class DraftSessionProvenance {
  static String? scopeId(String? token) => token == null || token.isEmpty
      ? null
      : sha256.convert(utf8.encode(token)).toString();

  static String patientKey(String uuid) => 'patient:$uuid';
  static String familyKey(int localId) => 'family:$localId';
  static String _key(String row) =>
      'ashasathi_offline_owner_1_${sha256.convert(utf8.encode(row))}';

  static Future<bool> owns(String token, String row) async {
    final scope = scopeId(token);
    if (scope == null) return false;
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString(_key(row)) == scope;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> record(
    String token,
    String row, {
    bool replace = false,
  }) async {
    final scope = scopeId(token);
    if (scope == null) return false;
    try {
      final prefs = await SharedPreferences.getInstance();
      final key = _key(row);
      final previous = prefs.getString(key);
      if (previous != null && previous != scope && !replace) return false;
      return await prefs.setString(key, scope);
    } catch (_) {
      return false;
    }
  }
}
