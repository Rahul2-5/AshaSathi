import 'package:sqflite/sqflite.dart';

import 'app_database_offline.dart';
import 'task_offline_entity.dart';
import 'sync_status_offline.dart';

class TaskOfflineDao {
  TaskOfflineDao(this.accountScope);

  final String accountScope;
  final AppDatabaseOffline _db = AppDatabaseOffline();

  Future<int> insert(TaskOfflineEntity task) async {
    final db = await _db.database;
    return await db.insert(AppDatabaseOffline.scopedTaskTable, {
      ...task.toMap(),
      'accountScope': accountScope,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<TaskOfflineEntity> upsertSynced(
    TaskOfflineEntity task, {
    bool fromRefresh = false,
  }) async {
    final db = await _db.database;
    const table = AppDatabaseOffline.scopedTaskTable;
    return db.transaction((txn) async {
      final byServerId = task.serverId == null
          ? <Map<String, Object?>>[]
          : await txn.query(
              table,
              where: 'accountScope = ? AND serverId = ?',
              whereArgs: [accountScope, task.serverId],
              limit: 1,
            );
      final matches = byServerId.isNotEmpty
          ? byServerId
          : await txn.query(
              table,
              where: 'accountScope = ? AND uuid = ?',
              whereArgs: [accountScope, task.uuid],
              limit: 1,
            );
      final existing = matches.isEmpty ? null : matches.first;
      if (fromRefresh &&
          existing != null &&
          existing['syncStatus'] != SyncStatusOffline.synced) {
        return TaskOfflineEntity.fromMap(existing);
      }

      final payload = {
        ...task.toMap(),
        'accountScope': accountScope,
        // A server GET may only have a numeric ID. Don't change the ID that
        // offline edits and deletes use to address the existing SQLite row.
        if (existing != null) 'uuid': existing['uuid'],
        // A legacy PUT may acknowledge without returning a date. An edit
        // never moves an existing task into the current day's list.
        if (task.createdDate.isEmpty && existing != null)
          'createdDate': existing['createdDate'],
        'syncStatus': SyncStatusOffline.synced,
        'updatedAt': DateTime.now().millisecondsSinceEpoch,
      };

      if (existing == null) {
        final id = await txn.insert(table, payload);
        return TaskOfflineEntity.fromMap({...payload, 'localId': id});
      }

      await txn.update(
        table,
        payload,
        where: 'accountScope = ? AND localId = ?',
        whereArgs: [accountScope, existing['localId']],
      );
      return TaskOfflineEntity.fromMap({
        ...payload,
        'localId': existing['localId'],
      });
    });
  }

  Future<TaskOfflineEntity?> find({String? uuid, int? serverId}) async {
    if ((uuid == null || uuid.isEmpty) && serverId == null) return null;
    final byServerId = serverId != null;
    final db = await _db.database;
    final rows = await db.query(
      AppDatabaseOffline.scopedTaskTable,
      where: byServerId
          ? 'accountScope = ? AND serverId = ?'
          : 'accountScope = ? AND uuid = ?',
      whereArgs: [accountScope, if (byServerId) serverId else uuid],
      limit: 1,
    );
    return rows.isEmpty ? null : TaskOfflineEntity.fromMap(rows.single);
  }

  /// Read pending edits and tombstones together as one SQLite snapshot.
  Future<List<TaskOfflineEntity>> getQueuedChanges() async {
    final db = await _db.database;
    final rows = await db.query(
      AppDatabaseOffline.scopedTaskTable,
      where: 'accountScope = ? AND syncStatus != ?',
      whereArgs: [accountScope, SyncStatusOffline.synced],
    );
    return rows.map(TaskOfflineEntity.fromMap).toList();
  }

  Future<List<TaskOfflineEntity>> getPending() async {
    final db = await _db.database;
    final result = await db.query(
      AppDatabaseOffline.scopedTaskTable,
      where: 'accountScope = ? AND syncStatus = ?',
      whereArgs: [accountScope, SyncStatusOffline.pending],
    );

    return result.map(TaskOfflineEntity.fromMap).toList();
  }

  Future<List<TaskOfflineEntity>> getPendingOrUpdated() async {
    final db = await _db.database;
    final result = await db.query(
      AppDatabaseOffline.scopedTaskTable,
      where: 'accountScope = ? AND (syncStatus = ? OR syncStatus = ?)',
      whereArgs: [
        accountScope,
        SyncStatusOffline.pending,
        SyncStatusOffline.updated,
      ],
      orderBy: 'updatedAt ASC, localId ASC',
    );

    return result.map(TaskOfflineEntity.fromMap).toList();
  }

  Future<List<TaskOfflineEntity>> getAllActive({String? calendarDay}) async {
    final db = await _db.database;
    final result = await db.query(
      AppDatabaseOffline.scopedTaskTable,
      where:
          'accountScope = ? AND syncStatus != ?${calendarDay == null ? '' : ' AND substr(createdDate, 1, 10) = ?'}',
      whereArgs: [
        accountScope,
        SyncStatusOffline.deleted,
        if (calendarDay != null) calendarDay,
      ],
      orderBy: 'updatedAt DESC',
    );

    return result.map(TaskOfflineEntity.fromMap).toList();
  }

  Future<void> markSynced({
    required int localId,
    required int serverId,
    String? createdDate,
  }) async {
    final db = await _db.database;
    await db.update(
      AppDatabaseOffline.scopedTaskTable,
      {
        'syncStatus': SyncStatusOffline.synced,
        'serverId': serverId,
        if (createdDate != null) 'createdDate': createdDate,
      },
      where: 'accountScope = ? AND localId = ?',
      whereArgs: [accountScope, localId],
    );
  }

  Future<void> markUpdatedByUuid({
    required String uuid,
    required String title,
    required String description,
    required String status,
  }) async {
    final db = await _db.database;
    final existing = await db.query(
      AppDatabaseOffline.scopedTaskTable,
      where: 'accountScope = ? AND uuid = ?',
      whereArgs: [accountScope, uuid],
      limit: 1,
    );

    if (existing.isEmpty) return;

    final current = existing.first;
    final currentSync =
        (current['syncStatus'] as int?) ?? SyncStatusOffline.synced;
    final nextSync = currentSync == SyncStatusOffline.pending
        ? SyncStatusOffline.pending
        : SyncStatusOffline.updated;

    await db.update(
      AppDatabaseOffline.scopedTaskTable,
      {
        'title': title,
        'description': description,
        'status': status,
        'syncStatus': nextSync,
        'updatedAt': DateTime.now().millisecondsSinceEpoch,
      },
      where: 'accountScope = ? AND uuid = ?',
      whereArgs: [accountScope, uuid],
    );
  }

  /// Mark task for deletion (offline deletion)
  Future<void> markDeletedByUuid(String uuid) async {
    final db = await _db.database;
    await db.update(
      AppDatabaseOffline.scopedTaskTable,
      {
        'syncStatus': SyncStatusOffline.deleted,
        'updatedAt': DateTime.now().millisecondsSinceEpoch,
      },
      where: 'accountScope = ? AND uuid = ?',
      whereArgs: [accountScope, uuid],
    );
  }

  /// Hard delete task from offline storage (used when deleted online)
  Future<void> hardDeleteByUuid(String uuid) async {
    final db = await _db.database;
    await db.delete(
      AppDatabaseOffline.scopedTaskTable,
      where: 'accountScope = ? AND uuid = ?',
      whereArgs: [accountScope, uuid],
    );
  }

  /// Get deleted tasks for sync
  Future<List<TaskOfflineEntity>> getDeleted() async {
    final db = await _db.database;
    final result = await db.query(
      AppDatabaseOffline.scopedTaskTable,
      where: 'accountScope = ? AND syncStatus = ?',
      whereArgs: [accountScope, SyncStatusOffline.deleted],
    );

    return result.map(TaskOfflineEntity.fromMap).toList();
  }

  /// Clear all offline task data
  Future<void> clearAllData() async {
    final db = await _db.database;
    await db.delete(
      AppDatabaseOffline.scopedTaskTable,
      where: 'accountScope = ?',
      whereArgs: [accountScope],
    );
  }
}
