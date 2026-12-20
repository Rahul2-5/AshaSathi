import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/offline/app_database_offline.dart';
import 'package:frontend/offline/connectivity_service.dart';
import 'package:frontend/offline/draft_session_provenance.dart';
import 'package:frontend/offline/family_cache_service.dart';
import 'package:frontend/offline/family_deletion_service.dart';
import 'package:frontend/patient/family_model.dart';
import 'package:frontend/providers/family_provider.dart';
import 'package:frontend/services/patient_service.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class FixtureConnectivity extends ConnectivityService {
  bool online = false;

  @override
  Future<bool> isOnline() async => online;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const token = 'family-delete-test-session';
  final scope = DraftSessionProvenance.scopeId(token)!;
  final cache = FamilyCacheService();
  late Directory scratch;
  late FixtureConnectivity connectivity;
  late PatientService service;
  late FamilyListNotifier list;
  final fixture = FamilyRecord(
    id: 17,
    headOfFamily: 'Synthetic family',
    numberOfMembers: 0,
    familyAddress: 'Synthetic address',
    patients: [],
  );

  PatientService newService() => PatientService(
    connectivity: connectivity,
    familyDeletions: FamilyDeletionService(
      connectivity: connectivity,
      cache: cache,
      baseUrl: 'https://family-fixture.invalid/api/families',
    ),
  );

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    scratch = await Directory.systemTemp.createTemp('family-delete-fixtures-');
    await databaseFactory.setDatabasesPath(scratch.path);
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    connectivity = FixtureConnectivity();
    service = newService();
    list = FamilyListNotifier(
      service,
      isSessionCurrent: (value) => value == token,
    );
    await cache.clear();
    await cache.saveFamilies(
      [fixture],
      scope: scope,
      ownershipVersion: FamilyCacheService.strictRosterVersion,
    );
    await list.loadFamilies(token);
    expect(list.state.families.single.deletionStatus, isNull);
  });

  tearDown(() => list.dispose());

  tearDownAll(() async {
    await (await AppDatabaseOffline().database).close();
    await scratch.delete(recursive: true);
  });

  test(
    'offline deletion remains visible after reopening and reconnects',
    () async {
      final initial = await list.deleteFamily(familyId: 17, token: token);
      expect(initial, FamilyDeletionStatus.pending);
      expect(
        list.state.families.single.deletionStatus,
        FamilyDeletionStatus.pending,
      );
      expect((await cache.loadFamilies(scope: scope)).single.id, 17);
      await (await SharedPreferences.getInstance()).reload();

      final reopened = newService();
      expect(
        (await reopened.getFamilies(token)).single.deletionStatus,
        FamilyDeletionStatus.pending,
      );
      expect(await reopened.getFamilies('new-session'), isEmpty);

      connectivity.online = true;
      final sync = await http.runWithClient(
        () => reopened.syncPendingFamilyDeletions(
          token,
          isSessionCurrent: () => true,
        ),
        () => MockClient((request) async {
          expect(request.method, 'DELETE');
          expect(
            request.url.toString(),
            'https://family-fixture.invalid/api/families/17',
          );
          expect(request.headers['authorization'], 'Bearer $token');
          return http.Response('', 204);
        }),
      );
      expect(sync, (changed: true, complete: true));
      expect(await cache.loadFamilies(scope: scope), isEmpty);
      // Simulate a previously started roster fetch completing late.
      await cache.saveFamilies(
        [fixture],
        scope: scope,
        ownershipVersion: FamilyCacheService.strictRosterVersion,
      );
      connectivity.online = false;
      expect(await reopened.getFamilies(token), isEmpty);
    },
  );

  test(
    'pending status is visible before the response; denial is not success',
    () async {
      connectivity.online = true;
      final requestStarted = Completer<void>();
      final acknowledgement = Completer<http.Response>();
      final deletion = http.runWithClient(
        () => list.deleteFamily(familyId: 17, token: token),
        () => MockClient((_) {
          requestStarted.complete();
          return acknowledgement.future;
        }),
      );
      await requestStarted.future;
      expect(
        list.state.families.single.deletionStatus,
        FamilyDeletionStatus.pending,
      );
      acknowledgement.complete(http.Response('', 403));
      expect(await deletion, FamilyDeletionStatus.rejected);
      expect(
        list.state.families.single.deletionStatus,
        FamilyDeletionStatus.rejected,
      );
      connectivity.online = false;
      expect(
        (await newService().getFamilies(token)).single.deletionStatus,
        FamilyDeletionStatus.rejected,
      );
      connectivity.online = true;
      expect(
        await http.runWithClient(
          () => service.syncPendingFamilyDeletions(
            token,
            isSessionCurrent: () => true,
          ),
          () => MockClient((_) async => fail('Denied deletion auto-retried')),
        ),
        (changed: false, complete: true),
      );
    },
  );

  test('transient failures retain the request and a stopped session does not flush', () async {
    connectivity.online = true;
    expect(
      await http.runWithClient(
        () => list.deleteFamily(familyId: 17, token: token),
        () => MockClient((_) async => http.Response('', 503)),
      ),
      FamilyDeletionStatus.pending,
    );
    final reopened = newService();
    expect(
      await http.runWithClient(
        () => reopened.syncPendingFamilyDeletions(
          token,
          isSessionCurrent: () => false,
        ),
        () => MockClient((_) async => fail('The session is no longer active')),
      ),
      (changed: false, complete: true),
    );
    connectivity.online = false;
    expect(
      (await reopened.getFamilies(token)).single.deletionStatus,
      FamilyDeletionStatus.pending,
    );
  });
  test(
    'legacy family cache is hidden until a strict authenticated roster arrives',
    () async {
      await cache.clear();
      final database = await AppDatabaseOffline().database;
      await database.insert(AppDatabaseOffline.cachedFamilyTable, {
        'familyId': fixture.id,
        'payload': jsonEncode({...fixture.toJson(), '_cachedBySession': scope}),
        'updatedAt': 1,
      });
      expect(await newService().getFamilies(token), isEmpty);
      expect(
        (await database.query(AppDatabaseOffline.cachedFamilyTable))
            .single['familyId'],
        fixture.id,
      );

      connectivity.online = true;
      Future<List<FamilyRecord>> load(Map<String, String> headers) =>
          http.runWithClient(
            () => newService().getFamilies(token),
            () => MockClient((request) async {
              expect(request.method, 'GET');
              expect(request.url.path, '/api/families');
              expect(request.headers['authorization'], 'Bearer $token');
              return http.Response(
                jsonEncode([fixture.toJson()]),
                200,
                headers: headers,
              );
            }),
          );
      await expectLater(load({}), throwsStateError);
      final verified = await load({
        FamilyCacheService.strictRosterHeader:
            FamilyCacheService.strictRosterVersion,
      });
      expect(verified.single.id, fixture.id);
      connectivity.online = false;
      expect((await newService().getFamilies(token)).single.id, fixture.id);
    },
  );
}
