import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/offline/app_database_offline.dart';
import 'package:frontend/offline/connectivity_service.dart';
import 'package:frontend/offline/task_offline_dao.dart';
import 'package:frontend/offline/task_account_scope.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:frontend/offline/task_offline_entity.dart';
import 'package:frontend/services/task_service.dart';
import 'package:frontend/task/task_model.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class FixtureConnectivity extends ConnectivityService {
  FixtureConnectivity([this.online = true]);
  final bool online;
  @override
  Future<bool> isOnline() async => online;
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
  late TaskOfflineDao dao;
  const baseUrl = 'https://task-fixture.invalid/api/tasks';
  final service = TaskService(
    baseUrl: 'https://task-fixture.invalid/api/tasks',
    connectivity: FixtureConnectivity(),
    now: () => DateTime(2026, 12, 17, 12),
  );

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    isolated = await Directory.systemTemp.createTemp(
      'ashasathi-task-fixtures-',
    );
    await databaseFactory.setDatabasesPath(isolated.path);
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    dao = TaskOfflineDao(
      (await TaskAccountScope.remember('fixture', 1, tasksUrl: baseUrl))!,
    );
    await TaskAccountScope.remember('synthetic-token', 1, tasksUrl: baseUrl);
    await dao.clearAllData();
  });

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

  test('offline Today and failed network reads use the original calendar day, not last edit', () async {
    for (final date in [
      '2026-12-16',
      '2026-12-17T02:30:00.000',
      '2026-12-18',
      '',
    ]) {
      await dao.insert(
        TaskOfflineEntity(
          uuid: 'day-$date',
          title: 'Fixture',
          status: 'PENDING',
          createdDate: date,
        ),
      );
    }
    await dao.insert(
      TaskOfflineEntity(
        uuid: 'deleted',
        title: 'Fixture',
        status: 'PENDING',
        createdDate: '2026-12-17',
      ),
    );
    await dao.markDeletedByUuid('deleted');
    final offline = TaskService(
      baseUrl: baseUrl,
      connectivity: FixtureConnectivity(false),
      now: () => DateTime(2026, 12, 17),
    );
    Future<void> expectToday(Future<List<TaskModel>> response) async {
      expect((await response).map((x) => x.uuid), [
        'day-2026-12-17T02:30:00.000',
      ]);
    }

    await expectToday(offline.fetchTodayTasks('fixture'));
    await expectToday(
      http.runWithClient(
        () => service.fetchTodayTasks('fixture'),
        () => MockClient((_) async => http.Response('', 503)),
      ),
    );
    await expectToday(
      http.runWithClient(
        () => service.fetchTodayTasks('fixture'),
        () => MockClient((_) async => throw const SocketException('synthetic')),
      ),
    );
    await expectToday(
      http.runWithClient(
        () => service.fetchTodayTasks('fixture'),
        () => MockClient((_) async => http.Response('[]', 200)),
      ),
    );
    expect(
      await dao.getPendingOrUpdated(),
      hasLength(4),
    ); // Older pending work still syncs.
  });

  test(
    'Today preserves server date, nullable fields and valid sibling rows',
    () async {
      final result = await http.runWithClient(
        () => service.fetchTodayTasks('fixture'),
        () => MockClient(
          (_) async => http.Response(
            jsonEncode([
              null,
              {'id': 'not-an-id', 'title': 'Bad identity'},
              {
                'id': '7',
                'title': null,
                'description': null,
                'status': null,
                'createdDate': '2026-12-16',
              },
              {
                'id': 8,
                'title': 'Fixture',
                'status': 'IN_PROGRESS',
                'createdDate': '2026-12-17',
              },
            ]),
            200,
          ),
        ),
      );
      expect(result.map((x) => x.id), unorderedEquals([7, 8]));
      final incomplete = result.singleWhere((x) => x.id == 7);
      expect(incomplete.createdDate, '2026-12-16');
      expect(incomplete.status, TaskStatus.unknown);
      expect(incomplete.isOpen, isFalse);
      expect(incomplete.isCompleted, isFalse);
      expect(incomplete.description, isEmpty);
      expect(incomplete.title, isEmpty);
      expect(incomplete.toJson, throwsStateError);
      expect(
        result.singleWhere((x) => x.id == 8).status,
        TaskStatus.inProgress,
      );
      final offline = TaskService(
        baseUrl: baseUrl,
        connectivity: FixtureConnectivity(false),
        now: () => DateTime(2026, 12, 17),
      );
      expect((await offline.fetchTodayTasks('fixture')).map((x) => x.id), [8]);
    },
  );

  test(
    'edit without a returned creation date does not promote an older task',
    () async {
      await dao.upsertSynced(
        TaskOfflineEntity(
          uuid: 'prior',
          serverId: 4,
          title: 'Fixture',
          status: 'PENDING',
          createdDate: '2026-12-16',
        ),
      );
      await http.runWithClient(
        () => service.updateTask(
          TaskModel(
            id: 4,
            uuid: 'prior',
            title: 'Changed',
            description: '',
            status: TaskStatus.completed,
          ),
          'fixture',
        ),
        () => MockClient((_) async => http.Response('', 204)),
      );
      final row = (await dao.getAllActive()).single;
      expect(row.createdDate, '2026-12-16');
      expect(row.status, 'COMPLETED');
      expect(await dao.getAllActive(calendarDay: '2026-12-17'), isEmpty);
    },
  );
}
