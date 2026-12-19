import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../config/app_config.dart';
import 'connectivity_service.dart';
import 'family_offline_service.dart';
import 'patient_offline_dao.dart';

class FamilySyncService {
  final ConnectivityService _connectivity = ConnectivityService();
  final FamilyOfflineService _offlineService = FamilyOfflineService();
  final PatientOfflineDao _patientOfflineDao = PatientOfflineDao();

  Future<int> getPendingFamilyCount() async {
    final pending = await _offlineService.getPendingFamilies();
    return pending.length;
  }

  Future<int> syncPendingFamilies(String token) async {
    final isOnline = await _connectivity.isOnline();
    if (!isOnline) {
      debugPrint('[FamilySync] Offline: skipping family sync');
      return 0;
    }

    final pending = await _offlineService.getPendingFamiliesFor(token);
    if (pending.isEmpty) return 0;

    var successCount = 0;
    for (final family in pending) {
      final localId = family['localId'] as int;
      try {
        final response = await http
            .post(
              Uri.parse('${AppConfig.apiBaseUrl}/api/families'),
              headers: {
                'Authorization': 'Bearer $token',
                'Content-Type': 'application/json',
              },
              body: jsonEncode({
                'familyInfo': family['familyInfo'],
                'patients': family['patients'],
              }),
            )
            .timeout(const Duration(seconds: 30));

        if (response.statusCode != 200 && response.statusCode != 201) continue;
        final members = (family['patients'] as List<dynamic>? ?? const [])
            .whereType<Map>()
            .map((member) => Map<String, dynamic>.from(member))
            .where(
              (member) =>
                  (member['clientTempId'] as String?)?.isNotEmpty == true,
            )
            .toList();
        // Never reconcile by a name/date match against another session's
        // rows. Acknowledge this queue row only, without replacing the table.
        await _patientOfflineDao.markFamilyMembersSynced(members);
        await _offlineService.deletePendingFamily(localId);
        successCount++;
      } catch (_) {
        // Retain only this failed draft. The existing reconnect loop retries.
      }
    }

    return successCount;
  }

  Future<void> clearPending() async {
    await _offlineService.clearPending();
  }
}
