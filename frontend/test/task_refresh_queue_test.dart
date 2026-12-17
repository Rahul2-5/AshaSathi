import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/offline/app_database_offline.dart';
import 'package:frontend/offline/connectivity_service.dart';
import 'package:frontend/offline/task_offline_dao.dart';
import 'package:frontend/offline/task_offline_entity.dart';
import 'package:frontend/services/task_service.dart';
import 'package:frontend/task/task_model.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class FixtureConnectivity extends ConnectivityService {
  @override
  Future<bool> isOnline() async => true;
}

TaskOfflineEntity fixture(int serverId, String uuid) => TaskOfflineEntity(
  uuid: uuid,
  serverId: serverId,
  title: 'Original fixture $serverId',
  description: 'Before refresh',
  status: 'PENDING',
  createdDate: '2026-12-17',
);

Map<String, Object> serverFixture(int serverId) => {
  'id': serverId,
  'title': 'Remote fixture $serverId',
  'description': 'From server',
  'status': 'PENDING',
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory isolated;
  final dao = TaskOfflineDao();
  final service = TaskService(
    baseUrl: 'https://task-fixture.invalid/api/tasks',
    connectivity: FixtureConnectivity(),
  );

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    isolated = await Directory.systemTemp.createTemp(
      'ashasathi-task-fixtures-',
    );
    await databaseFactory.setDatabasesPath(isolated.path);
  });

  setUp(dao.clearAllData);

  tearDownAll(() async {
    await (await AppDatabaseOffline().database).close();
    await isolated.delete(recursive: true);
  });

  test(
    'server refresh cannot clear a queued update or revive a deleted task',
    () async {
      for (final id in [1, 2, 3]) {
        await dao.upsertSynced(fixture(id, 'local-$id'));
      }
      await dao.markUpdatedByUuid(
        uuid: 'local-1',
        title: 'Edited offline',
        description: 'Queue this',
        status: 'COMPLETED',
      );
      await dao.markDeletedByUuid('local-2');
      await dao.insert(
        TaskOfflineEntity(
          uuid: 'local-new',
          title: 'Offline creation',
          description: 'Queue this',
          status: 'PENDING',
          createdDate: '2026-12-17',
        ),
      );

      final tasks = await http.runWithClient(
        () => service.fetchTodayTasks('synthetic-token'),
        () => MockClient((request) async {
          expect(request.method, 'GET');
          expect(request.url.host, 'task-fixture.invalid');
          expect(request.url.path, '/api/tasks/today');
          return http.Response(
            jsonEncode([
              for (final id in [1, 2, 3, 4]) serverFixture(id),
            ]),
            200,
          );
        }),
      );
      expect(tasks.map((t) => t.id), unorderedEquals([null, 1, 3, 4]));
      expect(tasks.singleWhere((t) => t.id == 1).status, TaskStatus.completed);
      expect(tasks.singleWhere((t) => t.id == 1).title, 'Edited offline');
      expect(tasks.singleWhere((t) => t.id == 3).uuid, 'local-3');
      expect(tasks.singleWhere((t) => t.id == 3).title, 'Remote fixture 3');
      expect(
        (await dao.getPendingOrUpdated()).map((t) => t.uuid),
        unorderedEquals(['local-1', 'local-new']),
      );
      expect((await dao.getDeleted()).single.uuid, 'local-2');
    },
  );

  test(
    'first sync acknowledgement unlocks refresh without rebasing the UUID',
    () async {
      await dao.upsertSynced(fixture(1, 'local-1'));
      await dao.markUpdatedByUuid(
        uuid: 'local-1',
        title: 'Edited offline',
        description: 'Queue this',
        status: 'COMPLETED',
      );
      final pending = (await dao.getPendingOrUpdated()).single;
      await dao.markSynced(localId: pending.localId!, serverId: 1);
      final tasks = await http.runWithClient(
        () => service.fetchTodayTasks('synthetic-token'),
        () => MockClient(
          (_) async => http.Response(jsonEncode([serverFixture(1)]), 200),
        ),
      );
      expect(tasks.single.title, 'Remote fixture 1');
      expect(tasks.single.uuid, 'local-1');
      expect(await dao.getPendingOrUpdated(), isEmpty);
    },
  );
}
