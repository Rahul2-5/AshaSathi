import 'dart:async';
import 'dart:convert';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:frontend/widgets/patient_avatar.dart';
import 'package:frontend/widgets/tappable.dart';
import 'package:frontend/localization/app_localizations.dart';
import 'package:frontend/widgets/common/common_widgets.dart';
import 'package:frontend/constants/app_colors.dart';
import 'package:shimmer/shimmer.dart';

import '../app/app_settings_controller.dart';
import '../app/dashboard_bootstrap_controller.dart';
import '../offline/patient_sync_service.dart';
import '../offline/task_sync_service.dart';
import '../offline/connectivity_service.dart';
import '../offline/patient_sync_conflicts_page.dart';

import '../providers/login_provider.dart';
import '../providers/patient_provider.dart';
import '../providers/task_provider.dart';
import '../providers/family_provider.dart';
import 'widgets/dashboard_sync_card.dart';
import 'widgets/task_workspace.dart';
import '../patient/patient_detail_page.dart';
import '../patient/patient_model.dart';
import '../patient/patients_list_page.dart';

class HomePage extends ConsumerStatefulWidget {
  const HomePage({super.key});

  @override
  ConsumerState<HomePage> createState() => _HomePageState();
}

class _HomePageState extends ConsumerState<HomePage> {
  late final PatientSyncService _patientSyncService;
  late final TaskSyncService _taskSyncService;
  late final ConnectivityService _connectivityService;
  late final StreamSubscription _connectivitySub;
  bool _isOnline = false;
  String _welcomeName = 'Asha Worker';

  @override
  void initState() {
    super.initState();

    _patientSyncService = PatientSyncService();
    _taskSyncService = TaskSyncService(
      isCurrentSession: (token) =>
          mounted && ref.read(loginProvider).token == token,
    );
    _connectivityService = ConnectivityService();
    _refreshConnectivityStatus();
    unawaited(_refreshOwnedSyncStatus());
    _loadWelcomeName();

    // The authenticated sync controller owns retry; Home only observes connectivity.
    _connectivitySub = Connectivity().onConnectivityChanged.listen((_) {
      unawaited(_refreshConnectivityStatus());
    });

    // Load data with valid token after frame build
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(dashboardBootstrapProvider.notifier).bootstrapDashboard();
    });
  }

  Future<void> _refreshConnectivityStatus() async {
    final online = await _connectivityService.isOnline();
    if (!mounted || online == _isOnline) return;
    setState(() => _isOnline = online);
  }

  Future<void> _loadWelcomeName() async {
    final token = await ref.read(loginProvider.notifier).getValidToken();
    if (!mounted || token == null || token.isEmpty) return;

    try {
      final parts = token.split('.');
      if (parts.length != 3) return;

      var payload = parts[1].replaceAll('-', '+').replaceAll('_', '/');
      switch (payload.length % 4) {
        case 2:
          payload += '==';
          break;
        case 3:
          payload += '=';
          break;
      }

      final decoded = utf8.decode(base64Url.decode(payload));
      final map = jsonDecode(decoded) as Map<String, dynamic>;
      final raw =
          (map['username'] ?? map['name'] ?? map['email'] ?? '') as String;
      if (raw.isEmpty) return;

      final username = raw.contains('@') ? raw.split('@')[0] : raw;
      final displayName = username[0].toUpperCase() + username.substring(1);
      if (!mounted) return;
      setState(() => _welcomeName = displayName);
    } catch (_) {}
  }

  @override
  void dispose() {
    _connectivitySub.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final l10n = context.l10n;
    final titleColor = AppColors.textPrimary(context);

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        fit: StackFit.expand,
        children: [
          // Gradient background
          Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: isDark
                    ? const [
                        Color(0xFF0B1120),
                        Color(0xFF0E1A26),
                        Color(0xFF0A1218),
                      ]
                    : const [
                        Color(0xFFE8F8F5),
                        Color(0xFFF0F4FF),
                        Color(0xFFF7FBFF),
                      ],
              ),
            ),
          ),
          // Orb decorations
          Positioned(
            top: -80,
            right: -60,
            child: Container(
              width: 260,
              height: 260,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  colors: [
                    AppColors.teal.withValues(alpha: isDark ? 0.10 : 0.16),
                    Colors.transparent,
                  ],
                ),
              ),
            ),
          ),
          Positioned(
            bottom: -100,
            left: -80,
            child: Container(
              width: 300,
              height: 300,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  colors: [
                    AppColors.accentCyan.withValues(
                      alpha: isDark ? 0.06 : 0.10,
                    ),
                    Colors.transparent,
                  ],
                ),
              ),
            ),
          ),
          // Content
          RefreshIndicator.adaptive(
            onRefresh: _refreshDashboard,
            child: CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
              SliverPadding(
                padding: EdgeInsets.fromLTRB(
                  16,
                  MediaQuery.paddingOf(context).top + 12,
                  16,
                  0,
                ),
                sliver: SliverList(
                  delegate: SliverChildListDelegate([
                    _welcomeHeader(),
                    const SizedBox(height: 12),
                    _overviewHero(),
                    const SizedBox(height: 12),
                    _syncStatusCard(),
                    _medicalVisionCard(isDark),
                    const SizedBox(height: 28),
                  ]),
                ),
              ),
              const SliverPadding(
                padding: EdgeInsets.symmetric(horizontal: 16),
                sliver: TaskWorkspaceSliver(),
              ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 24, 16, 14),
                sliver: SliverToBoxAdapter(
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Text(
                          l10n.tr('home.recentPatients'),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontFamily: 'Outfit', fontSize: 22,
                            fontWeight: FontWeight.w800,
                            color: titleColor,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      InkWell(
                        onTap: () {
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => const PatientsListPage(),
                            ),
                          );
                        },
                        child: Text(
                          l10n.tr('common.viewAll'),
                          style: TextStyle(
                            color: AppColors.brand(context),
                            fontWeight: FontWeight.w700,
                            fontSize: 16,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: SizedBox(
                  // The card includes up to seven lines plus the avatar and
                  // action. Leave room for larger accessibility text.
                  height: 160 +
                      MediaQuery.textScalerOf(context).scale(126) +
                      (ref.watch(patientListProvider.select((s) => s.fromCache))
                          ? 48 + MediaQuery.textScalerOf(context).scale(32)
                          : 0),
                  child: _recentPatientsList(),
                ),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 120),
                  child: _languageSettingsCard(),
                ),
              ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _refreshDashboard() async {
    final token = await ref.read(loginProvider.notifier).getValidToken();
    if (token == null || !mounted) return;
    await Future.wait<void>([
      ref.read(patientListProvider.notifier).loadPatients(token),
      ref.read(taskListProvider.notifier).loadTasks(token),
      ref.read(dashboardBootstrapProvider.notifier).syncAllIfPossible(),
    ]);
  }

  Widget _welcomeHeader() {
    final welcome = context.l10n.tr('home.welcome').trim();
    return Text.rich(
      TextSpan(
        text: '$welcome ',
        children: [
          TextSpan(
            text: _welcomeName,
            style: TextStyle(
              fontWeight: FontWeight.w800,
              color: Theme.of(context).colorScheme.primary,
            ),
          ),
        ],
      ),
      style: TextStyle(
        fontSize: 29,
        fontWeight: FontWeight.w700,
        color: AppColors.textPrimary(context),
        height: 1.2,
      ),
    );
  }

  Widget _overviewHero() {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final l10n = context.l10n;

    return Consumer(
      builder: (context, ref, _) {
        // Narrow subscriptions: the hero only shows counts, so rebuild only
        // when a count changes rather than on every list/loading mutation.
        final patientCount = ref.watch(
          patientListProvider.select((s) => s.patients.length),
        );
        final taskCount = ref.watch(
          taskListProvider.select((s) => s.tasks.length),
        );
        final familyCount = ref.watch(
          familyListProvider.select((s) => s.families.length),
        );

        return GlassContainer(
          padding: const EdgeInsets.all(20),
          borderRadius: BorderRadius.circular(28),
          blur: 18,
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: isDark
                ? [
                    AppColors.teal.withValues(alpha: 0.15),
                    AppColors.accentCyan.withValues(alpha: 0.05),
                  ]
                : [
                    AppColors.teal.withValues(alpha: 0.15),
                    Colors.white.withValues(alpha: 0.60),
                  ],
          ),
          border: Border.all(
            color: isDark
                ? AppColors.teal.withValues(alpha: 0.3)
                : AppColors.teal.withValues(alpha: 0.4),
            width: 1.5,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      l10n.tr('home.dailyOverview'),
                      style: TextStyle(
                        color: isDark
                            ? const Color(0xFFAFBBC6)
                            : const Color(0xFF66707A),
                        fontSize: 13,
                        fontStyle: FontStyle.italic,
                      ),
                    ),
                  ),
                  _connectivityBadge(),
                ],
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(
                    child: _overviewMetric(
                      label: l10n.tr('patients.title'),
                      value: patientCount.toString(),
                      icon: Icons.people_alt_outlined,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _overviewMetric(
                      label: l10n.tr('home.dailyTasks'),
                      value: taskCount.toString(),
                      icon: Icons.assignment_outlined,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _overviewMetric(
                      label: l10n.tr('home.families'),
                      value: familyCount.toString(),
                      icon: Icons.groups_2_outlined,
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _overviewMetric({
    required String label,
    required String value,
    required IconData icon,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: isDark
              ? [
                  Colors.white.withValues(alpha: 0.08),
                  Colors.white.withValues(alpha: 0.04),
                ]
              : [
                  Colors.white.withValues(alpha: 0.50),
                  Colors.white.withValues(alpha: 0.30),
                ],
        ),
        border: Border.all(
          color: isDark
              ? Colors.white.withValues(alpha: 0.10)
              : Colors.white.withValues(alpha: 0.40),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: LinearGradient(
                  colors: [
                    AppColors.teal.withValues(alpha: 0.20),
                    AppColors.accentCyan.withValues(alpha: 0.10),
                  ],
                ),
              ),
              child: Icon(icon, size: 16, color: AppColors.brand(context)),
            ),
            const SizedBox(height: 12),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                value,
                maxLines: 1,
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  color: AppColors.textPrimary(context),
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
            const SizedBox(height: 2),
            Text(
              label,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: isDark
                    ? const Color(0xFF9FB0BC)
                    : const Color(0xFF6A7480),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _connectivityBadge() {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final color = _isOnline ? const Color(0xFF22C55E) : const Color(0xFFEF4444);

    return GlassContainer(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      borderRadius: BorderRadius.circular(20),
      blur: 10,
      gradient: LinearGradient(
        colors: [
          color.withValues(alpha: isDark ? 0.15 : 0.10),
          color.withValues(alpha: isDark ? 0.08 : 0.06),
        ],
      ),
      border: Border.all(color: color.withValues(alpha: 0.40)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            _isOnline ? Icons.wifi_rounded : Icons.wifi_off_rounded,
            size: 14,
            color: color,
          ),
          const SizedBox(width: 6),
          Text(
            context.l10n.tr(_isOnline ? 'home.online' : 'home.offline'),
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
        ],
      ),
    );
  }

  Widget _syncStatusCard() {
    return ValueListenableBuilder<PatientSyncStatusSnapshot>(
      valueListenable: PatientSyncService.syncStatus,
      builder: (context, snapshot, _) => DashboardSyncCard(
        snapshot: snapshot,
        online: _isOnline,
        onRetry: () =>
            ref.read(dashboardBootstrapProvider.notifier).syncAllIfPossible(),
        onReview: _openSyncConflicts,
        onReset: _confirmSyncReset,
      ),
    );
  }

  Future<void> _refreshOwnedSyncStatus() async {
    final token = await ref.read(loginProvider.notifier).getValidToken();
    if (mounted) await _patientSyncService.refreshSyncStatus(token: token);
  }

  Future<void> _openSyncConflicts() async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => const PatientSyncConflictsPage()),
    );
    if (!mounted) return;
    await _refreshOwnedSyncStatus();
    final token = await ref.read(loginProvider.notifier).getValidToken();
    if (!mounted || token == null) return;
    await ref.read(patientListProvider.notifier).loadPatients(token);
  }

  Future<void> _confirmSyncReset() async {
    if (PatientSyncService.syncStatus.value.isSyncing ||
        ref.read(dashboardBootstrapProvider).isSyncing) {
      return;
    }
    final approvedToken = await ref.read(loginProvider.notifier).getValidToken();
    if (!mounted || approvedToken == null) return;
    final didConfirm = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(context.l10n.tr('sync.clearDeviceTitle')),
        content: Text(context.l10n.tr('sync.clearDeviceNotice')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(dialogContext.l10n.tr('common.cancel')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            style: TextButton.styleFrom(foregroundColor: AppColors.danger),
            child: Text(dialogContext.l10n.tr('sync.clearDevice')),
          ),
        ],
      ),
    );
    if (!mounted || didConfirm != true) return;
    if (PatientSyncService.syncStatus.value.isSyncing ||
        ref.read(dashboardBootstrapProvider).isSyncing) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.tr('sync.syncingNow'))),
      );
      return;
    }
    final token = await ref.read(loginProvider.notifier).getValidToken();
    if (!mounted || token == null || token != approvedToken) return;
    final patients = ref.read(patientListProvider.notifier);
    try {
      await _taskSyncService.resetForToken(token);
      if (!mounted || ref.read(loginProvider).token != token) return;
      await _patientSyncService.resetAllData();
      await _refreshOwnedSyncStatus();
      if (!mounted) return;
      patients.clearRoster();
      ref.invalidate(taskListProvider);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.tr('sync.deviceCleared'))),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.tr('sync.deviceClearFailed'))),
      );
    }
  }

  Widget _medicalVisionCard(bool isDark) {
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Semantics(
        button: true,
        label: 'AI Medical Vision — scan prescriptions and lab reports',
        child: ClipRRect(
          borderRadius: BorderRadius.circular(18),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: () => Navigator.pushNamed(context, '/medical-vision'),
              splashColor: const Color(0xFF14B8A6).withValues(alpha: 0.12),
              highlightColor: const Color(0xFF14B8A6).withValues(alpha: 0.07),
              child: GlassContainer(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          borderRadius: BorderRadius.circular(18),
          blur: 18,
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: isDark
                ? [
                    const Color(0xFF14B8A6).withValues(alpha: 0.12),
                    const Color(0xFF0EA5E9).withValues(alpha: 0.06),
                  ]
                : [
                    const Color(0xFF14B8A6).withValues(alpha: 0.12),
                    Colors.white.withValues(alpha: 0.55),
                  ],
          ),
          border: Border.all(
            color: const Color(0xFF14B8A6).withValues(alpha: 0.35),
            width: 1.5,
          ),
          child: Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: const LinearGradient(
                    colors: [Color(0xFF14B8A6), Color(0xFF0EA5E9)],
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: const Color(0xFF14B8A6).withValues(alpha: 0.3),
                      blurRadius: 8,
                      offset: const Offset(0, 3),
                    ),
                  ],
                ),
                child: const Icon(
                  Icons.document_scanner_rounded,
                  color: Colors.white,
                  size: 22,
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          'AI Medical Vision',
                          style: TextStyle(fontFamily: 'Outfit', fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: AppColors.textPrimary(context),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(
                              0xFF0EA5E9,
                            ).withValues(alpha: 0.2),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            'NEW',
                            style: TextStyle(fontFamily: 'Outfit', fontSize: 9,
                              fontWeight: FontWeight.w900,
                              color: isDark
                                  ? const Color(0xFF38BDF8)
                                  : const Color(0xFF0284C7),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Scan prescriptions & lab reports to extract medicines, values & summaries',
                      style: TextStyle(
                        fontSize: 12,
                        color: AppColors.textSecondary(context),
                        height: 1.25,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Semantics(
                    button: true,
                    label: 'Medical scan history',
                    child: ClipOval(
                      child: Material(
                        color: Colors.transparent,
                        child: InkWell(
                          onTap: () => Navigator.pushNamed(
                              context, '/medical-vision-history'),
                          splashColor: const Color(0xFF14B8A6).withValues(alpha: 0.25),
                          child: Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: const Color(0xFF14B8A6)
                                  .withValues(alpha: isDark ? 0.18 : 0.12),
                            ),
                            child: const Icon(
                              Icons.history_rounded,
                              size: 18,
                              color: Color(0xFF14B8A6),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Icon(
                    Icons.arrow_forward_ios_rounded,
                    size: 14,
                    color: AppColors.textSecondary(context),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  ),
),
    );
  }

  // ================= PATIENTS =================

  Widget _recentPatientsList() {
    return Consumer(
      builder: (context, ref, child) {
        final loading = ref.watch(patientListProvider.select((s) => s.loading));
        final allEmpty = ref.watch(
          patientListProvider.select((s) => s.patients.isEmpty),
        );
        final freshness = ref.watch(
          patientListProvider.select((s) => (s.fromCache, s.isUnavailable)),
        );
        final visiblePatients = ref.watch(recentPatientsProvider);
        Future<void> refresh() =>
            ref.read(dashboardBootstrapProvider.notifier).refreshPatients();

        if (loading && allEmpty) {
          return _buildRecentPatientsSkeleton();
        }

        if (allEmpty && freshness.$2) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.cloud_off_outlined),
                  const SizedBox(height: 8),
                  Text(context.l10n.tr('patients.refreshFailed'),
                      textAlign: TextAlign.center),
                  TextButton(onPressed: refresh,
                      child: Text(context.l10n.tr('common.retry'))),
                ],
              ),
            ),
          );
        }

        if (allEmpty) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Container(
                    width: 72,
                    height: 72,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: AppColors.teal.withValues(alpha: 0.10),
                    ),
                    child: Icon(
                      Icons.people_alt_outlined,
                      size: 32,
                      color: AppColors.brand(context),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    context.l10n.tr('home.noPatientsFound'),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 16,
                      color: AppColors.textPrimary(context),
                    ),
                  ),
                ],
              ),
            ),
          );
        }

        final cards = ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          itemCount: visiblePatients.length,
          separatorBuilder: (_, _) => const SizedBox(width: 12),
          itemBuilder: (context, index) {
            return _patientCard(visiblePatients[index]);
          },
        );
        return freshness.$1
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                    child: Wrap(
                      spacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(context.l10n.tr('patients.showingSaved')),
                        TextButton(onPressed: loading ? null : refresh,
                            child: Text(context.l10n.tr('common.retry'))),
                      ],
                    ),
                  ),
                  Expanded(child: cards),
                ],
              )
            : cards;
      },
    );
  }

  Widget _buildRecentPatientsSkeleton() {
    final baseColor = AppColors.shimmerBase(context);
    final highlightColor = AppColors.shimmerHighlight(context);

    return Shimmer.fromColors(
      baseColor: baseColor,
      highlightColor: highlightColor,
      period: const Duration(milliseconds: 1100),
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: 4,
        separatorBuilder: (_, _) => const SizedBox(width: 12),
        itemBuilder: (_, index) {
          return Container(
            width: 150,
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
            decoration: BoxDecoration(
              color: AppColors.surface(context),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppColors.border(context)),
            ),
            child: Column(
              children: [
                _skeletonBox(56, 56, baseColor, circular: true),
                const SizedBox(height: 10),
                _skeletonBox(92, 14, baseColor),
                const SizedBox(height: 6),
                _skeletonBox(110, 10, baseColor),
                const Spacer(),
                _skeletonBox(120, 32, baseColor),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _skeletonBox(
    double width,
    double height,
    Color color, {
    bool circular = false,
  }) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: color,
        borderRadius: circular
            ? BorderRadius.circular(height / 2)
            : BorderRadius.circular(8),
      ),
    );
  }

  Widget _patientCard(Patient patient) {
    final conditions = patient.activeDiseaseLabels;
    final cardRadius = BorderRadius.circular(18);

    return RepaintBoundary(
      child: ClipRRect(
        borderRadius: cardRadius,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: cardRadius,
            splashColor: AppColors.teal.withValues(alpha: 0.12),
            highlightColor: AppColors.teal.withValues(alpha: 0.06),
            onTap: () async {
              final navigator = Navigator.of(context);
              final deleted = await navigator.push(
                MaterialPageRoute(
                  builder: (_) => PatientDetailPage(patient: patient),
                ),
              );
              if (!mounted) return;
              if (deleted == true) {
                final token =
                    await ref.read(loginProvider.notifier).getValidToken();
                if (token != null && mounted) {
                  ref.read(patientListProvider.notifier).loadPatients(token);
                }
              }
            },
            child: GlassContainer(
              width: 80 + MediaQuery.textScalerOf(context).scale(90),
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
              borderRadius: cardRadius,
              blur: 12,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  PatientAvatar(patient: patient, diameter: 56),
                  const SizedBox(height: 10),
                  Text(
                    patient.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 15,
                      color: AppColors.textPrimary(context),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    [
                      _localizedGender(patient.gender),
                      if (patient.hasKnownAge)
                        context.l10n.tr('patients.yearsShort',
                            args: {'age': patient.age.toString()}),
                    ].join('  •  '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 10,
                      letterSpacing: 0.3,
                      color: AppColors.textSecondary(context),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    [
                      if (patient.caste.trim().isNotEmpty) patient.caste.trim(),
                      if (patient.phoneNumber.trim().isNotEmpty)
                        patient.phoneNumber.trim(),
                    ].join('  •  '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textSecondary(context),
                    ),
                  ),
                  if (patient.isPregnant ||
                      conditions.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      [
                        if (patient.isPregnant)
                          'Pregnant${patient.monthsOfPregnancy != null ? ' (${patient.monthsOfPregnancy} mo)' : ''}',
                        if (conditions.isNotEmpty)
                          conditions.take(2).join(', '),
                      ].join('  •  '),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 10,
                        height: 1.25,
                        color: AppColors.textSecondary(context),
                      ),
                    ),
                  ],
                  const SizedBox(height: 8),
                  Text(
                    patient.description.trim().isEmpty
                        ? 'No notes'
                        : patient.description,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 11,
                      height: 1.25,
                      color: AppColors.textSecondary(context),
                    ),
                  ),
                  const Spacer(),
                  Container(
                    width: double.infinity,
                    height: 16 + MediaQuery.textScalerOf(context).scale(20),
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [Color(0xFF08756E), Color(0xFF07675E)],
                      ),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Flexible(
                          child: Text(
                            context.l10n.tr('common.view'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w700,
                              fontSize: 13,
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        const Icon(
                          Icons.chevron_right_rounded,
                          size: 16,
                          color: Colors.white,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  String _localizedGender(String value) {
    final normalized = value.trim().toLowerCase();
    if (normalized == 'male' || normalized == 'm') {
      return context.l10n.tr('patient.male');
    }
    if (normalized == 'female' || normalized == 'f') {
      return context.l10n.tr('patient.female');
    }
    if (normalized == 'other' || normalized == 'others') {
      return context.l10n.tr('patient.other');
    }
    return context.l10n.tr('patient.notRecorded');
  }

  Widget _languageSettingsCard() {
    final l10n = context.l10n;
    final currentCode =
        ref.watch(appLocaleProvider).valueOrNull?.languageCode ?? 'en';

    return GlassContainer(
      padding: EdgeInsets.zero,
      borderRadius: BorderRadius.circular(20),
      blur: 14,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Text(
              l10n.tr('home.settings'),
              style: TextStyle(fontFamily: 'Outfit', fontSize: 20,
                fontWeight: FontWeight.w700,
                color: AppColors.textPrimary(context),
              ),
            ),
          ),
          ListTile(
            leading: Icon(Icons.translate, color: AppColors.brand(context)),
            title: Text(l10n.tr('home.language')),
            trailing: Text(
              AppLocalizations.nativeLanguageScripts[currentCode] ?? 'English',
              style: TextStyle(color: AppColors.textSecondary(context)),
            ),
            onTap: _showLanguageSelector,
          ),
        ],
      ),
    );
  }

  Future<void> _showLanguageSelector() async {
    final currentLocale =
        ref.read(appLocaleProvider).valueOrNull ?? const Locale('en');
    String selectedCode = currentLocale.languageCode;
    final l10n = context.l10n;

    final confirmed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.45),
      clipBehavior: Clip.none,
      builder: (modalContext) {
        final isDarkSheet = Theme.of(context).brightness == Brightness.dark;
        return StatefulBuilder(
          builder: (sheetContext, setSheetState) {
            final media = MediaQuery.of(modalContext);
            final maxHeight = media.size.height * 0.86;

            return ClipRRect(
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(28),
              ),
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                child: SafeArea(
                  top: false,
                  child: Container(
                    height: maxHeight,
                    decoration: BoxDecoration(
                      borderRadius: const BorderRadius.vertical(
                        top: Radius.circular(28),
                      ),
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: isDarkSheet
                            ? [
                                const Color(0xFF0E1A20).withValues(alpha: 0.92),
                                const Color(0xFF0B1318).withValues(alpha: 0.96),
                              ]
                            : [
                                const Color(0xFFEAF7F5).withValues(alpha: 0.88),
                                Colors.white.withValues(alpha: 0.80),
                              ],
                      ),
                      border: Border(
                        top: BorderSide(
                          color: isDarkSheet
                              ? AppColors.teal.withValues(alpha: 0.30)
                              : AppColors.teal.withValues(alpha: 0.45),
                          width: 1.5,
                        ),
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(
                            alpha: isDarkSheet ? 0.5 : 0.12,
                          ),
                          blurRadius: 40,
                          offset: const Offset(0, -8),
                        ),
                      ],
                    ),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // Handle pill
                          Center(
                            child: Container(
                              width: 44,
                              height: 5,
                              decoration: BoxDecoration(
                                color: isDarkSheet
                                    ? Colors.white.withValues(alpha: 0.20)
                                    : AppColors.teal.withValues(alpha: 0.35),
                                borderRadius: BorderRadius.circular(8),
                              ),
                            ),
                          ),
                          const SizedBox(height: 18),
                          // Title
                          Center(
                            child: Column(
                              children: [
                                ShaderMask(
                                  shaderCallback: (bounds) => LinearGradient(
                                    colors: [
                                      AppColors.teal,
                                      AppColors.accentCyan,
                                    ],
                                  ).createShader(bounds),
                                  child: Text(
                                    l10n.tr('common.selectLanguage'),
                                    style: TextStyle(fontFamily: 'Outfit', fontSize: 26,
                                      fontWeight: FontWeight.w800,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 5),
                                Text(
                                  l10n.tr('common.languageHint'),
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: isDarkSheet
                                        ? const Color(0xFF8A9BAA)
                                        : const Color(0xFF5A6878),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 18),
                          // Divider
                          Container(
                            height: 1,
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                colors: [
                                  Colors.transparent,
                                  isDarkSheet
                                      ? AppColors.teal.withValues(alpha: 0.35)
                                      : AppColors.teal.withValues(alpha: 0.30),
                                  Colors.transparent,
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 10),
                          // Language list
                          Expanded(
                            child: ListView.separated(
                              itemCount: supportedLanguageCodes.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(height: 8),
                              itemBuilder: (listContext, index) {
                                final code = supportedLanguageCodes[index];
                                final isSelected = selectedCode == code;
                                return TappableCard(
                                  semanticLabel:
                                      AppLocalizations.nativeLanguageScripts[code],
                                  onTap: () =>
                                      setSheetState(() => selectedCode = code),
                                  child: AnimatedContainer(
                                    duration: const Duration(milliseconds: 200),
                                    curve: Curves.easeOutCubic,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 16,
                                      vertical: 12,
                                    ),
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(16),
                                      gradient: LinearGradient(
                                        colors: isSelected
                                            ? [
                                                AppColors.teal.withValues(
                                                  alpha: isDarkSheet
                                                      ? 0.30
                                                      : 0.18,
                                                ),
                                                AppColors.accentCyan.withValues(
                                                  alpha: isDarkSheet
                                                      ? 0.15
                                                      : 0.10,
                                                ),
                                              ]
                                            : [
                                                Colors.white.withValues(
                                                  alpha: isDarkSheet
                                                      ? 0.06
                                                      : 0.45,
                                                ),
                                                Colors.white.withValues(
                                                  alpha: isDarkSheet
                                                      ? 0.03
                                                      : 0.25,
                                                ),
                                              ],
                                      ),
                                      border: Border.all(
                                        color: isSelected
                                            ? AppColors.teal.withValues(
                                                alpha: isDarkSheet
                                                    ? 0.55
                                                    : 0.65,
                                              )
                                            : (isDarkSheet
                                                  ? Colors.white.withValues(
                                                      alpha: 0.07,
                                                    )
                                                  : AppColors.teal.withValues(
                                                      alpha: 0.15,
                                                    )),
                                        width: isSelected ? 1.5 : 1.0,
                                      ),
                                    ),
                                    child: Row(
                                      children: [
                                        AnimatedContainer(
                                          duration: const Duration(
                                            milliseconds: 200,
                                          ),
                                          width: 22,
                                          height: 22,
                                          decoration: BoxDecoration(
                                            shape: BoxShape.circle,
                                            color: isSelected
                                                ? AppColors.teal
                                                : Colors.transparent,
                                            border: Border.all(
                                              color: isSelected
                                                  ? AppColors.teal
                                                  : (isDarkSheet
                                                        ? const Color(
                                                            0xFF6A7D8A,
                                                          )
                                                        : const Color(
                                                            0xFF9AABB8,
                                                          )),
                                              width: 2,
                                            ),
                                          ),
                                          child: isSelected
                                              ? const Icon(
                                                  Icons.check,
                                                  size: 13,
                                                  color: Colors.white,
                                                )
                                              : null,
                                        ),
                                        const SizedBox(width: 14),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                AppLocalizations
                                                        .nativeLanguageScripts[code] ??
                                                    code,
                                                style: TextStyle(
                                                  fontSize: 15,
                                                  fontWeight: isSelected
                                                      ? FontWeight.w700
                                                      : FontWeight.w500,
                                                  color: isSelected
                                                      ? (isDarkSheet
                                                            ? AppColors
                                                                  .accentCyan
                                                            : AppColors.teal)
                                                      : (isDarkSheet
                                                            ? const Color(
                                                                0xFFD2DDE8,
                                                              )
                                                            : const Color(
                                                                0xFF1E2830,
                                                              )),
                                                ),
                                              ),
                                              if (AppLocalizations.nativeLanguageNames[code] !=
                                                  AppLocalizations.nativeLanguageScripts[code])
                                                Text(
                                                  AppLocalizations
                                                          .nativeLanguageNames[code] ??
                                                      '',
                                                  style: TextStyle(
                                                    fontSize: 12,
                                                    color: isDarkSheet
                                                        ? const Color(0xFF7A8D9A)
                                                        : const Color(0xFF7A8D9A),
                                                  ),
                                                ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                          const SizedBox(height: 14),
                          // Action buttons
                          IntrinsicHeight(
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Expanded(
                                  child: OutlinedButton(
                                    onPressed: () =>
                                        Navigator.pop(modalContext, false),
                                    style: OutlinedButton.styleFrom(
                                      minimumSize: const Size.fromHeight(52),
                                      foregroundColor: isDarkSheet
                                          ? const Color(0xFFB0C0CC)
                                          : const Color(0xFF3A5060),
                                      side: BorderSide(
                                        color: isDarkSheet
                                            ? Colors.white.withValues(alpha: 0.15)
                                            : AppColors.teal.withValues(alpha: 0.35),
                                      ),
                                      backgroundColor: isDarkSheet
                                          ? Colors.white.withValues(alpha: 0.06)
                                          : Colors.white.withValues(alpha: 0.50),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(16),
                                      ),
                                      textStyle: const TextStyle(
                                        fontFamily: 'Outfit',
                                        fontSize: 15,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    child: Text(
                                      l10n.tr('common.cancel'),
                                      textAlign: TextAlign.center,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: GlassButton(
                                    label: l10n.tr('common.confirmSelection'),
                                    height: 52,
                                    onPressed: () =>
                                        Navigator.pop(modalContext, true),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );

    if (confirmed == true) {
      if (!mounted) return;
      final locale = Locale(selectedCode);
      await ref.read(appLocaleProvider.notifier).setLocale(locale);
    }
  }
}
