import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openpelo/models/app_model.dart';
import 'package:openpelo/models/device_model.dart';
import 'package:openpelo/providers/app_provider.dart';
import 'package:openpelo/services/adb_service.dart';
import 'package:openpelo/services/catalog_app_names.dart';
import 'package:openpelo/services/catalog_service.dart';
import 'package:openpelo/services/config_service.dart';
import 'package:openpelo/widgets/installed_app_manager_dialog.dart';
import 'package:provider/provider.dart';

Map<String, AppModel> _bundled() {
  final json = jsonDecode(File('apps_config.json').readAsStringSync());
  return {
    for (final entry in (json['apps'] as Map<String, dynamic>).entries)
      entry.key: AppModel.fromJson(entry.key, entry.value),
  };
}

AppModel _app(String name, String? package) =>
    AppModel(name: name, url: '', description: '', packageId: package);

class _Config extends ConfigService {
  @override
  Future<Map<String, AppModel>> loadApps() async => _bundled();
}

class _OfflineCatalog extends CatalogService {
  @override
  Future<CatalogSnapshot> refresh(
    Iterable<AppModel> sources, {
    required Future<CatalogDownload> Function(AppModel) resolveUrl,
    bool force = false,
  }) async => throw Exception('offline');
}

class _Adb extends AdbService {
  _Adb() : super(onLog: (_, _) {});

  @override
  Future<ProcessResult> runAdbCommand(
    List<String> args, {
    bool allowFailure = false,
    Duration? timeout,
    bool logOutput = true,
  }) async {
    final command = args.skip(3).join(' ');
    if (command.startsWith('pm list packages')) {
      return ProcessResult(1, 0, '''
package:/data/app/com.spop.poverlay-1==/base.apk=com.spop.poverlay
package:/data/app/com.example.maps-1==/base.apk=com.example.maps''', '');
    }
    return ProcessResult(1, 0, '', '');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('names bundled apps and shortens builds that share a package', () {
    final names = catalogAppNames(_bundled().values);
    expect(names['com.spop.poverlay'], 'Grupetto');
    expect(names['com.hulu.plus'], 'Hulu');
    expect(names['org.cagnulen.qdomyoszwift'], 'QZ');
    expect(names['org.mozilla.firefox'], 'Firefox');
    expect(names['com.google.android.tts'], 'Google Text-to-Speech');
  });

  test('skips apps without a package or a shared name', () {
    expect(
      catalogAppNames([
        _app('No package', null),
        _app('Red app', 'org.example.same'),
        _app('Blue app', 'org.example.same'),
        _app('Red app', 'org.example.same'),
      ]),
      isEmpty,
    );
  });

  testWidgets('lists and finds Grupetto by name when the check fails', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final provider =
        AppProvider(
            adbService: _Adb(),
            configService: _Config(),
            catalogService: _OfflineCatalog(),
          )
          ..selectedDevice = DeviceModel(
            serial: 'bike',
            status: 'device',
            transport: 'usb',
            apiLevel: 29,
            supportedAbis: ['arm64-v8a'],
          );
    addTearDown(provider.dispose);
    await provider.refreshCatalog();
    await tester.pumpWidget(
      ChangeNotifierProvider<AppProvider>.value(
        value: provider,
        child: const MaterialApp(
          home: Scaffold(body: InstalledAppManagerDialog()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    double y(String text) => tester.getTopLeft(find.text(text)).dy;
    expect(find.text('Poverlay'), findsNothing);
    expect(find.text('com.spop.poverlay'), findsOneWidget);
    expect(y('Grupetto'), lessThan(y('Maps')));
    await tester.enterText(find.byType(TextField), 'grupetto');
    await tester.pumpAndSettle();
    expect(find.text('com.spop.poverlay'), findsOneWidget);
    expect(find.text('Maps'), findsNothing);
  });
}
