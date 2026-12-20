import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../patient/family_model.dart';
import '../services/patient_service.dart';
import 'login_provider.dart';

class FamilyListState {
  final bool loading;
  final List<FamilyRecord> families;
  final String? error;

  FamilyListState({
    this.loading = false,
    this.families = const [],
    this.error,
  });

  FamilyListState copyWith({
    bool? loading,
    List<FamilyRecord>? families,
    String? error,
    bool clearError = false,
  }) {
    return FamilyListState(
      loading: loading ?? this.loading,
      families: families ?? this.families,
      error: clearError ? null : (error ?? this.error),
    );
  }
}

final familyListProvider =
    StateNotifierProvider<FamilyListNotifier, FamilyListState>((ref) {
  final patientService = ref.watch(familyPatientServiceProvider);
  final notifier = FamilyListNotifier(
    patientService,
    isSessionCurrent: (token) => ref.read(loginProvider).token == token,
  );
  ref.listen(loginProvider.select((state) => state.token), (_, _) {
    notifier.clear();
  });
  return notifier;
});

final familyPatientServiceProvider = Provider<PatientService>((ref) {
  return PatientService();
});

class FamilyListNotifier extends StateNotifier<FamilyListState> {
  final PatientService patientService;

  final bool Function(String)? isSessionCurrent;
  int _readGeneration = 0;
  String? _loadedToken;

  FamilyListNotifier(this.patientService, {this.isSessionCurrent})
    : super(FamilyListState());

  void clear() {
    ++_readGeneration;
    _loadedToken = null;
    state = FamilyListState();
  }

  bool _isCurrent(String token) =>
      mounted && (isSessionCurrent?.call(token) ?? true);

  // 📥 Initialize: Service handles offline caching automatically
  // Calling this routes through the service which loads cached + pending families if offline
  Future<void> initialize(String token) async {
    await loadFamilies(token);
  }

  // 📥 Load all families (service handles offline logic)
  Future<void> loadFamilies(String token) async {
    if (!_isCurrent(token)) return;
    final generation = ++_readGeneration;
    state = _loadedToken == token
        ? state.copyWith(loading: true, clearError: true)
        : FamilyListState(loading: true);
    _loadedToken = token;

    try {
      final families = await patientService.getFamilies(token);
      if (!_isCurrent(token) || generation != _readGeneration) return;
      state = FamilyListState(loading: false, families: families);
    } catch (e) {
      if (!_isCurrent(token) || generation != _readGeneration) return;
      state = state.copyWith(
        loading: false,
        error: e.toString(),
      );
    }
  }

  Future<FamilyDeletionStatus> deleteFamily({
    required int familyId,
    required String token,
  }) async {
    if (!_isCurrent(token)) return FamilyDeletionStatus.rejected;
    try {
      final result = await patientService.deleteFamily(
        familyId: familyId,
        token: token,
        isSessionCurrent: () => _isCurrent(token),
        onQueued: () {
          if (_isCurrent(token)) {
            _applyDeletion(familyId, FamilyDeletionStatus.pending);
          }
        },
      );
      if (_isCurrent(token)) _applyDeletion(familyId, result);
      return result;
    } catch (_) {
      return FamilyDeletionStatus.rejected;
    }
  }
  void _applyDeletion(int id, FamilyDeletionStatus result) {
    ++_readGeneration; // Invalidate a roster read begun before deletion.
    state = FamilyListState(
      families: [
        for (final family in state.families)
          if (family.id != id)
            family
          else if (result != FamilyDeletionStatus.confirmed)
            family.withDeletionStatus(result),
      ],
    );
  }
}
