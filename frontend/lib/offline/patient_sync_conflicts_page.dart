import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../constants/app_colors.dart';
import '../localization/app_localizations.dart';
import '../providers/login_provider.dart';
import '../providers/patient_provider.dart';
import '../widgets/centered_button_label.dart';
import 'patient_offline_entity.dart';
import 'patient_sync_service.dart';

enum PatientConflictVersion { device, server }

abstract interface class PatientConflictRepository {
  Future<List<PatientOfflineEntity>> load();
  Future<void> resolve(PatientOfflineEntity reviewed, PatientConflictVersion version);
}

final patientConflictRepositoryProvider = Provider<PatientConflictRepository>(
  _StoredPatientConflicts.new,
);

class _StoredPatientConflicts implements PatientConflictRepository {
  _StoredPatientConflicts(this._ref);

  final Ref _ref;
  final _sync = PatientSyncService();

  @override
  Future<List<PatientOfflineEntity>> load() async {
    final token = await _ref.read(loginProvider.notifier).getValidToken();
    return token == null ? [] : _sync.getOwnedConflicts(token);
  }

  @override
  Future<void> resolve(PatientOfflineEntity reviewed, PatientConflictVersion version) async {
    final login = _ref.read(loginProvider.notifier);
    final patients = _ref.read(patientListProvider.notifier);
    final token = await login.getValidToken();
    if (token == null || token.isEmpty) throw StateError('Session required');
    if (version == PatientConflictVersion.device) {
      await _sync.resolveConflictKeepLocal(localId: reviewed.localId!, token: token, reviewed: reviewed);
      await patients.loadPatients(token);
    } else {
      await _sync.resolveConflictKeepServer(localId: reviewed.localId!, token: token, reviewed: reviewed);
      await patients.loadPatients(token);
    }
  }
}

class PatientSyncConflictsPage extends ConsumerStatefulWidget {
  const PatientSyncConflictsPage({super.key});

  @override
  ConsumerState<PatientSyncConflictsPage> createState() =>
      _PatientSyncConflictsPageState();
}

class _PatientSyncConflictsPageState
    extends ConsumerState<PatientSyncConflictsPage> {
  bool _loading = true;
  bool _loadFailed = false;
  int? _activeConflict;
  bool _resolving = false;
  List<PatientOfflineEntity> _conflicts = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final items = await ref.read(patientConflictRepositoryProvider).load();
      if (!mounted) return;
      setState(() {
        _conflicts = items;
        _loadFailed = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadFailed = true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _resolve(
    PatientOfflineEntity item,
    PatientConflictVersion version,
  ) async {
    final id = item.localId;
    if (_activeConflict != null || id == null || _serverPayload(item) == null) {
      return;
    }
    final useDevice = version == PatientConflictVersion.device;
    setState(() => _activeConflict = id);
    try {
      final accepted = await showDialog<bool>(
        context: context,
        builder: (context) {
          final l10n = context.l10n;
          return AlertDialog(
            scrollable: true,
            title: Text(
              l10n.tr(useDevice ? 'sync.keepLocal' : 'sync.keepServer'),
            ),
            content: Text(
              l10n.tr(useDevice ? 'sync.confirmDevice' : 'sync.confirmServer'),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text(
                  l10n.tr('common.cancel'),
                  textAlign: TextAlign.center,
                ),
              ),
              FilledButton(
                key: const Key('confirm-patient-conflict'),
                onPressed: () => Navigator.pop(context, true),
                child: Text(
                  l10n.tr('common.confirm'),
                  textAlign: TextAlign.center,
                ),
              ),
            ],
          );
        },
      );
      if (accepted != true || !mounted) return;
      setState(() => _resolving = true);
      final repo = ref.read(patientConflictRepositoryProvider);
      await repo.resolve(item, version);
      if (!mounted) return;
      await _load();
      if (!mounted) return;
      final l10n = context.l10n;
      _showMessage(
        l10n.tr(
          useDevice
              ? 'sync.conflictResolvedLocal'
              : 'sync.conflictResolvedServer',
        ),
      );
    } catch (_) {
      if (!mounted) return;
      // A changed server snapshot may have been preserved by the sync service.
      // Load that comparison before allowing another explicit choice.
      await _load();
      if (mounted) _showMessage(context.l10n.tr('sync.reviewFailed'));
    } finally {
      if (mounted) {
        setState(() {
          _activeConflict = null;
          _resolving = false;
        });
      }
    }
  }

  void _showMessage(String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.tr('sync.conflictsTitle'))),
      body: SafeArea(
        top: false,
        child: RefreshIndicator.adaptive(
          onRefresh: _load,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(16),
            children: [
              if (_loading)
                const LinearProgressIndicator()
              else if (_loadFailed)
                _ReviewNotice(
                  icon: Icons.cloud_off_outlined,
                  title: l10n.tr('sync.reviewLoadFailed'),
                  action: TextButton(
                    onPressed: _load,
                    child: Text(l10n.tr('common.retry')),
                  ),
                )
              else if (_conflicts.isEmpty)
                _ReviewNotice(
                  icon: Icons.cloud_done_outlined,
                  title: l10n.tr('sync.noConflicts'),
                  message: l10n.tr('sync.noConflictsHelp'),
                )
              else ...[
                _ReviewNotice(
                  icon: Icons.rule_rounded,
                  title: l10n.tr('sync.compareTitle'),
                  message: l10n.tr('sync.reviewIntro'),
                ),
                const SizedBox(height: 16),
                for (final conflict in _conflicts)
                  Padding(
                    key: ValueKey(conflict.uuid),
                    padding: const EdgeInsets.only(bottom: 12),
                    child: _ConflictCard(
                      conflict: conflict,
                      server: _serverPayload(conflict),
                      busy: _activeConflict != null,
                      active: _resolving && _activeConflict == conflict.localId,
                      onChoose: (version) => _resolve(conflict, version),
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

Map<String, dynamic>? _serverPayload(PatientOfflineEntity item) {
  final raw = item.conflictServerPayload;
  if (raw == null || raw.trim().isEmpty) return null;
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic>) return null;
    final id = int.tryParse('${decoded['id'] ?? ''}');
    final age = int.tryParse('${decoded['age'] ?? ''}');
    if (id == null || id != item.serverId || age == null) return null;
    return decoded;
  } on FormatException {
    return null;
  }
}

class _ReviewNotice extends StatelessWidget {
  const _ReviewNotice({
    required this.icon,
    required this.title,
    this.message,
    this.action,
  });

  final IconData icon;
  final String title;
  final String? message;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        color: theme.colorScheme.secondaryContainer,
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: theme.colorScheme.onSecondaryContainer),
          const SizedBox(height: 8),
          Semantics(
            header: true,
            child: Text(title, style: theme.textTheme.titleMedium),
          ),
          if (message != null) ...[
            const SizedBox(height: 4),
            Text(message!, style: theme.textTheme.bodyMedium),
          ],
          ?action,
        ],
      ),
    );
  }
}

class _ConflictCard extends StatelessWidget {
  const _ConflictCard({
    required this.conflict,
    required this.server,
    required this.busy,
    required this.active,
    required this.onChoose,
  });

  final PatientOfflineEntity conflict;
  final Map<String, dynamic>? server;
  final bool busy;
  final bool active;
  final ValueChanged<PatientConflictVersion> onChoose;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final remote = server;
    final fields = remote == null
        ? <(String, String, String)>[]
        : [
            (
              'patient.patientName',
              conflict.name,
              '${remote['patientName'] ?? remote['name'] ?? ''}',
            ),
            ('patient.gender', conflict.gender, '${remote['gender'] ?? ''}'),
            (
              'patient.age',
              conflict.age < 0 ? '' : '${conflict.age}',
              '${remote['age'] ?? ''}',
            ),
            (
              'patient.dateOfBirth',
              conflict.dateOfBirth,
              '${remote['dateOfBirth'] ?? ''}',
            ),
            ('patient.address', conflict.address, '${remote['address'] ?? ''}'),
            (
              'auth.phoneNumber',
              conflict.phoneNumber,
              '${remote['phoneNumber'] ?? ''}',
            ),
            (
              'patient.additionalNotes',
              conflict.description,
              '${remote['description'] ?? ''}',
            ),
          ].where((row) => row.$2.trim() != row.$3.trim()).toList();
    final hasPhotoChange =
        (conflict.photoPath ?? '').trim() !=
        (remote?['photoPath']?.toString() ?? '').trim();
    final canChoose = !busy && conflict.localId != null && remote != null;
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface(context),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border(context)),
      ),
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: Text(
              conflict.name,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          const SizedBox(height: 8),
          if (remote == null)
            Text(l10n.tr('sync.snapshotUnavailable'))
          else ...[
            if (fields.isEmpty)
              Text(l10n.tr('sync.noTextDifferences'))
            else
              for (final (label, device, server) in fields) ...[
                const SizedBox(height: 8),
                Text(
                  l10n.tr(label),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                _VersionLine(
                  icon: Icons.phone_android_rounded,
                  label: l10n.tr('sync.deviceCopy'),
                  value: device,
                ),
                _VersionLine(
                  icon: Icons.cloud_outlined,
                  label: l10n.tr('sync.serverCopy'),
                  value: server,
                ),
              ],
            if (hasPhotoChange)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(l10n.tr('sync.photoDifference')),
              ),
            const SizedBox(height: 14),
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                OutlinedButton(
                  key: const Key('choose-server-version'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: theme.colorScheme.primary,
                    minimumSize: const Size.fromHeight(48),
                  ),
                  onPressed: canChoose
                      ? () => onChoose(PatientConflictVersion.server)
                      : null,
                  child: CenteredButtonLabel(label: l10n.tr('sync.keepServer')),
                ),
                const SizedBox(height: 8),
                OutlinedButton(
                  key: const Key('choose-device-version'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: theme.colorScheme.primary,
                    minimumSize: const Size.fromHeight(48),
                  ),
                  onPressed: canChoose
                      ? () => onChoose(PatientConflictVersion.device)
                      : null,
                  child: CenteredButtonLabel(label: l10n.tr('sync.keepLocal')),
                ),
              ],
            ),
          ],
          if (active)
            const Padding(
              padding: EdgeInsets.only(top: 10),
              child: LinearProgressIndicator(minHeight: 2),
            ),
        ],
      ),
    );
  }
}

class _VersionLine extends StatelessWidget {
  const _VersionLine({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final color = AppColors.textSecondary(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsetsDirectional.only(top: 2, end: 8),
            child: Icon(icon, color: color, size: 16),
          ),
          Expanded(
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: '$label: ',
                    style: TextStyle(fontWeight: FontWeight.w700, color: color),
                  ),
                  TextSpan(text: value.trim().isEmpty ? '—' : value),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
