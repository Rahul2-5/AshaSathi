import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:frontend/config/app_config.dart';
import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';

import '../task/task_model.dart';
import '../offline/connectivity_service.dart';
import '../offline/task_offline_dao.dart';
import '../offline/task_offline_entity.dart';
import '../offline/sync_status_offline.dart';

class TaskService {
  TaskService({
    String? baseUrl,
    ConnectivityService? connectivity,
    DateTime Function()? now,
  }) : baseUrl = baseUrl ?? AppConfig.tasksBaseUrl,
       _connectivity = connectivity ?? ConnectivityService(),
       _now = now ?? DateTime.now;

  final String baseUrl;
  final DateTime Function() _now;
  String get _today => _now().toLocal().toIso8601String().substring(0, 10);
  final ConnectivityService _connectivity;
  final TaskOfflineDao _offlineDao = TaskOfflineDao();

  TaskModel _offlineToModel(TaskOfflineEntity task) => TaskModel(
    id: task.serverId,
    uuid: task.uuid,
    title: task.title,
    description: task.description ?? '',
    status: TaskStatus.parse(task.status),
    createdDate: TaskModel.calendarDay(task.createdDate),
  );

  Future<List<TaskModel>> _offlineTaskModels(String day) async {
    final rows = await _offlineDao.getAllActive(calendarDay: day);
    return rows.map(_offlineToModel).toList();
  }

  // ================= FETCH TASKS =================
  Future<List<TaskModel>> fetchTodayTasks(String token) async {
    final today = _today;
    if (!await _connectivity.isOnline()) return _offlineTaskModels(today);

    try {
      final response = await http
          .get(
            Uri.parse('$baseUrl/today'),
            headers: {'Authorization': 'Bearer $token'},
          )
          .timeout(const Duration(seconds: 15));
      if (response.statusCode != 200) return await _offlineTaskModels(today);

      final List rows = jsonDecode(response.body);
      final onlineTasks = <TaskModel>[];
      for (final row in rows.whereType<Map<String, dynamic>>()) {
        try {
          onlineTasks.add(TaskModel.fromJson(row));
        } on FormatException {
          // Never assign a made-up ID or discard valid siblings.
          continue;
        }
      }
      if (rows.isNotEmpty && onlineTasks.isEmpty) {
        throw const FormatException('No usable task records');
      }
      final cached = <TaskOfflineEntity>[];

      for (final task in onlineTasks) {
        cached.add(
          await _offlineDao.upsertSynced(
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

      // Pull the latest queue after the network request. A GET is not an
      // acknowledgement of edits or deletes, even if the same server ID exists.
      final queue = await _offlineDao.getQueuedChanges();
      final queueById = {
        for (final task in queue)
          if (task.serverId != null) task.serverId!: task,
      };
      final queueByUuid = {for (final task in queue) task.uuid: task};
      final visible = <String, TaskModel>{};

      for (final task in cached) {
        final row = queueById[task.serverId] ?? queueByUuid[task.uuid] ?? task;
        if (row.syncStatus == SyncStatusOffline.deleted) continue;
        visible[row.uuid] = _offlineToModel(row);
      }

      final onlineKeys = visible.values.map(_taskKey).toSet();
      final localCreates = queue
          .where(
            (task) =>
                task.serverId == null &&
                TaskModel.calendarDay(task.createdDate) == today &&
                task.syncStatus == SyncStatusOffline.pending &&
                !visible.containsKey(task.uuid),
          )
          .map(_offlineToModel)
          .where((task) => !onlineKeys.contains(_taskKey(task)));

      return [...localCreates, ...visible.values];
    } catch (e) {
      debugPrint('Error fetching tasks; using the offline cache');
      return _offlineTaskModels(today);
    }
  }

  static Map<String, dynamic> _responseRow(http.Response response) {
    try {
      final body = jsonDecode(response.body);
      if (body is Map<String, dynamic>) return body;
    } on FormatException {
      /* A successful request can have an empty body. */
    }
    return const {};
  }

  // ================= ADD TASK =================
  Future<void> addTask(TaskModel task, String token) async {
    final today = _today;
    final writable = task.toJson();
    final isOnline = await _connectivity.isOnline();
    final uuid = task.uuid.isNotEmpty ? task.uuid : const Uuid().v4();

    debugPrint("Adding task: online=$isOnline");

    // 🔴 OFFLINE → save to local storage
    if (!isOnline) {
      debugPrint("Saving task offline with UUID: $uuid");
      try {
        await _offlineDao.insert(
          TaskOfflineEntity(
            uuid: uuid,
            title: task.title,
            description: task.description,
            status: task.status.code,
            createdDate: today,
          ),
        );
        debugPrint("Task saved offline successfully");
      } catch (e) {
        debugPrint("Error saving offline: $e");
        rethrow;
      }
      return;
    }

    // 🟢 ONLINE → send to backend
    try {
      debugPrint("Sending task to backend...");
      final response = await http.post(
        Uri.parse(baseUrl),
        headers: {
          "Content-Type": "application/json",
          "Authorization": "Bearer $token",
        },
        body: jsonEncode(writable),
      );

      debugPrint("Task creation response: ${response.statusCode}");

      if (response.statusCode == 200 || response.statusCode == 201) {
        debugPrint("Task created successfully on backend");

        final body = _responseRow(response);
        final serverId = int.tryParse('${body['id']}');
        final createdDate = TaskModel.calendarDay(body['createdDate']) ?? today;

        await _offlineDao.upsertSynced(
          TaskOfflineEntity(
            uuid: uuid,
            serverId: serverId,
            title: task.title,
            description: task.description,
            status: task.status.code,
            createdDate: createdDate,
          ),
        );
      } else {
        debugPrint(
          "Backend returned ${response.statusCode}, falling back to offline",
        );
        // Fallback: save offline if backend fails
        await _offlineDao.insert(
          TaskOfflineEntity(
            uuid: uuid,
            title: task.title,
            description: task.description,
            status: task.status.code,
            createdDate: today,
          ),
        );
      }
    } catch (e) {
      debugPrint("Error creating task online: $e, falling back to offline");
      // Fallback: save offline if network error
      await _offlineDao.insert(
        TaskOfflineEntity(
          uuid: uuid,
          title: task.title,
          description: task.description,
          status: task.status.code,
          createdDate: today,
        ),
      );
    }
  }

  // ================= UPDATE TASK =================
  Future<void> updateTask(TaskModel task, String token) async {
    final writable = task.toJson();
    final isOnline = await _connectivity.isOnline();

    if (!isOnline) {
      await _offlineDao.markUpdatedByUuid(
        uuid: task.uuid,
        title: task.title,
        description: task.description,
        status: task.status.code,
      );
      return;
    }

    if (task.id == null) {
      await _offlineDao.markUpdatedByUuid(
        uuid: task.uuid,
        title: task.title,
        description: task.description,
        status: task.status.code,
      );
      return;
    }

    try {
      final response = await http.put(
        Uri.parse("$baseUrl/${task.id}"),
        headers: {
          "Content-Type": "application/json",
          "Authorization": "Bearer $token",
        },
        body: jsonEncode(writable),
      );

      if (response.statusCode == 200 || response.statusCode == 204) {
        await _offlineDao.upsertSynced(
          TaskOfflineEntity(
            uuid: task.uuid,
            serverId: task.id,
            title: task.title,
            description: task.description,
            status: task.status.code,
            createdDate:
                TaskModel.calendarDay(_responseRow(response)['createdDate']) ??
                task.createdDate ??
                '',
          ),
        );
      } else {
        await _offlineDao.markUpdatedByUuid(
          uuid: task.uuid,
          title: task.title,
          description: task.description,
          status: task.status.code,
        );
      }
    } catch (_) {
      await _offlineDao.markUpdatedByUuid(
        uuid: task.uuid,
        title: task.title,
        description: task.description,
        status: task.status.code,
      );
    }
  }

  // ================= DELETE TASK =================
  Future<bool> deleteTask(int taskId, String uuid, String token) async {
    final isOnline = await _connectivity.isOnline();

    debugPrint("Deleting task: id=$taskId, uuid=$uuid, online=$isOnline");

    // 📴 OFFLINE OR NO ID → mark for deletion locally
    if (!isOnline || taskId == -1) {
      debugPrint("Marking task for offline deletion");
      try {
        await _offlineDao.markDeletedByUuid(uuid);
        debugPrint("Task marked for deletion locally");
        return true;
      } catch (e) {
        debugPrint("Error marking task for deletion: $e");
        rethrow;
      }
    }

    // 🟢 ONLINE → try to delete from backend first
    try {
      debugPrint("Sending DELETE request to backend...");
      final response = await http.delete(
        Uri.parse("$baseUrl/$taskId"),
        headers: {
          "Authorization": "Bearer $token",
          "Content-Type": "application/json",
        },
      );

      debugPrint("Delete response status: ${response.statusCode}");

      if (response.statusCode == 200 || response.statusCode == 204) {
        // Hard delete from offline storage
        debugPrint("Task deleted from backend, removing from offline storage");
        await _offlineDao.hardDeleteByUuid(uuid);
        return true;
      } else {
        debugPrint(
          "Delete failed with status: ${response.statusCode}, marking for offline deletion",
        );
        // Fallback: mark for deletion locally
        await _offlineDao.markDeletedByUuid(uuid);
        return false;
      }
    } catch (e) {
      debugPrint("Error deleting from backend: $e, falling back to offline");
      // Fallback: mark for deletion locally if network error
      await _offlineDao.markDeletedByUuid(uuid);
      return false;
    }
  }

  String _taskKey(TaskModel task) {
    final uuid = task.uuid.trim();
    if (uuid.isNotEmpty && !RegExp(r'^\d+$').hasMatch(uuid)) {
      return "uuid:$uuid";
    }
    return "id:${task.id ?? -1}";
  }
}
