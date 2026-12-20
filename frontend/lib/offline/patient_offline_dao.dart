import 'package:sqflite/sqflite.dart';
import 'dart:convert';

import 'app_database_offline.dart';
import 'patient_offline_entity.dart';
import 'sync_status_offline.dart';

class PatientOfflineDao {
  PatientOfflineDao({Database? database}) : _database = database;

  // Cached family members use a generated local-N-N key and are uploaded via
  // /api/families, never as standalone patients. This covers existing queues.
  static const _familyPreviewPattern = 'local-[0-9]*-[0-9]*';
  final Database? _database;
  Future<Database> get _db async =>
      _database ?? await AppDatabaseOffline().database;

  /// INSERT OR UPDATE
  Future<void> upsert(PatientOfflineEntity patient) async {
    final db = await _db;

    final payload = {
      ...patient.toMap(),
      'syncStatus': SyncStatusOffline.pending,
      'lastError': null,
      'conflictServerPayload': null,
    };

    if (patient.localId == null) {
      await db.insert('patients', payload);
    } else {
      await db.update(
        'patients',
        payload,
        where: 'localId = ?',
        whereArgs: [patient.localId],
      );
    }
  }

  Future<void> upsertSynced(PatientOfflineEntity patient) async {
    final db = await _db;

    await db.transaction((txn) async {
      final existing = patient.serverId == null
          ? <Map<String, Object?>>[]
          : await txn.query(
              'patients',
              where: 'serverId = ?',
              whereArgs: [patient.serverId],
              limit: 1,
            );
      final matches = existing.isNotEmpty
          ? existing
          : await txn.query(
              'patients',
              where: 'uuid = ?',
              whereArgs: [patient.uuid],
              limit: 1,
            );
      final payload = {
        ...patient.toMap(),
        'syncStatus': SyncStatusOffline.synced,
        'updatedAt': DateTime.now().millisecondsSinceEpoch,
        'retryCount': 0,
        'lastError': null,
        'conflictServerPayload': null,
      };

      if (matches.isEmpty) {
        await txn.insert('patients', payload);
        return;
      }
      // Fetching a list is never an acknowledgement of local edits, conflicts
      // or deletions, including when startup races with a sync.
      await txn.update(
        'patients',
        payload,
        where: 'localId = ? AND syncStatus = ?',
        whereArgs: [matches.first['localId'], SyncStatusOffline.synced],
      );
    });
  }

  ///  REQUIRED FOR UI (offline-first)
  Future<List<PatientOfflineEntity>> getAll() async {
    final db = await _db;

    final result = await db.query(
      'patients',
      where: 'syncStatus != ?',
      whereArgs: [SyncStatusOffline.deleted],
      orderBy: 'updatedAt DESC',
    );

    return result.map(PatientOfflineEntity.fromMap).toList();
  }

  Future<List<PatientOfflineEntity>> getPending() async {
    final db = await _db;
    final result = await db.query(
      'patients',
      where: 'syncStatus = ? AND uuid NOT GLOB ?',
      whereArgs: [SyncStatusOffline.pending, _familyPreviewPattern],
      orderBy: 'updatedAt ASC',
    );

    return result.map(PatientOfflineEntity.fromMap).toList();
  }

  Future<List<PatientOfflineEntity>> getConflicts() async {
    final db = await _db;
    final result = await db.query(
      'patients',
      where: 'syncStatus = ?',
      whereArgs: [SyncStatusOffline.conflict],
      orderBy: 'updatedAt DESC',
    );

    return result.map(PatientOfflineEntity.fromMap).toList();
  }

  Future<PatientOfflineEntity?> getByLocalId(int localId) async {
    final db = await _db;
    final result = await db.query(
      'patients',
      where: 'localId = ?',
      whereArgs: [localId],
      limit: 1,
    );
    if (result.isEmpty) return null;
    return PatientOfflineEntity.fromMap(result.first);
  }

  Future<PatientOfflineEntity?> getByUuid(String uuid) async {
    final db = await _db;
    final rows = await db.query('patients', where: 'uuid = ?', whereArgs: [uuid], limit: 1);
    return rows.isEmpty ? null : PatientOfflineEntity.fromMap(rows.single);
  }

  Future<int> getPendingCount() async {
    final db = await _db;
    final result = await db.rawQuery(
      'SELECT COUNT(*) AS c FROM patients WHERE syncStatus = ? AND uuid NOT GLOB ?',
      [SyncStatusOffline.pending, _familyPreviewPattern],
    );
    return (result.first['c'] as int?) ?? 0;
  }

  Future<int> getDeletedCount() async {
    final db = await _db;
    final result = await db.rawQuery(
      'SELECT COUNT(*) AS c FROM patients WHERE syncStatus = ?',
      [SyncStatusOffline.deleted],
    );
    return (result.first['c'] as int?) ?? 0;
  }

  Future<int> getConflictCount() async {
    final db = await _db;
    final result = await db.rawQuery(
      'SELECT COUNT(*) AS c FROM patients WHERE syncStatus = ?',
      [SyncStatusOffline.conflict],
    );
    return (result.first['c'] as int?) ?? 0;
  }

  // A failed attempt only belongs here if it is eligible for automatic retry.
  static const _retryableWhere =
      'retryCount > 0 AND (syncStatus = ? OR (syncStatus = ? AND uuid NOT GLOB ?))';
  static const _retryableArgs = [
    SyncStatusOffline.deleted,
    SyncStatusOffline.pending,
    _familyPreviewPattern,
  ];

  Future<int> getRetryQueueCount() async {
    final db = await _db;
    final result = await db.rawQuery(
      'SELECT COUNT(*) AS c FROM patients WHERE $_retryableWhere',
      _retryableArgs,
    );
    return (result.first['c'] as int?) ?? 0;
  }

  /// Retrieve all items in retry queue with their error details
  Future<List<PatientOfflineEntity>> getRetryQueue() async {
    final db = await _db;
    final result = await db.query(
      'patients',
      where: _retryableWhere,
      whereArgs: _retryableArgs,
      orderBy: 'retryCount DESC, updatedAt DESC',
    );
    return result.map(PatientOfflineEntity.fromMap).toList();
  }

  /// Counts only truly unsynced records.
  /// If a row already has serverId, it is considered synced/recoverable.
  Future<int> getUnsyncedCount() async {
    final db = await _db;
    final result = await db.rawQuery(
      'SELECT COUNT(*) AS c FROM patients WHERE syncStatus = ? AND serverId IS NULL',
      [SyncStatusOffline.pending],
    );
    return (result.first['c'] as int?) ?? 0;
  }

  /// Repairs stale rows where serverId exists but syncStatus remained pending.
  Future<void> reconcilePendingWithServerId() async {
    final db = await _db;
    await db.update(
      'patients',
      {
        'syncStatus': SyncStatusOffline.synced,
        'updatedAt': DateTime.now().millisecondsSinceEpoch,
      },
      where: 'syncStatus = ? AND serverId IS NOT NULL',
      whereArgs: [SyncStatusOffline.pending],
    );
  }

  Future<List<PatientOfflineEntity>> getDeleted() async {
    final db = await _db;
    final result = await db.query(
      'patients',
      where: 'syncStatus = ?',
      whereArgs: [SyncStatusOffline.deleted],
    );

    return result.map(PatientOfflineEntity.fromMap).toList();
  }

  Future<bool> markSynced({
    required int localId,
    required int serverId,
    required int updatedAt,
    String? baseHash,
    String? serverVersion,
    PatientOfflineEntity? expected,
    String? photoPath,
  }) async {
    final db = await _db;
    final count = await db.update(
      'patients',
      {
        'syncStatus': SyncStatusOffline.synced,
        'serverId': serverId,
        if (photoPath != null) 'photoPath': photoPath,
        'updatedAt': updatedAt,
        'retryCount': 0,
        'lastError': null,
        'baseHash': baseHash,
        'serverVersion': serverVersion,
        'conflictServerPayload': null,
      },
      where: expected == null
          ? 'localId = ?'
          : 'localId = ? AND updatedAt = ? AND syncStatus = ?',
      whereArgs: [
        localId,
        if (expected != null) ...[expected.updatedAt, expected.syncStatus],
      ],
    );
    return count == 1;
  }

  /// Family members are cached in this table for offline display, but are
  /// submitted through the family endpoint. Once that request succeeds, they
  /// must leave the patient sync queue even though they have no patient ID.
  /// Older queued family payloads have no clientTempId, so use the complete
  /// member identity as a compatibility fallback.
  Future<void> markFamilyMembersSynced(
    List<Map<String, dynamic>> members,
  ) async {
    if (members.isEmpty) return;

    final db = await _db;
    final now = DateTime.now().millisecondsSinceEpoch;
    final values = <String, Object?>{
      'syncStatus': SyncStatusOffline.synced,
      'retryCount': 0,
      'lastError': null,
      'conflictServerPayload': null,
      'updatedAt': now,
    };

    await db.transaction((txn) async {
      for (final member in members) {
        final clientTempId = (member['clientTempId'] ?? '').toString().trim();
        if (clientTempId.isNotEmpty) {
          await txn.update(
            'patients',
            values,
            where: 'uuid = ? AND syncStatus = ? AND serverId IS NULL',
            whereArgs: [clientTempId, SyncStatusOffline.pending],
          );
          continue;
        }

        await txn.update(
          'patients',
          values,
          where: '''
            syncStatus = ? AND serverId IS NULL AND uuid GLOB ?
            AND name = ? AND gender = ? AND age = ?
            AND dateOfBirth = ? AND phoneNumber = ?
          ''',
          whereArgs: [
            SyncStatusOffline.pending,
            _familyPreviewPattern,
            (member['patientName'] ?? member['name'] ?? '').toString(),
            (member['gender'] ?? '').toString(),
            int.tryParse((member['age'] ?? '').toString()) ?? 0,
            (member['dateOfBirth'] ?? '').toString(),
            (member['phoneNumber'] ?? '').toString(),
          ],
        );
      }
    });
  }

  Future<void> markDeleted(int localId) async {
    final db = await _db;
    await db.update(
      'patients',
      {'syncStatus': SyncStatusOffline.deleted},
      where: 'localId = ?',
      whereArgs: [localId],
    );
  }

  Future<void> markDeletedByUuid(String uuid) async {
    final db = await _db;
    await db.update(
      'patients',
      {
        'syncStatus': SyncStatusOffline.deleted,
        'updatedAt': DateTime.now().millisecondsSinceEpoch,
        'lastError': null,
        'conflictServerPayload': null,
      },
      where: 'uuid = ?',
      whereArgs: [uuid],
    );
  }

  /// Hard delete patient from offline storage (used when deleted online)
  Future<void> hardDeleteByUuid(String uuid) async {
    final db = await _db;
    await db.delete('patients', where: 'uuid = ?', whereArgs: [uuid]);
  }

  Future<void> updateDescriptionByUuid({
    required String uuid,
    required String description,
  }) async {
    final db = await _db;
    await db.transaction((txn) async {
      final rows = await txn.query(
        'patients',
        columns: ['syncStatus'],
        where: 'uuid = ?',
        whereArgs: [uuid],
        limit: 1,
      );
      final preserveConflict =
          true &&
          rows.isNotEmpty &&
          rows.first['syncStatus'] == SyncStatusOffline.conflict;
      await txn.update(
        'patients',
        {
          'description': description,
          'updatedAt': DateTime.now().millisecondsSinceEpoch,
          'syncStatus': preserveConflict
              ? SyncStatusOffline.conflict
              : SyncStatusOffline.pending,
          if (!preserveConflict) 'lastError': null,
          if (!preserveConflict) 'conflictServerPayload': null,
        },
        where: 'uuid = ?',
        whereArgs: [uuid],
      );
    });
  }

  Future<void> updatePatientByUuid({
    required String uuid,
    required String name,
    required String gender,
    required int age,
    required String dateOfBirth,
    required String address,
    required String phoneNumber,
    required String description,
    bool markPending = true,
    String? expectedServerVersion,
    int? serverId,
  }) async {
    final db = await _db;
    final nextSyncStatus = markPending
        ? SyncStatusOffline.pending
        : SyncStatusOffline.synced;

    final baseHash = patientSyncFingerprint(
      name: name,
      gender: gender,
      age: age,
      dateOfBirth: dateOfBirth,
      address: address,
      phoneNumber: phoneNumber,
      description: description,
    );

    await db.transaction((txn) async {
      final rows = await txn.query(
        'patients',
        columns: ['syncStatus', 'updatedAt'],
        where: 'uuid = ?',
        whereArgs: [uuid],
        limit: 1,
      );
      if (rows.isEmpty || rows.first['syncStatus'] == SyncStatusOffline.deleted) {
        throw StateError('Patient is no longer available for editing');
      }
      final previousClock = rows.first['updatedAt'] as int;
      final clock = DateTime.now().millisecondsSinceEpoch;
      final preserveConflict =
          markPending &&
          rows.isNotEmpty &&
          rows.first['syncStatus'] == SyncStatusOffline.conflict;
      await txn.update(
        'patients',
        {
          if (serverId != null) 'serverId': serverId,
          'name': name,
          'gender': gender,
          'age': age,
          'dateOfBirth': dateOfBirth,
          'address': address,
          'phoneNumber': phoneNumber,
          'description': description,
          'updatedAt': clock > previousClock ? clock : previousClock + 1,
          'serverVersion': expectedServerVersion,
          'syncStatus': preserveConflict
              ? SyncStatusOffline.conflict
              : nextSyncStatus,
          if (!preserveConflict) 'lastError': null,
          if (!preserveConflict) 'conflictServerPayload': null,
          if (!markPending) 'retryCount': 0,
          if (!markPending) 'baseHash': baseHash,
        },
        where: 'uuid = ?',
        whereArgs: [uuid],
      );
    });
  }

  Future<void> markRetryFailure({
    required int localId,
    required String error,
  }) async {
    final db = await _db;
    await db.rawUpdate(
      'UPDATE patients SET retryCount = retryCount + 1, lastError = ?, updatedAt = ? WHERE localId = ?',
      [error, DateTime.now().millisecondsSinceEpoch, localId],
    );
  }

  Future<void> markConflict({
    required int localId,
    int? serverId,
    required Map<String, dynamic> serverPayload,
    required String reason,
    PatientOfflineEntity? expected,
  }) async {
    final db = await _db;
    await db.update(
      'patients',
      {
        'syncStatus': SyncStatusOffline.conflict,
        if (serverId != null) 'serverId': serverId,
        'conflictServerPayload': jsonEncode(serverPayload),
        'lastError': reason,
        'retryCount': 0,
        'updatedAt': DateTime.now().millisecondsSinceEpoch,
      },
      where: expected == null ? 'localId = ?' : 'localId = ? AND updatedAt = ? AND syncStatus = ?',
      whereArgs: [localId, if (expected != null) ...[expected.updatedAt, expected.syncStatus]],
    );
  }

  Future<bool> resolveConflictKeepServer({
    required int localId,
    required int serverId,
    required String name,
    required String gender,
    required int age,
    required String dateOfBirth,
    required String address,
    required String phoneNumber,
    required String description,
    required String? photoPath,
    required String baseHash,
    String? serverVersion,
    required PatientOfflineEntity expected,
  }) async {
    final db = await _db;
    final count = await db.update(
      'patients',
      {
        'serverId': serverId,
        'name': name,
        'gender': gender,
        'age': age,
        'dateOfBirth': dateOfBirth,
        'address': address,
        'phoneNumber': phoneNumber,
        'description': description,
        'photoPath': photoPath,
        'syncStatus': SyncStatusOffline.synced,
        'retryCount': 0,
        'lastError': null,
        'baseHash': baseHash,
        'serverVersion': serverVersion,
        'conflictServerPayload': null,
        'updatedAt': DateTime.now().millisecondsSinceEpoch,
      },
      where: 'localId = ? AND updatedAt = ? AND syncStatus = ?',
      whereArgs: [localId, expected.updatedAt, expected.syncStatus],
    );
    return count == 1;
  }

  Future<void> clearConflictAndSetPending(int localId) async {
    final db = await _db;
    await db.update(
      'patients',
      {
        'syncStatus': SyncStatusOffline.pending,
        'lastError': null,
        'conflictServerPayload': null,
        'updatedAt': DateTime.now().millisecondsSinceEpoch,
      },
      where: 'localId = ?',
      whereArgs: [localId],
    );
  }

  /// Update photPath after successful server sync
  Future<void> updatePhotoPathByLocalId({
    required int localId,
    required String photoPath,
  }) async {
    final db = await _db;
    await db.update(
      'patients',
      {
        'photoPath': photoPath,
        'updatedAt': DateTime.now().millisecondsSinceEpoch,
      },
      where: 'localId = ?',
      whereArgs: [localId],
    );
  }

  /// Clear all offline patient data
  Future<void> clearAllData() async {
    final db = await _db;
    await db.delete('patients');
  }
}

/// Legacy-compatible snapshot of the fields this client edits offline.
String patientSyncFingerprint({
  required String name,
  required String gender,
  required int age,
  required String dateOfBirth,
  required String address,
  required String phoneNumber,
  required String description,
}) {
  final date = dateOfBirth.trim();
  return [
    name.trim().toLowerCase(),
    gender.trim().toLowerCase(),
    age,
    date.length >= 10 ? date.substring(0, 10) : date,
    address.trim().toLowerCase(),
    phoneNumber.replaceAll(RegExp(r'\D'), ''),
    description.trim().toLowerCase(),
  ].join('|');
}
