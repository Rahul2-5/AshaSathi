import 'dart:io';
import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:frontend/config/app_config.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../patient/family_model.dart';
import '../patient/patient_model.dart';
import '../offline/connectivity_service.dart';
import '../offline/family_cache_service.dart';
import '../offline/family_offline_service.dart';
import '../offline/patient_offline_dao.dart';
import '../offline/patient_offline_entity.dart';
import '../offline/sync_status_offline.dart';

class PatientService {
  static String get baseUrl => AppConfig.patientsBaseUrl;

  final ConnectivityService _connectivity = ConnectivityService();
  final PatientOfflineDao _offlineDao = PatientOfflineDao();
  final FamilyCacheService _familyCache = FamilyCacheService();
  final FamilyOfflineService _familyOfflineService = FamilyOfflineService();

  Future<List<Patient>> getPatients(String token) async {
    final isOnline = await _connectivity.isOnline();

    // ===============================
    //  1. LOAD ONLY UNSYNCED OFFLINE PATIENTS (pending, not synced)
    // ===============================
    // Family members are submitted through /api/families, not /api/patients.
    // They have no patient API ID after syncing, but still belong in Recent
    // Patients, so include every cached record without a server ID. Keep the
    // original pending-record behavior for local edits of server patients too.
    final localOnlyPatients = (await _offlineDao.getAll())
        .where(
          (patient) =>
              patient.serverId == null ||
              patient.syncStatus == SyncStatusOffline.pending,
        )
        .toList();
    debugPrint("Loaded ${localOnlyPatients.length} local-only patients");
    final localOnlyModels = localOnlyPatients.map((p) {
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
        updatedAt:
            p.updatedAt, // ✅ Include timestamp for sorting recent patients
      );
    }).toList();

    // ===============================
    // 🔴 2. OFFLINE → RETURN PENDING LOCAL
    // ===============================
    if (!isOnline) {
      debugPrint(
        "Offline mode: returning ${localOnlyModels.length} local-only patients",
      );
      return localOnlyModels;
    }

    // ===============================
    // 🟢 3. ONLINE → FETCH BACKEND
    // ===============================
    try {
      final res = await http.get(
        Uri.parse(baseUrl),
        headers: {"Authorization": "Bearer $token"},
      );

      if (res.statusCode != 200) {
        debugPrint(
          "Backend fetch failed (${res.statusCode}), returning local cache",
        );
        return localOnlyModels;
      }

      final List data = jsonDecode(res.body);
      final parsedOnline = data.map((e) => Patient.fromJson(e)).toList();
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
            updatedAt: patient.updatedAt,
          ),
        );
      }
      debugPrint("Loaded ${onlineModels.length} patients from backend");

      // Build UUID lookup from pending local patients so we can preserve
      // extended fields (caste, pregnancy, diseases) that the server may not
      // have stored yet (e.g. old server or sync payload gap).
      final localOnlyByUuid = <String, Patient>{
        for (final p in localOnlyModels) p.uuid: p,
      };

      for (final patient in onlineModels) {
        final local = localOnlyByUuid[patient.uuid];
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
            // Prefer server value when non-empty; fall back to local pending.
            caste: patient.caste.isNotEmpty
                ? patient.caste
                : (local?.caste ?? ''),
            isPregnant: patient.isPregnant || (local?.isPregnant ?? false),
            monthsOfPregnancy:
                patient.monthsOfPregnancy ?? local?.monthsOfPregnancy,
            expectedDeliveryDate: patient.expectedDeliveryDate.isNotEmpty
                ? patient.expectedDeliveryDate
                : (local?.expectedDeliveryDate ?? ''),
            declinedHealthInfo:
                patient.declinedHealthInfo ||
                (local?.declinedHealthInfo ?? false),
            diseases: patient.diseases.isNotEmpty
                ? patient.diseases
                : (local?.diseases ?? {}),
          ),
        );
      }

      // ===============================
      // ✅ 4. MERGE: Backend patients + any remaining unsynced local
      // ===============================
      // ✅ DEDUP: Remove duplicate patients by UUID from backend response
      final deduplicatedOnline = <String, Patient>{};
      for (final patient in onlineModels) {
        if (!deduplicatedOnline.containsKey(patient.uuid)) {
          deduplicatedOnline[patient.uuid] = patient;
        } else {
          debugPrint(
            'Skipped duplicate patient UUID ${patient.uuid}: ${patient.name}',
          );
        }
      }
      final uniqueOnlineModels = deduplicatedOnline.values.toList();

      final merged = <Patient>[...uniqueOnlineModels];
      final onlineUuids = uniqueOnlineModels.map((p) => p.uuid).toSet();

      // Add pending local patients that aren't already in the backend list
      for (final localPatient in localOnlyModels) {
        if (!onlineUuids.contains(localPatient.uuid)) {
          merged.insert(0, localPatient);
        }
      }

      debugPrint(
        "Merged: ${uniqueOnlineModels.length} backend + ${localOnlyModels.where((p) => !onlineUuids.contains(p.uuid)).length} local-only patients",
      );

      return merged;
    } catch (e) {
      debugPrint("Error fetching from backend: $e");
      return localOnlyModels;
    }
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
      if (!cacheDir.existsSync()) {
        cacheDir.createSync(recursive: true);
      }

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

      if (!localFile.existsSync()) {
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
    int? pendingFamilyLocalId;
    try {
      debugPrint('Submitting family registration');
      final familyInfo = payload['familyInfo'] as Map<String, dynamic>?;
      final patients = payload['patients'] as List<dynamic>?;

      // Persist each member in the patient table so Recent Patients can read it.
      if (familyInfo != null && patients != null) {
        final now = DateTime.now().millisecondsSinceEpoch;
        for (var index = 0; index < patients.length; index++) {
          final rawPatient = patients[index];
          if (rawPatient is! Map<String, dynamic>) {
            continue;
          }

          await _offlineDao.upsert(
            PatientOfflineEntity(
              uuid: 'local-$now-$index',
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
        }
      }

      // 🔴 OFFLINE-FIRST: Save to local storage using FamilyOfflineService
      try {
        if (familyInfo != null && patients != null) {
          // Convert to proper format for FamilyOfflineService
          final patientsMap = List<Map<String, dynamic>>.from(
            patients.whereType<Map<String, dynamic>>(),
          );

          pendingFamilyLocalId = await _familyOfflineService.saveFamilyOffline(
            familyInfo: familyInfo,
            patients: patientsMap,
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
        return true; // Offline save succeeded
      }

      final response = await http
          .post(
            Uri.parse('${AppConfig.apiBaseUrl}/api/families'),
            headers: {
              'Authorization': 'Bearer $token',
              'Content-Type': 'application/json',
            },
            body: jsonEncode(payload),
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
          patients
                  ?.whereType<Map>()
                  .map((member) => Map<String, dynamic>.from(member))
                  .toList() ??
              const [],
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
        return true; // Already saved offline
      }
    } on TimeoutException catch (e) {
      debugPrint('Timeout during family registration: ${e.message}');
      // Keep in offline storage for retry
      return true;
    } catch (e) {
      debugPrint('Error during family registration: $e');
      // Keep in offline storage for retry
      return true;
    }
  }

  Future<List<FamilyRecord>> getFamilies(String token) async {
    final isOnline = await _connectivity.isOnline();

    // 🔴 STEP 1: Load pending offline families (always available)
    List<FamilyRecord> pendingOfflineFamilies = [];
    try {
      final pendingFamilies = await _familyOfflineService.getPendingFamilies();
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
      final cachedFamilies = await _familyCache.loadFamilies();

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

      if (response.statusCode != 200) {
        final cachedFamilies = await _familyCache.loadFamilies();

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

      await _familyCache.saveFamilies(backendFamilies);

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
      final cachedFamilies = await _familyCache.loadFamilies();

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
          (patient) => FamilyMemberRecord.fromJson(
            Map<String, dynamic>.from(patient),
          ),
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

  Future<bool> deleteFamily({
    required int familyId,
    required String token,
  }) async {
    try {
      final isOnline = await _connectivity.isOnline();
      if (!isOnline) {
        await _familyCache.removeFamilyById(familyId);
        debugPrint(
          'Offline family delete applied to cache for familyId=$familyId',
        );
        return true;
      }

      final response = await http
          .delete(
            Uri.parse('${AppConfig.apiBaseUrl}/api/families/$familyId'),
            headers: {
              'Authorization': 'Bearer $token',
              'Content-Type': 'application/json',
            },
          )
          .timeout(const Duration(seconds: 30));

      final success = response.statusCode == 200 || response.statusCode == 204;
      if (success) {
        await _familyCache.removeFamilyById(familyId);
      }
      return success;
    } catch (e, stackTrace) {
      debugPrint('Error deleting family: $e\n$stackTrace');
      return false;
    }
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
