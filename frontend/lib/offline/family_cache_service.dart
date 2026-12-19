import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import '../patient/family_model.dart';
import 'app_database_offline.dart';

class FamilyCacheService {
  static const _scopeKey = '_cachedBySession';

  static bool _owned(Map<String, Object?> row, String scope) {
    final payload = jsonDecode(row['payload'] as String);
    return payload is Map && payload[_scopeKey] == scope;
  }

  Future<void> saveFamilies(
    List<FamilyRecord> families, {
    required String scope,
  }) async {
    final db = await AppDatabaseOffline().database;
    final now = DateTime.now().millisecondsSinceEpoch;
    await db.transaction((txn) async {
      final existing = await txn.query(AppDatabaseOffline.cachedFamilyTable);
      for (final row in existing.where((row) => _owned(row, scope))) {
        await txn.delete(
          AppDatabaseOffline.cachedFamilyTable,
          where: 'familyId = ?',
          whereArgs: [row['familyId']],
        );
      }
      for (final family in families) {
        await txn.insert(AppDatabaseOffline.cachedFamilyTable, {
          'familyId': family.id,
          'payload': jsonEncode({...family.toJson(), _scopeKey: scope}),
          'updatedAt': now,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }
    });
  }

  Future<void> upsertFamily(
    FamilyRecord family, {
    required String scope,
  }) async {
    final db = await AppDatabaseOffline().database;
    await db.insert(AppDatabaseOffline.cachedFamilyTable, {
      'familyId': family.id,
      'payload': jsonEncode({...family.toJson(), _scopeKey: scope}),
      'updatedAt': DateTime.now().millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> removeFamilyById(int familyId, {required String scope}) async {
    final db = await AppDatabaseOffline().database;
    await db.transaction((txn) async {
      final rows = await txn.query(
        AppDatabaseOffline.cachedFamilyTable,
        where: 'familyId = ?',
        whereArgs: [familyId],
      );
      if (rows.isEmpty || !_owned(rows.first, scope)) return;
      await txn.delete(
        AppDatabaseOffline.cachedFamilyTable,
        where: 'familyId = ?',
        whereArgs: [familyId],
      );
    });
  }

  Future<List<FamilyRecord>> loadFamilies({required String scope}) async {
    final db = await AppDatabaseOffline().database;
    final rows = await db.query(
      AppDatabaseOffline.cachedFamilyTable,
      orderBy: 'updatedAt DESC',
    );
    return [
      for (final row in rows.where((row) => _owned(row, scope)))
        FamilyRecord.fromJson(
          jsonDecode(row['payload'] as String) as Map<String, dynamic>,
        ),
    ];
  }

  Future<void> clear() async {
    final db = await AppDatabaseOffline().database;
    await db.delete(AppDatabaseOffline.cachedFamilyTable);
  }
}
