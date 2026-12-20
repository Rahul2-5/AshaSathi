import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../offline/connectivity_service.dart';
import '../offline/family_offline_service.dart';
import '../offline/family_sync_service.dart';
import '../offline/reconnect_sync.dart';
import '../offline/patient_sync_service.dart';
import '../offline/task_sync_service.dart';
import '../providers/family_provider.dart';
import '../providers/login_provider.dart';
import '../providers/patient_provider.dart';
import '../providers/task_provider.dart';

class DashboardBootstrapState {
  final bool isBootstrapping;
  final bool isSyncing;
  final String? error;

  const DashboardBootstrapState({
    this.isBootstrapping = false,
    this.isSyncing = false,
    this.error,
  });

  DashboardBootstrapState copyWith({
    bool? isBootstrapping,
    bool? isSyncing,
    String? error,
    bool clearError = false,
  }) {
    return DashboardBootstrapState(
      isBootstrapping: isBootstrapping ?? this.isBootstrapping,
      isSyncing: isSyncing ?? this.isSyncing,
      error: clearError ? null : error ?? this.error,
    );
  }
}

final dashboardBootstrapProvider =
    StateNotifierProvider<DashboardBootstrapNotifier, DashboardBootstrapState>(
      DashboardBootstrapNotifier.new,
    );

class DashboardBootstrapNotifier
    extends StateNotifier<DashboardBootstrapState> {
  DashboardBootstrapNotifier(this.ref)
    : super(const DashboardBootstrapState()) {
    _reconnect = ReconnectSync(_syncFromReconnect);
    _connectivitySub = Connectivity().onConnectivityChanged.listen((results) {
      if (results.any((result) => result != ConnectivityResult.none)) {
        if (_active) _reconnect.request();
      } else {
        _reconnect.cancel();
      }
    }, onError: (Object _, StackTrace _) {});
    _lifecycle = AppLifecycleListener(
      onResume: () {
        _active = true;
        _reconnect.request();
      },
      onPause: () {
        _active = false;
        _reconnect.cancel();
      },
    );
  }

  late final ReconnectSync _reconnect;
  late final StreamSubscription<List<ConnectivityResult>> _connectivitySub;
  late final AppLifecycleListener _lifecycle;
  bool _active = true;
  Future<bool>? _syncInFlight;

  @override
  void dispose() {
    _reconnect.dispose();
    unawaited(_connectivitySub.cancel());
    _lifecycle.dispose();
    super.dispose();
  }

  final Ref ref;

  final PatientSyncService _patientSyncService = PatientSyncService();
  late final TaskSyncService _taskSyncService = TaskSyncService(
    isCurrentSession: (token) => mounted && ref.read(loginProvider).token == token,
  );
  final FamilySyncService _familySyncService = FamilySyncService();

  Future<void> bootstrapDashboard() async {
    if (state.isBootstrapping) return;
    state = state.copyWith(isBootstrapping: true, clearError: true);

    try {
      final token = await ref.read(loginProvider.notifier).getValidToken();
      if (token == null || !mounted) return;

      await Future.wait([
        ref.read(taskListProvider.notifier).loadTasks(token),
        ref.read(patientListProvider.notifier).loadPatients(token),
        ref.read(familyListProvider.notifier).loadFamilies(token),
      ]);

      await syncAll(token);
    } catch (e) {
      if (mounted) state = state.copyWith(error: e.toString());
    } finally {
      if (mounted) state = state.copyWith(isBootstrapping: false);
    }
  }

  Future<bool> _syncFromReconnect() async {
    if (!mounted || !_active) return true;
    try {
      final token = await ref.read(loginProvider.notifier).getValidToken();
      if (token == null || !mounted || !_active) return true;
      return await _syncOnce(token);
    } catch (_) {
      // Bounded retry, cancelled when the route provider is disposed.
      return false;
    }
  }

  Future<void> syncAllIfPossible() async {
    await _syncFromReconnect();
  }

  Future<void> syncAll(String token) async {
    await _syncOnce(token);
  }

  /// A manual sync and a reconnect can arrive at the same time.
  Future<bool> _syncOnce(String token) {
    final running = _syncInFlight;
    if (running != null) return running;
    final next = _performSync(token).whenComplete(() {
      _syncInFlight = null;
    });
    return _syncInFlight = next;
  }

  Future<bool> _performSync(String token) async {
    if (!mounted) return true;
    state = state.copyWith(isSyncing: true, clearError: true);
    try {
      if (!await ConnectivityService().isOnline()) return false;
      if (!mounted) return true;
      final familyService = ref.read(familyPatientServiceProvider);
      final results = await Future.wait<Object>([
        _patientSyncService.sync(token),
        _taskSyncService.sync(token),
        _familySyncService.syncPendingFamilies(token),
        familyService.syncPendingFamilyDeletions(
          token,
          isSessionCurrent: () => mounted && ref.read(loginProvider).token == token,
        ),
      ]);
      if (!mounted || ref.read(loginProvider).token != token) return true;
      final status = PatientSyncService.syncStatus.value;
      final taskSynced = results[1] as bool;
      final familySynced = results[2] as int;
      final deletionSync = results[3] as ({bool changed, bool complete});

      // Even a partially successful sync may have resolved other rows.
      await Future.wait([
        ref.read(patientListProvider.notifier).loadPatients(token),
        ref.read(taskListProvider.notifier).loadTasks(token),
        if (familySynced > 0 || deletionSync.changed)
          ref.read(familyListProvider.notifier).loadFamilies(token),
      ]);

      // Conflicts require review rather than automatic retries.
      final pendingFamilies = await FamilyOfflineService().getPendingFamiliesFor(token);
      return status.totalQueueCount == 0 &&
          taskSynced &&
          pendingFamilies.isEmpty && deletionSync.complete;
    } catch (_) {
      if (mounted) {
        state = state.copyWith(
          error: 'Unable to sync. Your offline changes are still saved.',
        );
      }
      return false;
    } finally {
      if (mounted) state = state.copyWith(isSyncing: false);
    }
  }

  Future<void> refreshPatients() async {
    final token = await ref.read(loginProvider.notifier).getValidToken();
    if (!mounted) return;
    final patients = ref.read(patientListProvider.notifier);
    if (token == null) {
      patients.clearRoster(requiresSignIn: true);
      return;
    }
    await patients.loadPatients(token);
  }
}
