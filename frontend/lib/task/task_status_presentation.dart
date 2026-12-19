import 'package:flutter/material.dart';
import 'package:frontend/localization/app_localizations.dart';
import 'task_model.dart';

extension TaskStatusPresentation on TaskStatus {
  String label(BuildContext context) => context.l10n.tr(switch (this) {
    TaskStatus.unknown => 'task.unknownStatus',
    TaskStatus.urgent => 'task.urgent',
    TaskStatus.pending => 'task.pending',
    TaskStatus.inProgress => 'task.inProgress',
    TaskStatus.completed => 'task.done',
  });
  IconData get icon => switch (this) {
    TaskStatus.unknown => Icons.help_outline_rounded,
    TaskStatus.urgent => Icons.priority_high_rounded,
    TaskStatus.pending => Icons.schedule_rounded,
    TaskStatus.inProgress => Icons.timelapse_rounded,
    TaskStatus.completed => Icons.check_rounded,
  };
  Color color(ColorScheme scheme) => switch (this) {
    TaskStatus.unknown => scheme.onSurfaceVariant,
    TaskStatus.urgent => scheme.error,
    TaskStatus.pending => scheme.onSurfaceVariant,
    TaskStatus.inProgress =>
      scheme.brightness == Brightness.dark
          ? const Color(0xFFFFCE80)
          : const Color(0xFF854609),
    TaskStatus.completed => scheme.primary,
  };
}
