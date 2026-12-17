import 'package:flutter/material.dart';
import 'package:frontend/localization/app_localizations.dart';

/// Missing and future/unrecognized statuses are never displayed as normal.
const unassessedLabStatus = 'UNASSESSED';

/// Read actual result rows only; no missing array creates a phantom finding.
List<Map<String, dynamic>> wireLabRows(Object? value) =>
    value is List ? value.whereType<Map<String, dynamic>>().toList() : const [];

String labStatusFromWire(Object? value) => switch (value) {
  'NORMAL' || 'LOW' || 'HIGH' || 'CRITICAL' => value as String,
  _ => unassessedLabStatus,
};

class LabReviewNotice extends StatelessWidget {
  const LabReviewNotice({super.key, this.count});

  final int? count;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.help_outline_rounded,
                color: colors.onSurfaceVariant,
                size: 18,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (count != null) ...[
                      Text(
                        context.l10n.tr(
                          'lab.reviewCount',
                          args: {'count': '$count'},
                        ),
                        style: TextStyle(
                          color: colors.onSurfaceVariant,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 4),
                    ],
                    Text(
                      context.l10n.tr('lab.reviewNotice'),
                      style: TextStyle(color: colors.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class LabResultCard extends StatelessWidget {
  const LabResultCard({
    super.key,
    required this.testName,
    required this.value,
    required this.unit,
    required this.referenceRange,
    required this.severity,
  });

  final String testName;
  final String value;
  final String unit;
  final String referenceRange;
  final Object? severity;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final status = labStatusFromWire(severity);
    final review = status == unassessedLabStatus;
    final (color, icon) = switch (status) {
      'CRITICAL' => (colors.error, Icons.warning_rounded),
      'HIGH' => (colors.error, Icons.arrow_upward_rounded),
      'LOW' => (colors.tertiary, Icons.arrow_downward_rounded),
      'NORMAL' => (colors.primary, Icons.check_rounded),
      _ => (colors.onSurfaceVariant, Icons.help_outline_rounded),
    };

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.4)),
        color: review
            ? colors.surfaceContainerHighest
            : color.withValues(alpha: 0.06),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(testName, style: const TextStyle(fontWeight: FontWeight.w700)),
          if (referenceRange.isNotEmpty)
            Text(
              context.l10n.tr(
                'lab.reportedRange',
                args: {'range': referenceRange},
              ),
            ),
          const SizedBox(height: 5),
          Wrap(
            spacing: 12,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (value.trim().isNotEmpty)
                Text(
                  '$value $unit'.trim(),
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, color: color, size: 15),
                  const SizedBox(width: 5),
                  Flexible(
                    child: Text(
                      review ? context.l10n.tr('lab.unassessed') : status,
                      style: TextStyle(
                        color: color,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}
