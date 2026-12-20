import 'dart:convert';

import 'package:frontend/config/app_config.dart';
import 'package:http/http.dart' as http;

import '../task/task_model.dart';
import 'connectivity_service.dart';
import 'task_account_scope.dart';
import 'task_offline_dao.dart';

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
  static const _requestTimeout = Duration(seconds: 30);
  static final _runningScope = <String>{};

  bool _active(String token) =>
      token.isNotEmpty && (isCurrentSession?.call(token) ?? true);

  Future<bool> _denied(http.Response response, String token) async {
    if (response.statusCode != 401 && response.statusCode != 403) return false;
    await TaskAccountScope.reject(token, tasksUrl: baseUrl);
    return true;
  }

  Future<bool> sync(String token) async {
    if (!_active(token) || !await _connectivity.isOnline()) return false;
    final scope = await TaskAccountScope.forToken(token, tasksUrl: baseUrl);
    // An existing installation must refresh the account from the server before
    // handling local writes. An unattributed legacy queue is never read here.
    if (!_active(token) || scope == null || !_runningScope.add(scope)) {
      return false;
    }
    final dao = TaskOfflineDao(scope);
    final headers = {
      'Content-Type': 'application/json',
      'Authorization': 'Bearer $token',
    };
    try {
      var ok = true;
      for (final task in await dao.getPendingOrUpdated()) {
        // The token is captured when a job starts, never read from a new login.
        if (!_active(token)) return false;
        try {
          final creating = task.serverId == null;
          final body = jsonEncode({
            'title': task.title,
            'description': task.description ?? '',
            'status': task.status,
          });
          final response =
              await (creating
                      ? http.post(
                          Uri.parse(baseUrl),
                          headers: headers,
                          body: body,
                        )
                      : http.put(
                          Uri.parse('$baseUrl/${task.serverId}'),
                          headers: headers,
                          body: body,
                        ))
                  .timeout(_requestTimeout);
          if (await _denied(response, token)) return false;
          if (response.statusCode != 200 &&
              response.statusCode != 201 &&
              response.statusCode != 204) {
            ok = false;
            continue;
          }

          final local = task.localId;
          if (local == null) {
            ok = false;
            continue;
          }
          if (creating) {
            final row = jsonDecode(response.body) as Map<String, dynamic>;
            final id = int.tryParse('${row['id']}');
            if (id == null || id <= 0) {
              ok = false;
              continue;
            }
            // A response submitted with the former token may finish after
            // switching sessions; acknowledge only the original account row.
            await dao.markSynced(
              localId: local,
              serverId: id,
              createdDate: TaskModel.calendarDay(row['createdDate']),
            );
          } else {
            await dao.markSynced(localId: local, serverId: task.serverId!);
          }
        } catch (_) {
          ok = false;
        }
      }
      for (final task in await dao.getDeleted()) {
        if (!_active(token)) return false;
        if (task.serverId == null) {
          await dao.hardDeleteByUuid(task.uuid);
          continue;
        }
        try {
          final response = await http
              .delete(Uri.parse('$baseUrl/${task.serverId}'), headers: headers)
              .timeout(_requestTimeout);
          if (await _denied(response, token)) return false;
          if (response.statusCode == 200 ||
              response.statusCode == 204 ||
              response.statusCode == 404) {
            await dao.hardDeleteByUuid(task.uuid);
          } else {
            ok = false;
          }
        } catch (_) {
          ok = false;
        }
      }
      return ok && _active(token);
    } finally {
      _runningScope.remove(scope);
    }
  }

  Future<void> resetForToken(String token) async {
    final scope = await TaskAccountScope.forToken(token, tasksUrl: baseUrl);
    if (!_active(token) || scope == null) throw const TaskSessionRequired();
    await TaskOfflineDao(scope).clearAllData();
  }
}
