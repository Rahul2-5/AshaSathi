import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/home/widgets/task_card.dart';
import 'package:frontend/localization/app_localizations.dart';
import 'package:frontend/task/task_model.dart';
import 'package:frontend/utils/patient_photo.dart';

Future<ScrollController> _dashboard(
  WidgetTester tester, {
  double width = 320,
  double height = 600,
  double scale = 1.3,
  Locale locale = const Locale('en'),
  Brightness brightness = Brightness.light,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, height);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  final controller = ScrollController();
  addTearDown(controller.dispose);
  final tasks = List.generate(
    300,
    (index) => TaskModel(
      uuid: 'task-$index',
      title: 'Follow-up $index',
      description: index == 0
          ? 'Long description. ' * 48
          : 'Review schedule and confirm dates.',
      status: TaskStatus.values[index % TaskStatus.values.length],
    ),
  );
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        theme: ThemeData(
          colorSchemeSeed: const Color(0xff14a7a0),
          brightness: brightness,
        ),
        locale: locale,
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: Scaffold(
          body: CustomScrollView(
            controller: controller,
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                sliver: TaskListSliver(tasks: tasks),
              ),
            ],
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return controller;
}

void main() {
  testWidgets(
    'a fast jump builds only nearby tasks and paints the first new frame',
    (tester) async {
      final controller = await _dashboard(tester);
      expect(find.text('Follow-up 0'), findsOneWidget);
      expect(find.byType(TaskCard).evaluate().length, lessThan(15));
      controller.jumpTo(6000);
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text('Follow-up 0'), findsNothing);
      expect(find.byType(TaskCard).hitTestable(), findsWidgets);
      // A delayed FadeTransition can hit-test even while its child is invisible.
      final rowFades = find.descendant(
        of: find.byType(TaskListSliver),
        matching: find.byType(FadeTransition),
      );
      for (final fade in tester.widgetList<FadeTransition>(rowFades)) {
        expect(fade.opacity.value, 1);
      }
      expect(find.byType(TaskCard).evaluate().length, lessThan(15));
    },
  );

  testWidgets(
    'long task details and both confirmation actions stay reachable on a short screen',
    (tester) async {
      await _dashboard(tester, height: 380);
      await tester.tap(find.text('Follow-up 0'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(Dialog), findsOneWidget);
      await tester.ensureVisible(find.text('Cancel'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
      await tester.tap(find.byTooltip('Delete Task').first);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Delete'), findsWidgets);
      await tester.ensureVisible(find.text('Cancel'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
      expect(find.text('Follow-up 0'), findsOneWidget);
    },
  );

  testWidgets('localized task statuses fit a narrow dark dashboard', (
    tester,
  ) async {
    await _dashboard(
      tester,
      locale: const Locale('mr'),
      brightness: Brightness.dark,
    );
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -550));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(TaskCard).hitTestable(), findsWidgets);
  });

  test(
    'avatars bound local and remote decodes without reading a file or URL',
    () {
      for (final path in [
        '/fixture/photo.jpg',
        'uploads/example.jpg',
        'https://example.invalid/avatar.jpg',
      ]) {
        final image = resolvePatientPhoto(path, decodeWidth: 144);
        expect(image, isA<ResizeImage>());
        expect((image as ResizeImage).width, 144);
      }
      expect(resolvePatientPhoto('  '), isNull);
    },
  );
}
