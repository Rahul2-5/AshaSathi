import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:frontend/constants/app_colors.dart';
import 'package:frontend/localization/app_localizations.dart';
import 'package:frontend/providers/login_provider.dart';
import 'package:frontend/providers/task_provider.dart';
import 'package:uuid/uuid.dart';

import 'task_model.dart';
import 'task_status_presentation.dart';

class AddTaskPage extends ConsumerStatefulWidget {
  const AddTaskPage({super.key, this.initialTask});
  final TaskModel? initialTask;
  @override
  ConsumerState<AddTaskPage> createState() => _AddTaskPageState();
}

class _AddTaskPageState extends ConsumerState<AddTaskPage> {
  final _form = GlobalKey<FormState>();
  final _titleFocus = FocusNode();
  final _title = TextEditingController();
  final _description = TextEditingController();
  late final String _uuid;
  late TaskStatus _status;
  bool _saving = false;
  bool _askingToDiscard = false;
  bool _wasDirty = false;
  String? _errorKey;

  bool get _editing => widget.initialTask != null;
  bool get _dirty =>
      _title.text != (widget.initialTask?.title ?? '') ||
      _description.text != (widget.initialTask?.description ?? '') ||
      _status != (widget.initialTask?.status ?? TaskStatus.pending);

  @override
  void initState() {
    super.initState();
    final original = widget.initialTask;
    _uuid = original?.uuid ?? const Uuid().v4();
    _status = original?.status ?? TaskStatus.pending;
    _title.text = original?.title ?? '';
    _description.text = original?.description ?? '';
    _title.addListener(_draftChanged);
    _description.addListener(_draftChanged);
  }

  void _draftChanged() {
    if (_dirty != _wasDirty || _errorKey != null) {
      setState(() {
        _wasDirty = _dirty;
        _errorKey = null;
      });
    }
  }

  @override
  void dispose() {
    _titleFocus.dispose();
    _title.dispose();
    _description.dispose();
    super.dispose();
  }

  Future<void> _discardIfNeeded(bool didPop) async {
    if (didPop || _saving || !_dirty || _askingToDiscard) return;
    _askingToDiscard = true;
    FocusScope.of(context).unfocus();
    final answer = await showDialog<bool>(
      context: context,
      builder: (dialog) {
        final l10n = dialog.l10n;
        return AlertDialog(
          scrollable: true,
          title: Text(l10n.tr('task.discardTitle')),
          content: Text(l10n.tr('task.discardBody')),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialog).pop(false),
              child: Text(l10n.tr('task.keepEditing')),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialog).pop(true),
              child: Text(l10n.tr('task.discard')),
            ),
          ],
        );
      },
    );
    _askingToDiscard = false;
    if (mounted && answer == true) Navigator.of(context).pop();
  }

  Future<void> _save() async {
    if (_saving) return;
    if (!_form.currentState!.validate()) {
      _titleFocus.requestFocus();
      return;
    }
    if (_status == TaskStatus.unknown) {
      setState(() => _errorKey = 'task.chooseStatus');
      return;
    }
    final task = TaskModel(
      createdDate: widget.initialTask?.createdDate,
      id: widget.initialTask?.id,
      uuid: _uuid,
      title: _title.text.trim(),
      description: _description.text.trim(),
      status: _status,
    );
    FocusScope.of(context).unfocus();
    // Lock before the first await, including an asynchronous token read.
    setState(() {
      _saving = true;
      _errorKey = null;
    });
    try {
      final token = await ref.read(loginProvider.notifier).getValidToken();
      if (!mounted) return;
      if (token == null || token.isEmpty) {
        setState(() => _errorKey = 'task.sessionRequired');
        return;
      }
      final tasks = ref.read(taskListProvider.notifier);
      if (_editing) {
        await tasks.updateTask(task, token);
      } else {
        await tasks.addTask(task, token);
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            context.l10n.tr(
              _editing ? 'task.updatedSuccessfully' : 'task.addedSuccessfully',
            ),
          ),
        ),
      );
      Navigator.of(context).pop(true);
    } catch (_) {
      if (mounted) setState(() => _errorKey = 'task.saveFailed');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final background = theme.brightness == Brightness.dark
        ? AppColors.darkBg1
        : AppColors.lightBg1;
    final button = FilledButton.icon(
      key: const Key('save-task'),
      onPressed: _saving ? null : _save,
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 52),
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
      ),
      icon: _saving && !MediaQuery.disableAnimationsOf(context)
          ? const SizedBox.square(
              dimension: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.check_rounded),
      label: Text(
        l10n.tr(
          _saving
              ? 'task.saving'
              : _editing
              ? 'task.updateTask'
              : 'task.saveTask',
        ),
        textAlign: TextAlign.center,
      ),
    );
    return PopScope<bool>(
      canPop: !_saving && !_dirty,
      onPopInvokedWithResult: (popped, _) => _discardIfNeeded(popped),
      child: Scaffold(
        backgroundColor: background,
        appBar: AppBar(
          backgroundColor: background,
          scrolledUnderElevation: 0,
          centerTitle: false,
          leading: BackButton(
            onPressed: () {
              if (_saving) return;
              if (_dirty) {
                _discardIfNeeded(false);
              } else {
                Navigator.maybePop(context);
              }
            },
          ),
          title: Text(
            l10n.tr(_editing ? 'task.editTask' : 'task.addNewTask'),
            style: const TextStyle(fontWeight: FontWeight.w800),
          ),
        ),
        body: SafeArea(
          top: false,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 580),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final dock =
                      MediaQuery.viewInsetsOf(context).bottom == 0 &&
                      constraints.maxHeight >= 400;
                  final inset = constraints.maxWidth < 360 ? 12.0 : 18.0;
                  return Column(
                    children: [
                      Expanded(
                        child: SingleChildScrollView(
                          keyboardDismissBehavior:
                              ScrollViewKeyboardDismissBehavior.onDrag,
                          padding: EdgeInsets.fromLTRB(inset, 10, inset, 20),
                          child: Form(
                            key: _form,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                _Panel(
                                  icon: Icons.edit_calendar_outlined,
                                  title: l10n.tr('task.details'),
                                  child: Column(
                                    children: [
                                      TextFormField(
                                        key: const Key('task-title'),
                                        controller: _title,
                                        focusNode: _titleFocus,
                                        enabled: !_saving,
                                        textInputAction: TextInputAction.next,
                                        textCapitalization:
                                            TextCapitalization.sentences,
                                        autovalidateMode:
                                            AutovalidateMode.onUserInteraction,
                                        validator: (value) =>
                                            value == null ||
                                                value.trim().isEmpty
                                            ? l10n.tr('task.pleaseEnterTitle')
                                            : null,
                                        decoration: _field(
                                          context,
                                          l10n.tr('task.taskTitle'),
                                          l10n.tr('task.taskTitleHint'),
                                        ),
                                      ),
                                      const SizedBox(height: 14),
                                      TextFormField(
                                        key: const Key('task-notes'),
                                        controller: _description,
                                        enabled: !_saving,
                                        minLines: 2,
                                        maxLines: 5,
                                        textCapitalization:
                                            TextCapitalization.sentences,
                                        decoration: _field(
                                          context,
                                          l10n.tr('task.optionalNotes'),
                                          l10n.tr('task.taskDescriptionHint'),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 12),
                                _Panel(
                                  icon: Icons.flag_outlined,
                                  title: l10n.tr('task.status'),
                                  child: Wrap(
                                    spacing: 8,
                                    runSpacing: 4,
                                    children: [
                                      for (final status in [
                                        TaskStatus.pending,
                                        TaskStatus.inProgress,
                                        TaskStatus.urgent,
                                        TaskStatus.completed,
                                      ])
                                        ChoiceChip(
                                          key: ValueKey(status),
                                          avatar: _status == status
                                              ? null
                                              : Icon(
                                                  status.icon,
                                                  color: status.color(colors),
                                                  size: 16,
                                                ),
                                          label: Text(status.label(context)),
                                          selected: _status == status,
                                          onSelected: _saving
                                              ? null
                                              : (_) => setState(() {
                                                  _status = status;
                                                  _wasDirty = _dirty;
                                                  _errorKey = null;
                                                }),
                                        ),
                                    ],
                                  ),
                                ),
                                if (_errorKey case final key?) ...[
                                  const SizedBox(height: 12),
                                  Semantics(
                                    liveRegion: true,
                                    child: DecoratedBox(
                                      decoration: BoxDecoration(
                                        color: colors.errorContainer,
                                        borderRadius: BorderRadius.circular(14),
                                      ),
                                      child: Padding(
                                        padding: const EdgeInsets.all(14),
                                        child: Text(
                                          l10n.tr(key),
                                          style: TextStyle(
                                            color: colors.onErrorContainer,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                                if (!dock) ...[
                                  const SizedBox(height: 16),
                                  button,
                                ],
                              ],
                            ),
                          ),
                        ),
                      ),
                      if (dock)
                        DecoratedBox(
                          decoration: BoxDecoration(
                            color: background,
                            border: Border(
                              top: BorderSide(color: AppColors.border(context)),
                            ),
                          ),
                          child: Padding(
                            padding: EdgeInsets.fromLTRB(inset, 10, inset, 10),
                            child: SizedBox(
                              width: double.infinity,
                              child: button,
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  InputDecoration _field(BuildContext context, String label, String hint) {
    final outline = OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: BorderSide(color: AppColors.border(context)),
    );
    return InputDecoration(
      labelText: label,
      hintText: hint,
      errorMaxLines: 3,
      filled: true,
      fillColor: AppColors.surfaceMuted(context),
      border: outline,
      enabledBorder: outline,
    );
  }
}

class _Panel extends StatelessWidget {
  const _Panel({required this.icon, required this.title, required this.child});
  final IconData icon;
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: AppColors.surface(context),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.border(context)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  icon,
                  size: 17,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text(
                      title,
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 15),
            child,
          ],
        ),
      ),
    );
  }
}
