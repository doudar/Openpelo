import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:openpelo/models/apk_metadata.dart';
import 'package:openpelo/models/app_model.dart';
import 'package:openpelo/models/device_model.dart';
import 'package:openpelo/models/installed_app_model.dart';
import 'package:openpelo/providers/app_provider.dart';
import 'package:openpelo/services/adb_service.dart';
import 'package:openpelo/theme/app_theme.dart';
import 'package:openpelo/widgets/app_list_widget.dart';

class _Adb extends AdbService {
  _Adb() : super(onLog: (_, _) {});
  @override
  Future<List<InstalledAppModel>> catalogInstalledApps(String serial) async => [
    for (final id in ['player', 'reader'])
      InstalledAppModel(
        packageName: 'org.example.$id',
        label: id,
        isSystemApp: false,
        versionName: '1.0',
        versionCode: 10,
      ),
  ];
}

class _Provider extends AppProvider {
  _Provider() : super(adbService: _Adb());
  final actions = <(String, bool)>[];
  @override
  Future<void> queueCatalogAction(
    AppModel app, {
    required bool uninstall,
    required Future<bool> Function(String) onConfirmReinstall,
  }) async {
    actions.add((app.name, uninstall));
    notifyListeners();
  }

  @override
  bool isCatalogAppPending(AppModel app) =>
      actions.any((action) => action.$1 == app.name);
}

void main() {
  Future<_Provider> render(WidgetTester tester, {double width = 780}) async {
    final provider = _Provider();
    addTearDown(provider.dispose);
    provider.selectedDevice = DeviceModel(
      serial: 'device',
      name: 'Tablet',
      transport: 'usb',
      status: 'device',
    );
    provider.availableApps = {
      for (final id in ['player', 'reader', 'files'])
        id: AppModel(
          name: id,
          url: '',
          description: 'Sample description',
          category: id == 'player' ? 'Media' : 'Files',
          needs: id == 'player' ? 'a media server' : null,
          packageId: 'org.example.$id',
          recommendationId: id == 'files' ? 'material-files' : 'moonlight',
          metadata: ApkMetadata(
            minSdk: 24,
            nativeAbis: [],
            versionName: id == 'player' ? '1.2' : '1.0',
            versionCode: id == 'player' ? 12 : 10,
          ),
        ),
    };
    await provider.refreshInstalledApps();
    await tester.pumpWidget(
      ChangeNotifierProvider<AppProvider>.value(
        value: provider,
        child: MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(
            body: SizedBox(
              width: width,
              height: 560,
              child: AppListWidget(onConfirmReinstall: (_) async => false),
            ),
          ),
        ),
      ),
    );
    return provider;
  }

  testWidgets('status and category filters work together on narrow screens', (
    tester,
  ) async {
    final provider = await render(tester, width: 360);
    // Not a Peloton, so there are no basics to offer.
    expect(find.textContaining('Install the basics'), findsNothing);
    await tester.tap(find.text('Install'));
    await tester.pumpAndSettle();
    expect(provider.actions, [('files', false)]);
    await tester.tap(find.text('Recommended'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Files').last);
    await tester.pumpAndSettle();
    expect(find.text('reader'), findsOneWidget);
    expect(find.text('files'), findsOneWidget);
    expect(find.text('player'), findsNothing);
    await tester.tap(find.text('All'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Installed').last);
    await tester.pumpAndSettle();
    expect(find.text('reader'), findsOneWidget);
    expect(find.text('files'), findsNothing);
    expect(find.text('Reinstall'), findsOneWidget);
    await tester.tap(find.text('Installed'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Uninstalled').last);
    await tester.pumpAndSettle();
    expect(find.text('files'), findsOneWidget);
    expect(find.text('reader'), findsNothing);
    expect(find.text('Queued'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('one click queues only this package and disables both actions', (
    tester,
  ) async {
    final provider = await render(tester);
    provider.setAppCategory('All apps');
    await tester.pumpAndSettle();
    expect(find.byType(CheckboxListTile), findsNothing);
    expect(find.text('Needs a media server'), findsOneWidget);
    expect(
      find.textContaining('Installed 1.0 · Available 1.2'),
      findsOneWidget,
    );
    expect(find.widgetWithText(OutlinedButton, 'Reinstall'), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, 'Install'), findsOneWidget);
    await tester.tap(find.text('Update'));
    await tester.pumpAndSettle();
    expect(provider.actions, [('player', false)]);
    final pending = tester.widget<ElevatedButton>(
      find.widgetWithText(ElevatedButton, 'Queued'),
    );
    expect(pending.onPressed, isNull);
    final uninstall = find.widgetWithText(ElevatedButton, 'Uninstall');
    expect(tester.widget<ElevatedButton>(uninstall.first).onPressed, isNull);
    expect(tester.widget<ElevatedButton>(uninstall.last).onPressed, isNotNull);
    await tester.tap(find.text('Install'));
    await tester.pumpAndSettle();
    expect(provider.actions.last, ('files', false));
    await tester.tap(uninstall.last);
    await tester.pumpAndSettle();
    expect(find.textContaining('org.example.reader'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(provider.actions, hasLength(2));
    await tester.tap(uninstall.last);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Uninstall'));
    await tester.pumpAndSettle();
    expect(provider.actions.last, ('reader', true));
  });
}
