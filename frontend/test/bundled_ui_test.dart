import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/app/app_theme.dart';
import 'package:frontend/widgets/glass_widgets.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'the app themes resolve the bundled Outfit family without fetching fonts',
    () async {
      expect(buildLightTheme().textTheme.bodyMedium?.fontFamily, 'Outfit');
      expect(buildDarkTheme().textTheme.bodyMedium?.fontFamily, 'Outfit');
      expect(
        (await rootBundle.load('assets/fonts/Outfit.ttf')).lengthInBytes,
        greaterThan(0),
      );
    },
  );

  testWidgets('a narrow localized action wraps rather than overflowing', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildLightTheme(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(1.6)),
          child: child!,
        ),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 145,
              child: GlassButton(
                icon: Icons.check,
                label: 'Save Patient Data',
                onPressed: () {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Save Patient Data').hitTestable(), findsOneWidget);
  });
}
