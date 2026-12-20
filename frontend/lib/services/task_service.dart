import 'dart:convert';

import 'package:frontend/config/app_config.dart';
import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';

import '../offline/connectivity_service.dart';
import '../offline/sync_status_offline.dart';
import '../offline/task_account_scope.dart';
import '../offline/task_offline_dao.dart';
import '../offline/task_offline_entity.dart';
import '../task/task_model.dart';

class TaskService {
  TaskService({
    String? baseUrl,
    ConnectivityService? connectivity,
    DateTime Function()? now,
    bool Function(String)? isCurrentSession,
  }) : baseUrl = baseUrl ?? AppConfig.tasksBaseUrl,
       _connectivity = connectivity ?? ConnectivityService(),
       _now = now ?? DateTime.now,
       _isCurrentSession = isCurrentSession;

  final String baseUrl;
  final ConnectivityService _connectivity;
  final DateTime Function() _now;
  final bool Function(String)? _isCurrentSession;
  static const _timeout = Duration(seconds: 15);

  String get _today => _now().toLocal().toIso8601String().substring(0, 10);
  bool _active(String token) =>
      token.isNotEmpty && (_isCurrentSession?.call(token) ?? true);

  void _requireCurrent(String token) {
    if (!_active(token)) throw const TaskSessionRequired();
  }

  Future<TaskOfflineDao> _accountDao(String token) async {
    _requireCurrent(token);
    final scope = await TaskAccountScope.forToken(token, tasksUrl: baseUrl);
    _requireCurrent(token);
    if (scope == null) throw const TaskSessionRequired();
    return TaskOfflineDao(scope);
  }

  Future<void> _checkStatus(http.Response response, String token) async {
    if (response.statusCode == 401 || response.statusCode == 403) {
      await TaskAccountScope.reject(token, tasksUrl: baseUrl);
      throw const TaskSessionRequired();
    }
  }

  Map<String, String> _headers(String token) => {
    'Content-Type': 'application/json',
    'Authorization': 'Bearer $token',
  };

  TaskModel _model(TaskOfflineEntity task) => TaskModel(
    id: task.serverId,
    uuid: task.uuid,
    title: task.title,
    description: task.description ?? '',
    status: TaskStatus.parse(task.status),
    createdDate: TaskModel.calendarDay(task.createdDate),
  );

  Future<List<TaskModel>> _saved(String token, String day) async {
    final dao = await _accountDao(token);
    final rows = await dao.getAllActive(calendarDay: day);
    _requireCurrent(token);
    return rows.map(_model).toList();
  }

  Future<List<TaskModel>> fetchTodayTasks(String token) async {
    _requireCurrent(token);
    final today = _today;
    if (!await _connectivity.isOnline()) return _saved(token, today);
    _requireCurrent(token);
    try {
      final response = await http
          .get(Uri.parse('$baseUrl/today'), headers: _headers(token))
          .timeout(_timeout);
      await _checkStatus(response, token);
      _requireCurrent(token);
      if (response.statusCode != 200) return await _saved(token, today);

      final account = TaskAccountScope.accountHeader(response.headers);
      if (account != null &&
          await TaskAccountScope.remember(token, account, tasksUrl: baseUrl) ==
              null) {
        throw const TaskSessionRequired();
      }
      final dao = await _accountDao(token);
      final rows = jsonDecode(response.body) as List;
      final online = <TaskModel>[];
      for (final row in rows.whereType<Map<String, dynamic>>()) {
        try {
          online.add(TaskModel.fromJson(row));
        } on FormatException {
          // Keep valid siblings; never invent a server ID.
        }
      }
      if (rows.isNotEmpty && online.isEmpty) return await _saved(token, today);

      final cached = <TaskOfflineEntity>[];
      for (final task in online) {
        _requireCurrent(token);
        cached.add(
          await dao.upsertSynced(
            TaskOfflineEntity(
              uuid: task.uuid,
              serverId: task.id,
              title: task.title,
              description: task.description,
              status: task.status.code,
              createdDate: task.createdDate ?? today,
            ),
            fromRefresh: true,
          ),
        );
      }

      final queue = await dao.getQueuedChanges();
      final byId = {
        for (final row in queue)
          if (row.serverId != null) row.serverId!: row,
      };
      final byUuid = {for (final row in queue) row.uuid: row};
      final visible = <String, TaskModel>{};
      for (final row in cached) {
        final latest = byId[row.serverId] ?? byUuid[row.uuid] ?? row;
        if (latest.syncStatus != SyncStatusOffline.deleted) {
          visible[latest.uuid] = _model(latest);
        }
      }
      final localCreates = queue.where(
        (row) =>
            row.serverId == null &&
            TaskModel.calendarDay(row.createdDate) == today &&
            row.syncStatus == SyncStatusOffline.pending &&
            !visible.containsKey(row.uuid),
      );
      _requireCurrent(token);
      return [...localCreates.map(_model), ...visible.values];
    } on TaskSessionRequired {
      rethrow; // An explicit denial must never expose the saved list.
    } catch (_) {
      return _saved(token, today);
    }
  }

  static Map<String, dynamic> _responseRow(http.Response response) {
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map<String, dynamic>) return decoded;
    } on FormatException {
      // Some successful mutations have no response body.
    }
    return const {};
  }

  Future<void> addTask(TaskModel task, String token) async {
    final dao = await _accountDao(token);
    final uuid = task.uuid.isNotEmpty ? task.uuid : const Uuid().v4();
    final date = _today;
    final entity = TaskOfflineEntity(
      uuid: uuid,
      title: task.title,
      description: task.description,
      status: task.status.code,
      createdDate: date,
    );
    final online = await _connectivity.isOnline();
    _requireCurrent(token);
    if (online) {
      http.Response? response;
      try {
        response = await http
            .post(
              Uri.parse(baseUrl),
              headers: _headers(token),
              body: jsonEncode(task.toJson()),
            )
            .timeout(_timeout);
      } catch (_) {
        // Preserve the attempted create in the verified account's queue.
      }
      if (response != null) {
        await _checkStatus(response, token);
        if (response.statusCode == 200 || response.statusCode == 201) {
          final row = _responseRow(response);
          final id = int.tryParse('${row['id']}');
          if (id != null && id > 0) {
            await dao.upsertSynced(
              TaskOfflineEntity(
                uuid: uuid,
                serverId: id,
                title: task.title,
                description: task.description,
                status: task.status.code,
                createdDate: TaskModel.calendarDay(row['createdDate']) ?? date,
              ),
            );
            return;
          }
        }
      }
    }
    await dao.insert(entity);
  }

  Future<void> updateTask(TaskModel task, String token) async {
    final dao = await _accountDao(token);
    final row = await dao.find(uuid: task.uuid, serverId: task.id);
    if (row == null) throw const TaskSessionRequired();
    final online = await _connectivity.isOnline();
    _requireCurrent(token);
    if (online && row.serverId != null) {
      http.Response? response;
      try {
        response = await http
            .put(
              Uri.parse('$baseUrl/${row.serverId}'),
              headers: _headers(token),
              body: jsonEncode(task.toJson()),
            )
            .timeout(_timeout);
      } catch (_) {
        // Preserve the edit in the existing scoped row.
      }
      if (response != null) {
        await _checkStatus(response, token);
        if (response.statusCode == 200 || response.statusCode == 204) {
          await dao.upsertSynced(
            TaskOfflineEntity(
              uuid: row.uuid,
              serverId: row.serverId,
              title: task.title,
              description: task.description,
              status: task.status.code,
              createdDate:
                  TaskModel.calendarDay(
                    _responseRow(response)['createdDate'],
                  ) ??
                  row.createdDate,
            ),
          );
          return;
        }
      }
    }
    await dao.markUpdatedByUuid(
      uuid: row.uuid,
      title: task.title,
      description: task.description,
      status: task.status.code,
    );
  }

  Future<bool> deleteTask(int taskId, String uuid, String token) async {
    final dao = await _accountDao(token);
    final row = await dao.find(
      uuid: uuid,
      serverId: taskId > 0 ? taskId : null,
    );
    if (row == null) throw const TaskSessionRequired();
    final online = await _connectivity.isOnline();
    _requireCurrent(token);
    if (row.serverId == null) {
      await dao.hardDeleteByUuid(row.uuid);
      return true;
    }
    if (!online) {
      await dao.markDeletedByUuid(row.uuid);
      return true;
    }
    http.Response? response;
    try {
      response = await http
          .delete(
            Uri.parse('$baseUrl/${row.serverId}'),
            headers: _headers(token),
          )
          .timeout(_timeout);
    } catch (_) {
      // Do not drop an unacknowledged delete.
    }
    if (response != null) {
      await _checkStatus(response, token);
      if (response.statusCode == 200 ||
          response.statusCode == 204 ||
          response.statusCode == 404) {
        await dao.hardDeleteByUuid(row.uuid);
        return true;
      }
    }
    await dao.markDeletedByUuid(row.uuid);
    return false;
  }
}
