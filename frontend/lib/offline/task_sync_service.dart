import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:frontend/config/app_config.dart';
import 'package:http/http.dart' as http;

import '../task/task_model.dart';
import 'task_offline_dao.dart';
import 'connectivity_service.dart';

class TaskSyncService {
  final TaskOfflineDao _dao = TaskOfflineDao();
  final ConnectivityService _connectivity = ConnectivityService();
  static const _requestTimeout = Duration(seconds: 30);

  static String get baseUrl => AppConfig.tasksBaseUrl;

  /// Returns true ONLY if real sync happened
  Future<bool> sync(String token) async {
    if (!await _connectivity.isOnline()) return false;

    // 🔹 SYNC PENDING/UPDATED TASKS
    final pendingTasks = await _dao.getPendingOrUpdated();
    debugPrint("[TaskSync] Syncing ${pendingTasks.length} pending tasks");

    var allSynced = true;
    for (final task in pendingTasks) {
      try {
        final isCreate = task.serverId == null;
        final response = isCreate
            ? await http.post(
                Uri.parse(baseUrl),
                headers: {
                  "Content-Type": "application/json",
                  "Authorization": "Bearer $token",
                },
                body: jsonEncode({
                  "title": task.title,
                  "description": task.description ?? "",
                  "status": task.status,
                }),
              ).timeout(_requestTimeout)
            : await http.put(
                Uri.parse("$baseUrl/${task.serverId}"),
                headers: {
                  "Content-Type": "application/json",
                  "Authorization": "Bearer $token",
                },
                body: jsonEncode({
                  "title": task.title,
                  "description": task.description ?? "",
                  "status": task.status,
                }),
              ).timeout(_requestTimeout);

        debugPrint('[TaskSync] POST ${response.statusCode}');
        if (response.statusCode == 200 || response.statusCode == 201 || response.statusCode == 204) {
          if (isCreate) {
            final row = jsonDecode(response.body);
            final serverId = row["id"];
            await _dao.markSynced(
              localId: task.localId!,
              serverId: serverId,
              createdDate: TaskModel.calendarDay(row["createdDate"]),
            );
            debugPrint("[TaskSync] Task ${task.localId} created with server ID: $serverId");
          } else {
            await _dao.markSynced(
              localId: task.localId!,
              serverId: task.serverId!,
            );
            debugPrint("[TaskSync] Task ${task.localId} updated on server");
          }
        } else {
          allSynced = false;
          debugPrint('[TaskSync] failed to sync task ${task.localId}: ${response.statusCode}');
        }
      } catch (e) {
        allSynced = false;
        debugPrint("Error syncing task ${task.localId}: $e");
      }
    }

    // 🔹 SYNC DELETED TASKS
    final deletedTasks = await _dao.getDeleted();
    debugPrint("[TaskSync] Syncing ${deletedTasks.length} deleted tasks");

    for (final task in deletedTasks) {
      if (task.serverId == null) {
        await _dao.hardDeleteByUuid(task.uuid);
        continue;
      }

      try {
        final response = await http.delete(
          Uri.parse("$baseUrl/${task.serverId}"),
          headers: {"Authorization": "Bearer $token"},
        ).timeout(_requestTimeout);

        if (response.statusCode == 200 || response.statusCode == 204) {
          // Hard delete from local storage after successful deletion on backend
          await _dao.hardDeleteByUuid(task.uuid);
          debugPrint("[TaskSync] Task ${task.uuid} deleted from server");
        } else {
          allSynced = false;
          debugPrint('[TaskSync] failed to delete task ${task.uuid}: ${response.statusCode}');
        }
      } catch (e) {
        allSynced = false;
        debugPrint("Error deleting task ${task.uuid}: $e");
      }
    }

    return allSynced;
  }

  /// Reset sync: clears all offline task data
  Future<void> resetAllData() async {
    await _dao.clearAllData();
    debugPrint("[TaskSync] All offline task data cleared");
  }
}
