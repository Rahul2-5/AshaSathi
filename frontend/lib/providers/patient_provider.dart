import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:frontend/patient/patient_model.dart';
import 'package:frontend/services/patient_service.dart';

import 'login_provider.dart';

// ==================== PATIENT STATE ====================
class PatientListState {
  final bool loading;
  final List<Patient> patients;
  final String? error;
  final PatientRosterSource source;

  bool get isUnavailable =>
      error != null ||
      source == PatientRosterSource.unavailable ||
      source == PatientRosterSource.signInRequired;
  bool get fromCache => source == PatientRosterSource.saved;

  PatientListState({
    this.loading = false,
    this.patients = const [],
    this.error,
    this.source = PatientRosterSource.server,
  });

  PatientListState copyWith({
    bool? loading,
    List<Patient>? patients,
    String? error,
  }) {
    return PatientListState(
      loading: loading ?? this.loading,
      patients: patients ?? this.patients,
      error: error ?? this.error,
      source: source,
    );
  }
}

// ==================== PATIENT SERVICE PROVIDER ====================
final patientServiceProvider = Provider<PatientService>((ref) {
  return PatientService();
});

// ==================== PATIENT LIST NOTIFIER ====================
class PatientListNotifier extends StateNotifier<PatientListState> {
  final PatientService patientService;

  PatientListNotifier(this.patientService)
    : super(PatientListState(source: PatientRosterSource.unavailable));

  int _loadRevision = 0;

  void clearRoster({bool requiresSignIn = false}) {
    _loadRevision++;
    state = PatientListState(
      source: requiresSignIn
          ? PatientRosterSource.signInRequired
          : PatientRosterSource.unavailable,
    );
  }

  // 📥 Load all patients
  Future<void> loadPatients(String token) async {
    final revision = ++_loadRevision;
    state = state.copyWith(loading: true);

    try {
      final roster = await patientService.getPatients(token);
      if (!mounted || revision != _loadRevision) return;
      state = PatientListState(
        patients: roster.patients,
        source: roster.source,
      );
    } catch (_) {
      if (!mounted || revision != _loadRevision) return;
      state = PatientListState(
        patients: state.patients,
        source: state.patients.isEmpty
            ? PatientRosterSource.unavailable
            : PatientRosterSource.saved,
      );
    }
  }

  // ➕ Insert or update a patient
  void upsertPatient(Patient updated) {
    final current = List<Patient>.from(state.patients);
    final index = current.indexWhere((p) => p.uuid == updated.uuid);

    if (index >= 0) {
      current[index] = updated;
    } else {
      current.insert(0, updated);
    }

    state = PatientListState(
      patients: current,
      source: state.isUnavailable ? PatientRosterSource.saved : state.source,
    );
  }

  // ❌ Remove patient by UUID
  void removePatientByUuid(String uuid) {
    final current = state.patients.where((p) => p.uuid != uuid).toList();
    state = PatientListState(
      patients: current,
      source: state.isUnavailable ? PatientRosterSource.saved : state.source,
    );
  }

  // 🗑️ Delete patient
  Future<void> deletePatient({
    required int patientId,
    required String token,
  }) async {
    try {
      await patientService.deletePatient(patientId: patientId, token: token);
      // Remove from local list
      removePatientByUuid(patientId.toString());
    } catch (e) {
      state = state.copyWith(error: e.toString());
      rethrow;
    }
  }

  // 🔄 Refresh patients
  Future<void> refreshPatients(String token) async {
    await loadPatients(token);
  }
}

// ==================== PATIENT LIST PROVIDER ====================
final patientListProvider =
    StateNotifierProvider<PatientListNotifier, PatientListState>((ref) {
      final patientService = ref.watch(patientServiceProvider);
      final notifier = PatientListNotifier(patientService);
      ref.listen(loginProvider.select((s) => s.token), (previous, next) {
        if (previous != null && previous != next) {
          notifier.clearRoster(requiresSignIn: next == null);
        }
      });
      return notifier;
    });

// ==================== FILTERED PATIENTS PROVIDER ====================
final filteredPatientsProvider = Provider<List<Patient>>((ref) {
  final patientState = ref.watch(patientListProvider);
  return patientState.patients;
});

// ==================== PATIENT SEARCH PROVIDER ====================
final patientSearchProvider = StateNotifierProvider<SearchNotifier, String>((
  ref,
) {
  return SearchNotifier();
});

class SearchNotifier extends StateNotifier<String> {
  SearchNotifier() : super('');

  void updateSearch(String query) {
    state = query;
  }

  void clearSearch() {
    state = '';
  }
}

// ==================== PATIENT FILTER PROVIDER ====================
final patientFilterProvider =
    StateNotifierProvider<FilterNotifier, PatientFilter>((ref) {
      return FilterNotifier();
    });

class PatientFilter {
  final String? gender;
  final String? ageRange;
  final String sortBy;

  PatientFilter({this.gender, this.ageRange, this.sortBy = 'newest'});
}

class FilterNotifier extends StateNotifier<PatientFilter> {
  FilterNotifier() : super(PatientFilter());

  void updateGender(String? gender) {
    state = PatientFilter(
      gender: gender,
      ageRange: state.ageRange,
      sortBy: state.sortBy,
    );
  }

  void updateAgeRange(String? ageRange) {
    state = PatientFilter(
      gender: state.gender,
      ageRange: ageRange,
      sortBy: state.sortBy,
    );
  }

  void updateSort(String sortBy) {
    state = PatientFilter(
      gender: state.gender,
      ageRange: state.ageRange,
      sortBy: sortBy,
    );
  }

  void resetFilter() {
    state = PatientFilter();
  }
}

/// Normalizes free-form gender strings ('m', 'Male', 'F'…) to a stable key.
String normalizeGender(String raw) {
  final g = raw.trim().toLowerCase();
  if (g == 'male' || g == 'm') return 'male';
  if (g == 'female' || g == 'f') return 'female';
  return g == 'other' || g == 'others' ? 'others' : 'unknown';
}

// Normalize and order once per dataset/sort, not once per keystroke.
// The index lives only while the directory is being observed.
typedef _DirectoryEntry = ({
  Patient patient,
  String name,
  String id,
  String uuid,
  String gender,
});

final _directoryProvider = Provider.autoDispose<List<_DirectoryEntry>>((ref) {
  final patients = ref.watch(patientListProvider.select((s) => s.patients));
  final sort = ref.watch(patientFilterProvider.select((f) => f.sortBy));
  final entries = [
    for (final patient in patients)
      (
        patient: patient,
        name: patient.name.toLowerCase(),
        id: patient.id?.toString() ?? '',
        uuid: patient.uuid.toLowerCase(),
        gender: normalizeGender(patient.gender),
      ),
  ];
  entries.sort((a, b) {
    final order = switch (sort) {
      'nameAZ' => a.name.compareTo(b.name),
      'oldest' => (a.patient.id ?? -1).compareTo(b.patient.id ?? -1),
      _ => (b.patient.id ?? -1).compareTo(a.patient.id ?? -1),
    };
    return order != 0 ? order : a.uuid.compareTo(b.uuid);
  });
  return entries;
});

final searchedAndFilteredPatientsProvider = Provider.autoDispose<List<Patient>>(
  (ref) {
    final entries = ref.watch(_directoryProvider);
    final query = ref.watch(
      patientSearchProvider.select((q) => q.trim().toLowerCase()),
    );
    final filter = ref.watch(patientFilterProvider);
    final parts = filter.ageRange?.split('-');
    final min = parts == null ? null : int.tryParse(parts.first);
    final max = parts == null || parts.length < 2
        ? null
        : int.tryParse(parts[1]);
    return [
      for (final entry in entries)
        if ((filter.gender == null || entry.gender == filter.gender) &&
            (filter.ageRange == null || entry.patient.hasKnownAge) &&
            (min == null || entry.patient.age >= min) &&
            (max == null || entry.patient.age <= max) &&
            (query.isEmpty ||
                entry.name.contains(query) ||
                entry.id.contains(query) ||
                entry.uuid.contains(query) ||
                entry.patient.phoneNumber.contains(query)))
          entry.patient,
    ];
  },
);

// The dashboard needs only the five newest records. Keep a bounded, stable
// top five rather than allocating and sorting a second full patient list.
final recentPatientsProvider = Provider<List<Patient>>((ref) {
  final patients = ref.watch(patientListProvider.select((s) => s.patients));
  int timestamp(Patient p) => p.updatedAt ?? p.id ?? -1;
  final recent = <Patient>[];
  for (final patient in patients) {
    final time = timestamp(patient);
    if (recent.length == 5 && time <= timestamp(recent.last)) continue;
    final index = recent.indexWhere((p) => time > timestamp(p));
    recent.insert(index < 0 ? recent.length : index, patient);
    if (recent.length > 5) recent.removeLast();
  }
  return recent;
});
