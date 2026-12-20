import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../config/app_config.dart';
import '../patient/family_model.dart';
import 'connectivity_service.dart';
import 'draft_session_provenance.dart';
import 'family_cache_service.dart';

/// A deletion is persisted before any HTTP request. Only a successful DELETE
/// hides the family. Its scoped acknowledgement also suppresses stale reads
/// that started before the DELETE finished.
class FamilyDeletionService {
  FamilyDeletionService({
    ConnectivityService? connectivity,
    FamilyCacheService? cache,
    String? baseUrl,
  }) : _connectivity = connectivity ?? ConnectivityService(),
       _cache = cache ?? FamilyCacheService(),
       _baseUrl = baseUrl ?? '${AppConfig.apiBaseUrl}/api/families';

  final ConnectivityService _connectivity;
  final FamilyCacheService _cache;
  final String _baseUrl;
  static final _requests = <String, Future<FamilyDeletionStatus>>{};
  static const _namespace = 'family_delete_v1.';

  static String _prefix(String scope) => '$_namespace$scope.';

  Future<Map<int, FamilyDeletionStatus>> statesFor(String token) async {
    final scope = DraftSessionProvenance.scopeId(token);
    if (scope == null) return {};
    final prefix = _prefix(scope);
    final prefs = await SharedPreferences.getInstance();
    return {
      for (final key in prefs.getKeys().where((key) => key.startsWith(prefix)))
        if (int.tryParse(key.substring(prefix.length)) case final id?
            when id > 0)
          if (FamilyDeletionStatus.values
                  .where((state) => state.name == prefs.getString(key))
                  .firstOrNull
              case final status?)
            id: status,
    };
  }

  Future<FamilyDeletionStatus> request({
    required int id,
    required String token,
    required bool Function() isSessionCurrent,
    void Function()? onQueued,
  }) async {
    final scope = DraftSessionProvenance.scopeId(token);
    if (id <= 0 || scope == null || !isSessionCurrent()) {
      return FamilyDeletionStatus.rejected;
    }
    final key = '${_prefix(scope)}$id';
    return _once(key, () async {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getString(key) == FamilyDeletionStatus.confirmed.name) {
        return FamilyDeletionStatus.confirmed;
      }
      // A scoped, server-populated cache row proves that this exact session
      // received the family ID. Do not adopt a foreign or unattributed record.
      final visible = await _cache.loadFamilies(scope: scope);
      if (!visible.any((family) => family.id == id) || !isSessionCurrent()) {
        return FamilyDeletionStatus.rejected;
      }
      if (!await prefs.setString(key, FamilyDeletionStatus.pending.name)) {
        throw StateError('Could not save the family deletion request.');
      }
      if (isSessionCurrent()) onQueued?.call();
      return _send(
        id: id,
        token: token,
        scope: scope,
        key: key,
        prefs: prefs,
        isSessionCurrent: isSessionCurrent,
      );
    });
  }

  Future<({bool changed, bool complete})> retryPending(
    String token, {
    required bool Function() isSessionCurrent,
  }) async {
    final scope = DraftSessionProvenance.scopeId(token);
    if (scope == null || !isSessionCurrent()) {
      return (changed: false, complete: true);
    }
    final pending = (await statesFor(token)).entries
        .where((entry) => entry.value == FamilyDeletionStatus.pending);
    if (pending.isEmpty) return (changed: false, complete: true);

    final prefs = await SharedPreferences.getInstance();
    var changed = false;
    var complete = true;
    for (final row in pending) {
      if (!isSessionCurrent()) break;
      final key = '${_prefix(scope)}${row.key}';
      final result = await _once(key, () async {
        if (prefs.getString(key) != FamilyDeletionStatus.pending.name) {
          return prefs.getString(key) == FamilyDeletionStatus.confirmed.name
              ? FamilyDeletionStatus.confirmed
              : FamilyDeletionStatus.rejected;
        }
        return _send(
          id: row.key,
          token: token,
          scope: scope,
          key: key,
          prefs: prefs,
          isSessionCurrent: isSessionCurrent,
        );
      });
      changed = changed || result != FamilyDeletionStatus.pending;
      complete = complete && result != FamilyDeletionStatus.pending;
    }
    return (changed: changed, complete: complete);
  }

  Future<FamilyDeletionStatus> _once(
    String key,
    Future<FamilyDeletionStatus> Function() action,
  ) => _requests.putIfAbsent(
    key,
    () => Future<FamilyDeletionStatus>.sync(action).whenComplete(() {
      _requests.remove(key);
    }),
  );

  Future<FamilyDeletionStatus> _send({
    required int id,
    required String token,
    required String scope,
    required String key,
    required SharedPreferences prefs,
    required bool Function() isSessionCurrent,
  }) async {
    try {
      // May have been acknowledged while this caller read the queue.
      if (prefs.getString(key) == FamilyDeletionStatus.confirmed.name) {
        return FamilyDeletionStatus.confirmed;
      }
      if (!isSessionCurrent() ||
          !await _connectivity.isOnline() ||
          !isSessionCurrent()) {
        return FamilyDeletionStatus.pending;
      }
      final response = await http
          .delete(
            Uri.parse('$_baseUrl/$id'),
            headers: {'Authorization': 'Bearer $token'},
          )
          .timeout(const Duration(seconds: 20));

      final code = response.statusCode;
      final result = switch (code) {
        200 || 204 => FamilyDeletionStatus.confirmed,
        >= 400 && < 500 when code != 401 && code != 408 && code != 429 =>
          FamilyDeletionStatus.rejected,
        _ => FamilyDeletionStatus.pending,
      };
      if (result == FamilyDeletionStatus.pending) return result;
      if (!await prefs.setString(key, result.name)) {
        return FamilyDeletionStatus.pending;
      }
      if (result == FamilyDeletionStatus.confirmed) {
        try {
          await _cache.removeFamilyById(id, scope: scope);
        } catch (_) {
          // The durable acknowledgement masks a stale cache row.
        }
      }
      return result;
    } catch (_) {
      return FamilyDeletionStatus.pending;
    }
  }
}
