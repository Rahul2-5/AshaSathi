import 'dart:convert';

import 'package:frontend/config/app_config.dart';
import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';

import '../offline/connectivity_service.dart';
import '../offline/sync_status_offline.dart';
import '../offline/task_account_scope.dart';
import '../offline/task_offline_dao.dart';
import '../offline/task_offline_entity.dart';
import '../offline/task_sync_contract.dart';
import '../offline/task_sync_service.dart';
import '../task/task_model.dart';
import '../task/task_workday.dart';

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
  late final _sync = TaskSyncService(
    baseUrl: baseUrl,
    connectivity: _connectivity,
    isCurrentSession: _isCurrentSession,
  );
  static const _timeout = Duration(seconds: 15);

  String get _today => TaskWorkday.of(_now());
  bool _active(String token) =>
      token.isNotEmpty && (_isCurrentSession?.call(token) ?? true);

  void _requireCurrent(String token) {
    if (!_active(token)) throw const TaskSessionRequired();
  }

  Future<TaskOfflineDao?> _tryDao(String token) async {
    _requireCurrent(token);
    final scope = await TaskAccountScope.forToken(token, tasksUrl: baseUrl);
    _requireCurrent(token);
    return scope == null ? null : TaskOfflineDao(scope);
  }

  Future<TaskOfflineDao> _accountDao(String token) async {
    final dao = await _tryDao(token);
    if (dao == null) throw const TaskSessionRequired();
    return dao;
  }

  TaskModel _model(TaskOfflineEntity task) => TaskModel(
    id: task.serverId,
    uuid: task.uuid,
    title: task.title,
    description: task.description ?? '',
    status: TaskStatus.parse(task.status),
    createdDate: TaskModel.calendarDay(task.createdDate),
    needsSyncReview:
        task.syncStatus == SyncStatusOffline.conflict ||
        (task.serverId == null && task.clientRequestId == null),
  );

  Future<List<TaskModel>> _saved(String token, String day) async {
    final dao = await _accountDao(token);
    final rows = await dao.getAllActive(calendarDay: day);
    _requireCurrent(token);
    return rows.map(_model).toList();
  }

  Future<List<TaskModel>> fetchTodayTasks(String token) async {
    _requireCurrent(token);
    final deviceWorkday = _today;
    if (!await _connectivity.isOnline()) return _saved(token, deviceWorkday);
    try {
      final fromBefore = await _tryDao(token);
      final before =
          await fromBefore?.readVersions() ?? const <TaskReadVersion>[];
      _requireCurrent(token);
      final response = await http
          .get(
            Uri.parse('$baseUrl/today'),
            headers: {'Authorization': 'Bearer $token'},
          )
          .timeout(_timeout);
      if (response.statusCode == 401 || response.statusCode == 403) {
        await TaskAccountScope.reject(token, tasksUrl: baseUrl);
        throw const TaskSessionRequired();
      }
      _requireCurrent(token);
      if (response.statusCode != 200) return await _saved(token, deviceWorkday);
      final account = TaskAccountScope.accountHeader(response.headers);
      if (account != null &&
          await TaskAccountScope.remember(token, account, tasksUrl: baseUrl) ==
              null) {
        throw const TaskSessionRequired();
      }
      final dao = await _accountDao(token);
      final day =
          TaskSyncContract.serverWorkday(response.headers) ?? deviceWorkday;
      final rows = jsonDecode(response.body) as List;
      final serverById = {
        for (final t in before)
          if (t.serverId != null) t.serverId!: t,
      };
      final beforeByRequest = {
        for (final t in before)
          if (t.clientRequestId != null) t.clientRequestId!: t,
      };
      final verified = <String, TaskModel>{};
      var usable = 0;
      for (final datum in rows.whereType<Map<String, dynamic>>()) {
        TaskModel value;
        try {
          value = TaskModel.fromJson(datum);
        } on FormatException {
          continue; // Keep valid siblings and never invent IDs.
        }
        usable++;
        final clientKey = datum['clientRequestId'];
        final requestId = clientKey is String && clientKey.isNotEmpty
            ? clientKey
            : null;
        _requireCurrent(token);
        final row = await dao.refreshFromServer(
          TaskOfflineEntity(
            uuid: value.uuid,
            serverId: value.id,
            title: value.title,
            description: value.description,
            status: value.status.code,
            createdDate: value.createdDate ?? day,
            clientRequestId: requestId,
          ),
          beforeByRequest[requestId] ?? serverById[value.id],
        );
        if (row != null &&
            row.syncStatus != SyncStatusOffline.deleted &&
            TaskModel.calendarDay(row.createdDate) == day) {
          verified[row.uuid] = _model(row);
        }
      }
      if (rows.isNotEmpty && usable == 0) return await _saved(token, day);
      for (final row in await dao.getQueuedChanges()) {
        if (row.syncStatus == SyncStatusOffline.deleted) {
          verified.remove(row.uuid);
        } else if (TaskModel.calendarDay(row.createdDate) == day) {
          verified[row.uuid] = _model(row);
        }
      }
      _requireCurrent(token);
      return verified.values.toList();
    } on TaskSessionRequired {
      rethrow;
    } catch (_) {
      return _saved(token, deviceWorkday);
    }
  }

  Future<void> addTask(TaskModel task, String token) async {
    task.toJson(); // Reject unavailable/invalid statuses before enqueuing.
    final creationDay = _today;
    final dao = await _accountDao(token);
    final uuid = task.uuid.isNotEmpty ? task.uuid : const Uuid().v4();
    _requireCurrent(token);
    await dao.insert(
      TaskOfflineEntity(
        uuid: uuid,
        clientRequestId: const Uuid().v4(),
        title: task.title,
        description: task.description,
        status: task.status.code,
        createdDate: creationDay,
      ),
    );
    await _sync.sync(token);
  }

  Future<void> updateTask(TaskModel task, String token) async {
    task.toJson();
    final dao = await _accountDao(token);
    final row = await dao.find(uuid: task.uuid, serverId: task.id);
    if (row == null) throw const TaskSessionRequired();
    _requireCurrent(token);
    await dao.markUpdatedByUuid(
      uuid: row.uuid,
      title: task.title,
      description: task.description,
      status: task.status.code,
    );
    await _sync.sync(token);
  }

  Future<bool> deleteTask(int taskId, String uuid, String token) async {
    final dao = await _accountDao(token);
    final row = await dao.find(
      uuid: uuid,
      serverId: taskId > 0 ? taskId : null,
    );
    if (row == null) throw const TaskSessionRequired();
    _requireCurrent(token);
    await dao.markDeletedByUuid(row.uuid);
    final sent = await _sync.sync(token);
    if (sent) return true;
    return await dao.find(uuid: row.uuid) == null;
  }
}
