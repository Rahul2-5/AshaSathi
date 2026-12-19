import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:frontend/constants/app_colors.dart';
import 'package:frontend/localization/app_localizations.dart';
import 'package:shimmer/shimmer.dart';
import '../app/dashboard_bootstrap_controller.dart';
import '../providers/patient_provider.dart';
import '../widgets/common/common_widgets.dart';

class PhcDashboardPage extends ConsumerStatefulWidget {
  const PhcDashboardPage({super.key});

  @override
  ConsumerState<PhcDashboardPage> createState() => _PhcDashboardPageState();
}

class _PhcDashboardPageState extends ConsumerState<PhcDashboardPage> {
  @override
  void initState() {
    super.initState();

    // Load patients data with valid token
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadPatientData();
    });
  }

  Future<void> _loadPatientData() async {
    if (!mounted) return;
    await ref.read(dashboardBootstrapProvider.notifier).refreshPatients();
  }

  @override
  Widget build(BuildContext context) {
    return Consumer(
      builder: (context, ref, child) {
        final state = ref.watch(patientListProvider);
        final isInitialLoading = state.loading && state.patients.isEmpty;

        return Scaffold(
          backgroundColor: Colors.transparent,
          body: Builder(
            builder: (context) => SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(
                16,
                MediaQuery.of(context).padding.top + 16,
                16,
                100,
              ),
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 260),
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeOutCubic,
                child: isInitialLoading
                    ? _buildSkeletonContent()
                    : Column(
                        key: const ValueKey('phc-content'),
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (state.fromCache || state.isUnavailable) ...[
                            Text(context.l10n.tr(state.fromCache
                                ? 'patients.showingSaved'
                                : 'patients.refreshFailed')),
                            TextButton(
                              onPressed: state.loading ? null : _loadPatientData,
                              child: Text(context.l10n.tr('common.retry')),
                            ),
                            const SizedBox(height: 12),
                          ],
                          if (!state.isUnavailable || state.patients.isNotEmpty) ...[
                            _buildKeyMetricsSection(state),
                            const SizedBox(height: 28),
                            _buildSummaryCards(state),
                          ],
                        ],
                      ),
              ),
            ),
          ),
        );
      },
    );
  }

  //  KEY METRICS 

  Widget _buildKeyMetricsSection(PatientListState state) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          context.l10n.tr('phc.keyMetrics'),
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w600,
            color: isDark ? const Color(0xFFE6EDF3) : Colors.black,
          ),
        ),
        const SizedBox(height: 16),
        _metricCard(
          icon: Icons.person,
          label: context.l10n.tr('phc.totalPatients'),
          value: state.patients.length.toString(),
          backgroundColor: const Color(0xFFE0F7F6),
          iconColor: const Color(0xFF00A6A6),
        ),
      ],
    );
  }

  Widget _metricCard({
    required IconData icon,
    required String label,
    required String value,
    required Color backgroundColor,
    required Color iconColor,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return GlassContainer(
      padding: const EdgeInsets.all(20),
      borderRadius: BorderRadius.circular(16),
      blur: 14,
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: isDark
            ? [
                backgroundColor.withValues(alpha: 0.15),
                backgroundColor.withValues(alpha: 0.05),
              ]
            : [
                backgroundColor.withValues(alpha: 0.70),
                backgroundColor.withValues(alpha: 0.40),
              ],
      ),
      border: Border.all(
        color: isDark 
            ? backgroundColor.withValues(alpha: 0.2)
            : backgroundColor.withValues(alpha: 0.6),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: iconColor.withValues(alpha: 0.2),
              shape: BoxShape.circle,
            ),
            child: Icon(icon, color: iconColor, size: 32),
          ),
          const SizedBox(width: 20),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                value,
                style: TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.bold,
                  color: isDark ? const Color(0xFFE6EDF3) : Colors.black,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                label,
                style: TextStyle(
                  fontSize: 14,
                  color: isDark ? const Color(0xFFA6B3BF) : const Color(0xFF6B7280),
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // SUMMARY CARDS 

  Widget _buildSummaryCards(PatientListState state) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final maleCount = state.patients
        .where((p) => normalizeGender(p.gender) == 'male')
        .length;
    final femaleCount = state.patients
        .where((p) => normalizeGender(p.gender) == 'female')
        .length;
    final otherCount = state.patients.length - maleCount - femaleCount;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          context.l10n.tr('phc.genderDistribution'),
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w600,
            color: isDark ? const Color(0xFFE6EDF3) : Colors.black,
          ),
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: _summaryCard(
                title: context.l10n.tr('patient.male'),
                count: maleCount,
                icon: Icons.male,
                color: const Color(0xFF3B82F6),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _summaryCard(
                title: context.l10n.tr('patient.female'),
                count: femaleCount,
                icon: Icons.female,
                color: const Color(0xFFF472B6),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _summaryCard(
                title: context.l10n.tr('phc.otherOrNotRecorded'),
                count: otherCount,
                icon: Icons.person_outline,
                color: const Color(0xFF8B5CF6),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildSkeletonContent() {
    final baseColor = AppColors.shimmerBase(context);
    final highlightColor = AppColors.shimmerHighlight(context);

    return Shimmer.fromColors(
      key: const ValueKey('phc-skeleton'),
      baseColor: baseColor,
      highlightColor: highlightColor,
      period: const Duration(milliseconds: 1100),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _skeletonBox(width: 130, height: 20, color: baseColor),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: baseColor,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Row(
              children: [
                _skeletonBox(width: 56, height: 56, color: baseColor, circular: true),
                const SizedBox(width: 20),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _skeletonBox(width: 64, height: 30, color: baseColor),
                    const SizedBox(height: 8),
                    _skeletonBox(width: 110, height: 14, color: baseColor),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 28),
          _skeletonBox(width: 170, height: 20, color: baseColor),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(child: _skeletonSummaryCard(baseColor)),
              const SizedBox(width: 12),
              Expanded(child: _skeletonSummaryCard(baseColor)),
              const SizedBox(width: 12),
              Expanded(child: _skeletonSummaryCard(baseColor)),
            ],
          ),
        ],
      ),
    );
  }

  Widget _skeletonSummaryCard(Color shimmerColor) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: shimmerColor,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        children: [
          _skeletonBox(width: 32, height: 32, color: shimmerColor, circular: true),
          const SizedBox(height: 10),
          _skeletonBox(width: 28, height: 22, color: shimmerColor),
          const SizedBox(height: 8),
          _skeletonBox(width: 54, height: 12, color: shimmerColor),
        ],
      ),
    );
  }

  Widget _skeletonBox({
    required double width,
    required double height,
    required Color color,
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

  Widget _summaryCard({
    required String title,
    required int count,
    required IconData icon,
    required Color color,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return GlassContainer(
      padding: const EdgeInsets.all(16),
      borderRadius: BorderRadius.circular(12),
      blur: 14,
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: isDark
            ? [
                color.withValues(alpha: 0.15),
                color.withValues(alpha: 0.05),
              ]
            : [
                color.withValues(alpha: 0.20),
                Colors.white.withValues(alpha: 0.40),
              ],
      ),
      border: Border.all(
        color: isDark 
            ? color.withValues(alpha: 0.2)
            : color.withValues(alpha: 0.4),
      ),
      child: Column(
        children: [
          Icon(icon, color: color, size: 32),
          const SizedBox(height: 8),
          Text(
            count.toString(),
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.bold,
              color: isDark ? const Color(0xFFE6EDF3) : Colors.black,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            title,
            style: TextStyle(
              fontSize: 12,
              color: isDark ? const Color(0xFFA6B3BF) : const Color(0xFF6B7280),
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}
