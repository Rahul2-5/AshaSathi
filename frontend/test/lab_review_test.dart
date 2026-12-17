import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/localization/app_localizations.dart';
import 'package:frontend/screens/medical_vision/lab_result_status.dart';
import 'package:frontend/screens/medical_vision/medical_document_screen.dart';
import 'package:frontend/screens/medical_vision/medical_vision_api.dart';

void main() {
  test(
    'the scan, history, and patient-detail models keep unknown status distinct',
    () {
      final json = <String, dynamic>{
        'id': 123,
        'processingStatus': 'COMPLETED',
        'labResults': [
          {'testName': 'Fixture 1', 'value': '<12', 'severity': 'UNASSESSED'},
          {'testName': 'Fixture 2', 'severity': null},
          {'testName': 'Fixture 3', 'severity': 'FUTURE_UNKNOWN'},
          {'testName': 'Fixture 4', 'severity': 'NORMAL'},
          {'testName': 'Fixture 5', 'severity': 'CRITICAL'},
          {'testName': 'Fixture 6', 'severity': 0, 'value': 0},
          {'testName': 'Fixture 7', 'severity': 'normal'},
        ],
      };
      expect(
        (json['labResults'] as List).map(
          (lab) => MedicalLabResult.fromJson(lab).severity,
        ),
        [
          'UNASSESSED',
          'UNASSESSED',
          'UNASSESSED',
          'NORMAL',
          'CRITICAL',
          'UNASSESSED',
          'UNASSESSED',
        ],
      );
      expect(MedicalDocSummary.fromJson(json).unassessedLabCount, 5);
      expect(MedicalLabResult.fromJson({'value': 0}).value, '0');
      expect(MedicalDocSummary.fromJson({'id': 1}).unassessedLabCount, 0);
      expect(MedicalDocSummary.fromJson(json).hasCritical, isTrue);
      final patientView = PatientDocHighlight.fromJson(json);
      expect(patientView.unassessedLabCount, 5);
      expect(patientView.abnormalLabs.single.severity, 'CRITICAL');
    },
  );

  for (final locale in AppLocalizations.supportedLocales) {
    testWidgets('review is not a check mark and labels fit in $locale', (
      tester,
    ) async {
      final l10n = AppLocalizations(locale);
      await tester.pumpWidget(
        MaterialApp(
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
            ).copyWith(textScaler: const TextScaler.linear(1.6)),
            child: child!,
          ),
          home: const Scaffold(
            body: Center(
              child: SizedBox(
                width: 276,
                child: SingleChildScrollView(
                  child: Column(
                    children: [
                      LabReviewNotice(),
                      LabResultCard(
                        testName: 'Fixture',
                        value: '<12',
                        unit: 'fixture-unit',
                        referenceRange: '10–20',
                        severity: null,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text(l10n.tr('lab.unassessed')), findsOneWidget);
      expect(find.text('<12 fixture-unit'), findsOneWidget);
      expect(find.byIcon(Icons.check_rounded), findsNothing);
      expect(find.byIcon(Icons.help_outline_rounded), findsNWidgets(2));
    });
  }
}
