import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import 'app_database_offline.dart';
import 'draft_session_provenance.dart';

class FamilyOfflineService {
  /// Stores a family registration until the backend acknowledges it and
  /// returns the row ID so callers can remove only this registration later.
  Future<int> saveFamilyOffline({
    required Map<String, dynamic> familyInfo,
    required List<Map<String, dynamic>> patients,
    String? token,
  }) async {
    final db = await AppDatabaseOffline().database;
    final now = DateTime.now().millisecondsSinceEpoch;
    final proposed = familyInfo['clientRequestId'];
    final requestId = proposed is String && proposed.trim().isNotEmpty
        ? proposed.trim()
        : const Uuid().v4();
    final payload = {
      'familyInfo': {...familyInfo, 'clientRequestId': requestId},
      'patients': patients,
      'createdAt': now,
      'syncAttempts': 0,
      'lastError': null,
    };

    final localId = await db.insert(AppDatabaseOffline.pendingFamilyTable, {
      'payload': jsonEncode(payload),
      'createdAt': now,
      'syncAttempts': 0,
      'lastError': null,
    });
    if (token != null &&
        !await DraftSessionProvenance.record(
          token,
          DraftSessionProvenance.familyKey(localId, requestId: requestId),
        )) {
      throw StateError('Could not record this family registration session.');
    }
    debugPrint('[FamilyOfflineService] Saved family offline in SQLite');
    return localId;
  }

  Future<List<Map<String, dynamic>>> getPendingFamilies() async {
    final db = await AppDatabaseOffline().database;
    final rows = await db.query(
      AppDatabaseOffline.pendingFamilyTable,
      orderBy: 'createdAt ASC, localId ASC',
    );

    return rows.map((row) {
      final payload =
          jsonDecode(row['payload'] as String) as Map<String, dynamic>;
      payload['localId'] = row['localId'];
      payload['syncAttempts'] = row['syncAttempts'];
      payload['lastError'] = row['lastError'];
      return payload;
    }).toList();
  }

  static String? provenanceKey(Map<String, dynamic> family) {
    final info = family['familyInfo'];
    final requestId = info is Map ? info['clientRequestId'] : null;
    final id = family['localId'];
    // Include the immutable request ID as well as the SQLite row ID. A
    // restored or reset database must not reuse another draft's proof.
    if (id is! int || requestId is! String || requestId.isEmpty) return null;
    return DraftSessionProvenance.familyKey(id, requestId: requestId);
  }

  Future<List<Map<String, dynamic>>> getPendingFamiliesFor(String token) async {
    final families = await getPendingFamilies();
    return [
      for (final family in families)
        if (provenanceKey(family) case final key?)
          if (await DraftSessionProvenance.owns(token, key)) family,
    ];
  }

  Future<void> replacePendingFamilies(
    List<Map<String, dynamic>> families,
  ) async {
    final db = await AppDatabaseOffline().database;
    await db.transaction((txn) async {
      await txn.delete(AppDatabaseOffline.pendingFamilyTable);
      for (final family in families) {
        final createdAt =
            (family['createdAt'] as num?)?.toInt() ??
            DateTime.now().millisecondsSinceEpoch;
        await txn.insert(AppDatabaseOffline.pendingFamilyTable, {
          'payload': jsonEncode({
            'familyInfo': family['familyInfo'],
            'patients': family['patients'],
            'createdAt': createdAt,
            'syncAttempts': family['syncAttempts'] ?? 0,
            'lastError': family['lastError'],
          }),
          'createdAt': createdAt,
          'syncAttempts': (family['syncAttempts'] as num?)?.toInt() ?? 0,
          'lastError': family['lastError']?.toString(),
        });
      }
    });
  }

  Future<void> markFamilySynced(int index) async {
    final rows = await _orderedRows();
    if (index < 0 || index >= rows.length) return;

    final db = await AppDatabaseOffline().database;
    await db.delete(
      AppDatabaseOffline.pendingFamilyTable,
      where: 'localId = ?',
      whereArgs: [rows[index]['localId']],
    );
  }

  Future<void> deletePendingFamily(int localId) async {
    final db = await AppDatabaseOffline().database;
    await db.delete(
      AppDatabaseOffline.pendingFamilyTable,
      where: 'localId = ?',
      whereArgs: [localId],
    );
  }

  Future<void> updateSyncError({
    required int index,
    required String error,
  }) async {
    final rows = await _orderedRows();
    if (index < 0 || index >= rows.length) return;

    final row = rows[index];
    final attempts = ((row['syncAttempts'] as num?)?.toInt() ?? 0) + 1;
    final payload =
        jsonDecode(row['payload'] as String) as Map<String, dynamic>;
    payload['lastError'] = error;
    payload['syncAttempts'] = attempts;

    final db = await AppDatabaseOffline().database;
    await db.update(
      AppDatabaseOffline.pendingFamilyTable,
      {
        'payload': jsonEncode(payload),
        'syncAttempts': attempts,
        'lastError': error,
      },
      where: 'localId = ?',
      whereArgs: [row['localId']],
    );
  }

  Future<void> clearPending() async {
    final db = await AppDatabaseOffline().database;
    await db.delete(AppDatabaseOffline.pendingFamilyTable);
  }

  Future<List<Map<String, Object?>>> _orderedRows() async {
    final db = await AppDatabaseOffline().database;
    return db.query(
      AppDatabaseOffline.pendingFamilyTable,
      orderBy: 'createdAt ASC, localId ASC',
    );
  }
}
