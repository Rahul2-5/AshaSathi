import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:frontend/constants/app_colors.dart';
import 'package:frontend/localization/app_localizations.dart';

import '../../providers/login_provider.dart';
import '../../task/add_task_page.dart';
import '../../providers/task_provider.dart';
import '../../task/task_model.dart';
import '../../task/task_status_presentation.dart';

/// Only build the visible task rows. Newly mounted rows paint immediately,
/// including when a fast scroll recycles items that were previously off-screen.
class TaskListSliver extends StatelessWidget {
  const TaskListSliver({super.key, required this.tasks});
  final List<TaskModel> tasks;

  @override
  Widget build(BuildContext context) => SliverList.builder(
    itemCount: tasks.length,
    itemBuilder: (_, index) => Padding(
      key: ValueKey(tasks[index].uuid),
      padding: const EdgeInsets.only(bottom: 12),
      child: TaskCard(task: tasks[index]),
    ),
  );
}

class TaskCard extends ConsumerWidget {
  final TaskModel task;

  const TaskCard({super.key, required this.task});

  (Color, IconData) _statusStyle(BuildContext context) =>
      (task.status.color(Theme.of(context).colorScheme), task.status.icon);

  String _statusLabel(BuildContext context) => task.status.label(context);

  void _showLoadingDialog(BuildContext context) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 50),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
          decoration: BoxDecoration(
            color: AppColors.surface(context),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppColors.border(context)),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.16),
                blurRadius: 20,
                offset: const Offset(0, 10),
              ),
            ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2.2),
              ),
              const SizedBox(width: 12),
              Text(
                'Processing...',
                style: TextStyle(
                  color: AppColors.textPrimary(context),
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _hideLoadingDialog(BuildContext context) {
    if (!context.mounted) return;
    Navigator.of(context, rootNavigator: true).pop();
  }

  Future<void> _showTaskDetailsDialog(BuildContext context) async {
    final (statusColor, statusIcon) = _statusStyle(context);
    final surfaceColor = AppColors.surface(context);
    final sectionColor = AppColors.surfaceMuted(context);
    final primaryText = AppColors.textPrimary(context);
    final secondaryText = AppColors.textSecondary(context);

    await showDialog<void>(
      context: context,
      builder: (_) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 10),
          decoration: BoxDecoration(
            color: surfaceColor,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: AppColors.border(context)),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.18),
                blurRadius: 24,
                offset: const Offset(0, 12),
              ),
            ],
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  spacing: 10,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      context.l10n.tr('task.taskTitle'),
                      style: TextStyle(
                        color: primaryText,
                        fontWeight: FontWeight.w800,
                        fontSize: 18,
                      ),
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(statusIcon, color: statusColor, size: 16),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            _statusLabel(context),
                            style: TextStyle(
                              color: statusColor,
                              fontWeight: FontWeight.w700,
                              fontSize: 13,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: sectionColor,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    task.title.trim().isEmpty
                        ? context.l10n.tr('task.untitled')
                        : task.title,
                    style: TextStyle(
                      color: primaryText,
                      fontWeight: FontWeight.w700,
                      fontSize: 16,
                    ),
                  ),
                ),
                if (task.needsSyncReview) ...[
                  const SizedBox(height: 8),
                  Text(
                    context.l10n.tr('task.syncReview'),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                Text(
                  context.l10n.tr('task.taskDescription'),
                  style: TextStyle(
                    color: secondaryText,
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                  ),
                ),
                const SizedBox(height: 6),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: sectionColor,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    task.description.trim().isEmpty ? '-' : task.description,
                    style: TextStyle(
                      color: primaryText,
                      height: 1.35,
                      fontSize: 14,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded, size: 18),
                    label: Text(context.l10n.tr('common.cancel')),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<bool?> _showDeleteConfirmDialog(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final surfaceColor = AppColors.surface(context);
    final sectionColor = isDark
        ? const Color(0xFF2A1F27)
        : const Color(0xFFFFF2F4);
    final primaryText = AppColors.textPrimary(context);
    final secondaryText = isDark
        ? const Color(0xFFB8A8AE)
        : const Color(0xFF6E5D63);

    return showDialog<bool>(
      context: context,
      builder: (_) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 10),
          decoration: BoxDecoration(
            color: surfaceColor,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: isDark ? const Color(0xFF3A2B33) : const Color(0xFFF2D8DE),
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.18),
                blurRadius: 24,
                offset: const Offset(0, 12),
              ),
            ],
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFE3E8),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(
                        Icons.delete_outline,
                        color: Color(0xFFD64242),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        context.l10n.tr('task.deleteTask'),
                        style: TextStyle(
                          color: primaryText,
                          fontWeight: FontWeight.w800,
                          fontSize: 20,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: sectionColor,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        task.title.trim().isEmpty
                            ? context.l10n.tr('task.untitled')
                            : task.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: primaryText,
                          fontWeight: FontWeight.w700,
                          fontSize: 15,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        context.l10n.tr('task.deleteTaskConfirm'),
                        style: TextStyle(color: secondaryText, height: 1.3),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 8,
                  children: [
                    TextButton.icon(
                      onPressed: () => Navigator.pop(context, false),
                      icon: const Icon(Icons.close_rounded, size: 18),
                      label: Text(context.l10n.tr('common.cancel')),
                    ),
                    ElevatedButton.icon(
                      onPressed: () => Navigator.pop(context, true),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFFD64242),
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      icon: const Icon(Icons.delete_forever_outlined, size: 18),
                      label: Text(context.l10n.tr('common.delete')),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _showStyledSnackBar(
    BuildContext context, {
    required String message,
    required Color accent,
    required IconData icon,
  }) {
    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        elevation: 0,
        margin: const EdgeInsets.fromLTRB(14, 0, 14, 14),
        backgroundColor: Colors.transparent,
        content: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: AppColors.surface(context),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: accent.withValues(alpha: 0.35)),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.10),
                blurRadius: 12,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: Row(
            children: [
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(icon, color: accent, size: 16),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  message,
                  style: TextStyle(
                    color: AppColors.textPrimary(context),
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDeleteBackground(BuildContext context) {
    return Container(
      alignment: Alignment.centerRight,
      padding: const EdgeInsets.only(right: 20),
      decoration: BoxDecoration(
        color: const Color(0xFFD64242).withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: const Color(0xFFD64242).withValues(alpha: 0.30),
        ),
      ),
      child: const Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          Icon(Icons.delete_outline, color: Color(0xFFD64242), size: 22),
          SizedBox(width: 6),
          Text(
            'Delete',
            style: TextStyle(
              color: Color(0xFFD64242),
              fontWeight: FontWeight.w700,
              fontSize: 13,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final (statusColor, icon) = _statusStyle(context);
    return Dismissible(
      key: Key('task-${task.uuid}'),
      direction: DismissDirection.endToStart,
      background: _buildDeleteBackground(context),
      confirmDismiss: (direction) async {
        final confirm = await _showDeleteConfirmDialog(context);
        if (!context.mounted || confirm != true) return false;

        final token = await ref.read(loginProvider.notifier).getValidToken();
        if (!context.mounted || token == null || token.isEmpty) return false;

        if (context.mounted) {
          _showStyledSnackBar(
            context,
            message: 'Deleting...',
            accent: const Color(0xFFDD8A2A),
            icon: Icons.delete_outline,
          );
        }

        ref
            .read(taskListProvider.notifier)
            .deleteTaskWithUuid(task.id ?? -1, task.uuid, token)
            .then((deleted) {
              if (!context.mounted) return;
              if (deleted) {
                _showStyledSnackBar(
                  context,
                  message: context.l10n.tr('task.deletedSuccessfully'),
                  accent: const Color(0xFFD64242),
                  icon: Icons.delete_outline,
                );
              } else {
                _showStyledSnackBar(
                  context,
                  message: context.l10n.tr('task.markedDeletion'),
                  accent: const Color(0xFFDD8A2A),
                  icon: Icons.cloud_off_outlined,
                );
              }
            })
            .catchError((e) {
              if (!context.mounted) return;
              _showStyledSnackBar(
                context,
                message: context.l10n.tr(
                  'task.errorDeleting',
                  args: {'error': e.toString()},
                ),
                accent: const Color(0xFFD64242),
                icon: Icons.error_outline,
              );
            });

        return true;
      },
      onDismissed: (_) {},
      child: Material(
        color: AppColors.surface(context),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: AppColors.border(context)),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () => _showTaskDetailsDialog(context),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 4, 6, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: DecoratedBox(
                          decoration: ShapeDecoration(
                            color: statusColor.withValues(alpha: .09),
                            shape: const StadiumBorder(),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              vertical: 5,
                              horizontal: 10,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(icon, size: 15, color: statusColor),
                                const SizedBox(width: 5),
                                Flexible(
                                  child: Text(
                                    _statusLabel(context),
                                    style: TextStyle(
                                      fontWeight: FontWeight.w700,
                                      fontSize: 12,
                                      color: statusColor,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    IconButton(
                      icon: Icon(
                        Icons.edit_outlined,
                        color: scheme.primary,
                        size: 21,
                      ),
                      onPressed: () async {
                        await Navigator.of(context).push<bool>(
                          MaterialPageRoute(
                            builder: (_) => AddTaskPage(initialTask: task),
                          ),
                        );
                      },
                      tooltip: context.l10n.tr('task.editTask'),
                    ),
                    IconButton(
                      icon: Icon(
                        Icons.delete_outline_rounded,
                        color: scheme.error,
                        size: 20,
                      ),
                      tooltip: context.l10n.tr('task.deleteTask'),
                      constraints: const BoxConstraints(
                        minWidth: 48,
                        minHeight: 48,
                      ),
                      padding: const EdgeInsets.all(10),
                      onPressed: () async {
                        final confirm = await _showDeleteConfirmDialog(context);

                        if (!context.mounted) return;

                        if (confirm == true) {
                          final token = await ref
                              .read(loginProvider.notifier)
                              .getValidToken();
                          if (token == null || token.isEmpty) return;
                          if (!context.mounted) return;
                          _showLoadingDialog(context);

                          // Fire deletion in background so UI is not blocked by network latency.
                          final deleteFuture = ref
                              .read(taskListProvider.notifier)
                              .deleteTaskWithUuid(
                                task.id ?? -1,
                                task.uuid,
                                token,
                              );

                          // Immediately hide the modal so user can continue interacting.
                          if (context.mounted) _hideLoadingDialog(context);

                          // Give immediate feedback that deletion started.
                          if (context.mounted) {
                            _showStyledSnackBar(
                              context,
                              message: 'Deleting...',
                              accent: const Color(0xFFDD8A2A),
                              icon: Icons.delete_outline,
                            );
                          }

                          // When the background delete completes, show final status.
                          deleteFuture
                              .then((deleted) {
                                if (!context.mounted) return;
                                if (deleted) {
                                  _showStyledSnackBar(
                                    context,
                                    message: context.l10n.tr(
                                      'task.deletedSuccessfully',
                                    ),
                                    accent: const Color(0xFFD64242),
                                    icon: Icons.delete_outline,
                                  );
                                } else {
                                  _showStyledSnackBar(
                                    context,
                                    message: context.l10n.tr(
                                      'task.markedDeletion',
                                    ),
                                    accent: const Color(0xFFDD8A2A),
                                    icon: Icons.cloud_off_outlined,
                                  );
                                }
                              })
                              .catchError((e) {
                                if (!context.mounted) return;
                                _showStyledSnackBar(
                                  context,
                                  message: context.l10n.tr(
                                    'task.errorDeleting',
                                    args: {'error': e.toString()},
                                  ),
                                  accent: const Color(0xFFD64242),
                                  icon: Icons.error_outline,
                                );
                              });
                        }
                      },
                    ),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Text(
                    task.title.trim().isEmpty
                        ? context.l10n.tr('task.untitled')
                        : task.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 16,
                      color: scheme.onSurface,
                    ),
                  ),
                ),
                if (task.needsSyncReview) ...[
                  const SizedBox(height: 4),
                  Text(
                    context.l10n.tr('task.syncReview'),
                    style: TextStyle(color: scheme.error, fontSize: 13),
                  ),
                ],
                if (task.description.trim().isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: Text(
                      task.description,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
