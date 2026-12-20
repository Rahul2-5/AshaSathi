import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/offline/app_database_offline.dart';
import 'package:frontend/offline/connectivity_service.dart';
import 'package:frontend/offline/sync_status_offline.dart';
import 'package:frontend/offline/task_account_scope.dart';
import 'package:frontend/offline/task_offline_dao.dart';
import 'package:frontend/offline/task_sync_service.dart';
import 'package:frontend/services/task_service.dart';
import 'package:frontend/task/task_model.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _base = 'https://task-contract-fixture.invalid/api/tasks';
const _token = 'fixture-verified-account';
const _nextToken = 'fixture-verified-account-rotated';
const _workday = '2026-12-17';
const _nextWorkday = '2026-12-18';
const _contract = {'X-AshaSathi-Task-Contract': 'idempotent-v1'};
const _account = {'X-AshaSathi-Account-Id': '301'};
final _beforeIndiaMidnight = DateTime.utc(2026, 12, 17, 18, 29, 59);
final _indiaMidnight = DateTime.utc(2026, 12, 17, 18, 30);
final _uuidFormat = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
);

class _Connection extends ConnectivityService {
  _Connection(this.online);

  final bool online;

  @override
  Future<bool> isOnline() async => online;
}

TaskService _service({bool online = false, DateTime? now}) => TaskService(
  baseUrl: _base,
  connectivity: _Connection(online),
  now: () => now ?? _beforeIndiaMidnight,
);

TaskSyncService _sync() =>
    TaskSyncService(baseUrl: _base, connectivity: _Connection(true));

TaskModel _task(
  String title, {
  String uuid = '',
  int? id,
  TaskStatus status = TaskStatus.pending,
}) => TaskModel(
  id: id,
  uuid: uuid,
  title: title,
  description: 'Synthetic only',
  status: status,
);

Future<T> _withServer<T>(
  Future<T> Function() action,
  Future<http.Response> Function(http.Request) respond,
) => http.runWithClient(action, () => MockClient(respond));

Map<String, dynamic> _body(http.Request request) =>
    jsonDecode(request.body) as Map<String, dynamic>;

http.Response _today({
  bool capable = true,
  String workday = _workday,
  List<Map<String, dynamic>> rows = const [],
}) => http.Response(
  jsonEncode(rows),
  200,
  headers: {
    ..._account,
    if (capable) ..._contract,
    if (capable) 'X-AshaSathi-Workday': workday,
  },
);

http.Response _receipt(
  Map<String, dynamic> row, {
  int status = 200,
  bool includeContract = true,
}) => http.Response(
  jsonEncode(row),
  status,
  headers: {..._account, if (includeContract) ..._contract},
);

void _expectProbe(http.Request request) {
  expect(request.method, 'GET');
  expect(request.url.path, '/api/tasks/today');
}

Future<void> _startedOrFail<T>(Completer<void> started, Future<T> operation) =>
    Future.any<void>([
      started.future,
      operation.then((_) {
        if (!started.isCompleted) {
          fail('The expected request was not started.');
        }
      }),
    ]).timeout(const Duration(seconds: 5));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory storage;
  late TaskOfflineDao dao;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    storage = await Directory.systemTemp.createTemp('asha-task-receipt-');
    await databaseFactory.setDatabasesPath(storage.path);
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final scope = await TaskAccountScope.remember(_token, 301, tasksUrl: _base);
    expect(scope, isNotNull);
    expect(
      await TaskAccountScope.remember(_nextToken, 301, tasksUrl: _base),
      scope,
    );
    dao = TaskOfflineDao(scope!);
    await dao.clearAllData();
  });

  tearDownAll(() async {
    await (await AppDatabaseOffline().database).close();
    await storage.delete(recursive: true);
  });

  test('legacy backend holds a draft without an unsafe POST', () async {
    final seen = <String>[];
    final online = _service(online: true);
    await _withServer(
      () async {
        await online.addTask(_task('Wait for supported server'), _token);
        expect(await _sync().sync(_token), isFalse);
      },
      (request) async {
        seen.add(request.method);
        _expectProbe(request);
        return _today(capable: false);
      },
    );
    expect(seen, isNotEmpty);
    expect(seen, everyElement('GET'));
    final saved = (await dao.getPending()).single;
    expect(saved.title, 'Wait for supported server');
    expect(saved.uuid, matches(_uuidFormat));
    expect(saved.serverId, isNull);
  });

  test(
    'lost create acknowledgement reuses the UUID and original India workday',
    () async {
      final posted = <Map<String, dynamic>>[];
      final serverRows = <String, Map<String, dynamic>>{};
      final requests = <String>[];
      Future<http.Response> handle(http.Request request) async {
        requests.add(request.method);
        if (request.method == 'GET') {
          _expectProbe(request);
          // The task would no longer be in the server's Today list after midnight.
          return _today(workday: posted.isEmpty ? _workday : _nextWorkday);
        }

        expect(request.method, 'POST');
        expect(request.url.path, '/api/tasks');
        expect(requests.first, 'GET');
        expect(request.headers['authorization'], startsWith('Bearer fixture-'));
        final payload = _body(request);
        final key = payload['clientRequestId'] as String;
        expect(key, matches(_uuidFormat));
        expect(payload['createdDate'], _workday);
        posted.add(payload);
        final row = serverRows.putIfAbsent(key, () => {'id': 76, ...payload});
        if (posted.length == 1) {
          throw const SocketException('fixture response lost after commit');
        }
        return _receipt(row);
      }

      await _withServer(() async {
        final firstRun = _service(online: true);
        await firstRun.addTask(_task('Cross-midnight fixture'), _token);
        final draft = (await dao.getPending()).single;
        expect(draft.clientRequestId, posted.single['clientRequestId']);
        expect(draft.createdDate, _workday);
        expect(draft.serverId, isNull);
        // New service and token, same verified account and durable queue.
        expect(await _sync().sync(_nextToken), isTrue);
      }, handle);

      expect(posted, hasLength(2));
      expect(posted.last, posted.first);
      expect(serverRows, hasLength(1));
      final saved = (await dao.getAllActive()).single;
      expect(saved.serverId, 76);
      expect(saved.createdDate, _workday);
      expect(saved.syncStatus, SyncStatusOffline.synced);
      expect(await dao.getQueuedChanges(), isEmpty);
    },
  );

  test(
    'edit during POST and edit during PUT preserve newer queue revisions',
    () async {
      final offline = _service();
      await offline.addTask(_task('Original posted title'), _token);
      final draft = (await dao.getPending()).single;
      final postStarted = Completer<void>();
      final firstPutStarted = Completer<void>();
      final allowPost = Completer<void>();
      final allowFirstPut = Completer<void>();
      final putTitles = <String>[];
      var firstPostSent = false;

      await _withServer(
        () async {
          final running = _sync().sync(_token);
          try {
            await _startedOrFail(postStarted, running);
            await offline.updateTask(
              _task('Edited during POST', uuid: draft.uuid),
              _token,
            );
            allowPost.complete();
            await _startedOrFail(firstPutStarted, running);

            final afterPost = (await dao.getQueuedChanges()).single;
            expect(afterPost.title, 'Edited during POST');
            expect(afterPost.serverId, 77);
            expect(afterPost.syncStatus, SyncStatusOffline.updated);
            expect(afterPost.uuid, draft.uuid);
            expect(afterPost.createdDate, draft.createdDate);

            await offline.updateTask(
              _task(
                'Edited during PUT',
                uuid: draft.uuid,
                id: 77,
                status: TaskStatus.completed,
              ),
              _token,
            );
            final inFlight = (await dao.getQueuedChanges()).single;
            expect(inFlight.title, 'Edited during PUT');
            expect(inFlight.status, 'COMPLETED');
            allowFirstPut.complete();
            expect(await running, isTrue);
          } finally {
            if (!allowPost.isCompleted) allowPost.complete();
            if (!allowFirstPut.isCompleted) allowFirstPut.complete();
            await running;
          }
        },
        (request) async {
          if (request.method == 'GET') {
            _expectProbe(request);
            return _today();
          }
          if (request.method == 'POST') {
            expect(firstPostSent, isFalse);
            firstPostSent = true;
            final body = _body(request);
            expect(body['clientRequestId'], draft.clientRequestId);
            expect(body['title'], 'Original posted title');
            postStarted.complete();
            await allowPost.future;
            return _receipt({'id': 77, ...body});
          }
          expect(request.method, 'PUT');
          expect(request.url.path, '/api/tasks/77');
          putTitles.add(_body(request)['title'] as String);
          if (putTitles.length == 1) {
            firstPutStarted.complete();
            await allowFirstPut.future;
          }
          return http.Response('', 204);
        },
      );

      expect(putTitles, ['Edited during POST', 'Edited during PUT']);
      final finalRow = (await dao.getAllActive()).single;
      expect(finalRow.title, 'Edited during PUT');
      expect(finalRow.status, 'COMPLETED');
      expect(finalRow.createdDate, _workday);
      expect(await dao.getQueuedChanges(), isEmpty);
    },
  );

  test('delete during unresolved POST survives and clears only after confirmed server delete', () async {
    final offline = _service();
    await offline.addTask(_task('Delete in-flight fixture'), _token);
    final draft = (await dao.getPending()).single;
    final postStarted = Completer<void>();
    final allowLostReply = Completer<void>();
    final postKeys = <String>[];
    final deletePaths = <String>[];
    Map<String, dynamic>? remoteRow;
    var acceptDelete = false;

    await _withServer(
      () async {
        final first = _sync().sync(_token);
        try {
          await _startedOrFail(postStarted, first);
          await offline.deleteTask(0, draft.uuid, _token);
          expect(await dao.getAllActive(), isEmpty);
          expect((await dao.getDeleted()).single.uuid, draft.uuid);
        } finally {
          allowLostReply.complete();
          await first;
        }

        expect((await dao.getDeleted()).single.uuid, draft.uuid);
        expect(await _sync().sync(_nextToken), isFalse);
        expect(await dao.getAllActive(), isEmpty);
        final awaitingDelete = (await dao.getDeleted()).single;
        expect(awaitingDelete.uuid, draft.uuid);
        expect(awaitingDelete.serverId, 79);
        expect(remoteRow, isNotNull);

        acceptDelete = true;
        expect(await _sync().sync(_nextToken), isTrue);
      },
      (request) async {
        if (request.method == 'GET') {
          _expectProbe(request);
          return _today();
        }
        if (request.method == 'POST') {
          final body = _body(request);
          postKeys.add(body['clientRequestId'] as String);
          remoteRow ??= {'id': 79, ...body};
          if (postKeys.length == 1) {
            postStarted.complete();
            await allowLostReply.future;
            throw const SocketException('fixture lost create acknowledgement');
          }
          return _receipt(remoteRow!);
        }
        expect(request.method, 'DELETE');
        deletePaths.add(request.url.path);
        if (!acceptDelete) return http.Response('', 503);
        remoteRow = null;
        return http.Response('', 204);
      },
    );

    // A retry in the original pass is fine; every request must recover
    // the very same durable receipt, and must not resurrect the task.
    expect(postKeys, hasLength(greaterThanOrEqualTo(2)));
    expect(postKeys.toSet(), {draft.clientRequestId});
    expect(deletePaths, hasLength(greaterThanOrEqualTo(2)));
    expect(deletePaths.toSet(), {'/api/tasks/79'});
    expect(remoteRow, isNull);
    expect(await dao.find(uuid: draft.uuid), isNull);
  });

  test('wrong success receipts never attach a server ID', () async {
    await _service().addTask(_task('Malformed success'), _token);
    final draft = (await dao.getPending()).single;
    for (final fixture in [
      (capability: false, match: true, day: _workday),
      (capability: true, match: false, day: _workday),
      (capability: true, match: true, day: _nextWorkday),
    ]) {
      var addressed = false;
      final ok = await _withServer(() => _sync().sync(_token), (request) async {
        if (request.method == 'GET') {
          _expectProbe(request);
          return _today();
        }
        expect(request.method, 'POST');
        final body = _body(request);
        expect(body['clientRequestId'], draft.clientRequestId);
        addressed = true;
        return _receipt(
          {
            'id': 80,
            ...body,
            'clientRequestId': fixture.match
                ? draft.clientRequestId
                : '11111111-1111-4111-8111-111111111111',
            'createdDate': fixture.day,
          },
          status: 200,
          includeContract: fixture.capability,
        );
      });
      expect(addressed, isTrue);
      expect(ok, isFalse);
      final saved = (await dao.getPending()).single;
      expect(saved.title, 'Malformed success');
      expect(saved.serverId, isNull);
    }
  });

  test('a matching HTTP 410 never drops a still-active task draft', () async {
    await _service().addTask(_task('Keep local copy'), _token);
    final draft = (await dao.getPending()).single;
    var addressed = false;
    final ok = await _withServer(() => _sync().sync(_token), (request) async {
      if (request.method == 'GET') {
        _expectProbe(request);
        return _today();
      }
      expect(request.method, 'POST');
      expect(_body(request)['clientRequestId'], draft.clientRequestId);
      addressed = true;
      return _receipt({
        'id': 80,
        'clientRequestId': draft.clientRequestId,
        'deleted': true,
      }, status: 410);
    });
    expect(ok, isFalse);
    expect(addressed, isTrue);
    final saved = await dao.find(uuid: draft.uuid);
    expect(saved?.title, 'Keep local copy');
    expect(saved?.serverId, isNull);
    expect(saved?.syncStatus, SyncStatusOffline.conflict);
  });

  test(
    'a deleting draft needs an exact and capability-tagged gone receipt',
    () async {
      await _service().addTask(_task('Resolve deleted draft'), _token);
      final draft = (await dao.getPending()).single;
      final phases = <({bool capability, bool match, bool deleted})>[
        (capability: true, match: false, deleted: true),
        (capability: false, match: true, deleted: true),
        (capability: true, match: true, deleted: false),
        (capability: true, match: true, deleted: true),
      ];
      // Simulate one unresolved create; never use a real service.
      await _withServer(() => _sync().sync(_token), (request) async {
        if (request.method == 'GET') {
          _expectProbe(request);
          return _today();
        }
        expect(request.method, 'POST');
        expect(_body(request)['clientRequestId'], draft.clientRequestId);
        throw const SocketException('fixture could not confirm creation');
      });
      await _service().deleteTask(0, draft.uuid, _token);
      expect((await dao.getDeleted()).single.uuid, draft.uuid);

      for (var i = 0; i < phases.length; i++) {
        final phase = phases[i];
        var addressed = false;
        final ok = await _withServer(() => _sync().sync(_token), (
          request,
        ) async {
          if (request.method == 'GET') {
            _expectProbe(request);
            return _today();
          }
          expect(request.method, 'POST');
          expect(_body(request)['clientRequestId'], draft.clientRequestId);
          addressed = true;
          return _receipt(
            {
              'id': 80,
              'clientRequestId': phase.match
                  ? draft.clientRequestId
                  : '11111111-1111-4111-8111-111111111111',
              'deleted': phase.deleted,
            },
            status: 410,
            includeContract: phase.capability,
          );
        });
        expect(addressed, isTrue, reason: 'phase $i');

        final row = await dao.find(uuid: draft.uuid);
        if (i == phases.length - 1) {
          expect(ok, isTrue);
          expect(row, isNull);
        } else {
          expect(ok, isFalse, reason: 'phase $i');
          expect(row?.serverId, isNull, reason: 'phase $i');
          expect(
            row?.syncStatus,
            SyncStatusOffline.deleted,
            reason: 'phase $i',
          );
        }
      }
    },
  );

  test(
    'Today deduplicates a lost-ack server row without clearing local changes',
    () async {
      final offline = _service();
      await offline.addTask(_task('Original server title'), _token);
      final draft = (await dao.getPending()).single;
      Map<String, dynamic>? remote;
      final refused = await _withServer(() => _sync().sync(_token), (
        request,
      ) async {
        if (request.method == 'GET') {
          _expectProbe(request);
          return _today();
        }
        expect(request.method, 'POST');
        final posted = _body(request);
        expect(posted['clientRequestId'], draft.clientRequestId);
        remote = {'id': 82, ...posted};
        throw const SocketException('fixture response dropped');
      });
      expect(refused, isFalse);
      await offline.updateTask(
        _task('Device title that has not synced', uuid: draft.uuid),
        _token,
      );
      final before = (await dao.getQueuedChanges()).single;

      final rows = await _withServer(
        () => _service(online: true).fetchTodayTasks(_token),
        (request) async {
          _expectProbe(request);
          return _today(
            rows: [
              remote!,
              {
                'id': 83,
                'title': 'Unrelated server row',
                'status': 'PENDING',
                'createdDate': _workday,
              },
            ],
          );
        },
      );
      expect(
        rows.map((row) => row.title),
        unorderedEquals([
          'Device title that has not synced',
          'Unrelated server row',
        ]),
      );
      final after = (await dao.getQueuedChanges()).single;
      expect(after.uuid, before.uuid);
      expect(after.title, before.title);
      expect(after.syncStatus, isNot(SyncStatusOffline.synced));

      final retried = <String>[];
      await _withServer(
        () async {
          await _sync().sync(_token);
          if ((await dao.getQueuedChanges()).isNotEmpty) {
            expect(await _sync().sync(_token), isTrue);
          }
        },
        (request) async {
          if (request.method == 'GET') {
            _expectProbe(request);
            return _today();
          }
          final body = _body(request);
          retried.add('${request.method}:${body['title']}');
          if (request.method == 'POST') {
            expect(body['clientRequestId'], draft.clientRequestId);
            expect(body['createdDate'], _workday);
            return _receipt(remote!);
          }
          expect(request.method, 'PUT');
          expect(request.url.path, '/api/tasks/82');
          return http.Response('', 204);
        },
      );
      expect(retried, [
        'POST:Original server title',
        'PUT:Device title that has not synced',
      ]);
      expect(await dao.getQueuedChanges(), isEmpty);
    },
  );

  test(
    'Today changes at India midnight and agrees with the server workday',
    () async {
      await _service().addTask(_task('India Thursday'), _token);
      final offlineMidnight = _service(now: _indiaMidnight);
      await offlineMidnight.addTask(_task('India Friday'), _token);

      expect(
        (await _service().fetchTodayTasks(_token)).map((row) => row.title),
        ['India Thursday'],
      );
      expect(
        (await offlineMidnight.fetchTodayTasks(_token)).map((row) => row.title),
        ['India Friday'],
      );
      expect(
        (await dao.getAllActive()).map((row) => row.createdDate),
        unorderedEquals([_workday, _nextWorkday]),
      );

      // Simulate a handset clock a second behind around midnight: the server
      // workday governs an online response.
      final online = _service(online: true, now: _beforeIndiaMidnight);
      final tasks = await _withServer(() => online.fetchTodayTasks(_token), (
        request,
      ) async {
        _expectProbe(request);
        return _today(
          workday: _nextWorkday,
          rows: [
            {
              'id': 81,
              'title': 'Server India Friday',
              'status': 'URGENT',
              'createdDate': _nextWorkday,
            },
          ],
        );
      });
      expect(
        tasks.map((row) => row.title),
        unorderedEquals(['India Friday', 'Server India Friday']),
      );
      expect(tasks.map((row) => row.createdDate), everyElement(_nextWorkday));
    },
  );
}
