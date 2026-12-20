import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/home/widgets/task_workspace.dart';
import 'package:frontend/localization/app_localizations.dart';
import 'package:frontend/navigation/retained_tab_view.dart';
import 'package:frontend/navigation/main_navigation.dart';
import 'package:frontend/phc_dashboard/phc_dashboard_page.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:frontend/providers/login_provider.dart';
import 'package:frontend/providers/task_provider.dart';
import 'package:frontend/services/auth_service.dart';
import 'package:frontend/services/task_service.dart';
import 'package:frontend/task/add_task_page.dart';
import 'package:frontend/task/task_model.dart';
import 'package:frontend/widgets/custom_bottom_nav_bar.dart';

class _Auth extends Fake implements AuthService {}

class _Login extends LoginNotifier {
  _Login(this.session) : super(_Auth()) {
    state = LoginState(token: 'fixture');
  }
  Future<String?> session;
  int lookups = 0;

  @override
  Future<String?> getValidToken() {
    lookups++;
    return session;
  }
}

class _Tasks extends Fake implements TaskService {
  _Tasks([List<TaskModel> seed = const []]) : items = [...seed];

  final List<TaskModel> items;
  final List<TaskModel> creates = [];
  final List<TaskModel> updates = [];
  bool fail = false;

  @override
  Future<List<TaskModel>> fetchTodayTasks(String token) async => [...items];

  @override
  Future<void> addTask(TaskModel task, String token) async {
    creates.add(task);
    if (fail) throw StateError('private transport error');
    items.add(task);
  }

  @override
  Future<void> updateTask(TaskModel task, String token) async {
    updates.add(task);
    if (fail) throw StateError('private transport error');
    items[items.indexWhere((entry) => entry.uuid == task.uuid)] = task;
  }
}

TaskModel _task(String title, TaskStatus status) => TaskModel(
  id: status.index + 1,
  uuid: 'fixture-${status.name}',
  title: title,
  description: 'Synthetic note',
  status: status,
);

void _viewport(WidgetTester tester, {double width = 390, double height = 820}) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, height);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
}

ProviderContainer _providers(_Login login, _Tasks tasks) {
  final scope = ProviderContainer(
    overrides: [
      loginProvider.overrideWith((ref) => login),
      taskServiceProvider.overrideWithValue(tasks),
    ],
  );
  addTearDown(scope.dispose);
  return scope;
}

Widget _harness(
  Widget home, {
  double scale = 1,
  Locale locale = const Locale('en'),
  Brightness brightness = Brightness.light,
}) => MaterialApp(
  debugShowCheckedModeBanner: false,
  theme: ThemeData(
    fontFamily: 'Outfit',
    brightness: brightness,
    colorSchemeSeed: const Color(0xff14a7a0),
  ),
  supportedLocales: AppLocalizations.supportedLocales,
  locale: locale,
  localizationsDelegates: const [
    AppLocalizations.delegate,
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ],
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
    child: child!,
  ),
  home: home,
);

Future<void> _pushEditor(
  WidgetTester tester,
  ProviderContainer scope, {
  TaskModel? initial,
  double scale = 1,
  Locale locale = const Locale('en'),
}) async {
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: scope,
      child: _harness(
        Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(context).push<bool>(
                MaterialPageRoute(
                  builder: (_) => AddTaskPage(initialTask: initial),
                ),
              ),
              child: const Text('Open editor'),
            ),
          ),
        ),
        scale: scale,
        locale: locale,
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('Open editor'));
  await tester.pumpAndSettle();
}

const _title = Key('task-title');
const _notes = Key('task-notes');
const _save = Key('save-task');

void main() {
  testWidgets(
    'validate inline and prevent duplicate saves while session lookup is pending',
    (tester) async {
      _viewport(tester);
      final token = Completer<String?>();
      final login = _Login(token.future);
      final tasks = _Tasks();
      await _pushEditor(tester, _providers(login, tasks));
      await tester.tap(find.byKey(_save));
      await tester.pumpAndSettle();
      expect(find.text('Please enter a task title'), findsOneWidget);
      expect(login.lookups, 0);
      await tester.enterText(find.byKey(_title), '  Confirm afternoon round  ');
      await tester.enterText(find.byKey(_notes), '  Bring forms  ');
      await tester.tap(find.byKey(const ValueKey(TaskStatus.inProgress)));
      await tester.pump();
      await tester.tap(find.byKey(_save));
      await tester.tap(find.byKey(_save));
      await tester.pump();
      expect(login.lookups, 1);
      expect(tasks.creates, isEmpty);
      token.complete('fixture');
      await tester.pumpAndSettle();
      expect(tasks.creates.single.title, 'Confirm afternoon round');
      expect(tasks.creates.single.description, 'Bring forms');
      expect(tasks.creates.single.status, TaskStatus.inProgress);
      expect(find.text('Open editor'), findsOneWidget);
    },
  );

  testWidgets(
    'failed save preserves the draft and retry keeps the same local UUID',
    (tester) async {
      _viewport(tester);
      final login = _Login(Future.value('fixture'));
      final tasks = _Tasks()..fail = true;
      await _pushEditor(tester, _providers(login, tasks));
      await tester.enterText(find.byKey(_title), 'Visit schedule');
      await tester.tap(find.byKey(_save));
      await tester.pumpAndSettle();
      expect(
        find.text('Could not save the task. Your draft is still here.'),
        findsOneWidget,
      );
      expect(find.textContaining('private'), findsNothing);
      expect(
        tester.widget<TextFormField>(find.byKey(_title)).controller!.text,
        'Visit schedule',
      );
      final uuid = tasks.creates.single.uuid;
      tasks.fail = false;
      await tester.tap(find.byKey(_save));
      await tester.pumpAndSettle();
      expect(tasks.creates.map((task) => task.uuid), [uuid, uuid]);
      expect(tasks.items.single.title, 'Visit schedule');
    },
  );

  testWidgets('missing session is visible without losing the draft', (
    tester,
  ) async {
    _viewport(tester);
    final tasks = _Tasks();
    await _pushEditor(tester, _providers(_Login(Future.value(null)), tasks));
    await tester.enterText(find.byKey(_title), 'Visit schedule');
    await tester.tap(find.byKey(_save));
    await tester.pumpAndSettle();
    expect(
      find.text('Sign in again to save. Your draft is still here.'),
      findsOneWidget,
    );
    expect(tasks.creates, isEmpty);
  });

  testWidgets('editing updates the existing task identity', (tester) async {
    _viewport(tester);
    final existing = _task('Check supplies', TaskStatus.pending);
    final tasks = _Tasks([existing]);
    final scope = _providers(_Login(Future.value('fixture')), tasks);
    await scope.read(taskListProvider.notifier).loadTasks('fixture');
    await _pushEditor(tester, scope, initial: existing);
    expect(find.text('Check supplies'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey(TaskStatus.completed)));
    await tester.tap(find.byKey(_save));
    await tester.pumpAndSettle();
    expect(tasks.updates.single.id, existing.id);
    expect(tasks.updates.single.uuid, existing.uuid);
    expect(tasks.updates.single.status, TaskStatus.completed);
    expect(tasks.creates, isEmpty);
  });

  testWidgets(
    'back protects a changed draft and only discards on confirmation',
    (tester) async {
      _viewport(tester);
      await _pushEditor(
        tester,
        _providers(_Login(Future.value('fixture')), _Tasks()),
      );
      await tester.enterText(find.byKey(_title), 'Draft');
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.text('Discard changes?'), findsOneWidget);
      await tester.tap(find.text('Keep editing'));
      await tester.pumpAndSettle();
      expect(find.text('Draft'), findsOneWidget);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Discard'));
      await tester.pumpAndSettle();
      expect(find.text('Open editor'), findsOneWidget);
    },
  );

  testWidgets(
    'compact task editor keeps the form reachable with the keyboard and larger Marathi text',
    (tester) async {
      _viewport(tester, width: 320, height: 520);
      await _pushEditor(
        tester,
        _providers(_Login(Future.value('fixture')), _Tasks()),
        scale: 1.7,
        locale: const Locale('mr'),
      );
      final fields = find.byType(TextFormField);
      await tester.showKeyboard(fields.first);
      tester.view.viewInsets = const FakeViewPadding(bottom: 240);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.scrollUntilVisible(
        find.byKey(_save),
        150,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.byKey(_save).hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'dashboard filters leave task data intact and distinguish no matches',
    (tester) async {
      _viewport(tester);
      final tasks = _Tasks([
        _task('Route check', TaskStatus.inProgress),
        _task('Pick up forms', TaskStatus.completed),
      ]);
      final scope = _providers(_Login(Future.value('fixture')), tasks);
      await scope.read(taskListProvider.notifier).loadTasks('fixture');
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: scope,
          child: _harness(
            const Scaffold(
              body: CustomScrollView(
                slivers: [
                  SliverPadding(
                    padding: EdgeInsets.all(16),
                    sliver: TaskWorkspaceSliver(),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> tap(String filter) async {
        await tester.tap(find.byKey(ValueKey('filter-$filter')));
        await tester.pumpAndSettle();
      }

      await tap('open');
      expect(find.text('Route check'), findsOneWidget);
      expect(find.text('Pick up forms'), findsNothing);
      await tap('done');
      expect(find.text('Route check'), findsNothing);
      expect(find.text('Pick up forms'), findsOneWidget);
      expect(scope.read(taskListProvider).tasks.length, 2);
      tasks.items.removeLast();
      await scope.read(taskListProvider.notifier).loadTasks('fixture');
      await tester.pumpAndSettle();
      expect(find.text('No tasks in this view.'), findsOneWidget);
      await tester.tap(find.text('Show all'));
      await tester.pumpAndSettle();
      expect(find.text('Route check'), findsOneWidget);
      await tester.tap(find.byKey(const Key('dashboard-add-task')));
      await tester.pumpAndSettle();
      expect(find.byType(AddTaskPage), findsOneWidget);
    },
  );

  testWidgets(
    'tabs show the target immediately, retain drafts, and lazily mount unused pages',
    (tester) async {
      _viewport(tester, width: 320, height: 500);
      var current = 0;
      var unusedBuilds = 0;
      await tester.pumpWidget(
        _harness(
          StatefulBuilder(
            builder: (context, setState) => Scaffold(
              body: RetainedTabView(
                index: current,
                builders: [
                  (_) => const TextField(key: Key('tab-draft')),
                  (_) => const Center(child: Text('Registration')),
                  (_) {
                    unusedBuilds++;
                    return const SizedBox.shrink();
                  },
                  (_) => const Center(child: Text('Portal')),
                ],
              ),
              bottomNavigationBar: CustomBottomNavBar(
                currentIndex: current,
                onDestinationSelected: (value) {
                  FocusManager.instance.primaryFocus?.unfocus();
                  setState(() => current = value);
                },
              ),
            ),
          ),
          scale: 1.7,
          locale: const Locale('mr'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('tab-draft')),
        'Unsubmitted draft',
      );
      await tester.tap(find.byKey(const ValueKey('nav-3')));
      await tester.pump();
      expect(find.text('Portal'), findsOneWidget);
      expect(find.text('Registration'), findsNothing);
      expect(unusedBuilds, 0);
      expect(tester.takeException(), isNull);
      await tester.tap(find.byKey(const ValueKey('nav-0')));
      await tester.pump();
      expect(find.text('Unsubmitted draft'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('main navigation does not wait for a slow session lookup', (
    tester,
  ) async {
    _viewport(tester);
    SharedPreferences.setMockInitialValues({});
    final token = Completer<String?>();
    final login = _Login(token.future);
    final scope = _providers(login, _Tasks());
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: scope,
        child: _harness(const MainNavigation(initialIndex: 2)),
      ),
    );
    await tester.pumpAndSettle();
    expect(login.lookups, 1);
    await tester.tap(find.byKey(const ValueKey('nav-3')));
    await tester.pump();
    expect(token.isCompleted, isFalse);
    expect(find.byType(PhcDashboardPage), findsOneWidget);
    expect(
      tester
          .widget<CustomBottomNavBar>(find.byType(CustomBottomNavBar))
          .currentIndex,
      3,
    );
    token.complete(null);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
