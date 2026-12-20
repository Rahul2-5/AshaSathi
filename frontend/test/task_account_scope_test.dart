import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/offline/app_database_offline.dart';
import 'package:frontend/offline/connectivity_service.dart';
import 'package:frontend/offline/task_account_scope.dart';
import 'package:frontend/offline/task_offline_dao.dart';
import 'package:frontend/offline/task_offline_entity.dart';
import 'package:frontend/offline/task_sync_service.dart';
import 'package:frontend/providers/task_provider.dart';
import 'package:frontend/services/task_service.dart';
import 'package:frontend/task/task_model.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:uuid/uuid.dart';

const base = 'https://tasks-fixture.invalid/api/tasks';
const sessionA = 'synthetic-A';
const sessionB = 'synthetic-B';

class _Connection extends ConnectivityService {
  _Connection(this.online);
  final bool online;
  @override
  Future<bool> isOnline() async => online;
}

TaskOfflineEntity draft(String uuid, String title, {int? serverId}) =>
    TaskOfflineEntity(
      uuid: uuid,
      title: title,
      status: 'PENDING',
      createdDate: '2026-12-17',
      serverId: serverId,
      clientRequestId: serverId == null ? const Uuid().v4() : null,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late TaskOfflineDao a;
  late TaskOfflineDao b;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    dir = await Directory.systemTemp.createTemp('ashasathi-scope-fixture-');
    await databaseFactory.setDatabasesPath(dir.path);
    // Seed a v7 checkout to exercise the same additive migration installed
    // devices receive; the legacy task never receives a guessed owner.
    final v7 = await databaseFactory.openDatabase(
      '${dir.path}/asha_sathi_offline.db',
      options: OpenDatabaseOptions(
        version: 7,
        onCreate: (db, _) async {
          await db.execute(
            'CREATE TABLE patients (localId INTEGER PRIMARY KEY)',
          );
          await db.execute('''
            CREATE TABLE tasks (
              localId INTEGER PRIMARY KEY AUTOINCREMENT,
              uuid TEXT NOT NULL UNIQUE, serverId INTEGER, title TEXT NOT NULL,
              description TEXT, status TEXT NOT NULL, createdDate TEXT NOT NULL,
              syncStatus INTEGER NOT NULL, updatedAt INTEGER NOT NULL
            )
          ''');
          await db.insert(
            AppDatabaseOffline.taskTable,
            draft('original-row', 'Legacy').toMap(),
          );
        },
      ),
    );
    await v7.close();
  });
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    a = TaskOfflineDao(
      (await TaskAccountScope.remember(sessionA, 101, tasksUrl: base))!,
    );
    b = TaskOfflineDao(
      (await TaskAccountScope.remember(sessionB, 202, tasksUrl: base))!,
    );
    await a.clearAllData();
    await b.clearAllData();
  });
  tearDownAll(() async {
    await (await AppDatabaseOffline().database).close();
    await dir.delete(recursive: true);
  });

  TaskService service({bool online = false, bool Function(String)? active}) =>
      TaskService(
        baseUrl: base,
        connectivity: _Connection(online),
        now: () => DateTime(2026, 12, 17, 12),
        isCurrentSession: active,
      );

  test(
    'scoped offline lists retain other queues and do not adopt legacy rows',
    () async {
      final db = await AppDatabaseOffline().database;
      expect(await db.getVersion(), 9);
      final patientColumns = await db.rawQuery('PRAGMA table_info(patients)');
      expect(
        patientColumns.any((row) => row['name'] == 'serverVersion'),
        isTrue,
      );
      await a.insert(draft('shared-fixture-id', 'Account A'));
      await b.insert(draft('shared-fixture-id', 'Account B'));

      expect(
        (await service().fetchTodayTasks(sessionA)).single.title,
        'Account A',
      );
      expect(
        (await service().fetchTodayTasks(sessionB)).single.title,
        'Account B',
      );
      final rotated = await TaskAccountScope.remember(
        'synthetic-A-later',
        101,
        tasksUrl: base,
      );
      expect(rotated, a.accountScope);
      expect(
        (await service().fetchTodayTasks('synthetic-A-later')).single.title,
        'Account A',
      );

      await TaskSyncService(baseUrl: base).resetForToken(sessionB);
      expect(await b.getPending(), isEmpty);
      expect((await a.getPending()).single.title, 'Account A');
      expect(
        (await db.query(AppDatabaseOffline.taskTable)).single['title'],
        'Legacy',
      );
    },
  );

  test(
    'a legacy session can receive its scope from the verified API',
    () async {
      const token = 'legacy-session-without-id';
      expect(await TaskAccountScope.forToken(token, tasksUrl: base), isNull);
      final result = await http.runWithClient(
        () => service(online: true).fetchTodayTasks(token),
        () => MockClient(
          (_) async => http.Response(
            '[{"id":7,"title":"Verified fixture","status":"PENDING"}]',
            200,
            headers: const {'X-AshaSathi-Account-Id': '101'},
          ),
        ),
      );
      expect(result.single.title, 'Verified fixture');
      expect(
        await TaskAccountScope.forToken(token, tasksUrl: base),
        a.accountScope,
      );
      expect((await service().fetchTodayTasks(token)).single.id, 7);
    },
  );

  test('a sign-in rejection hides cached rows; no ownership guessed', () async {
    await a.insert(draft('before-denial', 'Saved'));
    for (final code in [401, 403]) {
      final token = 'fixture-$code';
      await TaskAccountScope.remember(token, 101, tasksUrl: base);
      await expectLater(
        http.runWithClient(
          () => service(online: true).fetchTodayTasks(token),
          () => MockClient((_) async => http.Response('', code)),
        ),
        throwsA(isA<TaskSessionRequired>()),
      );
      await expectLater(
        service().fetchTodayTasks(token),
        throwsA(isA<TaskSessionRequired>()),
      );
    }
    expect((await a.getPending()).single.title, 'Saved');
    expect(
      await TaskAccountScope.forToken(
        sessionA,
        tasksUrl: 'https://other.invalid/api/tasks',
      ),
      isNull,
    );
  });

  test(
    'an in-flight sync cannot drain the previous account after a switch',
    () async {
      await a.insert(draft('first-a', 'Account A one'));
      await a.insert(draft('second-a', 'Account A two'));
      await b.insert(draft('only-b', 'Account B'));
      final deleted = await a.upsertSynced(
        draft('deleted-a', 'Delete A', serverId: 51),
      );
      await a.markDeletedByUuid(deleted.uuid);
      var active = sessionA;
      final sync = TaskSyncService(
        baseUrl: base,
        connectivity: _Connection(true),
        isCurrentSession: (token) => token == active,
      );
      final started = Completer<void>();
      final allowFirst = Completer<http.Response>();
      final seen = <(String?, String, String)>[];
      const contract = {'X-AshaSathi-Task-Contract': 'idempotent-v1'};
      final originalBody = Completer<Map<String, dynamic>>();
      http.Response receipt(Map<String, dynamic> payload, int id) =>
          http.Response(
            jsonEncode({
              'id': id,
              'clientRequestId': payload['clientRequestId'],
              'createdDate': payload['createdDate'],
            }),
            201,
            headers: contract,
          );
      await http.runWithClient(
        () async {
          final original = sync.sync(sessionA);
          await started.future;
          active = sessionB;
          expect(await sync.sync(sessionB), isTrue);
          allowFirst.complete(receipt(await originalBody.future, 40));
          expect(await original, isFalse);
        },
        () => MockClient((req) async {
          if (req.method == 'GET') {
            return http.Response('[]', 200, headers: contract);
          }
          final payload = jsonDecode(req.body) as Map<String, dynamic>;
          final title = payload['title'] as String;
          final bearer = req.headers['authorization'];
          seen.add((bearer, req.method, title));
          if (bearer == 'Bearer $sessionA') {
            originalBody.complete(payload);
            started.complete();
            return allowFirst.future;
          }
          return receipt(payload, 41);
        }),
      );
      expect(seen, [
        ('Bearer $sessionA', 'POST', 'Account A one'),
        ('Bearer $sessionB', 'POST', 'Account B'),
      ]);
      expect((await a.getPending()).single.uuid, 'second-a');
      expect((await a.getDeleted()).single.uuid, 'deleted-a');
      expect(await b.getPending(), isEmpty);
    },
  );

  test(
    'late task read cannot repopulate the previous account’s screen',
    () async {
      var active = sessionA;
      final started = Completer<void>();
      final release = Completer<http.Response>();
      final sut = TaskListNotifier(
        service(online: true, active: (t) => t == active),
        isCurrentSession: (t) => t == active,
      );
      addTearDown(sut.dispose);
      final states = <TaskListState>[];
      sut.addListener(states.add);
      await http.runWithClient(
        () async {
          final pending = sut.loadTasks(sessionA);
          await started.future;
          active = sessionB;
          sut.sessionChanged(sessionB);
          await sut.loadTasks(sessionB);
          release.complete(
            http.Response(
              '[{"id":1,"title":"Earlier session","status":"PENDING"}]',
              200,
            ),
          );
          await pending;
        },
        () => MockClient((request) async {
          if (request.headers['authorization'] == 'Bearer $sessionA') {
            started.complete();
            return release.future;
          }
          return http.Response(
            '[{"id":1,"title":"Current session","status":"COMPLETED"}]',
            200,
          );
        }),
      );
      expect(states.last.tasks.single.title, 'Current session');
      expect(states.last.tasks.single.status, TaskStatus.completed);
    },
  );
}
