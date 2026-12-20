import 'dart:io';
import 'dart:async';
import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/foundation.dart';
import 'package:frontend/config/app_config.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../patient/family_model.dart';
import '../patient/patient_model.dart';
import '../offline/connectivity_service.dart';
import '../offline/draft_session_provenance.dart';
import '../offline/family_cache_service.dart';
import '../offline/family_deletion_service.dart';
import '../offline/family_offline_service.dart';
import '../offline/patient_offline_dao.dart';
import '../offline/patient_offline_entity.dart';
import '../offline/sync_status_offline.dart';

enum PatientRosterSource { server, saved, unavailable, signInRequired }

class PatientRoster {
  const PatientRoster(this.patients, {this.source = PatientRosterSource.server});

  final List<Patient> patients;
  final PatientRosterSource source;
}

class PatientService {
  PatientService({ConnectivityService? connectivity, FamilyDeletionService? familyDeletions})
    : _connectivity = connectivity ?? ConnectivityService(),
      _familyDeletions = familyDeletions ?? FamilyDeletionService(connectivity: connectivity);

  // SQLite predates per-user patient ownership. A previously cached server
  // record is eligible for offline display only if this exact session has
  // successfully received the exact ID and UUID together in /api/patients.
  // Never persist the bearer token in preferences.
  static const _verifiedRosterKey = 'patient_roster_verified_v1';
  static const _localPatientsKey = 'patient_roster_local_v1';

  static String _rosterPair(int id, String uuid) => '$id:$uuid';
  static String _sessionScope(String token) =>
      DraftSessionProvenance.scopeId(token)!;

  Future<Set<String>> _sessionRosterKeys(String key, String scope) async {
    final prefs = await SharedPreferences.getInstance();
    final rows = prefs.getStringList(key);
    return rows?.firstOrNull == scope ? rows!.skip(1).toSet() : {};
  }

  Future<void> _rememberLocalPatients(String token, List<String> uuids) async {
    if (token.isEmpty || uuids.isEmpty) return;
    final scope = _sessionScope(token);
    final prefs = await SharedPreferences.getInstance();
    final previous = await _sessionRosterKeys(_localPatientsKey, scope);
    await prefs.setStringList(_localPatientsKey, [scope, ...{...previous, ...uuids}]);
  }

  static String get baseUrl => AppConfig.patientsBaseUrl;

  final ConnectivityService _connectivity;
  final FamilyDeletionService _familyDeletions;
  final PatientOfflineDao _offlineDao = PatientOfflineDao();
  final FamilyCacheService _familyCache = FamilyCacheService();
  final FamilyOfflineService _familyOfflineService = FamilyOfflineService();

  Future<PatientRoster> getPatients(String token) async {
    if (token.isEmpty) {
      return const PatientRoster([], source: PatientRosterSource.signInRequired);
    }
    final cache = await _offlineDao.getAll();
    final ownedChanges = <PatientOfflineEntity>[];
    for (final p in cache) {
      if (p.syncStatus != SyncStatusOffline.synced &&
          await DraftSessionProvenance.owns(
              token, DraftSessionProvenance.patientKey(p.uuid))) {
        ownedChanges.add(p);
      }
    }
    final localOnlyModels = [
      ...ownedChanges.map(_patientFromCache),
      for (final p in cache)
        if (p.serverId == null && p.syncStatus == SyncStatusOffline.synced &&
            await DraftSessionProvenance.owns(
                token, DraftSessionProvenance.patientKey(p.uuid)))
          _patientFromCache(p),
    ];
    final scope = _sessionScope(token);
    final savedLocalUuids = await _sessionRosterKeys(_localPatientsKey, scope);

    Future<PatientRoster> savedRoster() async {
      final pairs = await _sessionRosterKeys(_verifiedRosterKey, scope);
      final records = cache.where((patient) {
        final id = patient.serverId;
        return id == null
            ? savedLocalUuids.contains(patient.uuid)
            : pairs.contains(_rosterPair(id, patient.uuid)) &&
                (patient.syncStatus == SyncStatusOffline.synced ||
                    ownedChanges.contains(patient));
      }).map(_patientFromCache).toList();
      return PatientRoster(
        records,
        source: records.isNotEmpty
            ? PatientRosterSource.saved
            : PatientRosterSource.unavailable,
      );
    }

    try {
      if (!await _connectivity.isOnline()) return await savedRoster();
      final res = await http.get(
        Uri.parse(baseUrl),
        headers: {'Authorization': 'Bearer $token'},
      ).timeout(const Duration(seconds: 15));

      if (res.statusCode == 401 || res.statusCode == 403) {
        try {
          final prefs = await SharedPreferences.getInstance();
          for (final key in [_verifiedRosterKey, _localPatientsKey]) {
            if (prefs.getStringList(key)?.firstOrNull == scope) {
              await prefs.remove(key);
            }
          }
        } catch (_) {
          // In particular, never display the cache after explicit rejection.
        }
        return const PatientRoster([], source: PatientRosterSource.signInRequired);
      }
      if (res.statusCode != 200) return await savedRoster();

      final data = jsonDecode(res.body) as List;
      final parsedOnline = <Patient>[];
      for (final row in data) {
        try {
          if (row is Map<String, dynamic>) {
            parsedOnline.add(Patient.fromJson(row));
          }
        } on FormatException {
          // Display valid sibling records without inventing identity or age.
        } on TypeError {
          // Protect readback of valid siblings on legacy payloads as well.
        }
      }
      if (parsedOnline.isEmpty && data.isNotEmpty) return await savedRoster();
      final onlineModels = <Patient>[];

      for (final patient in parsedOnline) {
        final cachedPhotoPath = await _cachePatientPhotoIfNeeded(
          patient: patient,
          token: token,
        );

        onlineModels.add(
          Patient(
            id: patient.id,
            uuid: patient.uuid,
            name: patient.name,
            gender: patient.gender,
            age: patient.age,
            dateOfBirth: patient.dateOfBirth,
            address: patient.address,
            description: patient.description,
            phoneNumber: patient.phoneNumber,
            photoPath: cachedPhotoPath,
            caste: patient.caste,
            isPregnant: patient.isPregnant,
            monthsOfPregnancy: patient.monthsOfPregnancy,
            expectedDeliveryDate: patient.expectedDeliveryDate,
            declinedHealthInfo: patient.declinedHealthInfo,
            diseases: patient.diseases,
            serverVersion: patient.serverVersion,
            updatedAt: patient.updatedAt,
          ),
        );
      }
      debugPrint("Loaded ${onlineModels.length} patients from backend");

      final deleted = [
        for (final p in await _offlineDao.getDeleted())
          if (await DraftSessionProvenance.owns(
              token, DraftSessionProvenance.patientKey(p.uuid))) p,
      ];
      final deletedIds = deleted
          .map((p) => p.serverId)
          .whereType<int>()
          .toSet();
      final deletedUuids = deleted.map((p) => p.uuid).toSet();
      final localByPair = {
        for (final p in localOnlyModels)
          if (p.id != null) _rosterPair(p.id!, p.uuid): p,
      };
      final merged = <String, Patient>{};
      for (final patient in onlineModels) {
        if (deletedIds.contains(patient.id) ||
            deletedUuids.contains(patient.uuid)) {
          continue;
        }
        await _offlineDao.upsertSynced(
          PatientOfflineEntity(
            serverId: patient.id,
            uuid: patient.uuid,
            name: patient.name,
            gender: patient.gender,
            age: patient.age,
            dateOfBirth: patient.dateOfBirth,
            address: patient.address,
            description: patient.description,
            phoneNumber: patient.phoneNumber,
            photoPath: patient.photoPath,
            caste: patient.caste,
            isPregnant: patient.isPregnant,
            monthsOfPregnancy: patient.monthsOfPregnancy,
            expectedDeliveryDate: patient.expectedDeliveryDate,
            declinedHealthInfo: patient.declinedHealthInfo,
            diseases: patient.diseases,
            serverVersion: patient.serverVersion,
            baseHash: patientSyncFingerprint(
              name: patient.name,
              gender: patient.gender,
              age: patient.age,
              dateOfBirth: patient.dateOfBirth,
              address: patient.address,
              phoneNumber: patient.phoneNumber,
              description: patient.description,
            ),
          ),
        );
        final id = patient.id;
        final visible = id == null
            ? patient
            : (localByPair[_rosterPair(id, patient.uuid)] ?? patient);
        merged[visible.uuid] = visible;
      }
      // Only drafts registered in this verified session can be shown without
      // a server identity. Older, unattributed rows remain stored, not exposed
      // on another user's roster.
      for (final local in localOnlyModels) {
        if (local.id == null && savedLocalUuids.contains(local.uuid) &&
            !deletedUuids.contains(local.uuid)) {
          merged.putIfAbsent(local.uuid, () => local);
        }
      }
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setStringList(_verifiedRosterKey, [
          scope,
          for (final patient in onlineModels)
            if (patient.id != null && !deletedIds.contains(patient.id) &&
                !deletedUuids.contains(patient.uuid))
              _rosterPair(patient.id!, patient.uuid),
        ]);
      } catch (_) {
        // Fresh records remain usable even when preferences are unavailable.
      }
      return PatientRoster(merged.values.toList());
    } catch (_) {
      return savedRoster();
    }
  }

  Patient _patientFromCache(PatientOfflineEntity p) {
      return Patient(
        id: p.serverId,
        uuid: p.uuid, // ✅ CRITICAL FIX: must use actual UUID
        name: p.name,
        gender: p.gender,
        age: p.age,
        dateOfBirth: p.dateOfBirth,
        address: p.address,
        description: p.description,
        phoneNumber: p.phoneNumber,
        photoPath: p.photoPath,
        caste: p.caste,
        isPregnant: p.isPregnant,
        monthsOfPregnancy: p.monthsOfPregnancy,
        expectedDeliveryDate: p.expectedDeliveryDate,
        declinedHealthInfo: p.declinedHealthInfo,
        diseases: p.diseases,
        serverVersion: p.serverVersion,
        updatedAt:
            p.updatedAt, // ✅ Include timestamp for sorting recent patients
      );
  }

  Future<bool> authorizePatientMutation(Patient patient, String token) async {
    if (token.isEmpty) return false;
    final key = DraftSessionProvenance.patientKey(patient.uuid);
    final knownLocal = await DraftSessionProvenance.owns(token, key);
    final id = patient.id;
    if (id == null) return knownLocal;
    final roster = await _sessionRosterKeys(
      _verifiedRosterKey, _sessionScope(token),
    );
    if (!roster.contains(_rosterPair(id, patient.uuid))) return false;
    final matching = [
      ...await _offlineDao.getAll(),
      ...await _offlineDao.getDeleted(),
    ].where((row) => row.uuid == patient.uuid || row.serverId == id);
    if (matching.any((row) =>
        row.uuid != patient.uuid || row.serverId != id ||
        (row.syncStatus != SyncStatusOffline.synced && !knownLocal))) {
      return false;
    }
    return DraftSessionProvenance.record(token, key, replace: true);
  }

  Future<String?> _cachePatientPhotoIfNeeded({
    required Patient patient,
    required String token,
  }) async {
    final rawPath = patient.photoPath?.trim();
    if (rawPath == null || rawPath.isEmpty) {
      return rawPath;
    }

    final normalized = rawPath.replaceAll('\\', '/');
    final isWindowsAbsolutePath = RegExp(r'^[A-Za-z]:[/\\]').hasMatch(rawPath);

    if ((rawPath.startsWith('/') || isWindowsAbsolutePath) &&
        !normalized.startsWith('/uploads/')) {
      return rawPath;
    }

    final remoteUrl = _resolveRemotePhotoUrl(rawPath);
    if (remoteUrl == null) {
      return rawPath;
    }

    try {
      final docsDir = await getApplicationDocumentsDirectory();
      final cacheDir = Directory(p.join(docsDir.path, 'patient_photo_cache'));
      await cacheDir.create(recursive: true);

      final uri = Uri.parse(remoteUrl);
      String extension = p.extension(uri.path);
      if (extension.isEmpty) {
        extension = '.jpg';
      }

      final safeId =
          (patient.uuid.trim().isNotEmpty
                  ? patient.uuid.trim()
                  : (patient.id?.toString() ??
                        DateTime.now().millisecondsSinceEpoch.toString()))
              .replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');

      final localPath = p.join(cacheDir.path, 'patient_$safeId$extension');
      final localFile = File(localPath);

      if (!await localFile.exists()) {
        final photoRes = await http.get(
          uri,
          headers: {'Authorization': 'Bearer $token'},
        );

        if (photoRes.statusCode == 200) {
          await localFile.writeAsBytes(photoRes.bodyBytes, flush: true);
        } else {
          debugPrint(
            'Patient photo cache skipped for ${patient.uuid}: HTTP ${photoRes.statusCode}',
          );
          return rawPath;
        }
      }

      return localPath;
    } catch (e) {
      debugPrint('Patient photo cache failed for ${patient.uuid}: $e');
      return rawPath;
    }
  }

  String? _resolveRemotePhotoUrl(String rawPath) {
    final normalized = rawPath.replaceAll('\\', '/');

    if (rawPath.startsWith('http://') || rawPath.startsWith('https://')) {
      return rawPath;
    }

    final legacyPhotoMatch = RegExp(
      r'(?:^|/)uploads/patients/(\d+)/',
    ).firstMatch(normalized);
    if (legacyPhotoMatch != null) {
      return '${AppConfig.apiBaseUrl}/api/patients/${legacyPhotoMatch.group(1)}/photo';
    }

    if (normalized.startsWith('/')) {
      return '${AppConfig.apiBaseUrl}$normalized';
    }

    return '${AppConfig.apiBaseUrl}/$normalized';
  }

  /// ============================================
  /// FAMILY REGISTRATION
  /// ============================================
  Future<bool> submitFamilyRegistration(
    Map<String, dynamic> payload,
    String token,
  ) async {
    if (token.isEmpty) return false;
    int? pendingFamilyLocalId;
    final membersForUpload = <Map<String, dynamic>>[];
    try {
      debugPrint('Submitting family registration');
      final familyInfo = payload['familyInfo'] as Map<String, dynamic>?;
      final patients = payload['patients'] as List<dynamic>?;

      // Persist each member in the patient table so Recent Patients can read it.
      if (familyInfo != null && patients != null) {
        final now = DateTime.now().millisecondsSinceEpoch;
        final cacheUuids = <String>[];
        for (var index = 0; index < patients.length; index++) {
          final rawPatient = patients[index];
          if (rawPatient is! Map<String, dynamic>) {
            continue;
          }

          final cacheUuid = 'local-$now-$index';
          await _offlineDao.upsert(
            PatientOfflineEntity(
              uuid: cacheUuid,
              name: (rawPatient['patientName'] ?? '').toString(),
              gender: (rawPatient['gender'] ?? '').toString(),
              age: int.tryParse((rawPatient['age'] ?? 0).toString()) ?? 0,
              dateOfBirth: (rawPatient['dateOfBirth'] ?? '').toString(),
              address: (rawPatient['address'] ?? '').toString(),
              description: (rawPatient['notes'] ?? '').toString(),
              phoneNumber: (rawPatient['phoneNumber'] ?? '').toString(),
              photoPath: rawPatient['photoPath']?.toString(),
              caste: (rawPatient['caste'] ?? '').toString(),
              isPregnant: rawPatient['isPregnant'] == true,
              monthsOfPregnancy: rawPatient['monthsOfPregnancy'] is int
                  ? rawPatient['monthsOfPregnancy'] as int
                  : int.tryParse(
                      (rawPatient['monthsOfPregnancy'] ?? '').toString(),
                    ),
              expectedDeliveryDate: (rawPatient['expectedDeliveryDate'] ?? '')
                  .toString(),
              declinedHealthInfo: rawPatient['declinedHealthInfo'] == true,
              diseases: rawPatient['diseases'] is Map
                  ? Map<String, bool>.from(
                      (rawPatient['diseases'] as Map).map(
                        (key, value) => MapEntry(key.toString(), value == true),
                      ),
                    )
                  : const {},
            ),
          );
          if (!await DraftSessionProvenance.record(
              token, DraftSessionProvenance.patientKey(cacheUuid))) {
            return false;
          }
          cacheUuids.add(cacheUuid);
          membersForUpload.add({...rawPatient, 'clientTempId': cacheUuid});
        }
        await _rememberLocalPatients(token, cacheUuids);
      }

      // 🔴 OFFLINE-FIRST: Save to local storage using FamilyOfflineService
      try {
        if (familyInfo != null && patients != null) {
          pendingFamilyLocalId = await _familyOfflineService.saveFamilyOffline(
            familyInfo: familyInfo,
            patients: membersForUpload,
            token: token,
          );
          debugPrint(
            '✅ Family saved to offline storage via FamilyOfflineService',
          );
        }
      } catch (e) {
        debugPrint('⚠️ Warning: Could not save family offline: $e');
        // Continue anyway - will try online submission
      }

      // 🟢 ONLINE: Try to submit to backend
      final isOnline = await _connectivity.isOnline();
      if (!isOnline) {
        debugPrint('🔴 Offline: Family saved locally, will sync when online');
        return pendingFamilyLocalId != null;
      }

      final response = await http
          .post(
            Uri.parse('${AppConfig.apiBaseUrl}/api/families'),
            headers: {
              'Authorization': 'Bearer $token',
              'Content-Type': 'application/json',
            },
            body: jsonEncode({...payload, 'patients': membersForUpload}),
          )
          .timeout(
            const Duration(seconds: 30),
            onTimeout: () {
              throw TimeoutException('Family registration request timed out');
            },
          );

      debugPrint('Family registration response: ${response.statusCode}');

      if (response.statusCode == 201 || response.statusCode == 200) {
        debugPrint('✅ Family registered successfully online');
        await _offlineDao.markFamilyMembersSynced(
          membersForUpload,
        );
        // Clear offline records since it's now synced
        try {
          if (pendingFamilyLocalId != null) {
            await _familyOfflineService.deletePendingFamily(
              pendingFamilyLocalId,
            );
          }
        } catch (_) {
          // Ignore errors in cleanup
        }
        return true;
      } else {
        debugPrint('⚠️ Family registration online failed: ${response.body}');
        debugPrint('Family registration online failed: ${response.statusCode}');
        // Keep in offline storage for retry
        return pendingFamilyLocalId != null;
      }
    } on TimeoutException catch (e) {
      debugPrint('Timeout during family registration: ${e.message}');
      // Keep in offline storage for retry
      return pendingFamilyLocalId != null;
    } catch (e) {
      debugPrint('Error during family registration: $e');
      // Keep in offline storage for retry
      return pendingFamilyLocalId != null;
    }
  }

  Future<List<FamilyRecord>> getFamilies(String token) async {
    final families = await _readFamilies(token);
    final deletions = await _familyDeletions.statesFor(token);
    return [
      for (final family in families)
        if (deletions[family.id] != FamilyDeletionStatus.confirmed)
          family.withDeletionStatus(deletions[family.id]),
    ];
  }

  Future<({bool changed, bool complete})> syncPendingFamilyDeletions(
    String token, {
    required bool Function() isSessionCurrent,
  }) => _familyDeletions.retryPending(token, isSessionCurrent: isSessionCurrent);

  Future<List<FamilyRecord>> _readFamilies(String token) async {
    final scope = DraftSessionProvenance.scopeId(token);
    if (scope == null) return [];
    final isOnline = await _connectivity.isOnline();

    // 🔴 STEP 1: Load pending offline families (always available)
    List<FamilyRecord> pendingOfflineFamilies = [];
    try {
      final pendingFamilies = await _familyOfflineService.getPendingFamiliesFor(token);
      pendingOfflineFamilies = pendingFamilies
          .map(_pendingFamilyToRecord)
          .toList(growable: false);
      debugPrint(
        '[FamilyService] Loaded ${pendingOfflineFamilies.length} pending offline families',
      );
    } catch (e) {
      debugPrint('[FamilyService] Error loading pending offline families: $e');
    }

    // 🟡 STEP 2: Offline → RETURN CACHED + PENDING FAMILIES
    if (!isOnline) {
      // Load previously synced families from cache
      final cachedFamilies = await _familyCache.loadFamilies(scope: scope);

      // Deduplicate: pending families take priority, but add unique cached ones
      final dedupedMap = <String, FamilyRecord>{};

      // Add cached families first
      for (final cachedFamily in cachedFamilies) {
        final key =
            '${cachedFamily.headOfFamily}::${cachedFamily.familyAddress}';
        dedupedMap[key] = cachedFamily;
      }

      // Override with pending families (they're newer/local-only)
      for (final pendingFamily in pendingOfflineFamilies) {
        final key =
            '${pendingFamily.headOfFamily}::${pendingFamily.familyAddress}';
        dedupedMap[key] = pendingFamily;
      }

      final combined = dedupedMap.values.toList();
      debugPrint(
        'Offline mode: returning ${combined.length} families (${cachedFamilies.length} cached + ${pendingOfflineFamilies.length} pending)',
      );
      return combined;
    }

    // 🟢 STEP 3: ONLINE → Try to load from backend
    try {
      final response = await http
          .get(
            Uri.parse('${AppConfig.apiBaseUrl}/api/families'),
            headers: {
              'Authorization': 'Bearer $token',
              'Content-Type': 'application/json',
            },
          )
          .timeout(const Duration(seconds: 30));

      if (response.statusCode == 401 || response.statusCode == 403) {
        // Do not restore local or cached data after explicit access denial.
        return [];
      }
      if (response.statusCode != 200) {
        final cachedFamilies = await _familyCache.loadFamilies(scope: scope);

        // ✅ DEDUP: Remove duplicates before combining pending + cached
        final deduped = <String, FamilyRecord>{};
        for (final family in pendingOfflineFamilies) {
          final key = '${family.headOfFamily}::${family.familyAddress}';
          if (!deduped.containsKey(key)) {
            deduped[key] = family;
          }
        }
        for (final family in cachedFamilies) {
          final key = '${family.headOfFamily}::${family.familyAddress}';
          if (!deduped.containsKey(key)) {
            deduped[key] = family;
          }
        }

        final combined = deduped.values.toList();
        if (combined.isNotEmpty) {
          debugPrint(
            'Backend fetch failed (${response.statusCode}), returning ${combined.length} deduplicated families (${pendingOfflineFamilies.length} pending + ${cachedFamilies.length} cached)',
          );
          return combined;
        }
        throw Exception('Failed to load families: ${response.statusCode}');
      }

      final ownershipVersion =
          response.headers[FamilyCacheService.strictRosterHeader];
      if (ownershipVersion != FamilyCacheService.strictRosterVersion) {
        // Old servers and legacy cache rows are not proof of family ownership.
        // The catch below can still show verified offline rows and local drafts.
        throw StateError('Family ownership could not be confirmed by the server.');
      }

      final decoded = jsonDecode(response.body);
      if (decoded is! List) {
        return pendingOfflineFamilies; // At least return pending offline
      }

      final rawBackendFamilies = decoded
          .whereType<Map<String, dynamic>>()
          .map(FamilyRecord.fromJson)
          .toList();

      // ✅ DEDUP: Remove duplicate families by ID from backend response
      final deduplicatedBackend = <int, FamilyRecord>{};
      for (final family in rawBackendFamilies) {
        if (!deduplicatedBackend.containsKey(family.id)) {
          deduplicatedBackend[family.id] = family;
        } else {
          debugPrint(
            '[FamilyService] Skipped duplicate family ID ${family.id}: ${family.headOfFamily}',
          );
        }
      }
      final backendFamilies = deduplicatedBackend.values.toList();

      await _familyCache.saveFamilies(
        backendFamilies,
        scope: scope,
        ownershipVersion: ownershipVersion!,
      );

      // 🔗 MERGE: Backend families + any remaining pending that haven't synced
      final merged = <FamilyRecord>[...backendFamilies];

      // Create set of backend family identifiers (head name + address for pending dedup)
      final backendFamilyKeys = backendFamilies
          .map((f) => '${f.headOfFamily}::${f.familyAddress}')
          .toSet();

      // Add pending families that aren't already in backend
      for (final pendingFamily in pendingOfflineFamilies) {
        final key =
            '${pendingFamily.headOfFamily}::${pendingFamily.familyAddress}';
        if (!backendFamilyKeys.contains(key)) {
          merged.insert(0, pendingFamily);
        }
      }

      debugPrint(
        '[FamilyService] Returning ${merged.length} merged families (${backendFamilies.length} backend + ${pendingOfflineFamilies.where((p) => !backendFamilyKeys.contains('${p.headOfFamily}::${p.familyAddress}')).length} pending)',
      );

      // ✅ FIXED: Clear pending families AFTER successful sync (not just when empty)
      return merged;
    } catch (e, stackTrace) {
      debugPrint('Error fetching families: $e\n$stackTrace');
      final cachedFamilies = await _familyCache.loadFamilies(scope: scope);

      // ✅ DEDUP: Remove duplicates before combining pending + cached on error
      final deduped = <String, FamilyRecord>{};
      for (final family in pendingOfflineFamilies) {
        final key = '${family.headOfFamily}::${family.familyAddress}';
        if (!deduped.containsKey(key)) {
          deduped[key] = family;
        }
      }
      for (final family in cachedFamilies) {
        final key = '${family.headOfFamily}::${family.familyAddress}';
        if (!deduped.containsKey(key)) {
          deduped[key] = family;
        }
      }

      final combined = deduped.values.toList();
      if (combined.isNotEmpty) {
        debugPrint(
          '[FamilyService] Returning ${combined.length} deduplicated families after error',
        );
        return combined;
      }
      rethrow;
    }
  }

  FamilyRecord _pendingFamilyToRecord(Map<String, dynamic> data) {
    final familyInfo = Map<String, dynamic>.from(
      data['familyInfo'] as Map? ?? const {},
    );
    final patients = (data['patients'] as List<dynamic>? ?? const [])
        .whereType<Map>()
        .map(
          (patient) =>
              FamilyMemberRecord.fromJson(Map<String, dynamic>.from(patient)),
        )
        .toList(growable: false);
    final localId = (data['localId'] as num?)?.toInt() ?? 0;

    return FamilyRecord(
      // Negative IDs reserve this range for un-synced local registrations.
      id: -(localId + 1),
      headOfFamily: (familyInfo['headOfFamily'] ?? '').toString(),
      numberOfMembers:
          (familyInfo['numberOfMembers'] as num?)?.toInt() ?? patients.length,
      familyAddress: (familyInfo['familyAddress'] ?? '').toString(),
      patients: patients,
    );
  }

  Future<FamilyDeletionStatus> deleteFamily({
    required int familyId,
    required String token,
    required bool Function() isSessionCurrent,
    void Function()? onQueued,
  }) async {
    if (!isSessionCurrent() || token.isEmpty) return FamilyDeletionStatus.rejected;
    if (familyId < -1) {
      final localId = -familyId - 1;
      if (!await DraftSessionProvenance.owns(
          token, DraftSessionProvenance.familyKey(localId)) ||
          !isSessionCurrent()) {
        return FamilyDeletionStatus.rejected;
      }
      await _familyOfflineService.deletePendingFamily(localId);
      return FamilyDeletionStatus.confirmed;
    }
    return _familyDeletions.request(
      id: familyId,
      token: token,
      isSessionCurrent: isSessionCurrent,
      onQueued: onQueued,
    );
  }

  // Delete patient by ID from backend
  Future<Map<String, dynamic>> deletePatient({
    required int patientId,
    required String token,
  }) async {
    try {
      final url =
          '${baseUrl.replaceAll('/patients', '').withoutTrailingSlash()}/patients/$patientId';
      final response = await http
          .delete(
            Uri.parse(url),
            headers: {
              'Authorization': 'Bearer $token',
              'Content-Type': 'application/json',
            },
          )
          .timeout(const Duration(seconds: 30));

      if (response.statusCode == 200 ||
          response.statusCode == 204 ||
          response.statusCode == 201) {
        return {'success': true, 'message': 'Patient deleted successfully'};
      } else {
        return {
          'success': false,
          'message': 'Failed to delete patient: ${response.statusCode}',
        };
      }
    } catch (e, stackTrace) {
      debugPrint('Error deleting patient: $e\n$stackTrace');
      return {'success': false, 'message': 'Error: $e'};
    }
  }
}

// Extension to handle trailing slashes
extension on String {
  String withoutTrailingSlash() {
    if (endsWith('/')) {
      return substring(0, length - 1);
    }
    return this;
  }
}
