import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openpelo/models/app_model.dart';
import 'package:openpelo/theme/app_theme.dart';
import 'package:openpelo/services/config_service.dart';
import 'package:openpelo/widgets/app_fit_labels.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Future<void> render(WidgetTester tester, AppModel app) => tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(
        body: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(1.6)),
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(width: 220, child: AppFitLabels(app: app)),
          ),
        ),
      ),
    ),
  );

  testWidgets('long labels wrap on a narrow screen with large text', (
    tester,
  ) async {
    await render(
      tester,
      AppModel(
        name: 'Gregario',
        description: '',
        url: '',
        category: 'Fitness',
        needs: 'Grupetto on a Peloton',
        worksOn: ['Bike+', 'original Bike', 'other bikes with a SmartSpin2k'],
      ),
    );
    expect(find.text('Needs Grupetto on a Peloton'), findsOneWidget);
    expect(
      find.text(
        'Works on Bike+, original Bike and other bikes with a SmartSpin2k',
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('apps without either fact show nothing', (tester) async {
    await render(
      tester,
      AppModel(name: 'Firefox', description: '', url: '', category: 'Browsers'),
    );
    expect(find.byType(Text), findsNothing);
  });

  testWidgets('the icon matches the equipment', (tester) async {
    final apps = (await tester.runAsync(ConfigService().loadApps))!;
    for (final (name, icon) in const [
      ('Grupetto', Icons.pedal_bike),
      ('QZ FitPro Treadmill Nightly', Icons.directions_run),
      ('QZ FitPro Rower Nightly', Icons.rowing),
      ('QZ FitPro Elliptical Nightly', Icons.fitness_center),
    ]) {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: AppFitLabels(app: apps[name]!)),
        ),
      );
      expect(find.byIcon(icon), findsOneWidget, reason: name);
    }
  });
}
