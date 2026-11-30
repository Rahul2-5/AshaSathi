import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:frontend/localization/app_localizations.dart';

/// User-facing feedback helpers.
///
/// Errors never leak raw exception text ("SocketException: Failed host
/// lookup…") to the user — they are mapped to short localized messages, with
/// an optional Retry action. Success and error are distinguished by icon as
/// well as color so the difference doesn't rely on color alone.
class AppSnackbar {
  AppSnackbar._();

  static void success(BuildContext context, String message) {
    final scheme = Theme.of(context).colorScheme;
    _show(
      context,
      message: message,
      icon: Icons.check_circle_rounded,
      background: scheme.inverseSurface,
      foreground: scheme.onInverseSurface,
    );
  }

  static void error(
    BuildContext context, {
    required String message,
    Object? cause,
    VoidCallback? onRetry,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final l10n = context.l10n;
    _show(
      context,
      message: cause != null ? friendlyError(context, cause, action: message) : message,
      icon: Icons.error_outline_rounded,
      background: scheme.errorContainer,
      foreground: scheme.onErrorContainer,
      action: onRetry == null
          ? null
          : SnackBarAction(
              label: l10n.tr('common.retry'),
              textColor: scheme.onErrorContainer,
              onPressed: onRetry,
            ),
    );
  }

  /// Maps an exception to a short human message. [action] is the localized
  /// description of what failed (e.g. "Could not save the record").
  static String friendlyError(
    BuildContext context,
    Object cause, {
    String? action,
  }) {
    final l10n = context.l10n;
    final String reason;
    if (cause is SocketException || cause is TimeoutException) {
      reason = l10n.tr('error.offline');
    } else if (cause is HttpException || cause is FormatException) {
      reason = l10n.tr('error.server');
    } else {
      reason = l10n.tr('error.generic');
    }
    if (action == null || action.isEmpty) return reason;
    return '$action — $reason';
  }

  static void _show(
    BuildContext context, {
    required String message,
    required IconData icon,
    required Color background,
    required Color foreground,
    SnackBarAction? action,
  }) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          backgroundColor: background,
          duration: const Duration(seconds: 4),
          action: action,
          content: Row(
            children: [
              Icon(icon, color: foreground, size: 20),
              const SizedBox(width: 10),
              Expanded(
                child: Text(message, style: TextStyle(color: foreground)),
              ),
            ],
          ),
        ),
      );
  }
}
