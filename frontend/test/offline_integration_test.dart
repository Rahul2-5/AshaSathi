import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/offline/app_database_offline.dart';
import 'package:frontend/offline/patient_offline_dao.dart';
import 'package:frontend/offline/patient_offline_entity.dart';
import 'package:frontend/offline/sync_status_offline.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'a fabricated offline patient persists in a disposable SQLite file',
    () async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      final isolated = await Directory.systemTemp.createTemp('asha-qa-db-');
      addTearDown(() => isolated.delete(recursive: true));
      await databaseFactory.setDatabasesPath(isolated.path);

      final db = await AppDatabaseOffline().database;
      final path = db.path;
      try {
        await PatientOfflineDao(database: db).upsert(
          PatientOfflineEntity(
            uuid: 'disposable-patient-1',
            name: 'QA fixture',
            gender: '',
            age: 30,
            dateOfBirth: '',
            address: '',
            phoneNumber: '',
            description: 'Fabricated offline draft',
          ),
        );
      } finally {
        await db.close();
      }

      final reopened = await databaseFactory.openDatabase(path);
      try {
        final rows = await PatientOfflineDao(database: reopened).getAll();
        expect(rows.single.uuid, 'disposable-patient-1');
        expect(rows.single.description, 'Fabricated offline draft');
        expect(rows.single.syncStatus, SyncStatusOffline.pending);
      } finally {
        await reopened.close();
      }
    },
  );
}
