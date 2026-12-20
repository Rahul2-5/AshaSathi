import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:frontend/config/app_config.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../patient/patient_model.dart';
import 'connectivity_service.dart';
import 'draft_session_provenance.dart';
import 'patient_offline_dao.dart';
import 'patient_offline_entity.dart';
import 'sync_status_offline.dart';

class PatientSyncStatusSnapshot {
  const PatientSyncStatusSnapshot({
    required this.isSyncing,
    required this.pendingCount,
    required this.deletedCount,
    required this.conflictCount,
    required this.retryQueueCount,
    this.lastError,
    this.lastAttemptAtMillis,
    this.lastSuccessAtMillis,
  });

  final bool isSyncing;
  final int pendingCount;
  final int deletedCount;
  final int conflictCount;
  final int retryQueueCount;
  final String? lastError;
  final int? lastAttemptAtMillis;
  final int? lastSuccessAtMillis;

  int get totalQueueCount => pendingCount + deletedCount;

  PatientSyncStatusSnapshot copyWith({
    bool? isSyncing,
    int? pendingCount,
    int? deletedCount,
    int? conflictCount,
    int? retryQueueCount,
    String? lastError,
    int? lastAttemptAtMillis,
    int? lastSuccessAtMillis,
    bool clearError = false,
    bool clearLastSuccess = false,
  }) {
    return PatientSyncStatusSnapshot(
      isSyncing: isSyncing ?? this.isSyncing,
      pendingCount: pendingCount ?? this.pendingCount,
      deletedCount: deletedCount ?? this.deletedCount,
      conflictCount: conflictCount ?? this.conflictCount,
      retryQueueCount: retryQueueCount ?? this.retryQueueCount,
      lastError: clearError ? null : (lastError ?? this.lastError),
      lastAttemptAtMillis: lastAttemptAtMillis ?? this.lastAttemptAtMillis,
      lastSuccessAtMillis: clearLastSuccess
          ? null
          : lastSuccessAtMillis ?? this.lastSuccessAtMillis,
    );
  }

  static const empty = PatientSyncStatusSnapshot(
    isSyncing: false,
    pendingCount: 0,
    deletedCount: 0,
    conflictCount: 0,
    retryQueueCount: 0,
  );
}

class PatientSyncService {
  PatientSyncService({
    PatientOfflineDao? dao,
    ConnectivityService? connectivity,
  }) : _dao = dao ?? PatientOfflineDao(),
       _connectivity = connectivity ?? ConnectivityService();

  final PatientOfflineDao _dao;
  final ConnectivityService _connectivity;
  static const _requestTimeout = Duration(seconds: 20);
  static const String _lastSyncMillisKey = 'patient_last_sync_millis';
  static final ValueNotifier<int> syncRevision = ValueNotifier<int>(0);
  static final ValueNotifier<PatientSyncStatusSnapshot> syncStatus =
      ValueNotifier<PatientSyncStatusSnapshot>(PatientSyncStatusSnapshot.empty);

  static int _syncStatusRefreshGeneration = 0;

  static String get baseUrl => AppConfig.apiBaseUrl;
  static bool _syncing = false;

  Future<bool> _owned(String token, PatientOfflineEntity patient) =>
      patient.syncStatus == SyncStatusOffline.deleted
      ? DraftSessionProvenance.owns(
          token,
          DraftSessionProvenance.patientDeletionKey(patient.uuid),
          allowAccountRecovery: false,
        )
      : DraftSessionProvenance.owns(
          token,
          DraftSessionProvenance.patientKey(patient.uuid),
        );

  Future<List<PatientOfflineEntity>> _ownedRows(
    String token,
    Future<List<PatientOfflineEntity>> query,
  ) async {
    final rows = await query;
    final visible = <PatientOfflineEntity>[];
    for (final row in rows) {
      if (await _owned(token, row)) visible.add(row);
    }
    return visible;
  }

  Future<List<PatientOfflineEntity>> getOwnedConflicts(String token) =>
      _ownedRows(token, _dao.getConflicts());

  Future<void> refreshSyncStatus({String? token}) async {
    final generation = ++_syncStatusRefreshGeneration;
    final counts = token == null
        ? const <List<PatientOfflineEntity>>[[], [], [], []]
        : await Future.wait([
            _ownedRows(token, _dao.getPending()),
            _ownedRows(token, _dao.getDeleted()),
            getOwnedConflicts(token),
            _ownedRows(token, _dao.getRetryQueue()),
          ]);
    final lastSuccess = await getLastSyncMillis(token: token);

    // Ignore an earlier read which finishes after a newer session refresh.
    if (generation != _syncStatusRefreshGeneration) return;

    syncStatus.value = syncStatus.value.copyWith(
      pendingCount: counts[0].length,
      deletedCount: counts[1].length,
      conflictCount: counts[2].length,
      retryQueueCount: counts[3].length,
      lastSuccessAtMillis: lastSuccess,
      clearLastSuccess: lastSuccess == null,
    );
  }

  /// Reset sync: clears all offline data and resets sync status
  Future<void> resetAllData() async {
    await _dao.clearAllData();
    ++_syncStatusRefreshGeneration;
    syncStatus.value = PatientSyncStatusSnapshot.empty;
    syncRevision.value = 0;
    final prefs = await SharedPreferences.getInstance();
    for (final key in prefs.getKeys().where(
      (key) =>
          key == _lastSyncMillisKey || key.startsWith('$_lastSyncMillisKey.'),
    )) {
      await prefs.remove(key);
    }
    debugPrint("[PatientSync] All offline data cleared and sync status reset");
  }

  Future<bool> sync(String token) async {
    if (_syncing) return false;
    _syncing = true;
    syncStatus.value = syncStatus.value.copyWith(
      isSyncing: true,
      clearError: true,
      lastAttemptAtMillis: DateTime.now().millisecondsSinceEpoch,
    );

    try {
      await refreshSyncStatus(token: token);
      debugPrint("[PatientSync] checking connectivity...");
      if (!await _connectivity.isOnline()) {
        debugPrint("[PatientSync] offline - skipping");
        await refreshSyncStatus(token: token);
        return false;
      }

      debugPrint("[PatientSync] starting sync");

      final pending = await _ownedRows(token, _dao.getPending());
      final deleted = await _ownedRows(token, _dao.getDeleted());
      // Preserve legacy/unattributed and other-session drafts in place.
      if (pending.isEmpty && deleted.isEmpty) return true;
      final serverIndex = await _fetchServerPatientsIndex(token);

      // CREATE / UPDATE
      debugPrint("[PatientSync] pending patients: ${pending.length}");
      var allPendingSynced = true;

      for (final patient in pending) {
        if (patient.localId == null || !await _owned(token, patient)) {
          allPendingSynced = false;
          continue;
        }

        if (!serverIndex.versionedWrites) {
          await _dao.markRetryFailure(
            localId: patient.localId!,
            error: 'Waiting for a backend that supports safe patient updates',
          );
          allPendingSynced = false;
          continue;
        }
        if (patient.serverId != null) {
          final updateSynced = await _syncExistingPatientUpdate(
            token: token,
            patient: patient,
            serverIndex: serverIndex,
          );
          if (!updateSynced) {
            allPendingSynced = false;
          }
          continue;
        }

        // Only the stable client ID proves a previous create is ours.
        // Phone numbers and dates can be shared by different people.
        final matchedServerId = serverIndex.byUuid[patient.uuid];
        if (matchedServerId != null) {
          final serverPayload = serverIndex.byIdPayload[matchedServerId]!;
          final serverHash = _hashFromServer(serverPayload);
          if (!_sameCreate(patient, serverPayload)) {
            await _dao.markConflict(
              localId: patient.localId!,
              serverId: matchedServerId,
              expected: patient,
              serverPayload: serverPayload,
              reason: 'Server version differs from this queued change',
            );
            allPendingSynced = false;
            continue;
          }
          await _dao.markSynced(
            localId: patient.localId!,
            serverId: matchedServerId,
            updatedAt: DateTime.now().millisecondsSinceEpoch,
            serverVersion: Patient.wireVersion(serverPayload['updatedAt']),
            baseHash: serverHash,
            expected: patient,
          );
          continue;
        }

        // 1) Create patient on server (without photo)
        final createRes = await http
            .post(
              Uri.parse("$baseUrl/api/patients"),
              headers: {
                "Authorization": "Bearer $token",
                "Content-Type": "application/json",
              },
              body: jsonEncode({
                "patientName": patient.name,
                "gender": patient.gender,
                "age": patient.age < 0 ? null : patient.age,
                "dateOfBirth": patient.dateOfBirth,
                "address": patient.address,
                "description": patient.description,
                "phoneNumber": patient.phoneNumber,
                "clientTempId": patient.uuid,
                "caste": patient.caste,
                "isPregnant": patient.isPregnant,
                "monthsOfPregnancy": patient.monthsOfPregnancy,
                "expectedDeliveryDate": patient.expectedDeliveryDate,
                "declinedHealthInfo": patient.declinedHealthInfo,
                "diseases": jsonEncode(patient.diseases),
              }),
            )
            .timeout(_requestTimeout);

        debugPrint('[PatientSync] create patient POST ${createRes.statusCode}');
        if (createRes.statusCode != 200 && createRes.statusCode != 201) {
          debugPrint(
            '[PatientSync] failed to create patient ${patient.localId}: ${createRes.statusCode}',
          );
          await _dao.markRetryFailure(
            localId: patient.localId!,
            error: 'Create failed (${createRes.statusCode})',
          );
          allPendingSynced = false;
          continue;
        }

        final body = _verifiedSnapshot(createRes, patient);
        if (body == null) {
          await _dao.markRetryFailure(
            localId: patient.localId!,
            error:
                'Create acknowledgment did not identify this patient and version',
          );
          allPendingSynced = false;
          continue;
        }
        final serverId = _parseServerId(body['id'])!;
        // A replay can return an already-existing, subsequently edited record.
        // Never treat that as confirmation of this draft's contents.
        if (!_sameCreate(patient, body)) {
          await _dao.markConflict(
            localId: patient.localId!,
            serverId: serverId,
            expected: patient,
            serverPayload: body,
            reason: 'Saved server record differs from the queued registration',
          );
          allPendingSynced = false;
          continue;
        }

        // 2) If there's a local photo file, upload it to the server endpoint that accepts patientId
        final localPhotoPath = patient.photoPath;
        String? remotePhotoPath;
        if (localPhotoPath != null &&
            localPhotoPath.trim().isNotEmpty &&
            await File(localPhotoPath).exists()) {
          try {
            final req = http.MultipartRequest(
              "POST",
              Uri.parse("$baseUrl/api/patients/$serverId/photo"),
            );
            req.headers["Authorization"] = "Bearer $token";
            req.files.add(
              await http.MultipartFile.fromPath("photo", localPhotoPath),
            );

            final streamed = await req.send().timeout(_requestTimeout);
            await streamed.stream.drain<void>().timeout(_requestTimeout);
            debugPrint(
              '[PatientSync] upload photo status=${streamed.statusCode}',
            );

            // Update local DB with server photoPath after successful upload
            if (streamed.statusCode == 200) {
              remotePhotoPath = "/uploads/patients/$serverId/profile.jpg";

              // Cache the original file to prevent it from vanishing if the backend resets (Heroku ephemeral storage)
              try {
                final docsDir = await getApplicationDocumentsDirectory();
                final cacheDir = Directory(
                  p.join(docsDir.path, 'patient_photo_cache'),
                );
                await cacheDir.create(recursive: true);
                final safeId = patient.uuid.trim().replaceAll(
                  RegExp(r'[^a-zA-Z0-9_-]'),
                  '_',
                );
                String extension = p.extension(remotePhotoPath);
                if (extension.isEmpty) extension = '.jpg';
                final cachePath = p.join(
                  cacheDir.path,
                  'patient_$safeId$extension',
                );

                final originalFile = File(localPhotoPath);
                if (originalFile.path != cachePath &&
                    await originalFile.exists()) {
                  await originalFile.copy(cachePath);
                  debugPrint(
                    '[PatientSync] Cached original photo to $cachePath to prevent loss',
                  );
                }
              } catch (e) {
                debugPrint('[PatientSync] Failed to cache local photo: $e');
              }
            }
          } catch (e) {
            debugPrint(
              '[PatientSync] photo upload failed for local ${patient.localId}: $e',
            );
          }
        }

        // 3) Mark local record as synced with serverId
        await _dao.markSynced(
          localId: patient.localId!,
          serverId: serverId,
          updatedAt: DateTime.now().millisecondsSinceEpoch,
          serverVersion: Patient.wireVersion(body['updatedAt']),
          baseHash: _hashFromLocal(patient),
          expected: patient,
          photoPath: remotePhotoPath,
        );
        debugPrint(
          '[PatientSync] marked local ${patient.localId} as synced -> serverId=$serverId',
        );
      }

      // 🔹 DELETE SYNC
      final allDeletedSynced = await _syncDeleted(token, serverIndex);
      final allSynced =
          allPendingSynced &&
          allDeletedSynced &&
          (await _ownedRows(token, _dao.getPending())).isEmpty &&
          (await _ownedRows(token, _dao.getDeleted())).isEmpty;

      if (allSynced) {
        await _saveLastSyncMillis(token, DateTime.now().millisecondsSinceEpoch);
        syncRevision.value = syncRevision.value + 1;
      }

      await refreshSyncStatus(token: token);
      return allSynced;
    } catch (_) {
      syncStatus.value = syncStatus.value.copyWith(
        lastError: 'Unable to sync patient changes.',
      );
      return false;
    } finally {
      _syncing = false;
      syncStatus.value = syncStatus.value.copyWith(isSyncing: false);
      debugPrint("[PatientSync] finished sync");
    }
  }

  Future<bool> _syncExistingPatientUpdate({
    required String token,
    required PatientOfflineEntity patient,
    required _ServerPatientIndex serverIndex,
  }) async {
    final localId = patient.localId;
    final serverId = patient.serverId;
    if (localId == null || serverId == null) return false;

    final serverPayload = serverIndex.match(patient);
    if (serverPayload == null) {
      await _dao.markRetryFailure(
        localId: localId,
        error: 'Server patient not found for update',
      );
      return false;
    }

    final serverHash = _hashFromServer(serverPayload);
    final baseHash = (patient.baseHash ?? '').trim();
    final seenVersion = patient.serverVersion;
    final currentVersion = Patient.wireVersion(serverPayload['updatedAt']);

    // This also recovers a request that committed before the connection dropped.
    if (currentVersion != null && _sameEditable(patient, serverPayload)) {
      return await _dao.markSynced(
        localId: localId,
        serverId: serverId,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
        baseHash: serverHash,
        serverVersion: currentVersion,
        expected: patient,
      );
    }
    if (seenVersion == null ||
        currentVersion != seenVersion ||
        baseHash.isEmpty ||
        baseHash != serverHash) {
      await _dao.markConflict(
        localId: localId,
        serverPayload: serverPayload,
        expected: patient,
        reason: seenVersion == null || baseHash.isEmpty
            ? 'No previous server version is available'
            : 'Server record changed since your last sync',
      );
      return false;
    }

    return _putVersioned(token, patient, serverPayload, seenVersion);
  }

  // A success, conflict, or replay is valid only for exactly this patient.
  Map<String, dynamic>? _verifiedSnapshot(
    http.Response res,
    PatientOfflineEntity patient,
  ) {
    try {
      final value = jsonDecode(utf8.decode(res.bodyBytes));
      if (value is! Map<String, dynamic>) return null;
      final id = _parseServerId(value['id']);
      if (id == null ||
          id <= 0 ||
          (patient.serverId != null && patient.serverId != id) ||
          _ServerPatientIndex.uuidOf(value, id) != patient.uuid ||
          Patient.wireVersion(value['updatedAt']) == null) {
        return null;
      }
      Patient.fromJson(
        value,
      ); // Do not persist a malformed conflict or acknowledgement.
      return value;
    } on FormatException {
      return null;
    }
  }

  bool _sameEditable(PatientOfflineEntity local, Map<String, dynamic> wire) {
    final row = _normalizedServerPayload(wire);
    // Fingerprints are for legacy comparisons, not proof of a committed write:
    // changing only case, punctuation or a field separator is still an edit.
    return row != null &&
        local.name == row.name &&
        local.gender == row.gender &&
        local.age == row.age &&
        local.dateOfBirth == row.dateOfBirth &&
        local.address == row.address &&
        local.phoneNumber == row.phoneNumber &&
        local.description == row.description;
  }

  bool _sameCreate(PatientOfflineEntity local, Map<String, dynamic> wire) {
    if (!_sameEditable(local, wire)) return false;
    final row = Patient.fromJson(wire);
    return row.serverVersion != null &&
        local.caste == row.caste &&
        local.isPregnant == row.isPregnant &&
        local.monthsOfPregnancy == row.monthsOfPregnancy &&
        local.expectedDeliveryDate == row.expectedDeliveryDate &&
        local.declinedHealthInfo == row.declinedHealthInfo &&
        mapEquals(local.diseases, row.diseases);
  }

  Future<bool> _putVersioned(
    String token,
    PatientOfflineEntity patient,
    Map<String, dynamic> source,
    String version,
  ) async {
    final localId = patient.localId!;
    final serverId = patient.serverId!;
    try {
      final res = await http
          .put(
            Uri.parse('$baseUrl/api/patients/$serverId'),
            headers: {
              'Authorization': 'Bearer $token',
              'Content-Type': 'application/json',
            },
            body: jsonEncode({
              'expectedUpdatedAt': version,
              'clientTempId': patient.uuid,
              'patientName': patient.name,
              'gender': patient.gender,
              'age': patient.age < 0 ? null : patient.age,
              'dateOfBirth': patient.dateOfBirth,
              'address': patient.address,
              'description': patient.description,
              'phoneNumber': patient.phoneNumber,
              for (final key in [
                'caste',
                'isPregnant',
                'monthsOfPregnancy',
                'expectedDeliveryDate',
                'declinedHealthInfo',
              ])
                key: source[key],
            }),
          )
          .timeout(_requestTimeout);

      final confirmed = _verifiedSnapshot(res, patient);
      if (res.statusCode == 409 || res.statusCode == 428) {
        // Refresh only through the same account's owned roster. Never use
        // an unrelated response as a conflict snapshot.
        final current =
            confirmed ??
            (await _fetchServerPatientsIndex(token)).match(patient);
        if (current == null) return false;
        await _dao.markConflict(
          localId: localId,
          expected: patient,
          serverPayload: current,
          reason: 'Server version changed; review both versions',
        );
        return false;
      }
      if (res.statusCode != 200 || confirmed == null) {
        await _dao.markRetryFailure(
          localId: localId,
          error: 'Update not acknowledged (${res.statusCode})',
        );
        return false;
      }
      if (!_sameEditable(patient, confirmed)) {
        await _dao.markConflict(
          localId: localId,
          expected: patient,
          serverPayload: confirmed,
          reason: 'Returned record differs from this edit',
        );
        return false;
      }
      return await _dao.markSynced(
        localId: localId,
        serverId: serverId,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
        serverVersion: Patient.wireVersion(confirmed['updatedAt']),
        baseHash: _hashFromServer(confirmed),
        expected: patient,
      );
    } catch (_) {
      await _dao.markRetryFailure(
        localId: localId,
        error: 'Patient update was not confirmed',
      );
      return false;
    }
  }

  Future<void> resolveConflictKeepLocal({
    required int localId,
    required String token,
    PatientOfflineEntity? reviewed,
  }) async {
    final patient = await _dao.getByLocalId(localId);
    if (patient == null ||
        patient.serverId == null ||
        patient.syncStatus != SyncStatusOffline.conflict) {
      throw Exception('Conflict item not found');
    }

    if (reviewed != null &&
        (patient.uuid != reviewed.uuid ||
            patient.updatedAt != reviewed.updatedAt ||
            patient.conflictServerPayload != reviewed.conflictServerPayload ||
            patient.description != reviewed.description)) {
      throw StateError(
        'This conflict changed after you opened it. Review it again.',
      );
    }
    if (!await _owned(token, patient)) throw StateError('Conflict unavailable');
    final index = await _fetchServerPatientsIndex(token);
    if (!index.versionedWrites) {
      throw StateError('The backend does not support safe updates yet');
    }
    final latest = index.match(patient);
    if (latest == null) throw StateError('Server record is unavailable');
    final previous = jsonDecode(patient.conflictServerPayload ?? '{}');
    if (previous is! Map<String, dynamic> ||
        Patient.wireVersion(previous['updatedAt']) == null ||
        !mapEquals(previous, latest)) {
      await _dao.markConflict(
        localId: localId,
        serverPayload: latest,
        expected: patient,
        reason: 'Server record changed since this conflict was detected',
      );
      await refreshSyncStatus(token: token);
      throw StateError(
        'The server changed again. Review the new version first.',
      );
    }

    final ok = await _putVersioned(
      token,
      patient,
      latest,
      previous['updatedAt'] as String,
    );
    if (!ok) {
      await refreshSyncStatus(token: token);
      throw StateError(
        'Changes were not confirmed. Review the saved conflict before retrying.',
      );
    }
    syncRevision.value = syncRevision.value + 1;
    await refreshSyncStatus(token: token);
  }

  Future<void> resolveConflictKeepServer({
    required int localId,
    required String token,
    PatientOfflineEntity? reviewed,
  }) async {
    final patient = await _dao.getByLocalId(localId);
    if (patient == null || patient.syncStatus != SyncStatusOffline.conflict) {
      throw Exception('Conflict item not found');
    }

    if (reviewed != null &&
        (patient.uuid != reviewed.uuid ||
            patient.updatedAt != reviewed.updatedAt ||
            patient.conflictServerPayload != reviewed.conflictServerPayload ||
            patient.description != reviewed.description)) {
      throw StateError(
        'This conflict changed after you opened it. Review it again.',
      );
    }
    if (!await _owned(token, patient)) throw StateError('Conflict unavailable');
    final payloadRaw = (patient.conflictServerPayload ?? '').trim();
    if (payloadRaw.isEmpty) {
      throw Exception('No server snapshot available for conflict');
    }

    final decoded = jsonDecode(payloadRaw);
    if (decoded is! Map<String, dynamic>) {
      throw Exception('Invalid server conflict payload');
    }

    final normalized = _normalizedServerPayload(decoded);
    if (normalized == null) {
      throw Exception('Invalid server record');
    }

    final kept = await _dao.resolveConflictKeepServer(
      expected: patient,
      localId: localId,
      serverId: normalized.serverId,
      name: normalized.name,
      gender: normalized.gender,
      age: normalized.age,
      dateOfBirth: normalized.dateOfBirth,
      address: normalized.address,
      phoneNumber: normalized.phoneNumber,
      description: normalized.description,
      photoPath: normalized.photoPath,
      baseHash: _hashFromServer(decoded),
      serverVersion: Patient.wireVersion(decoded['updatedAt']),
    );
    if (!kept) throw StateError('The local draft changed; review it again.');
    syncRevision.value = syncRevision.value + 1;
    await refreshSyncStatus(token: token);
  }

  int? _parseServerId(dynamic idRaw) {
    if (idRaw is int) return idRaw;
    if (idRaw == null) return null;
    return int.tryParse('$idRaw');
  }

  Future<_ServerPatientIndex> _fetchServerPatientsIndex(String token) async {
    final res = await http
        .get(
          Uri.parse('$baseUrl/api/patients'),
          headers: {'Authorization': 'Bearer $token'},
        )
        .timeout(_requestTimeout);
    if (res.statusCode != 200) {
      if (res.statusCode == 401 || res.statusCode == 403) {
        await DraftSessionProvenance.reject(token);
      }
      throw StateError(
        'Cannot verify the server patient list (HTTP ${res.statusCode})',
      );
    }
    final decoded = jsonDecode(res.body);
    if (decoded is! List) {
      throw const FormatException('Invalid server patient list');
    }
    final byUuid = <String, int>{};
    final byId = <int, Map<String, dynamic>>{};
    for (final row in decoded) {
      if (row is! Map<String, dynamic>) continue;
      final id = _parseServerId(row['id']);
      if (id == null) continue;
      byId[id] = row;
      byUuid[_ServerPatientIndex.uuidOf(row, id)] = id;
    }
    return _ServerPatientIndex(
      byUuid: byUuid,
      byIdPayload: byId,
      versionedWrites: res.headers.entries.any(
        (header) =>
            header.key.toLowerCase() == 'x-ashasathi-patient-write-version' &&
            header.value.trim() == '1',
      ),
    );
  }

  String _hashFromLocal(PatientOfflineEntity patient) {
    return patientSyncFingerprint(
      name: patient.name,
      gender: patient.gender,
      age: patient.age,
      dateOfBirth: patient.dateOfBirth,
      address: patient.address,
      phoneNumber: patient.phoneNumber,
      description: patient.description,
    );
  }

  String _hashFromServer(Map<String, dynamic> payload) {
    final normalized = _normalizedServerPayload(payload);
    if (normalized == null) return '';
    return patientSyncFingerprint(
      name: normalized.name,
      gender: normalized.gender,
      age: normalized.age,
      dateOfBirth: normalized.dateOfBirth,
      address: normalized.address,
      phoneNumber: normalized.phoneNumber,
      description: normalized.description,
    );
  }

  _NormalizedServerPatient? _normalizedServerPayload(
    Map<String, dynamic> payload,
  ) {
    final idRaw = payload['id'];
    final serverId = idRaw is int
        ? idRaw
        : int.tryParse('${payload['id'] ?? ''}');
    final ageRaw = payload['age'];
    final age = ageRaw is int
        ? ageRaw
        : int.tryParse('${payload['age'] ?? ''}');
    if (serverId == null) return null;

    return _NormalizedServerPatient(
      serverId: serverId,
      name: '${payload['patientName'] ?? payload['name'] ?? ''}'.trim(),
      gender: '${payload['gender'] ?? ''}'.trim(),
      age: age != null && age >= 0 ? age : -1,
      dateOfBirth: '${payload['dateOfBirth'] ?? ''}'.trim(),
      address: '${payload['address'] ?? ''}'.trim(),
      phoneNumber: '${payload['phoneNumber'] ?? ''}'.trim(),
      description: '${payload['description'] ?? ''}'.trim(),
      photoPath: payload['photoPath']?.toString(),
    );
  }

  static String? _syncTimeKey(String? token) {
    final scope = token == null ? null : DraftSessionProvenance.scopeId(token);
    return scope == null ? null : '$_lastSyncMillisKey.$scope';
  }

  static Future<int?> getLastSyncMillis({String? token}) async {
    final key = _syncTimeKey(token);
    if (key == null) return null;
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(key);
  }

  Future<void> _saveLastSyncMillis(String token, int millis) async {
    final key = _syncTimeKey(token);
    if (key == null) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(key, millis);
  }

  Future<bool> _syncDeleted(
    String token,
    _ServerPatientIndex serverIndex,
  ) async {
    final deleted = await _ownedRows(token, _dao.getDeleted());
    var allDeletedSynced = true;

    for (final patient in deleted) {
      if (patient.serverId == null) {
        if (patient.localId != null) {
          await _dao.hardDeleteByUuid(patient.uuid);
        }
        continue;
      }

      if (!await _owned(token, patient) || serverIndex.match(patient) == null) {
        allDeletedSynced = false;
        continue;
      }
      try {
        final res = await http
            .delete(
              Uri.parse("$baseUrl/api/patients/${patient.serverId}"),
              headers: {"Authorization": "Bearer $token"},
            )
            .timeout(_requestTimeout);

        if (res.statusCode == 200 || res.statusCode == 204) {
          await _dao.hardDeleteByUuid(patient.uuid);
        } else {
          allDeletedSynced = false;
          if (patient.localId != null) {
            await _dao.markRetryFailure(
              localId: patient.localId!,
              error: 'Delete failed (${res.statusCode})',
            );
          }
        }
      } catch (e) {
        allDeletedSynced = false;
        if (patient.localId != null) {
          await _dao.markRetryFailure(
            localId: patient.localId!,
            error: 'Delete error: $e',
          );
        }
      }
    }

    return allDeletedSynced;
  }
}

class _ServerPatientIndex {
  const _ServerPatientIndex({
    required this.byUuid,
    required this.byIdPayload,
    required this.versionedWrites,
  });
  final bool versionedWrites;

  static String uuidOf(Map<String, dynamic> row, int id) {
    final keys = [row['uuid'], row['clientTempId']].whereType<String>();
    return keys
            .map((key) => key.trim())
            .where((key) => key.isNotEmpty)
            .firstOrNull ??
        id.toString();
  }

  Map<String, dynamic>? match(PatientOfflineEntity patient) {
    final id = patient.serverId;
    if (id == null) return null;
    final row = byIdPayload[id];
    if (row == null || uuidOf(row, id) != patient.uuid) return null;
    return row;
  }

  final Map<String, int> byUuid;
  final Map<int, Map<String, dynamic>> byIdPayload;
}

class _NormalizedServerPatient {
  const _NormalizedServerPatient({
    required this.serverId,
    required this.name,
    required this.gender,
    required this.age,
    required this.dateOfBirth,
    required this.address,
    required this.phoneNumber,
    required this.description,
    this.photoPath,
  });

  final int serverId;
  final String name;
  final String gender;
  final int age;
  final String dateOfBirth;
  final String address;
  final String phoneNumber;
  final String description;
  final String? photoPath;
}
