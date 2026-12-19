import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:frontend/constants/app_colors.dart';
import 'package:frontend/localization/app_localizations.dart';
import 'package:frontend/widgets/patient_avatar.dart';

import '../providers/login_provider.dart';
import '../providers/patient_provider.dart';
import 'patient_detail_page.dart';
import 'patient_model.dart';
import 'record_components.dart';

class PatientsListPage extends ConsumerStatefulWidget {
  const PatientsListPage({super.key});

  @override
  ConsumerState<PatientsListPage> createState() => _PatientsListPageState();
}

class _PatientsListPageState extends ConsumerState<PatientsListPage> {
  final _search = TextEditingController();
  final _scroll = ScrollController();
  Timer? _debounce;
  bool _checkingSession = true;
  bool _sessionFailed = false;

  @override
  void initState() {
    super.initState();
    _search.text = ref.read(patientSearchProvider);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _refreshPatients();
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _scroll.dispose();
    _search.dispose();
    super.dispose();
  }

  Future<void> _refreshPatients() async {
    if (ref.read(patientListProvider).loading) {
      setState(() => _checkingSession = false);
      return;
    }
    String? token;
    try {
      token = await ref.read(loginProvider.notifier).getValidToken();
    } catch (_) {
      // Secure storage errors should not expose details to the UI.
    }
    if (!mounted) return;
    setState(() {
      _checkingSession = false;
      _sessionFailed = token == null || token.isEmpty;
    });
    if (token != null &&
        token.isNotEmpty &&
        !ref.read(patientListProvider).loading) {
      await ref.read(patientListProvider.notifier).loadPatients(token);
    }
  }

  void _onSearchChanged(String value) {
    _debounce?.cancel();
    if (_scroll.hasClients && _scroll.offset > 0) _scroll.jumpTo(0);
    if (value.isEmpty) {
      ref.read(patientSearchProvider.notifier).clearSearch();
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 200), () {
      if (mounted) ref.read(patientSearchProvider.notifier).updateSearch(value);
    });
  }

  void _clearSearch() {
    _search.clear();
    _onSearchChanged('');
  }

  void _clearAll() {
    _clearSearch();
    ref.read(patientFilterProvider.notifier).resetFilter();
  }

  Future<void> _open(Patient patient) async {
    FocusScope.of(context).unfocus();
    final deleted = await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => PatientDetailPage(patient: patient)),
    );
    if (mounted && deleted == true) await _refreshPatients();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final state = ref.watch(patientListProvider);
    final patients = ref.watch(searchedAndFilteredPatientsProvider);
    final filter = ref.watch(patientFilterProvider);
    final query = ref.watch(patientSearchProvider);
    final filtered = filter.gender != null || filter.ageRange != null;
    final searching = filtered || query.trim().isNotEmpty;
    final busy = _checkingSession || state.loading;
    final failed = !busy && (state.isUnavailable || state.fromCache || _sessionFailed);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final background = dark ? AppColors.darkBg1 : AppColors.lightBg1;

    return Scaffold(
      backgroundColor: background,
      appBar: AppBar(
        backgroundColor: background,
        scrolledUnderElevation: 0,
        centerTitle: false,
        title: Text(
          l10n.tr('patients.title'),
          style: const TextStyle(
            fontSize: 23,
            fontWeight: FontWeight.w800,
            letterSpacing: -.4,
          ),
        ),
        actions: [
          ValueListenableBuilder(
            valueListenable: _search,
            builder: (_, value, _) {
              if (value.text.isEmpty &&
                  !filtered &&
                  filter.sortBy == 'newest') {
                return const SizedBox.shrink();
              }
              return IconButton(
                key: const Key('reset-directory'),
                tooltip: l10n.tr('patients.reset'),
                onPressed: _clearAll,
                icon: const Icon(Icons.filter_alt_off_outlined),
              );
            },
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [background, dark ? AppColors.darkBg2 : AppColors.lightBg3],
            stops: const [0, .38],
          ),
        ),
        child: SafeArea(
          top: false,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final inset = constraints.maxWidth < 360 ? 12.0 : 18.0;
                  final searchBar = ColoredBox(
                    color: background,
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(inset, 6, inset, 8),
                      child: TextField(
                        controller: _search,
                        onChanged: _onSearchChanged,
                        textInputAction: TextInputAction.search,
                        onSubmitted: (query) {
                          _debounce?.cancel();
                          ref
                              .read(patientSearchProvider.notifier)
                              .updateSearch(query);
                          FocusScope.of(context).unfocus();
                        },
                        enableSuggestions: false,
                        autocorrect: false,
                        decoration: InputDecoration(
                          hintText: l10n.tr('patients.searchHint'),
                          hintMaxLines: 1,
                          prefixIcon: Icon(
                            Icons.search_rounded,
                            color: Theme.of(context).colorScheme.primary,
                          ),
                          filled: true,
                          fillColor: AppColors.surface(context),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(16),
                            borderSide: BorderSide(
                              color: AppColors.border(context),
                            ),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(16),
                            borderSide: BorderSide(
                              color: Theme.of(context).colorScheme.primary,
                              width: 2,
                            ),
                          ),
                          suffixIconConstraints: const BoxConstraints(),
                          suffixIcon: ValueListenableBuilder(
                            valueListenable: _search,
                            builder: (_, value, _) => value.text.isEmpty
                                ? const SizedBox.shrink()
                                : IconButton(
                                    tooltip: l10n.tr('common.clear'),
                                    icon: const Icon(Icons.close_rounded),
                                    onPressed: _clearSearch,
                                  ),
                          ),
                        ),
                      ),
                    ),
                  );
                  return RefreshIndicator.adaptive(
                    onRefresh: _refreshPatients,
                    child: CustomScrollView(
                      controller: _scroll,
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      physics: const AlwaysScrollableScrollPhysics(),
                      slivers: [
                        // Retain search on long lists. On a short screen let it
                        // scroll away so the keyboard never traps the results.
                        if (MediaQuery.sizeOf(context).height >= 640 &&
                            MediaQuery.textScalerOf(context).scale(16) <= 24)
                          PinnedHeaderSliver(child: searchBar)
                        else
                          SliverToBoxAdapter(child: searchBar),
                        SliverPadding(
                          padding: EdgeInsets.fromLTRB(inset, 0, inset, 4),
                          sliver: SliverToBoxAdapter(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                _DirectoryFilters(filter: filter),
                                if (busy)
                                  const LinearProgressIndicator(minHeight: 2),
                                if (failed)
                                  _Notice(
                                    icon: Icons.cloud_off_rounded,
                                    message: l10n.tr(state.fromCache && !_sessionFailed
                                        ? 'patients.showingSaved'
                                        : 'patients.refreshFailed'),
                                    label: l10n.tr('common.retry'),
                                    onPressed: _refreshPatients,
                                  ),
                                if (patients.isNotEmpty)
                                  Wrap(
                                    alignment: WrapAlignment.spaceBetween,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    spacing: 8,
                                    children: [
                                      Semantics(
                                        liveRegion: true,
                                        header: true,
                                        child: Text(
                                          l10n.tr(
                                            'patients.recordCount',
                                            args: {
                                              'count': patients.length
                                                  .toString(),
                                            },
                                          ),
                                          style: const TextStyle(
                                            fontSize: 17,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                      _DirectoryMenu(
                                        values: const {
                                          'newest': 'patients.newest',
                                          'oldest': 'patients.oldest',
                                          'nameAZ': 'patients.nameAZ',
                                        },
                                        value: filter.sortBy,
                                        onChanged: ref
                                            .read(
                                              patientFilterProvider.notifier,
                                            )
                                            .updateSort,
                                      ),
                                    ],
                                  ),
                                if (patients.isEmpty && !busy && !failed)
                                  _Notice(
                                    icon: searching
                                        ? Icons.search_off_rounded
                                        : Icons.people_outline_rounded,
                                    message: l10n.tr(
                                      searching
                                          ? 'patients.noMatches'
                                          : 'home.noPatientsFound',
                                    ),
                                    label: searching
                                        ? l10n.tr('patients.reset')
                                        : null,
                                    onPressed: _clearAll,
                                  ),
                              ],
                            ),
                          ),
                        ),
                        SliverPadding(
                          padding: EdgeInsets.fromLTRB(inset, 0, inset, 20),
                          sliver: SliverList.builder(
                            itemCount: patients.length,
                            itemBuilder: (_, index) {
                              final patient = patients[index];
                              return _PatientRow(
                                key: ValueKey(patient.uuid),
                                patient: patient,
                                onTap: () => _open(patient),
                              );
                            },
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

const _genderLabels = {
  'all': 'patients.allGender',
  'female': 'patient.female',
  'male': 'patient.male',
  'others': 'patients.others',
};

class _DirectoryFilters extends ConsumerWidget {
  const _DirectoryFilters({required this.filter});
  final PatientFilter filter;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final update = ref.read(patientFilterProvider.notifier);
    final byAge = filter.ageRange == '18-35';
    return Wrap(
      spacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        _DirectoryMenu(
          values: _genderLabels,
          value: filter.gender ?? 'all',
          onChanged: (value) =>
              update.updateGender(value == 'all' ? null : value),
          gender: true,
        ),
        FilterChip(
          avatar: byAge
              ? null
              : Icon(
                  Icons.date_range_rounded,
                  size: 17,
                  color: Theme.of(context).colorScheme.primary,
                ),
          labelStyle: const TextStyle(fontWeight: FontWeight.w600),
          label: Text(context.l10n.tr('patients.age18to35')),
          selected: byAge,
          onSelected: (selected) =>
              update.updateAgeRange(selected ? '18-35' : null),
          shape: const StadiumBorder(),
          selectedColor: Theme.of(context).colorScheme.secondaryContainer,
          backgroundColor: AppColors.surface(context),
          side: BorderSide(
            color: byAge
                ? Theme.of(context).colorScheme.primary
                : AppColors.border(context),
          ),
        ),
      ],
    );
  }
}

class _DirectoryMenu extends StatelessWidget {
  const _DirectoryMenu({
    required this.values,
    required this.value,
    required this.onChanged,
    this.gender = false,
  });
  final Map<String, String> values;
  final String value;
  final ValueChanged<String> onChanged;
  final bool gender;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final label = l10n.tr(values[value]!);
    final active = gender && value != 'all';
    final scheme = Theme.of(context).colorScheme;
    return PopupMenuButton<String>(
      tooltip: gender
          ? l10n.tr('patient.gender')
          : l10n.tr('patients.sortBy', args: {'sort': label}),
      onSelected: onChanged,
      position: PopupMenuPosition.under,
      itemBuilder: (_) => [
        for (final choice in values.entries)
          CheckedPopupMenuItem(
            value: choice.key,
            checked: value == choice.key,
            child: Text(l10n.tr(choice.value)),
          ),
      ],
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Align(
          widthFactor: 1,
          child: Container(
            padding: EdgeInsets.symmetric(
              horizontal: gender ? 12 : 4,
              vertical: 7,
            ),
            decoration: gender
                ? ShapeDecoration(
                    color: active
                        ? scheme.secondaryContainer
                        : AppColors.surface(context),
                    shape: StadiumBorder(
                      side: BorderSide(
                        color: active
                            ? scheme.primary
                            : AppColors.border(context),
                      ),
                    ),
                  )
                : null,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  gender ? Icons.people_outline_rounded : Icons.sort_rounded,
                  size: 19,
                  color: scheme.primary,
                ),
                const SizedBox(width: 7),
                Flexible(
                  child: Text(
                    label,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const Icon(Icons.keyboard_arrow_down_rounded, size: 18),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({
    required this.icon,
    required this.message,
    required this.onPressed,
    this.label,
  });
  final IconData icon;
  final String message;
  final VoidCallback onPressed;
  final String? label;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 20, 12, 10),
    child: Column(
      children: [
        Icon(icon, size: 36, color: Theme.of(context).colorScheme.primary),
        const SizedBox(height: 12),
        Semantics(
          liveRegion: true,
          child: Text(message, textAlign: TextAlign.center),
        ),
        if (label != null)
          TextButton(onPressed: onPressed, child: Text(label!)),
      ],
    ),
  );
}

class _PatientRow extends StatelessWidget {
  const _PatientRow({super.key, required this.patient, required this.onTap});
  final Patient patient;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final age = patient.hasKnownAge
        ? l10n.tr('patients.yearsShort', args: {'age': patient.age.toString()})
        : null;
    final gender = l10n.tr(_genderLabels[normalizeGender(patient.gender)]
        ?? 'patient.notRecorded');
    final conditions = recordConditions(context, patient);
    final phone = patient.phoneNumber.trim();
    final radius = BorderRadius.circular(18);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: AppColors.surface(context),
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(color: AppColors.border(context)),
        ),
        child: InkWell(
          borderRadius: radius,
          onTap: onTap,
          child: Semantics(
            button: true,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      PatientAvatar(patient: patient),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              patient.name,
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                                height: 1.2,
                                color: AppColors.textPrimary(context),
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              [if (age != null) age, gender].join('  ·  '),
                              style: TextStyle(
                                fontSize: 14,
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 6),
                      Icon(Icons.chevron_right_rounded, color: scheme.primary),
                    ],
                  ),
                  if (phone.isNotEmpty || patient.id != null) ...[
                    const SizedBox(height: 10),
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      alignment: WrapAlignment.spaceBetween,
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        if (phone.isNotEmpty)
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.phone_outlined,
                                size: 16,
                                color: scheme.primary,
                              ),
                              const SizedBox(width: 6),
                              Flexible(
                                child: Text(
                                  phone,
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w500,
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        if (patient.id != null)
                          Text(
                            '#${patient.id}',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: scheme.primary,
                            ),
                          ),
                      ],
                    ),
                  ],
                  if (conditions.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    ConditionLabels(labels: conditions, limit: 2),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
