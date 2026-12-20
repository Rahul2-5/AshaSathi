import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/offline/patient_offline_dao.dart';
import 'package:frontend/offline/family_offline_service.dart';
import 'package:frontend/offline/family_sync_service.dart';
import 'package:frontend/offline/patient_offline_entity.dart';
import 'package:frontend/providers/login_provider.dart';
import 'package:frontend/screens/medical_vision/medical_vision_api.dart';
import 'package:frontend/services/auth_service.dart';
import 'package:frontend/services/patient_service.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _Auth extends Fake implements AuthService {}

class _Login extends LoginNotifier {
  _Login(this.token) : super(_Auth());
  final String? token;

  @override
  Future<String?> getValidToken() async => token;
}

const fixture = {
  'id': 41,
  'uuid': 'roster-test-41',
  'patientName': 'Synthetic Patient',
  'gender': 'Other',
  'age': 30,
  'dateOfBirth': '1996-01-01',
  'address': 'Synthetic address',
  'phoneNumber': '5550100',
};

Future<T> usingMock<T>(
  Future<T> Function() operation,
  int status, [
  Object body = const [],
]) => http.runWithClient(
  operation,
  () => MockClient((request) async {
    if (request.url.path.endsWith('/health')) return http.Response('', 200);
    return http.Response(jsonEncode(body), status);
  }),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('only a roster seen by this session can be restored offline', () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final dir = await Directory.systemTemp.createTemp('asha-roster-review-');
    addTearDown(() => dir.delete(recursive: true));
    await databaseFactory.setDatabasesPath(dir.path);
    SharedPreferences.setMockInitialValues({});
    var online = false;
    const channel = MethodChannel('dev.fluttercommunity.plus/connectivity');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      channel,
      (_) async => [online ? 'wifi' : 'none'],
    );
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final dao = PatientOfflineDao();
    await dao.upsertSynced(
      PatientOfflineEntity(
        uuid: 'unverified-row',
        serverId: 42,
        name: 'Unverified Synthetic Patient',
        gender: '',
        age: 24,
        dateOfBirth: '',
        address: '',
        phoneNumber: '',
      ),
    );
    await dao.upsert(
      PatientOfflineEntity(
        uuid: 'legacy-pending',
        name: 'Unattributed Pending Fixture',
        gender: '',
        age: 24,
        dateOfBirth: '',
        address: '',
        phoneNumber: '',
      ),
    );
    final service = PatientService();
    Future<PatientRoster> read() => service.getPatients('training-session-A');

    expect((await read()).source, PatientRosterSource.unavailable);
    online = true;
    final live = await usingMock(read, 200, [
      {'id': null},
      fixture,
    ]);
    expect(live.source, PatientRosterSource.server);
    expect(live.patients.map((p) => p.id), [41]);

    online = false;
    final saved = await read();
    expect(saved.source, PatientRosterSource.saved);
    expect(saved.patients.map((p) => p.id), [41]);
    final other = await service.getPatients('training-session-B');
    expect(other.patients, isEmpty);
    expect(other.source, PatientRosterSource.unavailable);
    expect(
      await service.submitFamilyRegistration({
        'familyInfo': <String, dynamic>{},
        'patients': [
          {'patientName': 'Owned Offline Draft', 'age': 25},
        ],
      }, 'training-session-A'),
      isTrue,
    );
    expect(
      (await read()).patients.map((p) => p.name),
      contains('Owned Offline Draft'),
    );

    online = true;
    final otherLive = await usingMock(
      () => service.getPatients('training-session-B'),
      200,
    );
    expect(otherLive.patients, isEmpty);
    final ownLive = await usingMock(read, 200, [fixture]);
    expect(
      ownLive.patients.map((p) => p.name),
      unorderedEquals(['Synthetic Patient', 'Owned Offline Draft']),
    );
    final familyQueue = FamilyOfflineService();
    final legacy = await familyQueue.saveFamilyOffline(
      familyInfo: {'headOfFamily': 'Unattributed Fixture'},
      patients: [],
    );
    final otherOwned = await familyQueue.saveFamilyOffline(
      familyInfo: {'headOfFamily': 'Different Session Fixture'},
      patients: [],
      token: 'training-session-B',
    );
    final sent = <String>[];
    final synced = await http.runWithClient(
      () => FamilySyncService().syncPendingFamilies('training-session-A'),
      () => MockClient((request) async {
        if (request.url.path.endsWith('/health')) return http.Response('', 200);
        final data = jsonDecode(request.body) as Map;
        final member = (data['patients'] as List).single as Map;
        sent.add(member['patientName'] as String);
        expect(member['clientTempId'], startsWith('local-'));
        return http.Response('{}', 201);
      }),
    );
    expect(synced, 1);
    expect(sent, ['Owned Offline Draft']);
    expect(
      (await familyQueue.getPendingFamilies()).map((draft) => draft['localId']),
      unorderedEquals([legacy, otherOwned]),
    );
    final unavailable = await usingMock(read, 503);
    expect(unavailable.source, PatientRosterSource.saved);
    expect(unavailable.patients.map((p) => p.id), unorderedEquals([41, null]));
    final rejected = await usingMock(read, 401);
    expect(rejected.source, PatientRosterSource.signInRequired);
    expect(rejected.patients, isEmpty);
    online = false;
    expect((await read()).source, PatientRosterSource.signInRequired);
  });

  test(
    'patient scan fetch distinguishes failures from a true empty response',
    () async {
      Future<List<PatientDocHighlight>> fetch(String? token, int code) async {
        final scope = ProviderContainer(
          overrides: [loginProvider.overrideWith((ref) => _Login(token))],
        );
        addTearDown(scope.dispose);
        return http.runWithClient(
          () => scope.read(patientMedicalDocsProvider(41).future),
          () => MockClient((request) async {
            expect(request.headers[labReviewCompatibilityHeader], '1');
            return http.Response('[]', code);
          }),
        );
      }

      await expectLater(fetch(null, 200), throwsStateError);
      for (final code in [401, 403, 503]) {
        await expectLater(fetch('training-session', code), throwsStateError);
      }
      expect(await fetch('training-session', 200), isEmpty);
    },
  );

  test('latest scan and review state follow validated backend values', () {
    final scans = completedPatientScans([
      {
        'id': 1,
        'processingStatus': 'COMPLETED',
        'createdAt': '2026-12-10T10:00:00Z',
      },
      {
        'id': 3,
        'processingStatus': 'COMPLETED',
        'createdAt': '2026-12-15T12:00:00Z',
        'ocrConfidence': 0.96,
        'ocrReviewRequired': true,
      },
      {
        'id': 9,
        'processingStatus': 'COMPLETED',
        'createdAt': 'invalid',
        'ocrConfidence': 2,
      },
      {
        'id': 10,
        'processingStatus': 'PENDING',
        'createdAt': '2026-12-17T12:00:00Z',
      },
    ]);
    expect(scans.map((scan) => scan.id), [3, 1, 9]);
    expect(scans.every((scan) => scan.ocrNeedsReview), isTrue);
    expect(parseOcrConfidence(0), 0);
    expect(parseOcrConfidence('not a number'), isNull);
    expect(parseOcrConfidence(double.nan), isNull);
    expect(needsOcrReview(0.60, false), isTrue);
    expect(needsOcrReview(0.92, false), isFalse);
  });
}
