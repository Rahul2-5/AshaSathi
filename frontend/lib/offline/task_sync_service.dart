import 'dart:convert';

import 'package:frontend/config/app_config.dart';
import 'package:http/http.dart' as http;

import '../task/task_workday.dart';
import 'connectivity_service.dart';
import 'sync_status_offline.dart';
import 'task_account_scope.dart';
import 'task_offline_dao.dart';
import 'task_offline_entity.dart';
import 'task_sync_contract.dart';

class TaskSyncService {
  TaskSyncService({
    String? baseUrl,
    ConnectivityService? connectivity,
    this.isCurrentSession,
  }) : baseUrl = baseUrl ?? AppConfig.tasksBaseUrl,
       _connectivity = connectivity ?? ConnectivityService();

  final String baseUrl;
  final ConnectivityService _connectivity;
  final bool Function(String)? isCurrentSession;
  static const _requestTimeout = Duration(seconds: 20);
  static final _runningScope = <String, Future<bool>>{};

  bool _active(String token) =>
      token.isNotEmpty && (isCurrentSession?.call(token) ?? true);

  Map<String, String> _headers(String token) => {
    'Content-Type': 'application/json',
    'Authorization': 'Bearer $token',
  };

  Future<bool> _denied(http.Response response, String token) async {
    if (response.statusCode != 401 && response.statusCode != 403) return false;
    await TaskAccountScope.reject(token, tasksUrl: baseUrl);
    return true;
  }

  Future<bool> sync(String token) async {
    if (!_active(token) || !await _connectivity.isOnline()) return false;
    final scope = await TaskAccountScope.forToken(token, tasksUrl: baseUrl);
    if (!_active(token) || scope == null) return false;

    // Serialize every writer for this account, including mutations arriving
    // during reconnect. A new edit gets its own pass rather than disappearing.
    final previous = _runningScope[scope];
    final operation = () async {
      if (previous != null) {
        try {
          await previous;
        } catch (_) {
          // The previous request could not complete; its rows remain queued.
        }
      }
      if (!_active(token) ||
          await TaskAccountScope.forToken(token, tasksUrl: baseUrl) != scope) {
        return false;
      }
      return _drain(token, scope);
    }();
    _runningScope[scope] = operation;
    try {
      return await operation;
    } finally {
      if (identical(_runningScope[scope], operation)) {
        _runningScope.remove(scope);
      }
    }
  }

  Future<bool> _supportsCreates(String token, String scope) async {
    try {
      final response = await http
          .get(Uri.parse('$baseUrl/today'), headers: _headers(token))
          .timeout(_requestTimeout);
      if (await _denied(response, token)) return false;
      final reported = TaskAccountScope.accountHeader(response.headers);
      if (reported != null &&
          await TaskAccountScope.remember(token, reported, tasksUrl: baseUrl) !=
              scope) {
        return false;
      }
      return response.statusCode == 200 &&
          TaskSyncContract.isSupported(response.headers);
    } catch (_) {
      return false;
    }
  }

  Future<bool> _drain(String token, String scope) async {
    final dao = TaskOfflineDao(scope);
    final headers = _headers(token);
    final attempted = <(int, int)>{};
    bool? createSupported;
    for (var pass = 0; pass < 4; pass++) {
      if (!_active(token)) return false;
      final queued = await dao.getQueuedChanges();
      if (queued.isEmpty) return true;
      var progressed = false;

      for (final item in queued) {
        if (!_active(token) ||
            await TaskAccountScope.forToken(token, tasksUrl: baseUrl) !=
                scope) {
          return false;
        }
        final localId = item.localId;
        if (localId == null ||
            item.syncStatus == SyncStatusOffline.conflict ||
            !attempted.add((localId, item.revision))) {
          continue;
        }

        try {
          if (item.serverId == null) {
            // A v8 create has no verifiable receipt. It may already exist
            // on an older server; leave it for explicit user review.
            if (item.clientRequestId == null) continue;
            createSupported ??= await _supportsCreates(token, scope);
            if (createSupported != true || !_active(token)) continue;
            final attempt = await dao.stageCreate(localId);
            if (attempt == null || !_active(token)) continue;
            final acknowledged = await _create(token, attempt, dao);
            progressed = acknowledged || progressed;
            // After a create, a newer edit/delete may use the same local
            // revision but now has a server ID and needs a different verb.
            if (acknowledged && attempt.revision != attempt.createRevision) {
              attempted.remove((localId, item.revision));
            }
          } else if (item.syncStatus == SyncStatusOffline.deleted) {
            final response = await http
                .delete(
                  Uri.parse('$baseUrl/${item.serverId}'),
                  headers: headers,
                )
                .timeout(_requestTimeout);
            if (await _denied(response, token)) return false;
            if (const [200, 204, 404].contains(response.statusCode)) {
              progressed =
                  await dao.acknowledgeDelete(
                    localId: localId,
                    expectedRevision: item.revision,
                  ) ||
                  progressed;
            }
          } else {
            final response = await http
                .put(
                  Uri.parse('$baseUrl/${item.serverId}'),
                  headers: headers,
                  body: jsonEncode({
                    'title': item.title,
                    'description': item.description ?? '',
                    'status': item.status,
                  }),
                )
                .timeout(_requestTimeout);
            if (await _denied(response, token)) return false;
            if (response.statusCode == 200 || response.statusCode == 204) {
              final acknowledged = await dao.markSynced(
                localId: localId,
                serverId: item.serverId!,
                expectedRevision: item.revision,
              );
              // Even if another edit beat the ACK, a follow-up pass can
              // dispatch the newer exact revision within the same session.
              progressed =
                  acknowledged ||
                  !_active(token) ||
                  (await dao.find(uuid: item.uuid))?.revision !=
                      item.revision ||
                  progressed;
            }
          }
        } catch (_) {
          // A missing reply is not proof of failure or success. Nothing clears.
        }
      }
      if (!progressed) break;
    }
    return _active(token) && (await dao.getQueuedChanges()).isEmpty;
  }

  Future<bool> _create(
    String token,
    TaskOfflineEntity attempt,
    TaskOfflineDao dao,
  ) async {
    final response = await http
        .post(
          Uri.parse(baseUrl),
          headers: _headers(token),
          body: attempt.createBody,
        )
        .timeout(_requestTimeout);
    if (await _denied(response, token) ||
        !TaskSyncContract.isSupported(response.headers)) {
      return false;
    }
    final code = response.statusCode;
    if (code != 200 && code != 201 && code != 410) return false;
    final row = jsonDecode(response.body);
    if (row is! Map<String, dynamic> ||
        row['clientRequestId'] != attempt.clientRequestId) {
      return false;
    }
    final id = row['id'];
    if (id is! int || id <= 0) return false;
    if (code == 410
        ? row['deleted'] != true
        : TaskWorkday.parse(row['createdDate']) != attempt.createdDate) {
      return false;
    }
    return dao.acknowledgeCreate(
      localId: attempt.localId!,
      requestId: attempt.clientRequestId!,
      submittedRevision: attempt.createRevision!,
      serverId: id,
      serverDeleted: code == 410,
    );
  }

  Future<void> resetForToken(String token) async {
    final scope = await TaskAccountScope.forToken(token, tasksUrl: baseUrl);
    if (!_active(token) || scope == null) throw const TaskSessionRequired();
    if (_runningScope.containsKey(scope)) {
      throw StateError(
        'Wait for task sync to finish before clearing its cache.',
      );
    }
    await TaskOfflineDao(scope).clearAllData();
  }
}
