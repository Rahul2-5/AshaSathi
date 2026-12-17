import 'package:flutter/material.dart';

import '../localization/app_localizations.dart';
import 'patient_model.dart';

/// Match the existing detail view's display names for known form keys.
/// Unknown server labels remain verbatim rather than disappearing.
List<String> recordConditions(BuildContext context, Patient patient) {
  final l10n = context.l10n;
  return [
    for (final key in patient.activeDiseaseLabels)
      switch (key) {
        'bp' => l10n.tr('patient.condition.hypertension'),
        'diabetes' ||
        'heartDisease' ||
        'asthma' ||
        'thyroid' ||
        'arthritis' ||
        'kidney' ||
        'liver' ||
        'cancer' ||
        'elephantiasis' => l10n.tr('patient.condition.$key'),
        _ => key,
      },
  ];
}

class ConditionLabels extends StatelessWidget {
  const ConditionLabels({super.key, required this.labels, this.limit});

  final List<String> labels;
  final int? limit;

  @override
  Widget build(BuildContext context) {
    final count = limit ?? labels.length;
    final colors = Theme.of(context).colorScheme;
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final label in labels.take(count))
          DecoratedBox(
            decoration: BoxDecoration(
              color: colors.secondaryContainer,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
              child: Text(
                label,
                style: TextStyle(
                  color: colors.onSecondaryContainer,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        if (labels.length > count)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Text(
              '+${labels.length - count}',
              style: TextStyle(color: colors.onSurfaceVariant, fontSize: 13),
            ),
          ),
      ],
    );
  }
}
