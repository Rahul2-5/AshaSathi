import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/offline/app_database_offline.dart';
import 'package:frontend/offline/connectivity_service.dart';
import 'package:frontend/offline/draft_session_provenance.dart';
import 'package:frontend/offline/family_offline_service.dart';
import 'package:frontend/offline/family_sync_service.dart';
import 'package:frontend/offline/patient_offline_dao.dart';
import 'package:frontend/offline/patient_offline_entity.dart';
import 'package:frontend/offline/patient_sync_service.dart';
import 'package:frontend/services/auth_service.dart';
import 'package:frontend/services/patient_service.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _Connectivity extends ConnectivityService {
  bool online = false;

  @override
  Future<bool> isOnline() async => online;
}

const first = 'synthetic-first-session';
const rotated = 'synthetic-rotated-session';
const other = 'synthetic-other-account';
const _otherOrigin = 'http://127.0.0.1:8081';

Future<String> _signIn(String token, int account) => http.runWithClient(
  () => AuthService().login({'email': 'fixture@example.invalid'}),
  () => MockClient((request) async {
    expect(request.url.path, '/api/auth/login');
    return http.Response(jsonEncode({'token': token, 'userId': account}), 200);
  }),
);

PatientOfflineEntity _patient(String uuid, {int? serverId}) =>
    PatientOfflineEntity(
      uuid: uuid,
      serverId: serverId,
      name: 'Synthetic $uuid',
      gender: '',
      age: 26,
      dateOfBirth: '',
      address: '',
      phoneNumber: '',
    );

String _digest(String value) => sha256.convert(utf8.encode(value)).toString();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory scratch;
  final patients = PatientOfflineDao();
  final families = FamilyOfflineService();
  late _Connectivity connectivity;
  late PatientService service;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    scratch = await Directory.systemTemp.createTemp(
      'asha-draft-proof-fixtures-',
    );
    await databaseFactory.setDatabasesPath(scratch.path);
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    connectivity = _Connectivity();
    service = PatientService(connectivity: connectivity);
    await patients.clearAllData();
    await families.clearPending();
  });

  tearDownAll(() async {
    await (await AppDatabaseOffline().database).close();
    await scratch.delete(recursive: true);
  });

  test(
    'proved patient and family drafts appear only for the same account',
    () async {
      expect(await _signIn(first, 101), first);
      await patients.upsert(_patient('edit', serverId: 12));
      expect(
        await DraftSessionProvenance.record(
          first,
          DraftSessionProvenance.patientKey('edit'),
        ),
        isTrue,
      );
      expect(
        await service.submitFamilyRegistration({
          'familyInfo': {'headOfFamily': 'Synthetic family'},
          'patients': [
            {'patientName': 'Synthetic member'},
          ],
        }, first),
        isTrue,
      );
      await (await SharedPreferences.getInstance()).reload();
      expect(await _signIn(rotated, 101), rotated);
      expect(await _signIn(other, 102), other);
      final patientNames = (await service.getPatients(rotated)).patients
          .map((p) => p.name);
      expect(
        patientNames,
        unorderedEquals(['Synthetic edit', 'Synthetic member']),
      );
      expect(
        (await service.getFamilies(rotated)).single.headOfFamily,
        'Synthetic family',
      );
      expect((await service.getPatients(other)).patients, isEmpty);
      expect(await service.getFamilies(other), isEmpty);
    },
  );

  test('legacy proofs, unattributed rows and old tombstones are retained', () async {
    await _signIn(first, 101);
    await _signIn(rotated, 101);
    final opaque = await families.saveFamilyOffline(
      familyInfo: {'headOfFamily': 'Synthetic old draft'},
      patients: [],
    );
    final unknown = await families.saveFamilyOffline(
      familyInfo: {'headOfFamily': 'Synthetic unproved draft'},
      patients: [],
    );
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      'ashasathi_offline_owner_1_${_digest(DraftSessionProvenance.familyKey(opaque))}',
      _digest(first),
    );
    await patients.upsert(_patient('legacy'));
    await prefs.setString(
      'ashasathi_offline_owner_1_${_digest(DraftSessionProvenance.patientKey('legacy'))}',
      _digest(first),
    );
    await patients.upsert(_patient('unstamped'));
    await patients.upsertSynced(_patient('deleted', serverId: 24));
    expect(
      await DraftSessionProvenance.record(
        first,
        DraftSessionProvenance.patientKey('deleted'),
      ),
      isTrue,
    );
    expect(
      await DraftSessionProvenance.record(
        first,
        DraftSessionProvenance.patientDeletionKey('deleted'),
      ),
      isTrue,
    );
    await patients.markDeletedByUuid('deleted');

    expect(await service.getFamilies(first), isEmpty);
    expect(await service.getFamilies(rotated), isEmpty);
    expect((await service.getPatients(rotated)).patients, isEmpty);
    final sync = PatientSyncService(dao: patients, connectivity: connectivity);
    await sync.refreshSyncStatus(token: rotated);
    expect(PatientSyncService.syncStatus.value.deletedCount, 0);
    await sync.refreshSyncStatus(token: first);
    expect(PatientSyncService.syncStatus.value.deletedCount, 1);
    expect((await patients.getDeleted()).single.uuid, 'deleted');
    expect(
      (await patients.getAll()).map((p) => p.uuid),
      unorderedEquals(['legacy', 'unstamped']),
    );
    expect(
      (await families.getPendingFamilies()).map((f) => f['localId']),
      unorderedEquals([opaque, unknown]),
    );
  });

  test(
    'the same account number at another origin is not ownership proof',
    () async {
      await _signIn(first, 101);
      final key = DraftSessionProvenance.patientKey('proof-fixture');
      expect(await DraftSessionProvenance.record(first, key), isTrue);
      await DraftSessionProvenance.rememberVerifiedAccount(
        rotated,
        101,
        verifiedOrigin: _otherOrigin,
      );
      expect(await DraftSessionProvenance.owns(rotated, key), isFalse);
      await DraftSessionProvenance.rememberVerifiedAccount(
        rotated,
        101,
        verifiedOrigin: _otherOrigin,
        apiOrigin: _otherOrigin,
      );
      expect(
        await DraftSessionProvenance.owns(
          rotated,
          key,
          apiOrigin: _otherOrigin,
        ),
        isFalse,
      );
      expect(await DraftSessionProvenance.owns(first, key), isTrue);
    },
  );

  test('recovery resends the original family registration ID', () async {
    await _signIn(first, 101);
    connectivity.online = true;
    String? firstId;
    expect(
      await http.runWithClient(
        () => service.submitFamilyRegistration({
          'familyInfo': {'headOfFamily': 'Synthetic retry'},
          'patients': [
            {'patientName': 'Synthetic member'},
          ],
        }, first),
        () => MockClient((request) async {
          expect(request.method, 'POST');
          firstId =
              jsonDecode(request.body)['familyInfo']['clientRequestId']
                  as String;
          return http.Response('', 503);
        }),
      ),
      isTrue,
    );
    expect(firstId, isNotEmpty);
    expect(await _signIn(rotated, 101), rotated);
    final queue = await families.getPendingFamiliesFor(rotated);
    expect(queue.single['familyInfo']['clientRequestId'], firstId);

    final sent = await http.runWithClient(
      () =>
          FamilySyncService(connectivity: connectivity)
              .syncPendingFamilies(rotated),
      () => MockClient((request) async {
        expect(request.headers['Authorization'], 'Bearer $rotated');
        expect(
          jsonDecode(request.body)['familyInfo']['clientRequestId'],
          firstId,
        );
        return http.Response('{}', 201);
      }),
    );
    expect(sent, 1);
    expect(await families.getPendingFamilies(), isEmpty);
  });
}
