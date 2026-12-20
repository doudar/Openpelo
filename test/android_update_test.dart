import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openpelo/models/apk_metadata.dart';
import 'package:openpelo/providers/app_provider.dart';
import 'package:openpelo/screens/home_screen.dart';
import 'package:openpelo/services/apk_probe_service.dart';
import 'package:openpelo/services/catalog_service.dart';
import 'package:openpelo/services/desktop_update.dart';
import 'package:openpelo/services/local_packages.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _bytes = [1, 2, 3];

class _Local extends LocalPackages {
  @override
  Future<Directory> stagingDirectory() =>
      Directory.systemTemp.createTemp('openpelo-update-test-');
}

class _Probe extends ApkProbeService {
  @override
  Future<ApkMetadata> inspectFile(
    File file, {
    bool allowSplits = false,
  }) async => ApkMetadata(
    minSdk: 24,
    nativeAbis: [],
    packageId: 'com.doudar.openpelo',
    versionName: '1.0.93',
  );
}

class _Updater extends AppProvider {
  _Updater()
    : super(
        localPackages: _Local(),
        catalogService: CatalogService(probeService: _Probe()),
        downloadFile: (_, file, {onBytes}) async {
          await file.writeAsBytes(_bytes);
          return true;
        },
      ) {
    currentAppVersion = '1.0.91';
    release('1.0.93');
  }

  void release(String version) {
    latestAppVersion = version;
    final name = DesktopPackage.android.filename;
    setAvailableUpdate(
      DesktopUpdate.fromRelease({
        'tag_name': 'v$version',
        'assets': [
          {
            'name': name,
            'browser_download_url':
                'https://github.com/doudar/Openpelo/releases/download/v$version/$name',
            'size': _bytes.length,
            'digest': 'sha256:${sha256.convert(_bytes)}',
          },
        ],
      }, DesktopPackage.android),
    );
  }
}

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const channel = MethodChannel('com.doudar.openpelo/packages');
  late _Updater app;
  late List<String> calls;
  late bool compatible;
  late File file;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    app = _Updater();
    addTearDown(app.dispose);
    calls = [];
    compatible = true;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      file = File(call.arguments as String);
      if (call.method == 'checkUpdateSigner') return compatible;
      throw PlatformException(
        code: 'install',
        message: 'Free up storage and try again.',
        details: 'INSTALL_FAILED_INSUFFICIENT_STORAGE',
      );
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  });

  testWidgets(
    'a different signing key explains the data loss risk and prevents repeated installs',
    (tester) async {
      compatible = false;
      await tester.runAsync(app.prepareOrOpenUpdate);
      expect(app.updateReady, isFalse);
      expect(file.parent.existsSync(), isFalse);
      await tester.pumpWidget(
        ChangeNotifierProvider<AppProvider>.value(
          value: app,
          child: const MaterialApp(home: HomeScreen()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('View release'), findsOneWidget);
      expect(find.text('Install update'), findsNothing);
      expect(app.updateMessage, contains('different signing key'));
      expect(app.updateMessage, contains('clears its local data'));
      app.release('1.0.93');
      await app.prepareOrOpenUpdate();
      expect(calls, ['checkUpdateSigner']);
      app.release('1.0.94');
      expect(app.updateRequiresReinstall, isFalse);
      expect(app.updateMessage, isNull);
    },
  );

  test(
    'matching key allows confirmation and keeps installer details in the log',
    () async {
      await app.prepareOrOpenUpdate();
      expect(app.updateReady, isTrue);
      addTearDown(() => file.parent.delete(recursive: true));
      expect(calls, ['checkUpdateSigner']);
      await app.prepareOrOpenUpdate();
      expect(calls, ['checkUpdateSigner', 'install']);
      expect(app.updateMessage, 'Free up storage and try again.');
      expect(
        app.logs.last.message,
        contains('INSTALL_FAILED_INSUFFICIENT_STORAGE'),
      );
      expect(app.logs.last.message, isNot(contains('PlatformException')));
      expect(app.updateRequiresReinstall, isFalse);
    },
  );

  test(
    'the installer never receives an APK that changed after the signer check',
    () async {
      await app.prepareOrOpenUpdate();
      addTearDown(() => file.parent.delete(recursive: true));
      await file.writeAsBytes([4, 5, 6]);
      await app.prepareOrOpenUpdate();
      expect(app.updateReady, isFalse);
      expect(calls, ['checkUpdateSigner']);
    },
  );
}
