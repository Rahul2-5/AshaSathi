import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/offline/connectivity_service.dart';
import 'package:frontend/offline/draft_session_provenance.dart';
import 'package:frontend/offline/patient_offline_dao.dart';
import 'package:frontend/offline/patient_offline_entity.dart';
import 'package:frontend/offline/patient_sync_service.dart';
import 'package:frontend/offline/reconnect_sync.dart';
import 'package:frontend/patient/patient_model.dart';
import 'package:frontend/offline/sync_status_offline.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class TestConnectivity extends ConnectivityService {
  bool online = false;

  @override
  Future<bool> isOnline() async => online;
}

PatientOfflineEntity fixture({
  String description = 'Original note',
  int? serverId = 42,
  String uuid = 'fixture-uuid',
  String? version = v1,
}) => PatientOfflineEntity(
  serverId: serverId,
  uuid: uuid,
  name: 'Synthetic Patient',
  gender: 'Other',
  age: 30,
  dateOfBirth: '1996-01-01',
  address: 'Fixture only',
  phoneNumber: '5550100',
  description: description,
  serverVersion: serverId == null ? null : version,
  baseHash: patientSyncFingerprint(
    name: 'Synthetic Patient',
    gender: 'Other',
    age: 30,
    dateOfBirth: '1996-01-01',
    address: 'Fixture only',
    phoneNumber: '5550100',
    description: description,
  ),
);

const v1 = '2026-01-02T03:04:05.123456';
const v2 = '2026-01-02T03:04:05.123457';
const v3 = '2026-01-02T03:04:05.123458';
const capable = {'X-AshaSathi-Patient-Write-Version': '1'};
const serverRecord = <String, dynamic>{
  'id': 42,
  'updatedAt': v1,
  'uuid': 'fixture-uuid',
  'patientName': 'Synthetic Patient',
  'gender': 'Other',
  'age': 30,
  'dateOfBirth': '1996-01-01',
  'address': 'Fixture only',
  'phoneNumber': '5550100',
  'description': 'Original note',
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory isolated;
  late PatientOfflineDao dao;
  late TestConnectivity connectivity;
  const token = 'synthetic-token';
  Future<void> recordWriter(String uuid) async {
    expect(
      await DraftSessionProvenance.record(
        token,
        DraftSessionProvenance.patientKey(uuid),
      ),
      isTrue,
    );
  }

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    isolated = await Directory.systemTemp.createTemp(
      'ashasathi-sync-fixtures-',
    );
    await databaseFactory.setDatabasesPath(isolated.path);
    SharedPreferences.setMockInitialValues({});
    dao = PatientOfflineDao();
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    connectivity = TestConnectivity();
    await PatientSyncService(
      dao: dao,
      connectivity: connectivity,
    ).resetAllData();
  });

  tearDownAll(() async {
    await isolated.delete(recursive: true);
  });

  test(
    'flushes persisted edits on reconnect and stores the success time',
    () async {
      await dao.upsertSynced(fixture());
      await recordWriter('fixture-uuid');
      await dao.updateDescriptionByUuid(
        uuid: 'fixture-uuid',
        description: 'Offline draft',
      );
      final service = PatientSyncService(dao: dao, connectivity: connectivity);
      final calls = <String>[];
      final client = MockClient((request) async {
        calls.add(request.method);
        expect(request.headers['Authorization'], 'Bearer synthetic-token');
        expect(request.url.path, startsWith('/api/patients'));
        if (request.method == 'GET') {
          final rosterRow = Map<String, dynamic>.of(serverRecord);
          rosterRow['clientTempId'] = rosterRow.remove('uuid');
          return http.Response(jsonEncode([rosterRow]), 200, headers: capable);
        }
        expect(jsonDecode(request.body)['description'], 'Offline draft');
        expect(request.url.path, '/api/patients/42');
        expect(jsonDecode(request.body)['expectedUpdatedAt'], v1);
        return http.Response(
          jsonEncode({
            ...serverRecord,
            'description': 'Offline draft',
            'updatedAt': v2,
          }),
          200,
        );
      });
      Future<bool> run() => http.runWithClient(
        () => service.sync('synthetic-token'),
        () => client,
      );
      expect(await run(), isFalse);
      expect(calls, isEmpty);
      expect(await dao.getPendingCount(), 1);
      connectivity.online = true;

      final each = await run();
      expect(each, isTrue);
      expect(calls, ['GET', 'PUT']);
      expect(await dao.getPendingCount(), 0);
      expect((await dao.getAll()).single.description, 'Offline draft');
      expect((await dao.getAll()).single.serverVersion, v2);
      expect(
        PatientSyncService.syncStatus.value.lastSuccessAtMillis,
        isNotNull,
      );
    },
  );

  test(
    'wire revision survives sub-millisecond precision and never uses the handset clock',
    () async {
      final patient = Patient.fromJson({...serverRecord, 'updatedAt': v2});
      expect(patient.serverVersion, v2);
      await dao.upsertSynced(fixture(version: patient.serverVersion));
      final restored = Patient.fromOffline((await dao.getAll()).single.toMap());
      expect(restored.serverVersion, v2);
      expect(
        Patient.fromOffline({
          'serverId': 42,
          'name': 'Test',
          'updatedAt': 12345,
        }).serverVersion,
        isNull,
      );
    },
  );

  test(
    'a lost registration response is recoverable with the same client identity',
    () async {
      await dao.upsert(fixture(serverId: null));
      await recordWriter('fixture-uuid');
      connectivity.online = true;
      final service = PatientSyncService(dao: dao, connectivity: connectivity);
      final seen = <String>[];
      final client = MockClient((req) async {
        if (req.method == 'GET') {
          return http.Response('[]', 200, headers: capable);
        }
        expect(req.method, 'POST');
        seen.add(jsonDecode(req.body)['clientTempId'] as String);
        if (seen.length == 1) {
          throw const SocketException('synthetic lost reply');
        }
        return http.Response(jsonEncode(serverRecord), 200);
      });
      Future<bool> run() =>
          http.runWithClient(() => service.sync(token), () => client);
      expect(await run(), isFalse);
      expect(await dao.getPendingCount(), 1);
      expect(await run(), isTrue);
      expect(seen, ['fixture-uuid', 'fixture-uuid']);
      expect((await dao.getAll()).single.serverId, 42);
    },
  );

  test(
    'older backend cannot accidentally accept unconditional writes',
    () async {
      await dao.upsert(fixture(serverId: null));
      await recordWriter('fixture-uuid');
      connectivity.online = true;
      final client = MockClient((req) async {
        expect(req.method, 'GET');
        return http.Response('[]', 200); // No capability on the legacy backend.
      });
      final service = PatientSyncService(dao: dao, connectivity: connectivity);
      expect(
        await http.runWithClient(() => service.sync(token), () => client),
        isFalse,
      );
      expect((await dao.getPending()).single.uuid, 'fixture-uuid');
    },
  );

  for (final seed in [null, v1]) {
    test(
      'no unconditional PUT when original revision is ${seed ?? "unknown"} and server changed',
      () async {
        await dao.upsertSynced(fixture(version: seed));
        await recordWriter('fixture-uuid');
        await dao.updateDescriptionByUuid(
          uuid: 'fixture-uuid',
          description: 'Local note',
        );
        connectivity.online = true;
        final client = MockClient((req) async {
          expect(req.method, 'GET');
          return http.Response(
            jsonEncode([
              {...serverRecord, 'updatedAt': v2},
            ]),
            200,
            headers: capable,
          );
        });
        final service = PatientSyncService(
          dao: dao,
          connectivity: connectivity,
        );
        expect(
          await http.runWithClient(() => service.sync(token), () => client),
          isFalse,
        );
        expect((await dao.getConflicts()).single.description, 'Local note');
      },
    );
  }

  test(
    'active editor keeps its original revision even if roster refreshed before Save',
    () async {
      await dao.upsertSynced(fixture(version: v1));
      final shown = Patient.fromOffline((await dao.getAll()).single.toMap());
      await dao.upsertSynced(fixture(version: v2));
      await dao.updatePatientByUuid(
        uuid: shown.uuid,
        name: shown.name,
        age: shown.age,
        gender: shown.gender,
        dateOfBirth: shown.dateOfBirth,
        address: shown.address,
        phoneNumber: shown.phoneNumber,
        description: 'Saved from original form',
        serverId: shown.id,
        expectedServerVersion: shown.serverVersion,
      );
      expect((await dao.getPending()).single.serverVersion, v1);
    },
  );

  test(
    'race after GET and another race after Keep Local both preserve the latest server snapshot',
    () async {
      await dao.upsertSynced(fixture());
      await recordWriter('fixture-uuid');
      await dao.updateDescriptionByUuid(
        uuid: 'fixture-uuid',
        description: 'On device',
      );
      connectivity.online = true;
      final service = PatientSyncService(dao: dao, connectivity: connectivity);
      var current = Map<String, dynamic>.of(serverRecord);
      final revisions = <String>[];
      final client = MockClient((req) async {
        if (req.method == 'GET') {
          return http.Response(jsonEncode([current]), 200, headers: capable);
        }
        expect(req.method, 'PUT');
        final sent = jsonDecode(req.body);
        revisions.add(sent['expectedUpdatedAt'] as String);
        if (revisions.length < 3) {
          current = {
            ...current,
            'updatedAt': revisions.length == 1 ? v2 : v3,
            'description': 'Remote edit ${revisions.length}',
          };
          return http.Response(jsonEncode(current), 409);
        }
        return http.Response(
          jsonEncode({
            ...current,
            'description': 'On device',
            'updatedAt': '2026-01-02T03:04:05.123459',
          }),
          200,
        );
      });
      expect(
        await http.runWithClient(() => service.sync(token), () => client),
        isFalse,
      );
      final c = (await dao.getConflicts()).single;
      expect(c.description, 'On device');
      expect(jsonDecode(c.conflictServerPayload!)['updatedAt'], v2);
      Future<void> keep() => http.runWithClient(
        () =>
            service.resolveConflictKeepLocal(localId: c.localId!, token: token),
        () => client,
      );
      await expectLater(keep(), throwsStateError);
      expect(
        jsonDecode(
          (await dao.getConflicts()).single.conflictServerPayload!,
        )['updatedAt'],
        v3,
      );
      // Pressing Confirm on the previous screen cannot apply an unseen snapshot.
      await expectLater(
        http.runWithClient(
          () => service.resolveConflictKeepLocal(
            localId: c.localId!,
            token: token,
            reviewed: c,
          ),
          () => client,
        ),
        throwsStateError,
      );
      expect(revisions, [v1, v2]);
      await keep();
      expect(revisions, [v1, v2, v3]);
      expect((await dao.getAll()).single.syncStatus, SyncStatusOffline.synced);
    },
  );

  test(
    'a differing idempotent POST reply is a conflict, not an acknowledged registration',
    () async {
      await dao.upsert(fixture(serverId: null));
      await recordWriter('fixture-uuid');
      connectivity.online = true;
      final client = MockClient(
        (req) async => req.method == 'GET'
            ? http.Response('[]', 200, headers: capable)
            : http.Response(
                jsonEncode({...serverRecord, 'caste': 'Other group'}),
                200,
              ),
      );
      final service = PatientSyncService(dao: dao, connectivity: connectivity);
      expect(
        await http.runWithClient(() => service.sync(token), () => client),
        isFalse,
      );
      expect((await dao.getConflicts()).single.serverId, 42);
    },
  );

  test('remote divergence stores both versions and does not PUT', () async {
    await dao.upsertSynced(fixture());
    await recordWriter('fixture-uuid');
    await dao.updateDescriptionByUuid(
      uuid: 'fixture-uuid',
      description: 'Offline draft',
    );
    connectivity.online = true;
    final service = PatientSyncService(dao: dao, connectivity: connectivity);
    final server = {
      ...serverRecord,
      'updatedAt': v2,
      'description': 'Other device',
    };
    final client = MockClient((request) async {
      expect(request.method, 'GET');
      return http.Response(jsonEncode([server]), 200, headers: capable);
    });
    expect(
      await http.runWithClient(
        () => service.sync('synthetic-token'),
        () => client,
      ),
      isFalse,
    );
    expect(await dao.getPendingCount(), 0);
    expect(PatientSyncService.syncStatus.value.conflictCount, 1);

    await dao.upsertSynced(fixture(description: 'Other device'));
    await dao.updateDescriptionByUuid(
      uuid: 'fixture-uuid',
      description: 'Edited draft',
    );
    final row = (await dao.getConflicts()).single;
    expect(row.description, 'Edited draft');
    expect(
      jsonDecode(row.conflictServerPayload!)['description'],
      'Other device',
    );
    expect(PatientSyncService.syncStatus.value.lastSuccessAtMillis, isNull);
  });

  test(
    'refresh does not revive a deleted row or clear a pending row',
    () async {
      await dao.upsertSynced(fixture());
      await recordWriter('fixture-uuid');
      await dao.updateDescriptionByUuid(
        uuid: 'fixture-uuid',
        description: 'Offline draft',
      );
      await dao.upsertSynced(fixture(description: 'Stale copy'));
      expect((await dao.getPending()).single.description, 'Offline draft');
      await dao.markDeletedByUuid('fixture-uuid');
      await dao.upsertSynced(fixture(description: 'Stale copy'));
      expect(
        (await dao.getDeleted()).single.syncStatus,
        SyncStatusOffline.deleted,
      );
    },
  );

  test(
    'a shared phone and date do not attach a new patient to a different UUID',
    () async {
      await dao.upsert(fixture(serverId: null, uuid: 'different-fixture'));
      await recordWriter('different-fixture');
      connectivity.online = true;
      final calls = <String>[];
      final client = MockClient((request) async {
        calls.add(request.method);
        if (request.method == 'GET') {
          return http.Response(
            jsonEncode([serverRecord]),
            200,
            headers: capable,
          );
        }
        expect(jsonDecode(request.body)['clientTempId'], 'different-fixture');
        expect(jsonDecode(request.body)['diseases'], '{}');
        return http.Response(
          jsonEncode({...serverRecord, 'id': 43, 'uuid': 'different-fixture'}),
          201,
        );
      });
      final service = PatientSyncService(dao: dao, connectivity: connectivity);
      expect(
        await http.runWithClient(
          () => service.sync('synthetic-token'),
          () => client,
        ),
        isTrue,
      );
      expect(calls, ['GET', 'POST']);
      expect((await dao.getAll()).single.serverId, 43);
    },
  );

  test(
    'retryable errors do not auto-push or reclassify an existing conflict',
    () async {
      await dao.upsertSynced(fixture());
      final row = (await dao.getAll()).single;
      await dao.markConflict(
        localId: row.localId!,
        serverPayload: serverRecord,
        reason: 'Review required',
      );
      await dao.markRetryFailure(localId: row.localId!, error: 'Old attempt');
      await dao.upsert(fixture(serverId: null, uuid: 'pending-other'));
      await recordWriter('pending-other');
      final service = PatientSyncService(dao: dao, connectivity: connectivity);
      connectivity.online = true;
      final client = MockClient((request) async {
        if (request.method == 'GET') {
          return http.Response(
            jsonEncode([serverRecord]),
            200,
            headers: capable,
          );
        }
        expect(request.method, 'POST');
        expect(jsonDecode(request.body)['clientTempId'], 'pending-other');
        return http.Response('', 503);
      });
      expect(
        await http.runWithClient(
          () => service.sync('synthetic-token'),
          () => client,
        ),
        isFalse,
      );
      expect((await dao.getConflicts()).single.uuid, 'fixture-uuid');
      final pending = (await dao.getPending()).single;
      expect(pending.uuid, 'pending-other');
      expect(pending.retryCount, 1);
      expect(await dao.getRetryQueueCount(), 1);
      expect((await dao.getRetryQueue()).single.uuid, 'pending-other');
      expect(PatientSyncService.syncStatus.value.lastSuccessAtMillis, isNull);
    },
  );

  test('Keep Local refuses a newer server snapshot and sends no PUT', () async {
    await dao.upsertSynced(fixture());
    final row = (await dao.getAll()).single;
    final id = row.localId!;
    await dao.markConflict(
      localId: id,
      serverPayload: serverRecord,
      reason: 'Review required',
    );
    await recordWriter('fixture-uuid');
    final latest = {
      ...serverRecord,
      'updatedAt': v2,
      'description': 'Changed again',
    };
    final client = MockClient((request) async {
      expect(request.method, 'GET');
      return http.Response(jsonEncode([latest]), 200, headers: capable);
    });
    final service = PatientSyncService(dao: dao, connectivity: connectivity);
    await expectLater(
      http.runWithClient(
        () => service.resolveConflictKeepLocal(
          localId: id,
          token: 'synthetic-token',
        ),
        () => client,
      ),
      throwsStateError,
    );
    final saved = (await dao.getConflicts()).single;
    expect(saved.description, 'Original note');
    expect(
      jsonDecode(saved.conflictServerPayload!)['description'],
      'Changed again',
    );
  });

  test(
    'family previews remain visible but never enter the patient write queue',
    () async {
      await dao.upsert(fixture(serverId: null, uuid: 'local-12345-0'));
      final service = PatientSyncService(dao: dao, connectivity: connectivity);
      connectivity.online = true;
      final client = MockClient(
        (_) async => throw StateError('Unexpected network request'),
      );
      expect(
        await http.runWithClient(
          () => service.sync('synthetic-token'),
          () => client,
        ),
        isTrue,
      );
      expect((await dao.getAll()).single.uuid, 'local-12345-0');
      expect(PatientSyncService.syncStatus.value.pendingCount, 0);
    },
  );

  test(
    'queue counts and conflict list reflect verified local provenance',
    () async {
      await dao.upsert(fixture(serverId: null, uuid: 'unattributed'));
      await dao.upsert(fixture(serverId: null, uuid: 'my-draft'));
      await recordWriter('my-draft');
      await dao.upsertSynced(fixture());
      await recordWriter('fixture-uuid');
      final row = (await dao.getAll()).singleWhere(
        (p) => p.uuid == 'fixture-uuid',
      );
      await dao.markConflict(
        localId: row.localId!,
        serverPayload: serverRecord,
        reason: 'Fixture',
      );
      final service = PatientSyncService(dao: dao, connectivity: connectivity);
      await service.refreshSyncStatus(token: token);
      expect(PatientSyncService.syncStatus.value.pendingCount, 1);
      expect(
        (await service.getOwnedConflicts(token)).single.uuid,
        'fixture-uuid',
      );
      await service.refreshSyncStatus();
      expect(PatientSyncService.syncStatus.value.pendingCount, 0);
      expect(PatientSyncService.syncStatus.value.conflictCount, 0);
      expect(
        (await dao.getPending()).map((p) => p.uuid),
        unorderedEquals(['unattributed', 'my-draft']),
      );
    },
  );

  testWidgets(
    'reconnect backs off twice, coalesces events and stops on success',
    (tester) async {
      var attempts = 0;
      final retry = ReconnectSync(
        () async => ++attempts == 2,
        delays: const [
          Duration(milliseconds: 100),
          Duration(milliseconds: 200),
          Duration(milliseconds: 400),
        ],
      );
      retry.request();
      await tester.pump(const Duration(milliseconds: 50));
      retry.request();
      await tester.pump(const Duration(milliseconds: 100));
      expect(attempts, 1);
      await tester.pump(const Duration(milliseconds: 200));
      expect(attempts, 2);
      await tester.pump(const Duration(seconds: 1));
      expect(attempts, 2);
      retry.dispose();
    },
  );
}
