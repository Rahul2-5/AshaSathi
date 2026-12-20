import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:frontend/config/app_config.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Associates a bearer session with the account confirmed by its own server.
/// Never infer an account from unsigned JWT claims or from local task content.
class TaskAccountScope {
  static const header = 'x-ashasathi-account-id';

  static String? accountHeader(Map<String, String> headers) => headers.entries
      .where((entry) => entry.key.toLowerCase() == header)
      .firstOrNull
      ?.value;
  static const _prefix = 'task_account_v1.';
  static const _denied = '!';

  static String _digest(String input) =>
      sha256.convert(utf8.encode(input)).toString();

  static String _namespace(String? tasksUrl) =>
      (tasksUrl ?? AppConfig.tasksBaseUrl).replaceFirst(RegExp(r'/+$'), '');

  static String _sessionKey(String token, String? tasksUrl) =>
      '$_prefix${_digest('${_namespace(tasksUrl)}\u0000$token')}';

  static Future<String?> forToken(String token, {String? tasksUrl}) async {
    if (token.isEmpty) return null;
    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.getString(_sessionKey(token, tasksUrl));
    return stored == _denied ? null : stored;
  }

  static Future<String?> remember(
    String token,
    Object? userId, {
    String? tasksUrl,
  }) async {
    if (token.isEmpty) return null;
    final raw = userId?.toString() ?? '';
    if (!RegExp(r'^[1-9][0-9]*$').hasMatch(raw)) return null;
    final scope = _digest('${_namespace(tasksUrl)}\u0000$raw');
    final prefs = await SharedPreferences.getInstance();
    final key = _sessionKey(token, tasksUrl);
    final existing = prefs.getString(key);
    if (existing != null && existing != scope) {
      // A rejected token or inconsistent server identity never adopts rows.
      await prefs.setString(key, _denied);
      return null;
    }
    return await prefs.setString(key, scope) ? scope : null;
  }

  static Future<void> reject(String token, {String? tasksUrl}) async {
    if (token.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_sessionKey(token, tasksUrl), _denied);
  }
}

class TaskSessionRequired implements Exception {
  const TaskSessionRequired();
  @override
  String toString() => 'Sign in online to access saved tasks.';
}
