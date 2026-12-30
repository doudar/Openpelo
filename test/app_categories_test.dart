import 'package:flutter_test/flutter_test.dart';
import 'package:openpelo/models/app_model.dart';
import 'package:openpelo/services/app_categories.dart';

AppModel app(
  String name,
  String? recommendationId, {
  int priority = 0,
  String category = 'Fitness',
}) => AppModel(
  name: name,
  description: '',
  url: '',
  category: category,
  recommendationId: recommendationId,
  recommendationPriority: priority,
);

void main() {
  test('recommendations use setup-priority order and deduplicate variants', () {
    final results = recommendedApps([
      app('Moonlight', 'moonlight', category: 'Media & streaming'),
      app('Google TTS Legacy', 'google-tts', category: 'Accessibility'),
      app('Google TTS', 'google-tts', priority: 1, category: 'Accessibility'),
      app('Bike Studio', 'bike-studio', category: 'Launchers'),
      app('Aurora', 'aurora-store', category: 'App stores'),
      app('OpenPelo', 'openpelo', category: 'App stores'),
      app('Firefox ARM32', 'firefox', priority: 1, category: 'Browsers'),
      app('Firefox', 'firefox', priority: 2, category: 'Browsers'),
      app('Material Files', 'material-files', category: 'Files'),
      app('Lawnchair Launcher', null, category: 'Launchers'),
      app('AfferFree', 'afferfree'),
      app('Grupetto', 'grupetto'),
      app('SmartSpin2k', 'smartspin2k'),
    ]);

    expect(results.map((app) => app.name), [
      'Bike Studio',
      'SmartSpin2k',
      'Grupetto',
      'AfferFree',
      'Google TTS',
      'OpenPelo',
      'Aurora',
      'Firefox',
      'Material Files',
      'Moonlight',
    ]);
  });

  test('uses available legacy variants when modern variants are absent', () {
    final results = recommendedApps([
      app('Lawnchair Launcher Gen 1', null, category: 'Launchers'),
      app('Google TTS Legacy', 'google-tts', category: 'Accessibility'),
      app('Firefox ESR', 'firefox', priority: 0, category: 'Browsers'),
      app('Unrelated', null),
    ]);

    expect(results.map((app) => app.name), [
      'Google TTS Legacy',
      'Firefox ESR',
    ]);
  });

  test('wizard recommends Bike Studio and keeps both Lawnchair options', () {
    final (:recommended, :additional) = wizardCategoryApps([
      app('Lawnchair Launcher', null, category: 'Launchers'),
      app('Lawnchair Launcher Gen 1', null, category: 'Launchers'),
      app('Bike Studio', 'bike-studio', category: 'Launchers'),
      app('Kvaesitso', null, category: 'Launchers'),
    ], 'Launchers');

    expect(recommended.single.name, 'Bike Studio');
    expect(additional.map((a) => a.name), [
      'Lawnchair Launcher',
      'Lawnchair Launcher Gen 1',
      'Kvaesitso',
    ]);
  });

  test(
    'wizardCategoryApps hides lower-priority fallback builds of compatible recommended apps',
    () {
      final (:recommended, :additional) = wizardCategoryApps([
        app('Firefox ESR', 'firefox', category: 'Browsers'),
        app('Firefox ARM32', 'firefox', priority: 1, category: 'Browsers'),
        app('Firefox', 'firefox', priority: 2, category: 'Browsers'),
        app('EinkBro', null, category: 'Browsers'),
      ], 'Browsers');

      expect(recommended.single.name, 'Firefox');
      expect(additional.single.name, 'EinkBro');
    },
  );

  test(
    'isCustomThirdPartyLauncher distinguishes stock Peloton/Android from custom launchers',
    () {
      expect(isCustomThirdPartyLauncher('com.onepeloton.Launcher'), isFalse);
      expect(isCustomThirdPartyLauncher('com.onepeloton.home'), isFalse);
      expect(isCustomThirdPartyLauncher('android'), isFalse);
      expect(isCustomThirdPartyLauncher('com.android.settings'), isFalse);
      expect(isCustomThirdPartyLauncher('com.android.launcher3'), isFalse);
      expect(
        isCustomThirdPartyLauncher('com.google.android.setupwizard'),
        isFalse,
      );

      expect(isCustomThirdPartyLauncher('app.lawnchair'), isTrue);
      expect(
        isCustomThirdPartyLauncher('ch.deletescape.lawnchair.plah'),
        isTrue,
      );
      expect(
        isCustomThirdPartyLauncher('io.github.jimbasilio.bikestudio'),
        isTrue,
      );
      expect(isCustomThirdPartyLauncher('de.mm20.launcher2.release'), isTrue);
      expect(isCustomThirdPartyLauncher('fr.neamar.kiss'), isTrue);

      // Unknown third-party launcher is false when system, true when non-system user app
      expect(
        isCustomThirdPartyLauncher(
          'com.teslacoilsw.launcher',
          nonSystemPackages: const {},
        ),
        isFalse,
      );
      expect(
        isCustomThirdPartyLauncher(
          'com.teslacoilsw.launcher',
          nonSystemPackages: const {'com.teslacoilsw.launcher'},
        ),
        isTrue,
      );
    },
  );
}
