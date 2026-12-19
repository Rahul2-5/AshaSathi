import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:frontend/constants/app_colors.dart';
import 'package:frontend/localization/app_localizations.dart';
import 'package:frontend/providers/login_provider.dart';
import 'package:frontend/providers/task_provider.dart';
import 'package:frontend/task/add_task_page.dart';
import 'package:frontend/widgets/centered_button_label.dart';

import 'task_card.dart';

enum _Queue { all, open, done }

/// View-only filters. Editing a task never rewrites the filtered list itself.
class TaskWorkspaceSliver extends ConsumerStatefulWidget {
  const TaskWorkspaceSliver({super.key});

  @override
  ConsumerState<TaskWorkspaceSliver> createState() => _TaskWorkspaceState();
}

class _TaskWorkspaceState extends ConsumerState<TaskWorkspaceSliver> {
  _Queue _queue = _Queue.all;

  Future<void> _retry() async {
    try {
      final token = await ref.read(loginProvider.notifier).getValidToken();
      if (mounted && token != null && token.isNotEmpty) {
        await ref.read(taskListProvider.notifier).loadTasks(token);
      }
    } catch (_) {
      // Keep the existing list and retry notice in place.
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final state = ref.watch(taskListProvider);
    final all = state.tasks;
    final done = all.where((task) => task.isCompleted).length;
    final displayed = switch (_queue) {
      _Queue.all => all,
      _Queue.open => all.where((task) => task.isOpen).toList(),
      _Queue.done => all.where((task) => task.isCompleted).toList(),
    };
    final accent = Theme.of(context).colorScheme.primary;
    final counts = {
      _Queue.all: all.length,
      _Queue.open: all.where((task) => task.isOpen).length,
      _Queue.done: done,
    };
    final labels = {
      _Queue.all: 'task.queueAll',
      _Queue.open: 'task.queueOpen',
      _Queue.done: 'task.done',
    };

    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Semantics(
                      header: true,
                      child: Text(
                        l10n.tr('home.dailyTasks'),
                        style: TextStyle(
                          fontSize: 23,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -.4,
                          color: AppColors.textPrimary(context),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: MediaQuery.sizeOf(context).width * .45,
                    ),
                    child: FilledButton(
                      key: const Key('dashboard-add-task'),
                      onPressed: () => Navigator.of(context).push<bool>(
                        MaterialPageRoute(builder: (_) => const AddTaskPage()),
                      ),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(48, 48),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                      ),
                      child: CenteredButtonLabel(
                        label: l10n.tr('task.addShort'),
                        leading: const Icon(Icons.add_rounded, size: 19),
                        spacing: 5,
                      ),
                    ),
                  ),
                ],
              ),
              if (all.isNotEmpty) ...[
                const SizedBox(height: 10),
                _TaskProgress(done: done, total: all.length),
              ],
              if (all.isNotEmpty || _queue != _Queue.all)
                Padding(
                  padding: const EdgeInsets.only(top: 8, bottom: 6),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 2,
                    children: [
                      for (final queue in _Queue.values)
                        ChoiceChip(
                          key: ValueKey('filter-${queue.name}'),
                          label: Text(
                            '${l10n.tr(labels[queue]!)} · ${counts[queue]}',
                            textAlign: TextAlign.center,
                          ),
                          selected: _queue == queue,
                          onSelected: (_) => setState(() => _queue = queue),
                          backgroundColor: AppColors.surface(context),
                          side: BorderSide(
                            color: _queue == queue
                                ? accent
                                : AppColors.border(context),
                          ),
                        ),
                    ],
                  ),
                ),
              const SizedBox(height: 8),
              if (state.loading) const LinearProgressIndicator(minHeight: 2),
              if (state.error != null && !state.loading)
                _WorkspaceNotice(
                  icon: Icons.cloud_off_rounded,
                  message: l10n.tr('task.loadFailed'),
                  action: TextButton(
                    onPressed: _retry,
                    child: Text(l10n.tr('common.retry')),
                  ),
                ),
              if (displayed.isEmpty && !state.loading && state.error == null)
                _WorkspaceNotice(
                  icon: _queue == _Queue.done
                      ? Icons.checklist_rounded
                      : Icons.event_note_rounded,
                  message: l10n.tr(
                    all.isEmpty ? 'home.noTasksToday' : 'task.noFilteredTasks',
                  ),
                  action: all.isEmpty
                      ? null
                      : TextButton(
                          onPressed: () => setState(() => _queue = _Queue.all),
                          child: Text(l10n.tr('task.showAll')),
                        ),
                ),
            ],
          ),
        ),
        TaskListSliver(tasks: displayed),
      ],
    );
  }
}

class _TaskProgress extends StatelessWidget {
  const _TaskProgress({required this.done, required this.total});

  final int done;
  final int total;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final progress = done / total;
    final label = context.l10n.tr(
      'task.progress',
      args: {'done': '$done', 'total': '$total'},
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              color: AppColors.textSecondary(context),
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 7),
          ExcludeSemantics(
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: progress, end: progress),
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 180),
              curve: Curves.easeOut,
              builder: (_, value, _) => LinearProgressIndicator(
                value: value,
                minHeight: 5,
                borderRadius: BorderRadius.circular(10),
                backgroundColor: accent.withValues(alpha: .14),
                color: accent,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _WorkspaceNotice extends StatelessWidget {
  const _WorkspaceNotice({
    required this.icon,
    required this.message,
    this.action,
  });
  final IconData icon;
  final String message;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(bottom: 8),
    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
    decoration: BoxDecoration(
      color: AppColors.surface(context),
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: AppColors.border(context)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Icon(icon, color: Theme.of(context).colorScheme.primary),
        const SizedBox(height: 8),
        Semantics(
          liveRegion: true,
          child: Text(message, textAlign: TextAlign.center),
        ),
        if (action != null) Center(child: action!),
      ],
    ),
  );
}
