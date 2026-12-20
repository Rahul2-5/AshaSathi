import '../offline/task_account_scope.dart';
import 'login_provider.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:frontend/task/task_model.dart';
import 'package:frontend/services/task_service.dart';

// ==================== TASK STATE ====================
class TaskListState {
  final bool loading;
  final List<TaskModel> tasks;
  final String? error;

  TaskListState({this.loading = false, this.tasks = const [], this.error});

  TaskListState copyWith({
    bool? loading,
    List<TaskModel>? tasks,
    String? error,
  }) {
    return TaskListState(
      loading: loading ?? this.loading,
      tasks: tasks ?? this.tasks,
      error: error ?? this.error,
    );
  }
}

// ==================== TASK SERVICE PROVIDER ====================
final taskServiceProvider = Provider<TaskService>((ref) {
  return TaskService(
    isCurrentSession: (token) => ref.read(loginProvider).token == token,
  );
});

class TaskListNotifier extends StateNotifier<TaskListState> {
  final TaskService taskService;
  final bool Function(String)? _isCurrentSession;
  int _generation = 0;
  String? _activeToken;

  TaskListNotifier(this.taskService, {bool Function(String)? isCurrentSession})
    : _isCurrentSession = isCurrentSession,
      super(TaskListState());

  void sessionChanged(String? token) {
    if (!mounted || _activeToken == token) return;
    _activeToken = token;
    _generation++;
    state = TaskListState();
  }

  bool _current(String token, int generation) =>
      mounted &&
      generation == _generation &&
      _activeToken == token &&
      (_isCurrentSession?.call(token) ?? true);

  int? _begin(String token) {
    if (!mounted || !(_isCurrentSession?.call(token) ?? true)) return null;
    sessionChanged(token);
    return _generation;
  }

  Future<void> loadTasks(String token) async {
    final generation = _begin(token);
    if (generation == null) return;
    state = state.copyWith(loading: true);
    try {
      final tasks = await taskService.fetchTodayTasks(token);
      if (_current(token, generation)) {
        state = TaskListState(loading: false, tasks: tasks);
      }
    } on TaskSessionRequired {
      if (_current(token, generation)) _signedOut();
    } catch (_) {
      if (_current(token, generation)) {
        state = state.copyWith(loading: false, error: 'Could not load tasks.');
      }
    }
  }

  void _signedOut() {
    state = TaskListState(error: 'Sign in online to load tasks.');
  }

  Future<void> addTask(TaskModel task, String token) async {
    final generation = _begin(token);
    if (generation == null) throw const TaskSessionRequired();
    await _mutate(token, generation, () => taskService.addTask(task, token));
  }

  Future<void> deleteTask(int taskId, String token) async {
    await deleteTaskWithUuid(taskId, '', token);
  }

  Future<void> updateTask(TaskModel task, String token) async {
    final generation = _begin(token);
    if (generation == null) throw const TaskSessionRequired();
    await _mutate(token, generation, () => taskService.updateTask(task, token));
  }

  Future<bool> deleteTaskWithUuid(int taskId, String uuid, String token) async {
    final generation = _begin(token);
    if (generation == null) throw const TaskSessionRequired();
    return _mutate(
      token,
      generation,
      () => taskService.deleteTask(taskId, uuid, token),
    );
  }

  Future<T> _mutate<T>(
    String token,
    int generation,
    Future<T> Function() action,
  ) async {
    try {
      final result = await action();
      if (_current(token, generation)) await loadTasks(token);
      return result;
    } on TaskSessionRequired {
      if (_current(token, generation)) _signedOut();
      rethrow;
    }
  }

  Future<void> refreshTasks(String token) => loadTasks(token);

  void clearError() {
    state = state.copyWith(error: null);
  }
}

final taskListProvider = StateNotifierProvider<TaskListNotifier, TaskListState>(
  (ref) {
    final notifier = TaskListNotifier(
      ref.watch(taskServiceProvider),
      isCurrentSession: (token) => ref.read(loginProvider).token == token,
    );
    ref.listen(
      loginProvider.select((state) => state.token),
      (_, token) => notifier.sessionChanged(token),
    );
    return notifier;
  },
);

// ==================== COMPLETED TASKS PROVIDER ====================
final completedTasksProvider = Provider<List<TaskModel>>((ref) {
  final taskState = ref.watch(taskListProvider);
  return taskState.tasks.where((task) => task.isCompleted).toList();
});

// ==================== PENDING TASKS PROVIDER ====================
final pendingTasksProvider = Provider<List<TaskModel>>((ref) {
  final taskState = ref.watch(taskListProvider);
  return taskState.tasks.where((task) => task.isOpen).toList();
});

// ==================== TASK COUNT PROVIDER ====================
final taskCountProvider = Provider<int>((ref) {
  final taskState = ref.watch(taskListProvider);
  return taskState.tasks.length;
});

// ==================== TASK SEARCH PROVIDER ====================
final taskSearchProvider = StateNotifierProvider<TaskSearchNotifier, String>((
  ref,
) {
  return TaskSearchNotifier();
});

class TaskSearchNotifier extends StateNotifier<String> {
  TaskSearchNotifier() : super('');

  void updateSearch(String query) {
    state = query;
  }

  void clearSearch() {
    state = '';
  }
}

// ==================== FILTERED TASKS PROVIDER ====================
final filteredTasksProvider = Provider<List<TaskModel>>((ref) {
  final taskState = ref.watch(taskListProvider);
  final searchQuery = ref.watch(taskSearchProvider);

  if (searchQuery.isEmpty) {
    return taskState.tasks;
  }

  return taskState.tasks
      .where(
        (task) =>
            task.title.toLowerCase().contains(searchQuery.toLowerCase()) ||
            task.description.toLowerCase().contains(searchQuery.toLowerCase()),
      )
      .toList();
});

// ==================== TASK FILTER PROVIDER ====================
class TaskFilter {
  final String? status; // 'all', 'pending', 'completed'
  final String? priority; // 'low', 'medium', 'high'
  final String sortBy; // 'dueDate', 'priority', 'newest'

  TaskFilter({this.status, this.priority, this.sortBy = 'dueDate'});

  TaskFilter copyWith({String? status, String? priority, String? sortBy}) {
    return TaskFilter(
      status: status ?? this.status,
      priority: priority ?? this.priority,
      sortBy: sortBy ?? this.sortBy,
    );
  }
}

final taskFilterProvider =
    StateNotifierProvider<TaskFilterNotifier, TaskFilter>((ref) {
      return TaskFilterNotifier();
    });

class TaskFilterNotifier extends StateNotifier<TaskFilter> {
  TaskFilterNotifier() : super(TaskFilter());

  void updateStatus(String? status) {
    state = state.copyWith(status: status);
  }

  void updatePriority(String? priority) {
    state = state.copyWith(priority: priority);
  }

  void updateSort(String sortBy) {
    state = state.copyWith(sortBy: sortBy);
  }

  void resetFilter() {
    state = TaskFilter();
  }
}

// ==================== SEARCHED, FILTERED & SORTED TASKS PROVIDER ====================
final searchedFilteredTasksProvider = Provider<List<TaskModel>>((ref) {
  final taskState = ref.watch(taskListProvider);
  final searchQuery = ref.watch(taskSearchProvider);
  final filter = ref.watch(taskFilterProvider);

  var filtered = taskState.tasks;

  // Apply search
  if (searchQuery.isNotEmpty) {
    filtered = filtered
        .where(
          (task) =>
              task.title.toLowerCase().contains(searchQuery.toLowerCase()) ||
              task.description.toLowerCase().contains(
                searchQuery.toLowerCase(),
              ),
        )
        .toList();
  }

  // Apply status filter
  if (filter.status != null && filter.status != 'all') {
    if (filter.status == 'pending') {
      filtered = filtered.where((task) => task.isOpen).toList();
    } else if (filter.status == 'completed') {
      filtered = filtered.where((task) => task.isCompleted).toList();
    }
  }

  // Apply sorting based on available fields
  switch (filter.sortBy) {
    case 'priority':
      // Priority sorting not yet implemented - tasks don't have priority field
      // Sort by status instead
      filtered.sort((a, b) => a.status.index.compareTo(b.status.index));
      break;
    case 'dueDate':
      // Due date sorting not yet implemented - tasks don't have dueDate field
      // Keep original order
      break;
    case 'newest':
    default:
      // Keep original order (most recent first by default)
      break;
  }

  return filtered;
});
