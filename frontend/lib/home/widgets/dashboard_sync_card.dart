import 'package:flutter/material.dart';
import 'package:frontend/constants/app_colors.dart';
import 'package:frontend/localization/app_localizations.dart';
import 'package:frontend/offline/patient_sync_service.dart';
import 'package:frontend/widgets/centered_button_label.dart';
import 'package:frontend/widgets/glass_widgets.dart';

/// Shows the patient queue without surfacing patient values or transport errors.
class DashboardSyncCard extends StatelessWidget {
  const DashboardSyncCard({
    super.key,
    required this.snapshot,
    required this.online,
    required this.onRetry,
    required this.onReview,
    required this.onReset,
  });

  final PatientSyncStatusSnapshot snapshot;
  final bool online;
  final VoidCallback onRetry;
  final VoidCallback onReview;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colors = Theme.of(context).colorScheme;
    final pending = snapshot.totalQueueCount;
    final retries = snapshot.retryQueueCount;
    final conflicts = snapshot.conflictCount;
    final busy = snapshot.isSyncing;
    final hasQueue = pending > 0 || retries > 0;
    final hasConflict = conflicts > 0;
    final tone = hasConflict ? colors.error : colors.primary;
    final status = busy
        ? 'sync.syncingNow'
        : hasConflict
        ? 'sync.dashboardReview'
        : hasQueue && !online
        ? 'sync.dashboardOffline'
        : hasQueue
        ? 'sync.dashboardWaiting'
        : 'sync.dashboardClear';
    final icon = busy
        ? Icons.sync_rounded
        : hasConflict
        ? Icons.warning_amber_rounded
        : hasQueue && !online
        ? Icons.cloud_off_rounded
        : hasQueue
        ? Icons.schedule_rounded
        : Icons.cloud_done_outlined;

    final time = snapshot.lastSuccessAtMillis;
    String? previousSync;
    if (time != null) {
      final local = DateTime.fromMillisecondsSinceEpoch(time);
      final material = MaterialLocalizations.of(context);
      final date = material.formatShortDate(local);
      final hours = material.formatTimeOfDay(
        TimeOfDay.fromDateTime(local),
        alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
      );
      previousSync = l10n.tr(
        'sync.dashboardLast',
        args: {'time': '$date $hours'},
      );
    }

    return GlassContainer(
      key: const Key('dashboard-patient-sync'),
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: tone.withValues(alpha: .25)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: tone.withValues(alpha: .12),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: busy && !MediaQuery.disableAnimationsOf(context)
                    ? SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(
                          color: tone,
                          strokeWidth: 2,
                        ),
                      )
                    : Icon(icon, color: tone, size: 21),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l10n.tr('sync.dashboardTitle'),
                      style: TextStyle(
                        color: AppColors.textPrimary(context),
                        fontWeight: FontWeight.w800,
                        fontSize: 15,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        l10n.tr(status),
                        style: TextStyle(
                          color: AppColors.textSecondary(context),
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (hasQueue || hasConflict)
                PopupMenuButton<void>(
                  enabled: !busy,
                  padding: EdgeInsets.zero,
                  itemBuilder: (context) => [
                    PopupMenuItem(
                      onTap: onReset,
                      child: Text(l10n.tr('sync.clearDevice')),
                    ),
                  ],
                ),
            ],
          ),
          if (hasQueue || hasConflict) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                if (pending > 0)
                  _StatusCount(
                    label: l10n.tr(
                      'sync.dashboardPendingCount',
                      args: {'n': '$pending'},
                    ),
                    color: colors.primary,
                  ),
                if (retries > 0)
                  _StatusCount(
                    label: l10n.tr(
                      'sync.dashboardRetryCount',
                      args: {'n': '$retries'},
                    ),
                    color: colors.tertiary,
                  ),
                if (hasConflict)
                  _StatusCount(
                    label: l10n.tr(
                      'sync.dashboardReviewCount',
                      args: {'n': '$conflicts'},
                    ),
                    color: colors.error,
                  ),
              ],
            ),
          ],
          if (previousSync != null) ...[
            const SizedBox(height: 10),
            Text(
              previousSync,
              style: TextStyle(
                color: AppColors.textSecondary(context),
                fontSize: 12,
              ),
            ),
          ],
          if (hasConflict || (hasQueue && online)) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                if (hasConflict)
                  FilledButton(
                    key: const Key('dashboard-review-sync'),
                    onPressed: busy ? null : onReview,
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(48, 48),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 8,
                      ),
                    ),
                    child: CenteredButtonLabel(
                      label: l10n.tr('sync.resolveConflicts'),
                      leading: const Icon(Icons.rule_rounded, size: 18),
                    ),
                  ),
                if (hasQueue && online)
                  OutlinedButton(
                    key: const Key('dashboard-retry-sync'),
                    onPressed: busy ? null : onRetry,
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(48, 48),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 8,
                      ),
                    ),
                    child: CenteredButtonLabel(
                      label: l10n.tr('sync.retryNow'),
                      leading: const Icon(Icons.refresh_rounded, size: 18),
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _StatusCount extends StatelessWidget {
  const _StatusCount({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        color: color.withValues(alpha: .10),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        child: Text(
          label,
          style: TextStyle(
            color: color,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}
