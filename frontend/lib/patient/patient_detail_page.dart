import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:frontend/config/app_config.dart';
import 'package:frontend/localization/app_localizations.dart';
import 'package:frontend/utils/app_snackbar.dart';
import 'package:frontend/utils/patient_photo.dart';
import 'package:frontend/widgets/patient_avatar.dart';
import 'package:frontend/constants/app_colors.dart';
import 'package:http/http.dart' as http;

import '../providers/login_provider.dart';
import '../providers/patient_provider.dart';
import '../offline/patient_offline_dao.dart';
import '../offline/patient_sync_service.dart';
import '../offline/connectivity_service.dart';
import '../screens/medical_vision/medical_vision_api.dart';
import '../screens/medical_vision/lab_result_status.dart';

import 'patient_model.dart';
import '../services/patient_service.dart';
import 'record_components.dart';

class PatientDetailPage extends ConsumerStatefulWidget {
  final Patient patient;

  const PatientDetailPage({super.key, required this.patient});

  @override
  ConsumerState<PatientDetailPage> createState() => _PatientDetailPageState();
}

class _PatientDetailPageState extends ConsumerState<PatientDetailPage> {
  late Patient _patient;
  Map<String, String>? _imageHeaders;

  static String get baseUrl => AppConfig.apiBaseUrl;

  @override
  void initState() {
    super.initState();
    _patient = widget.patient;
    _loadImageHeaders();
  }

  Future<void> _loadImageHeaders() async {
    final path = _patient.photoPath?.trim();
    if (path == null || path.isEmpty) return;
    // Do not forward our bearer credential to a third-party photo host.
    final api = Uri.parse(baseUrl);
    final photo = Uri.tryParse(path);
    if (photo == null ||
        (photo.hasAuthority &&
            (photo.scheme != api.scheme ||
                photo.host != api.host ||
                photo.port != api.port))) {
      return;
    }
    try {
      final token = await ref.read(loginProvider.notifier).getValidToken();
      if (!mounted || token == null || token.isEmpty) return;
      setState(() => _imageHeaders = {'Authorization': 'Bearer $token'});
    } catch (_) {
      // Reading a patient record must not depend on access to their photo.
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final background = dark ? AppColors.darkBg1 : AppColors.lightBg1;
    final l10n = context.l10n;
    final colors = Theme.of(context).colorScheme;
    final conditions = recordConditions(context, _patient);
    final months = _patient.monthsOfPregnancy;
    final female = _patient.gender == 'Female';

    return Scaffold(
      backgroundColor: background,
      appBar: AppBar(
        backgroundColor: background,
        scrolledUnderElevation: 0,
        centerTitle: false,
        title: Text(
          l10n.tr('patient.details'),
          style: const TextStyle(
            fontSize: 21,
            fontWeight: FontWeight.w800,
            letterSpacing: -.4,
          ),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 10),
            child: IconButton(
              style: IconButton.styleFrom(
                backgroundColor: AppColors.surface(context),
                foregroundColor: colors.primary,
              ),
              icon: const Icon(Icons.edit_rounded, size: 21),
              tooltip: l10n.tr('patient.edit'),
              onPressed: _showEditPatientDialog,
            ),
          ),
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
          child: SingleChildScrollView(
            padding: EdgeInsets.symmetric(
              horizontal: MediaQuery.sizeOf(context).width < 360 ? 12 : 18,
              vertical: 10,
            ),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 724),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 14,
                  children: [
                    _profileSection(context),
                    _sectionCard(
                      context,
                      icon: Icons.contact_phone_outlined,
                      title: l10n.tr('patient.contact'),
                      child: Column(
                        spacing: 12,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _field(
                            l10n.tr('patient.phone'),
                            _patient.phoneNumber,
                          ),
                          _field(l10n.tr('patient.address'), _patient.address),
                        ],
                      ),
                    ),
                    _sectionCard(
                      context,
                      icon: Icons.monitor_heart_outlined,
                      title: l10n.tr('patient.medicalInformation'),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 14,
                        children: [
                          _pair([
                            _field(
                              l10n.tr('patient.sharing'),
                              l10n.tr(
                                _patient.declinedHealthInfo
                                    ? 'patient.declined'
                                    : 'patient.shared',
                              ),
                            ),
                            if (female)
                              _field(
                                l10n.tr('patient.isPregnant'),
                                !_patient.isPregnant
                                    ? l10n.tr('patient.pregnantNo')
                                    : [
                                        l10n.tr('patient.pregnantYes'),
                                        if (months != null)
                                          l10n.tr(
                                            'patient.monthsCount',
                                            args: {'count': '$months'},
                                          ),
                                      ].join(' · '),
                              ),
                          ]),
                          if (female &&
                              _patient.expectedDeliveryDate.trim().isNotEmpty)
                            _field(
                              l10n.tr('patient.expectedDeliveryDate'),
                              _patient.expectedDeliveryDate,
                            ),
                          if (conditions.isEmpty)
                            _field(
                              l10n.tr('patient.conditions'),
                              l10n.tr('patient.noneRecorded'),
                            )
                          else ...[
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              spacing: 6,
                              children: [
                                _label(l10n.tr('patient.conditions')),
                                ConditionLabels(labels: conditions),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                    if (_patient.description.trim().isNotEmpty)
                      _sectionCard(
                        context,
                        icon: Icons.notes_rounded,
                        title: l10n.tr('patient.additionalNotes'),
                        child: Text(
                          _patient.description,
                          style: const TextStyle(fontSize: 15, height: 1.45),
                        ),
                      ),
                    _medicalDocumentsSection(context),
                    const SizedBox(height: 2),
                    _deleteButton(context),
                    const SizedBox(height: 6),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _profileSection(BuildContext context) {
    final l10n = context.l10n;
    final dark = Theme.of(context).brightness == Brightness.dark;
    const diameter = 60.0;
    final profile = resolvePatientPhoto(
      _patient.photoPath,
      headers: _imageHeaders,
      decodeWidth: (diameter * MediaQuery.devicePixelRatioOf(context)).ceil(),
    );
    final fallback = PatientAvatar(patient: _patient, diameter: diameter);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        gradient: LinearGradient(
          colors: dark
              ? const [Color(0xFF133E40), Color(0xFF122F3B)]
              : const [Color(0xFF056761), Color(0xFF124752)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 16,
          children: [
            Row(
              children: [
                if (profile == null)
                  fallback
                else
                  ExcludeSemantics(
                    child: ClipOval(
                      child: Image(
                        image: profile,
                        fit: BoxFit.cover,
                        width: diameter,
                        height: diameter,
                        errorBuilder: (_, _, _) => const SizedBox.square(
                          dimension: diameter,
                          child: Icon(
                            Icons.person_outline,
                            color: Colors.white,
                            size: 32,
                          ),
                        ),
                      ),
                    ),
                  ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 4,
                    children: [
                      Semantics(
                        header: true,
                        child: Text(
                          _patient.name,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 22,
                            height: 1.18,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      Text(
                        [
                          if (_patient.hasKnownAge) l10n.tr(
                            'patients.yearsShort',
                            args: {'age': '${_patient.age}'},
                          ),
                          _localizedGender(context, _patient.gender),
                          if (_patient.id != null) '#${_patient.id}',
                        ].join('  ·  '),
                        style: const TextStyle(
                          color: Color(0xFFE0F7F6),
                          fontSize: 14,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const Divider(color: Color(0x40FFFFFF)),
            _pair([
              _field(
                l10n.tr('patient.dateOfBirth'),
                _patient.dateOfBirth,
                inverse: true,
              ),
              _field(l10n.tr('patient.caste'), _patient.caste, inverse: true),
            ]),
          ],
        ),
      ),
    );
  }

  Widget _pair(List<Widget> values) => LayoutBuilder(
    builder: (context, constraints) {
      final minWidth = MediaQuery.textScalerOf(context).scale(132);
      final split =
          values.length == 2 && constraints.maxWidth >= 2 * minWidth + 12;
      return Wrap(
        spacing: 12,
        runSpacing: 12,
        children: [
          for (final value in values)
            SizedBox(
              width: split
                  ? (constraints.maxWidth - 12) / 2
                  : constraints.maxWidth,
              child: value,
            ),
        ],
      );
    },
  );

  Widget _label(String label, {bool inverse = false}) => Text(
    label,
    style: TextStyle(
      color: inverse
          ? const Color(0xFFCEF0EB)
          : Theme.of(context).colorScheme.onSurfaceVariant,
      fontSize: 13,
      fontWeight: FontWeight.w500,
    ),
  );

  Widget _field(String label, String value, {bool inverse = false}) =>
      MergeSemantics(
        child: Column(
          spacing: 2,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _label(label, inverse: inverse),
            Text(
              value.trim().isEmpty ? '—' : value,
              style: TextStyle(
                color: inverse ? Colors.white : AppColors.textPrimary(context),
                fontWeight: FontWeight.w600,
                fontSize: 16,
                height: 1.35,
              ),
            ),
          ],
        ),
      );

  Widget _sectionCard(
    BuildContext context, {
    required String title,
    required IconData icon,
    required Widget child,
  }) => DecoratedBox(
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(18),
      color: AppColors.surface(context),
      border: Border.all(color: AppColors.border(context)),
    ),
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 14,
        children: [
          Row(
            children: [
              Icon(
                icon,
                color: Theme.of(context).colorScheme.primary,
                size: 21,
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(
                    title,
                    style: TextStyle(
                      fontSize: 17,
                      color: AppColors.textPrimary(context),
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ],
          ),
          child,
        ],
      ),
    ),
  );

  Widget _medicalDocumentsSection(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final patientId = _patient.id;
    return _sectionCard(
      context,
      icon: Icons.folder_open_rounded,
      title: context.l10n.tr('patient.documents'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 14,
        children: [
          if (patientId != null) _buildMedicalInsights(patientId, isDark),
          FilledButton.icon(
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(48),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            icon: const Icon(Icons.document_scanner_rounded, size: 20),
            label: Text(
              context.l10n.tr('patient.scanDocument'),
              textAlign: TextAlign.center,
            ),
            onPressed: () async {
              final result = await Navigator.pushNamed(
                context,
                '/medical-vision',
                arguments: _patient.id,
              );
              if (result == true && mounted && patientId != null) {
                ref.invalidate(patientMedicalDocsProvider(patientId));
              }
            },
          ),
        ],
      ),
    );
  }

  Widget _buildMedicalInsights(int patientId, bool isDark) {
    final docsAsync = ref.watch(patientMedicalDocsProvider(patientId));

    return docsAsync.when(
      loading: () => LinearProgressIndicator(
        semanticsLabel: context.l10n.tr('patient.documents'),
      ),
      error: (_, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(context.l10n.tr('patient.scansFailed')),
          TextButton(
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(context).colorScheme.primary,
            ),
            onPressed: () =>
                ref.invalidate(patientMedicalDocsProvider(patientId)),
            child: Text(context.l10n.tr('common.retry')),
          ),
        ],
      ),
      data: (docs) {
        if (docs.isEmpty) {
          return Text(context.l10n.tr('patient.noScans'));
        }

        final latest = docs.first;
        final accent = Theme.of(context).colorScheme.primary;
        final subText = isDark
            ? const Color(0xFF9FB0C0)
            : const Color(0xFF566272);

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // ── Scan count + date header ──────────────────────────────────
            Row(
              children: [
                Icon(Icons.analytics_outlined, size: 14, color: accent),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    '${docs.length} scan${docs.length > 1 ? 's' : ''}  ·  Latest: ${_formatScanDate(latest.createdAt)}',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: accent,
                    ),
                  ),
                ),
              ],
            ),

            if (latest.ocrNeedsReview) ...[
              const SizedBox(height: 8),
              Text(
                context.l10n.tr('scan.reviewExtracted'),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
            // ── Diagnosis ─────────────────────────────────────────────────
            if (latest.diagnosis != null && latest.diagnosis!.isNotEmpty) ...[
              const SizedBox(height: 10),
              _insightRow(
                icon: Icons.medical_information_outlined,
                label: 'Diagnosis',
                body: latest.diagnosis!,
                isDark: isDark,
              ),
            ],

            // ── AI Summary ────────────────────────────────────────────────
            if (latest.aiSummary != null && latest.aiSummary!.isNotEmpty) ...[
              const SizedBox(height: 10),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.summarize_outlined,
                    size: 15,
                    color: isDark
                        ? const Color(0xFF7FB3D5)
                        : const Color(0xFF006A65),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'AI Summary',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: subText,
                            letterSpacing: 0.2,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          latest.aiSummary!,
                          style: TextStyle(
                            fontSize: 13,
                            height: 1.45,
                            color: isDark
                                ? const Color(0xFFD5E1EB)
                                : const Color(0xFF2D3A44),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],

            if (latest.unassessedLabCount > 0) ...[
              const SizedBox(height: 12),
              LabReviewNotice(count: latest.unassessedLabCount),
            ],

            // ── Abnormal Labs ─────────────────────────────────────────────
            if (latest.abnormalLabs.isNotEmpty) ...[
              const SizedBox(height: 10),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.biotech_outlined,
                    size: 15,
                    color: isDark
                        ? const Color(0xFF7FB3D5)
                        : const Color(0xFF006A65),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          context.l10n.tr('patient.abnormalLabResults'),
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: subText,
                            letterSpacing: 0.2,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: latest.abnormalLabs.map((lab) {
                            final c = _labSeverityColor(lab.severity, isDark);
                            return Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: c.withValues(
                                  alpha: isDark ? 0.15 : 0.10,
                                ),
                                borderRadius: BorderRadius.circular(20),
                                border: Border.all(
                                  color: c.withValues(alpha: 0.5),
                                  width: 1,
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    _labSeverityIcon(lab.severity),
                                    size: 11,
                                    color: c,
                                  ),
                                  const SizedBox(width: 4),
                                  Flexible(
                                    child: Text(
                                      '${lab.severity} · ${lab.testName}: ${lab.value} ${lab.unit}'
                                          .trim(),
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                        color: c,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            );
                          }).toList(),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],

            // ── Medicines ─────────────────────────────────────────────────
            if (latest.medicineNames.isNotEmpty) ...[
              const SizedBox(height: 10),
              _insightRow(
                icon: Icons.medication_outlined,
                label: 'Medicines',
                body:
                    latest.medicineNames.take(5).join(', ') +
                    (latest.medicineNames.length > 5
                        ? ' + ${latest.medicineNames.length - 5} more'
                        : ''),
                isDark: isDark,
              ),
            ],

            // ── Follow-up date ────────────────────────────────────────────
            if (latest.followUpDate != null &&
                latest.followUpDate!.isNotEmpty) ...[
              const SizedBox(height: 10),
              _insightRow(
                icon: Icons.event_outlined,
                label: 'Follow-up',
                body: latest.followUpDate!,
                isDark: isDark,
              ),
            ],

            // ── View all history link ─────────────────────────────────────
            if (docs.length > 1) ...[
              const SizedBox(height: 12),
              TextButton.icon(
                style: TextButton.styleFrom(
                  foregroundColor: accent,
                  minimumSize: const Size(48, 48),
                ),
                onPressed: () =>
                    Navigator.pushNamed(context, '/medical-vision-history'),
                icon: const Icon(Icons.history_rounded),
                label: Text(context.l10n.tr('vision.historyTitle')),
              ),
            ],
          ],
        );
      },
    );
  }

  Widget _insightRow({
    required IconData icon,
    required String label,
    required String body,
    required bool isDark,
  }) {
    final subText = isDark ? const Color(0xFF9FB0C0) : const Color(0xFF566272);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          icon,
          size: 15,
          color: isDark ? const Color(0xFF7FB3D5) : const Color(0xFF006A65),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: subText,
                  letterSpacing: 0.2,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                body,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: isDark
                      ? const Color(0xFFD5E1EB)
                      : const Color(0xFF111418),
                  height: 1.4,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Color _labSeverityColor(String severity, bool dark) => switch (severity) {
    'CRITICAL' => dark ? const Color(0xFFFFB4AB) : const Color(0xFF991B1B),
    'HIGH' => dark ? const Color(0xFFFFBFA3) : const Color(0xFF9A3412),
    'LOW' => dark ? const Color(0xFFFFDC8A) : const Color(0xFF804A00),
    _ => Theme.of(context).colorScheme.onSurfaceVariant,
  };

  IconData _labSeverityIcon(String severity) {
    switch (severity) {
      case 'CRITICAL':
        return Icons.warning_rounded;
      case 'HIGH':
        return Icons.arrow_upward_rounded;
      case 'LOW':
        return Icons.arrow_downward_rounded;
      default:
        return Icons.info_outline;
    }
  }

  String _formatScanDate(String? iso) {
    if (iso == null) return '';
    final dt = DateTime.tryParse(iso);
    if (dt == null) return iso;
    final local = dt.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(local.day)}/${two(local.month)}/${local.year}';
  }

  String _localizedGender(BuildContext context, String raw) {
    final g = raw.trim().toLowerCase();
    if (g == 'male' || g == 'm') return context.l10n.tr('patient.male');
    if (g == 'female' || g == 'f') return context.l10n.tr('patient.female');
    if (g == 'other' || g == 'others') return context.l10n.tr('patient.other');
    return context.l10n.tr('patient.notRecorded');
  }

  Future<void> _showEditPatientDialog() async {
    final formKey = GlobalKey<FormState>();
    final nameController = TextEditingController(text: _patient.name);
    final ageController = TextEditingController(text: _patient.hasKnownAge ? _patient.age.toString() : '');
    final dobController = TextEditingController(text: _patient.dateOfBirth);
    final addressController = TextEditingController(text: _patient.address);
    final phoneController = TextEditingController(text: _patient.phoneNumber);
    final notesController = TextEditingController(text: _patient.description);
    var selectedGender = _patient.gender;
    final genderOptions = {
      if (!const ['Female', 'Male', 'Other'].contains(selectedGender))
        selectedGender,
      'Female',
      'Male',
      'Other',
    };
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final sheetBg = isDark ? const Color(0xFF1B232C) : Colors.white;
    final fieldBg = isDark ? const Color(0xFF24303B) : const Color(0xFFF5F7FA);
    final labelColor = isDark
        ? const Color(0xFF9FB0BE)
        : const Color(0xFF637282);
    final textColor = isDark
        ? const Color(0xFFE4EDF5)
        : const Color(0xFF1B2026);
    const fieldGap = 12.0;

    InputDecoration sheetFieldDecoration(String label, {Widget? suffixIcon}) {
      return InputDecoration(
        labelText: label,
        labelStyle: TextStyle(color: labelColor),
        floatingLabelStyle: TextStyle(color: labelColor),
        floatingLabelBehavior: FloatingLabelBehavior.auto,
        suffixIcon: suffixIcon,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 14,
        ),
        filled: true,
        fillColor: fieldBg,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide.none,
        ),
      );
    }

    Widget sectionLabel(String text) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(
          text,
          style: TextStyle(
            color: isDark ? const Color(0xFF8FA3B3) : const Color(0xFF5F7283),
            fontSize: 12,
            letterSpacing: 0.4,
            fontWeight: FontWeight.w700,
          ),
        ),
      );
    }

    final updated = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: sheetBg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            Future<void> pickDob() async {
              final now = DateTime.now();
              final currentDob =
                  DateTime.tryParse(dobController.text.trim()) ??
                  DateTime(now.year - 20, now.month, now.day);
              final picked = await showDatePicker(
                context: ctx,
                initialDate: currentDob.isAfter(now) ? now : currentDob,
                firstDate: DateTime(1900),
                lastDate: now,
              );
              if (picked == null) return;
              dobController.text =
                  "${picked.year}-${picked.month.toString().padLeft(2, '0')}-${picked.day.toString().padLeft(2, '0')}";
            }

            return SafeArea(
              top: false,
              child: Padding(
                padding: EdgeInsets.only(
                  left: 20,
                  right: 20,
                  top: 14,
                  bottom: MediaQuery.of(ctx).viewInsets.bottom + 20,
                ),
                child: SingleChildScrollView(
                  child: Form(
                    key: formKey,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Center(
                          child: Container(
                            width: 44,
                            height: 5,
                            decoration: BoxDecoration(
                              color: isDark
                                  ? const Color(0xFF3A4754)
                                  : const Color(0xFFD2D9E0),
                              borderRadius: BorderRadius.circular(99),
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),
                        Text(
                          'Edit Patient Details',
                          style: TextStyle(
                            color: textColor,
                            fontSize: 26,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Update patient profile and notes',
                          style: TextStyle(color: labelColor, fontSize: 13),
                        ),
                        const SizedBox(height: 16),
                        sectionLabel('BASIC INFO'),
                        TextFormField(
                          controller: nameController,
                          style: TextStyle(color: textColor),
                          decoration: sheetFieldDecoration('Patient Name'),
                          validator: (v) => (v == null || v.trim().length < 2)
                              ? 'Enter valid name'
                              : null,
                        ),
                        const SizedBox(height: fieldGap),
                        _pair([
                          TextFormField(
                            controller: ageController,
                            keyboardType: TextInputType.number,
                            style: TextStyle(color: textColor),
                            decoration: sheetFieldDecoration('Age'),
                            validator: (v) {
                              final age = int.tryParse((v ?? '').trim());
                              if (age == null || age < 0 || age > 130) {
                                return 'Invalid age';
                              }
                              return null;
                            },
                          ),
                          DropdownButtonFormField<String>(
                            initialValue: selectedGender,
                            dropdownColor: sheetBg,
                            style: TextStyle(color: textColor),
                            decoration: sheetFieldDecoration('Gender'),
                            isExpanded: true,
                            items: [
                              for (final gender in genderOptions)
                                DropdownMenuItem(
                                  value: gender,
                                  child: Text(gender.isEmpty
                                      ? context.l10n.tr('patient.notRecorded')
                                      : gender),
                                ),
                            ],
                            onChanged: (v) {
                              if (v == null) return;
                              setDialogState(() {
                                selectedGender = v;
                              });
                            },
                          ),
                        ]),
                        const SizedBox(height: fieldGap),
                        _pair([
                          TextFormField(
                            controller: dobController,
                            readOnly: true,
                            onTap: pickDob,
                            style: TextStyle(color: textColor),
                            decoration: sheetFieldDecoration(
                              'Date of Birth',
                              suffixIcon: Icon(
                                Icons.calendar_today_outlined,
                                color: labelColor,
                              ),
                            ),
                            validator: (v) {
                              final dt = DateTime.tryParse((v ?? '').trim());
                              if (dt == null || dt.isAfter(DateTime.now())) {
                                return 'Invalid DOB';
                              }
                              return null;
                            },
                          ),
                          TextFormField(
                            controller: phoneController,
                            keyboardType: TextInputType.phone,
                            style: TextStyle(color: textColor),
                            decoration: sheetFieldDecoration('Phone Number'),
                            validator: (v) =>
                                RegExp(r'^\d{10}$').hasMatch((v ?? '').trim())
                                ? null
                                : 'Invalid phone',
                          ),
                        ]),
                        const SizedBox(height: 16),
                        sectionLabel('ADDRESS'),
                        TextFormField(
                          controller: addressController,
                          maxLines: 2,
                          style: TextStyle(color: textColor),
                          decoration: sheetFieldDecoration('Address'),
                          validator: (v) => (v == null || v.trim().length < 5)
                              ? 'Enter valid address'
                              : null,
                        ),
                        const SizedBox(height: 16),
                        sectionLabel('NOTES'),
                        TextFormField(
                          controller: notesController,
                          minLines: 3,
                          maxLines: 3,
                          style: TextStyle(color: textColor),
                          decoration: sheetFieldDecoration(
                            'Description / Notes',
                          ),
                        ),
                        const SizedBox(height: 22),
                        _pair([
                          OutlinedButton(
                            onPressed: () => Navigator.pop(ctx),
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size.fromHeight(48),
                              side: BorderSide(
                                color: isDark
                                    ? const Color(0xFF3C4B59)
                                    : const Color(0xFFD1D9E1),
                              ),
                            ),
                            child: Text(context.l10n.tr('common.cancel')),
                          ),
                          ElevatedButton(
                            onPressed: () {
                              if (!formKey.currentState!.validate()) return;
                              Navigator.pop(ctx, {
                                'name': nameController.text.trim(),
                                'age': int.parse(ageController.text.trim()),
                                'dateOfBirth': dobController.text.trim(),
                                'gender': selectedGender,
                                'address': addressController.text.trim(),
                                'phoneNumber': phoneController.text.trim(),
                                'description': notesController.text.trim(),
                              });
                            },
                            style: ElevatedButton.styleFrom(
                              minimumSize: const Size.fromHeight(48),
                              backgroundColor: const Color(0xFF006A65),
                              foregroundColor: Colors.white,
                            ),
                            child: const Text('Save'),
                          ),
                        ]),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );

    if (updated == null) return;
    await _saveUpdatedPatient(updated);
  }

  Future<void> _saveUpdatedPatient(Map<String, dynamic> updated) async {
    final token = await ref.read(loginProvider.notifier).getValidToken();
    final connectivity = ConnectivityService();
    final dao = PatientOfflineDao();
    final patientNotifier = ref.read(patientListProvider.notifier);
    var updatedOnline = false;

    try {
      if (token == null ||
          !await PatientService().authorizePatientMutation(_patient, token)) {
        if (mounted) {
          AppSnackbar.error(context,
              message: context.l10n.tr('patient.draftNotVerified'));
        }
        return;
      }
      if (_patient.id != null &&
          await connectivity.isOnline()) {
        final res = await http.put(
          Uri.parse('$baseUrl/api/patients/${_patient.id}'),
          headers: {
            'Authorization': 'Bearer $token',
            'Content-Type': 'application/json',
          },
          body: jsonEncode({
            'patientName': updated['name'],
            'gender': updated['gender'],
            'age': updated['age'],
            'dateOfBirth': updated['dateOfBirth'],
            'address': updated['address'],
            'description': updated['description'],
            'phoneNumber': updated['phoneNumber'],
            'clientTempId': _patient.uuid,
            'photoPath': _patient.photoPath,
            'caste': _patient.caste,
            'isPregnant': _patient.isPregnant,
            'monthsOfPregnancy': _patient.monthsOfPregnancy,
            'expectedDeliveryDate': _patient.expectedDeliveryDate,
            'declinedHealthInfo': _patient.declinedHealthInfo,
            'diseases': _patient.diseases,
          }),
        );

        if (res.statusCode != 200) {
          throw Exception('Failed to update notes: ${res.statusCode}');
        }

        updatedOnline = true;
      }

      await dao.updatePatientByUuid(
        uuid: _patient.uuid,
        name: updated['name'],
        gender: updated['gender'],
        age: updated['age'],
        dateOfBirth: updated['dateOfBirth'],
        address: updated['address'],
        phoneNumber: updated['phoneNumber'],
        description: updated['description'],
        markPending: !updatedOnline,
        serverId: _patient.id,
      );
      await PatientSyncService().refreshSyncStatus(token: token);

      if (!mounted) return;
      setState(() {
        _patient = Patient(
          id: _patient.id,
          uuid: _patient.uuid,
          name: updated['name'],
          gender: updated['gender'],
          age: updated['age'],
          dateOfBirth: updated['dateOfBirth'],
          address: updated['address'],
          description: updated['description'],
          phoneNumber: updated['phoneNumber'],
          photoPath: _patient.photoPath,
          caste: _patient.caste,
          isPregnant: _patient.isPregnant,
          monthsOfPregnancy: _patient.monthsOfPregnancy,
          expectedDeliveryDate: _patient.expectedDeliveryDate,
          declinedHealthInfo: _patient.declinedHealthInfo,
          diseases: _patient.diseases,
        );
      });
      patientNotifier.upsertPatient(_patient);

      AppSnackbar.success(context, context.l10n.tr('patient.updateSuccess'));
    } catch (e) {
      if (!mounted) return;
      AppSnackbar.error(
        context,
        message: context.l10n.tr('patient.updateFailed'),
        cause: e,
      );
    }
  }

  void _showLoadingDialog(BuildContext context) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => const Center(child: CircularProgressIndicator()),
    );
  }

  void _hideLoadingDialog(BuildContext context) {
    if (!context.mounted) return;
    Navigator.of(context, rootNavigator: true).pop();
  }

  // ================= DELETE =================

  Widget _deleteButton(BuildContext context) {
    final error = Theme.of(context).colorScheme.error;
    return OutlinedButton.icon(
      style: OutlinedButton.styleFrom(
        foregroundColor: error,
        side: BorderSide(color: error.withValues(alpha: .45)),
        minimumSize: const Size.fromHeight(52),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      icon: const Icon(Icons.delete_outline, size: 22),
      label: Text(context.l10n.tr('patient.delete')),
      onPressed: () => _confirmDelete(context),
    );
  }

  void _confirmDelete(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        backgroundColor: isDark ? const Color(0xFF1B232C) : Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            Icon(
              Icons.warning_amber_rounded,
              color: Colors.red.shade600,
              size: 28,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                context.l10n.tr('patient.delete'),
                style: TextStyle(
                  color: isDark ? const Color(0xFFE6EDF3) : Colors.black,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
        content: Text(
          '${_patient.name}\n\n${context.l10n.tr('patient.deleteConfirm')}',
          style: TextStyle(
            color: isDark ? const Color(0xFFD5E1EB) : Colors.black87,
            fontSize: 15,
            height: 1.5,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
            ),
            child: Text(
              context.l10n.tr('common.cancel'),
              style: TextStyle(
                color: isDark
                    ? const Color(0xFF7FB3D5)
                    : const Color(0xFF006A65),
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          TextButton(
            onPressed: () async {
              Navigator.pop(ctx);
              _showLoadingDialog(context);
              final shouldClosePage = await _deletePatient(context);
              if (!context.mounted) return;
              _hideLoadingDialog(context);
              if (shouldClosePage) {
                Navigator.pop(context, true);
              }
            },
            style: TextButton.styleFrom(
              backgroundColor: Colors.red.shade600.withValues(alpha: 0.1),
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
            ),
            child: Text(
              context.l10n.tr('common.delete'),
              style: TextStyle(
                color: Colors.red.shade600,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<bool> _deletePatient(BuildContext context) async {
    final token = await ref.read(loginProvider.notifier).getValidToken();
    final dao = PatientOfflineDao();
    final connectivity = ConnectivityService();
    final patientNotifier = ref.read(patientListProvider.notifier);

    if (token == null ||
        !await PatientService().authorizePatientMutation(_patient, token)) {
      if (context.mounted) {
        AppSnackbar.error(context,
            message: context.l10n.tr('patient.draftNotVerified'));
      }
      return false;
    }

    debugPrint(
      "Delete patient: id=${_patient.id}, uuid=${_patient.uuid}, online=${await connectivity.isOnline()}",
    );

    // OFFLINE OR NOT YET SYNCED
    if (!await connectivity.isOnline() || _patient.id == null) {
      await dao.markDeletedByUuid(_patient.uuid);
      await PatientSyncService().refreshSyncStatus(token: token);

      if (!context.mounted) return false;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.tr('patient.markedDeletion'))),
      );
      return true;
    }

    // ONLINE DELETE
    try {
      final url = "$baseUrl/api/patients/${_patient.id}";
      debugPrint("Attempting DELETE: $url");
      debugPrint("Patient ID: ${_patient.id}");
      final res = await http.delete(
        Uri.parse(url),
        headers: {"Authorization": "Bearer $token"},
      );

      debugPrint("Delete response status: ${res.statusCode}");

      if (res.statusCode == 200 ||
          res.statusCode == 204 ||
          res.statusCode == 201 ||
          res.statusCode == 404) {
        if (res.statusCode == 404) {
          debugPrint(
            "Delete returned 404 - treating as already deleted on server.",
          );
        } else {
          debugPrint("Delete successful! Removing from local storage...");
        }
        // Hard delete from offline storage
        await dao.hardDeleteByUuid(_patient.uuid);
        await PatientSyncService().refreshSyncStatus(token: token);
        patientNotifier.removePatientByUuid(_patient.uuid);

        if (!context.mounted) return false;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(context.l10n.tr('patient.deletedSuccessfully')),
          ),
        );
        debugPrint("Returning to previous page...");
        return true;
      } else {
        debugPrint("Delete failed with status: ${res.statusCode}");
        // Delete failed, try offline
        await dao.markDeletedByUuid(_patient.uuid);
        await PatientSyncService().refreshSyncStatus(token: token);
        patientNotifier.removePatientByUuid(_patient.uuid);

        if (!context.mounted) return false;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              context.l10n.tr(
                'patient.deleteFailedStatus',
                args: {'status': res.statusCode.toString()},
              ),
            ),
          ),
        );
        return true;
      }
    } catch (e, stackTrace) {
      debugPrint("Delete error: $e");
      debugPrint("Stack trace: $stackTrace");
      // fallback to offline delete
      await dao.markDeletedByUuid(_patient.uuid);
      await PatientSyncService().refreshSyncStatus(token: token);
      patientNotifier.removePatientByUuid(_patient.uuid);

      if (!context.mounted) return false;
      AppSnackbar.error(
        context,
        message: context.l10n.tr('patient.markedDeletion'),
        cause: e,
      );
      return true;
    }
  }
}
