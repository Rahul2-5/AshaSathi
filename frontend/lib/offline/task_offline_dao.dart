import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import 'app_database_offline.dart';
import 'sync_status_offline.dart';
import 'task_offline_entity.dart';

typedef TaskReadVersion = ({
  int? localId,
  int? serverId,
  String? clientRequestId,
  int revision,
  int syncStatus,
});

class TaskOfflineDao {
  TaskOfflineDao(this.accountScope);

  final String accountScope;
  final AppDatabaseOffline _db = AppDatabaseOffline();
  static const _table = AppDatabaseOffline.scopedTaskTable;

  Future<Map<String, Object?>?> _one(
    DatabaseExecutor db,
    String key,
    Object value,
  ) async {
    final rows = await db.query(
      _table,
      where: 'accountScope = ? AND $key = ?',
      whereArgs: [accountScope, value],
      limit: 1,
    );
    return rows.firstOrNull;
  }

  Future<int> insert(TaskOfflineEntity task) async {
    final db = await _db.database;
    return db.transaction((txn) async {
      final row = await _one(txn, 'uuid', task.uuid);
      if (row != null) return row['localId'] as int;
      return txn.insert(_table, {
        ...task.toScopedMap(),
        'accountScope': accountScope,
      });
    });
  }

  Future<TaskOfflineEntity> upsertSynced(
    TaskOfflineEntity task, {
    bool fromRefresh = false,
  }) async {
    final before = await find(uuid: task.uuid, serverId: task.serverId);
    final cached = await refreshFromServer(
      task,
      before == null
          ? null
          : (
              localId: before.localId,
              serverId: before.serverId,
              clientRequestId: before.clientRequestId,
              revision: before.revision,
              syncStatus: before.syncStatus,
            ),
    );
    return cached ?? task;
  }

  Future<TaskOfflineEntity?> refreshFromServer(
    TaskOfflineEntity task,
    TaskReadVersion? before,
  ) async {
    final db = await _db.database;
    return db.transaction((txn) async {
      final requestId = task.clientRequestId;
      final id = task.serverId;
      final existing =
          (requestId == null
              ? null
              : await _one(txn, 'clientRequestId', requestId)) ??
          (id == null ? null : await _one(txn, 'serverId', id)) ??
          await _one(txn, 'uuid', task.uuid);
      // An in-flight GET must not recreate a row whose deletion was
      // acknowledged since that request began, or replace edits acknowledged
      // while that GET was in flight.
      if (existing == null && before != null) return null;
      if (existing != null &&
          (existing['syncStatus'] != SyncStatusOffline.synced ||
              before?.syncStatus != SyncStatusOffline.synced ||
              before?.localId != existing['localId'] ||
              before?.revision != existing['revision'])) {
        return TaskOfflineEntity.fromMap(existing);
      }
      final payload = {
        ...task.toScopedMap(),
        'accountScope': accountScope,
        if (existing != null) 'uuid': existing['uuid'],
        if (existing != null) 'revision': existing['revision'],
        if (requestId == null && existing != null)
          'clientRequestId': existing['clientRequestId'],
        if (task.createdDate.isEmpty && existing != null)
          'createdDate': existing['createdDate'],
        'syncStatus': SyncStatusOffline.synced,
        'updatedAt': DateTime.now().millisecondsSinceEpoch,
      };
      if (existing == null) {
        final localId = await txn.insert(_table, payload);
        return TaskOfflineEntity.fromMap({...payload, 'localId': localId});
      }
      await txn.update(
        _table,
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
    final db = await _db.database;
    final row = serverId == null
        ? await _one(db, 'uuid', uuid!)
        : await _one(db, 'serverId', serverId);
    return row == null ? null : TaskOfflineEntity.fromMap(row);
  }

  Future<List<TaskOfflineEntity>> _rows(
    String? clause,
    List<Object?> args, {
    bool newestFirst = false,
  }) async {
    final db = await _db.database;
    final rows = await db.query(
      _table,
      where: 'accountScope = ?${clause == null ? '' : ' AND ($clause)'}',
      whereArgs: [accountScope, ...args],
      orderBy: newestFirst
          ? 'updatedAt DESC, localId DESC'
          : 'updatedAt ASC, localId ASC',
    );
    return rows.map(TaskOfflineEntity.fromMap).toList();
  }

  Future<List<TaskOfflineEntity>> getQueuedChanges() =>
      _rows('syncStatus != ?', [SyncStatusOffline.synced]);

  Future<List<TaskOfflineEntity>> getPending() =>
      _rows('syncStatus = ?', [SyncStatusOffline.pending]);

  Future<List<TaskOfflineEntity>> getPendingOrUpdated() => _rows(
    'syncStatus = ? OR syncStatus = ?',
    [SyncStatusOffline.pending, SyncStatusOffline.updated],
  );

  Future<List<TaskOfflineEntity>> getDeleted() =>
      _rows('syncStatus = ?', [SyncStatusOffline.deleted]);

  Future<List<TaskOfflineEntity>> getAllActive({String? calendarDay}) => _rows(
    'syncStatus != ?${calendarDay == null ? '' : ' AND substr(createdDate, 1, 10) = ?'}',
    [SyncStatusOffline.deleted, if (calendarDay != null) calendarDay],
    newestFirst: true,
  );

  Future<List<TaskReadVersion>> readVersions() async {
    final db = await _db.database;
    final rows = await db.query(
      _table,
      columns: const [
        'localId',
        'serverId',
        'clientRequestId',
        'revision',
        'syncStatus',
      ],
      where: 'accountScope = ?',
      whereArgs: [accountScope],
    );
    return rows
        .map(
          (row) => (
            localId: row['localId'] as int?,
            serverId: row['serverId'] as int?,
            clientRequestId: row['clientRequestId'] as String?,
            revision: row['revision'] as int,
            syncStatus: row['syncStatus'] as int,
          ),
        )
        .toList();
  }

  Future<void> markUpdatedByUuid({
    required String uuid,
    required String title,
    required String description,
    required String status,
  }) async {
    final db = await _db.database;
    await db.rawUpdate(
      'UPDATE $_table SET title=?,description=?,status=?,revision=revision+1,updatedAt=?,'
      'syncStatus=CASE WHEN syncStatus=? THEN ? '
      'WHEN serverId IS NULL THEN ? ELSE ? END '
      'WHERE accountScope=? AND uuid=? AND syncStatus!=?',
      [
        title,
        description,
        status,
        DateTime.now().millisecondsSinceEpoch,
        SyncStatusOffline.conflict,
        SyncStatusOffline.conflict,
        SyncStatusOffline.pending,
        SyncStatusOffline.updated,
        accountScope,
        uuid,
        SyncStatusOffline.deleted,
      ],
    );
  }

  Future<void> markDeletedByUuid(String uuid) async {
    final db = await _db.database;
    await db.transaction((txn) async {
      final row = await _one(txn, 'uuid', uuid);
      if (row == null) return;
      if (row['serverId'] == null && row['createBody'] == null) {
        // Nothing was dispatched on the v9 path. For v8 legacy drafts,
        // this is an explicit discard of a local row, never a server write.
        await txn.delete(
          _table,
          where: 'accountScope=? AND uuid=?',
          whereArgs: [accountScope, uuid],
        );
      } else {
        await txn.rawUpdate(
          'UPDATE $_table SET syncStatus=?,revision=revision+1,updatedAt=? '
          'WHERE accountScope=? AND uuid=? AND syncStatus!=?',
          [
            SyncStatusOffline.deleted,
            DateTime.now().millisecondsSinceEpoch,
            accountScope,
            uuid,
            SyncStatusOffline.deleted,
          ],
        );
      }
    });
  }

  /// Checkpoint the immutable POST body before any network I/O. A retry,
  /// another edit, or a restart cannot change what this request ID means.
  Future<TaskOfflineEntity?> stageCreate(int localId) async {
    final db = await _db.database;
    return db.transaction((txn) async {
      final data = await _one(txn, 'localId', localId);
      if (data == null) return null;
      final row = TaskOfflineEntity.fromMap(data);
      if (row.clientRequestId == null ||
          row.serverId != null ||
          row.syncStatus == SyncStatusOffline.conflict) {
        return null;
      }
      if (row.createBody != null && row.createRevision != null) return row;
      if (row.syncStatus != SyncStatusOffline.pending) return null;
      final body = jsonEncode({
        'clientRequestId': row.clientRequestId,
        'createdDate': row.createdDate,
        'title': row.title,
        'description': row.description ?? '',
        'status': row.status,
      });
      final patch = {'createBody': body, 'createRevision': row.revision};
      await txn.update(
        _table,
        patch,
        where: 'accountScope=? AND localId=?',
        whereArgs: [accountScope, localId],
      );
      return TaskOfflineEntity.fromMap({...data, ...patch});
    });
  }

  Future<bool> acknowledgeCreate({
    required int localId,
    required String requestId,
    required int submittedRevision,
    required int serverId,
    required bool serverDeleted,
  }) async {
    final db = await _db.database;
    return db.transaction((txn) async {
      final data = await _one(txn, 'localId', localId);
      if (data == null ||
          data['clientRequestId'] != requestId ||
          data['createRevision'] != submittedRevision ||
          data['serverId'] != null) {
        return false;
      }
      final status = data['syncStatus'];
      if (!serverDeleted) {
        final duplicate = await _one(txn, 'serverId', serverId);
        if (duplicate != null && duplicate['localId'] != localId) {
          // A legacy roster may have cached this server ID before it could
          // disclose the exact request ID. Only merge an untouched cache row.
          final duplicateRequest = duplicate['clientRequestId'];
          if (duplicate['syncStatus'] != SyncStatusOffline.synced ||
              (duplicateRequest != null && duplicateRequest != requestId)) {
            return false;
          }
          await txn.delete(
            _table,
            where: 'accountScope=? AND localId=?',
            whereArgs: [accountScope, duplicate['localId']],
          );
        }
      }
      const where = 'accountScope=? AND localId=?';
      final args = [accountScope, localId];
      if (serverDeleted && status == SyncStatusOffline.deleted) {
        return (await txn.delete(_table, where: where, whereArgs: args)) == 1;
      }
      final nextStatus = serverDeleted
          ? SyncStatusOffline.conflict
          : status == SyncStatusOffline.deleted
          ? SyncStatusOffline.deleted
          : data['revision'] == submittedRevision
          ? SyncStatusOffline.synced
          : SyncStatusOffline.updated;
      return (await txn.update(
            _table,
            {
              if (!serverDeleted) 'serverId': serverId,
              'syncStatus': nextStatus,
              'createRevision': null,
              'createBody': null,
            },
            where: where,
            whereArgs: args,
          )) ==
          1;
    });
  }

  Future<bool> markSynced({
    required int localId,
    required int serverId,
    required int expectedRevision,
    String? createdDate,
  }) async {
    final db = await _db.database;
    return (await db.update(
          _table,
          {
            'syncStatus': SyncStatusOffline.synced,
            if (createdDate != null) 'createdDate': createdDate,
          },
          where:
              'accountScope=? AND localId=? AND serverId=? AND revision=? '
              'AND syncStatus IN (?,?)',
          whereArgs: [
            accountScope,
            localId,
            serverId,
            expectedRevision,
            SyncStatusOffline.updated,
            SyncStatusOffline.pending,
          ],
        )) ==
        1;
  }

  Future<bool> acknowledgeDelete({
    required int localId,
    required int expectedRevision,
  }) async {
    final db = await _db.database;
    return (await db.delete(
          _table,
          where:
              'accountScope=? AND localId=? '
              'AND revision=? AND syncStatus=?',
          whereArgs: [
            accountScope,
            localId,
            expectedRevision,
            SyncStatusOffline.deleted,
          ],
        )) ==
        1;
  }

  Future<void> clearAllData() async {
    final db = await _db.database;
    await db.delete(_table, where: 'accountScope=?', whereArgs: [accountScope]);
  }
}
