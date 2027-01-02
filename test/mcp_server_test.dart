import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mcp_dart/mcp_dart.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:openpelo/mcp/openpelo_tools.dart';
import 'package:openpelo/mcp/server_settings.dart';
import 'package:openpelo/models/app_model.dart';
import 'package:openpelo/models/device_file_model.dart';
import 'package:openpelo/models/device_model.dart';
import 'package:openpelo/providers/app_provider.dart';
import 'package:openpelo/services/device_report.dart';
import 'package:openpelo/services/peloton_restore.dart';

class _App extends AppProvider {
  final actions = <String>[];
  _App() {
    devices = [
      for (final serial in ['a', 'b'])
        DeviceModel(
          serial: serial,
          status: 'device',
          transport: 'usb',
          apiLevel: 29,
        ),
    ];
    selectedDevice = devices.first;
  }
  @override
  Future<int> installCatalogApps(
    List<AppModel> apps,
    Future<bool> Function(String) onConfirmReinstall,
  ) async {
    if (await onConfirmReinstall('conflict')) actions.add('removed');
    actions.addAll(apps.map((app) => app.name));
    return apps.length;
  }

  @override
  Future<DeviceReport> readDeviceReport(DeviceModel device) async =>
      DeviceReport({'Model': 'Bike+'}, {'Netflix': 'Missing'}, []);
  List<PelotonRestoreItem> restoreItems = [];
  bool restoreWorks = true;
  @override
  Future<PelotonRestorePlan?> readPelotonRestorePlan(
    DeviceModel device,
  ) async => PelotonRestorePlan(
    PelotonState(readAt: DateTime.utc(2026, 12, 31), home: null, packages: {}),
    restoreItems,
  );
  @override
  Future<Map<String, bool>> restorePeloton(
    DeviceModel device,
    List<PelotonRestoreItem> items,
  ) async {
    actions.addAll(items.map((item) => item.label));
    return {for (final item in items) item.label: restoreWorks};
  }

  @override
  Future<String?> getDefaultLauncherComponent() async => 'example/.Main';
  @override
  Future<bool> launchInstalledApp(String packageName) async {
    actions.add(packageName);
    return true;
  }

  @override
  Future<Uint8List?> getScreenShotBytes() async =>
      Uint8List.fromList([137, 80, 78, 71]);
  @override
  Future<bool> takeScreenshot() async => true;
  @override
  Future<bool> toggleRecording() async => true;
  @override
  Future<List<DeviceFileEntry>> listDeviceFiles(
    String deviceSerial,
    String path,
  ) async => [
    for (final name in ['safe', 'link'])
      DeviceFileEntry(
        name: name,
        path: '$path/$name',
        isDirectory: false,
        isSymlink: name == 'link',
      ),
  ];
  @override
  Future<bool> deleteDeviceEntry(
    String deviceSerial,
    DeviceFileEntry entry,
  ) async {
    actions.add(entry.path);
    return true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // The Flutter test binding stubs all HTTP calls with a 400, even loopback.
  final previous = HttpOverrides.current;
  HttpOverrides.global = null;
  tearDownAll(() => HttpOverrides.global = previous);
  late _App app;
  late McpClient client;
  late Future<bool> Function(String, String) approve;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    app = _App();
    approve = (_, _) async => false;
  });
  tearDown(() async {
    await app.mcp.stop();
    app.dispose();
  });
  McpServer createServer(bool Function() active) => OpenPeloTools(
    app,
    active: active,
    approve: (action, details) => approve(action, details),
    openMirror: () => app.actions.add('mirror'),
    previewReport: (_) {},
  ).build();

  Future<void> connect(McpProtocol protocol) async {
    client = McpClient(
      const Implementation(name: 'test', version: '1'),
      options: McpClientOptions(protocol: protocol),
    );
    addTearDown(client.close);
    await client.connect(StreamableHttpClientTransport(app.mcp.endpoint!));
  }

  Future<void> start({
    bool control = false,
    McpProtocol protocol = McpProtocol.stable,
  }) async {
    await app.mcp.start(
      port: 0,
      allowControl: control,
      createServer: createServer,
    );
    expect(app.mcp.error, isNull);
    await connect(protocol);
  }

  Future<CallToolResult> call(
    String name, [
    Map<String, dynamic> args = const {},
  ]) => client.callTool(CallToolRequest(name: name, arguments: args));

  test(
    'plain local requests succeed and forged hosts and browser origins fail',
    () async {
      await start();
      final http = HttpClient();
      addTearDown(() => http.close(force: true));
      Future<int> send({String? host, String? origin}) async {
        final req = await http.postUrl(app.mcp.endpoint!);
        if (host != null) req.headers.set(HttpHeaders.hostHeader, host);
        if (origin != null) req.headers.set('origin', origin);
        req.headers.contentType = ContentType.json;
        req.headers.set(
          HttpHeaders.acceptHeader,
          'application/json, text/event-stream',
        );
        req.write(
          '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","capabilities":{},"clientInfo":{"name":"test","version":"1"}}}',
        );
        final response = await req.close();
        await response.drain<void>();
        return response.statusCode;
      }

      expect(app.mcp.endpoint!.host, '127.0.0.1');
      expect(await send(), 200);
      expect(await send(origin: 'https://example.org'), 403);
      expect(await send(origin: 'null'), 403);
      expect(await send(origin: app.mcp.endpoint!.origin), 403);
      expect(await send(host: 'example.org'), 403);
      expect(await send(host: '127.0.0.1:1'), 403);
    },
  );

  test(
    'callbacks from the old listener stay invalid across restarts',
    () async {
      final sessions = <bool Function()>[];
      Future<void> open() async {
        await app.mcp.start(
          allowControl: true,
          port: 0,
          createServer: (active) {
            sessions.add(active);
            return createServer(active);
          },
        );
        await connect(McpProtocol.stable);
      }

      await open();
      final first = sessions.first;
      expect(first(), isTrue);
      await client.close();
      await app.mcp.stop();
      expect(first(), isFalse);
      await open();
      expect(sessions.last(), isTrue);
      expect(first(), isFalse);
    },
  );

  for (final control in [false, true]) {
    test(
      'relaunch restores local access with control=$control until explicitly stopped',
      () async {
        await app.mcp.restore(port: 0, createServer: createServer);
        expect(app.mcp.running, isFalse);
        await start(control: control);
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getKeys().map(prefs.get), [
          control ? 'control' : 'readOnly',
        ]);
        await client.close();
        app.dispose();
        app = _App();
        await app.mcp.restore(port: 0, createServer: createServer);
        expect(app.mcp.error, isNull);
        expect(app.mcp.running, isTrue);
        expect(app.mcp.control, control);
        await connect(McpProtocol.stable);
        expect(
          (await call('list_devices')).structuredContent!['mode'],
          control ? 'control' : 'read-only',
        );
        await client.close();
        await app.mcp.stop();
        expect(await McpAccess.load(), isNull);
        app.dispose();
        app = _App();
        await app.mcp.restore(port: 0, createServer: createServer);
        expect(app.mcp.running, isFalse);
        expect(app.mcp.enabled, isFalse);
      },
    );
  }

  test('busy startup port keeps the local access mode for a retry', () async {
    await McpAccess.control.save();
    final blocker = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = blocker.port;
    try {
      await app.mcp.restore(port: port, createServer: createServer);
      expect(app.mcp.running, isFalse);
      expect(app.mcp.enabled, isTrue);
      expect(app.mcp.error, contains('127.0.0.1:$port'));
    } finally {
      await blocker.close();
    }
    await app.mcp.restore(port: port, createServer: createServer);
    expect(app.mcp.error, isNull);
    expect(app.mcp.control, isTrue);
  });

  test(
    'unknown modes and previous authenticated startup flags do not grant local access',
    () async {
      for (final prefs in [
        {'mcp_server_enabled': true},
        {'mcp_local_access_mode': 'unknown'},
        {'mcp_local_access_mode': true},
      ]) {
        SharedPreferences.setMockInitialValues(prefs);
        await app.mcp.restore(port: 0, createServer: createServer);
        expect(app.mcp.running, isFalse);
        expect(app.mcp.control, isFalse);
        expect(app.mcp.enabled, isFalse);
      }
    },
  );

  for (final protocol in [McpProtocol.stable, McpProtocol.legacy]) {
    test(
      '$protocol client discovers tools, guides, prompts and structured results',
      () async {
        await start(protocol: protocol);
        final tools = (await client.listTools()).tools;
        expect(tools, hasLength(50));
        final reference = await File('docs/mcp.md').readAsString();
        for (final tool in tools) {
          expect(reference, contains('`${tool.name}`'));
        }
        expect(
          tools
              .singleWhere((t) => t.name == 'delete_entry')
              .annotations!
              .destructiveHint,
          isTrue,
        );
        expect((await client.listPrompts()).prompts, hasLength(2));
        expect((await client.listResources()).resources, hasLength(2));
        final resource = await client.readResource(
          const ReadResourceRequest(uri: 'openpelo://guides/usb'),
        );
        expect(resource.contents.single.toJson()['text'], contains('USB'));
        expect(
          (await call('list_devices')).structuredContent!['selected'],
          'a',
        );
        final report = await call('device_report', {'serial': 'a'});
        expect(report.structuredContent!['details']['Model'], 'Bike+');
        expect(
          (await call('launch_app', {
            'serial': 'a',
            'package': 'com.example',
          })).isError,
          isTrue,
        );
        expect(app.actions, isEmpty);
      },
    );
  }

  test('the catalog says what an app needs and where it works', () async {
    app.availableApps = {
      'Stream': AppModel(
        name: 'Stream',
        description: '',
        url: '',
        needs: 'a media server',
        worksOn: ['Bike+'],
        unconfirmedOn: ['Tread'],
      ),
    };
    await start();
    final result = (await call('catalog', {'serial': 'a'})).structuredContent!;
    final item = (result['apps'] as List).single as Map;
    expect(item['needs'], 'a media server');
    expect(item['works_on'], ['Bike+']);
    expect(item['unconfirmed_on'], ['Tread']);
  });

  test('read-only clients cannot view the tablet screen', () async {
    await start();
    approve = (_, _) async => true;
    for (final name in ['screenshot', 'mirror_screen']) {
      expect((await call(name, {'serial': 'a'})).isError, isTrue);
    }
    expect(app.actions, isEmpty);
  });

  test('control allows repeated screen views without approval', () async {
    await start(control: true);
    final prompts = <String>[];
    approve = (action, _) async {
      prompts.add(action);
      return false;
    };
    for (final name in ['screenshot', 'mirror_screen']) {
      expect((await call(name, {'serial': 'b'})).isError, isTrue);
    }
    for (var i = 0; i < 2; i++) {
      final shot = await call('screenshot', {'serial': 'a'});
      expect(shot.content.single, isA<ImageContent>());
      expect((await call('mirror_screen', {'serial': 'a'})).isError, isFalse);
    }
    expect(app.actions, ['mirror', 'mirror']);
    expect(prompts, isEmpty);

    expect((await call('save_screenshot', {'serial': 'a'})).isError, isTrue);
    expect(
      (await call('record_screen', {'serial': 'a', 'action': 'start'})).isError,
      isTrue,
    );
    expect(prompts, hasLength(2));
  });

  test(
    'an approval holds the tool lock and a denied action releases it',
    () async {
      await start(control: true);
      final waiting = Completer<void>();
      final response = Completer<bool>();
      approve = (_, _) {
        waiting.complete();
        return response.future;
      };
      final pending = call('delete_entry', {
        'serial': 'a',
        'path': '/sdcard/safe',
      });
      await waiting.future;
      final busy = await call('launch_app', {
        'serial': 'a',
        'package': 'com.example',
      });
      expect(busy.isError, isTrue);
      response.complete(false);
      expect((await pending).isError, isTrue);
      expect(app.actions, isEmpty);
      expect((await call('list_devices')).isError, isFalse);
    },
  );
  test(
    'MCP discloses the plugin change when Netflix could be installed',
    () async {
      await start(control: true);
      final prompts = <String>[];
      approve = (action, _) async {
        prompts.add(action);
        return false;
      };
      app.availableApps = {
        'Video': AppModel(
          name: 'Video',
          description: '',
          url: '',
          packageId: 'com.netflix.mediaclient',
        ),
        'Other': AppModel(name: 'Other', description: '', url: ''),
      };
      await call('install_catalog_app', {'serial': 'a', 'name': 'Other'});
      await call('install_catalog_app', {'serial': 'a', 'name': 'Video'});
      await call('install_catalog_batch', {
        'serial': 'a',
        'names': ['Video', 'Other'],
      });
      await call('install_local_apk', {'serial': 'a'});
      expect(prompts, hasLength(4));
      expect(prompts.first, isNot(contains('Netflix')));
      expect(
        prompts.skip(1),
        everyElement(contains('disables the Peloton plugin')),
      );
      expect(app.actions, isEmpty);
    },
  );
  test(
    'batch installs require compatible names and never consent to removing a conflict',
    () async {
      await start(control: true);
      approve = (_, _) async => true;
      app.availableApps = {
        for (final name in ['One', 'Two'])
          name: AppModel(
            name: name,
            description: '',
            url: 'https://example.com/app.apk',
          ),
      };
      Future<CallToolResult> install(List<String> names) =>
          call('install_catalog_batch', {'serial': 'a', 'names': names});
      expect((await install(['One', 'Missing'])).isError, isTrue);
      expect(app.actions, isEmpty);
      expect(
        (await install(['Two', 'One'])).structuredContent!['installed'],
        2,
      );
      expect(app.actions, ['Two', 'One']);
    },
  );
  test(
    'control validates inputs, gates destructive actions and checks target again after consent',
    () async {
      await start(control: true);
      Future<CallToolResult> delete(String path) =>
          call('delete_entry', {'serial': 'a', 'path': path});
      expect(
        (await call('launch_app', {
          'serial': 'b',
          'package': 'com.example',
        })).isError,
        isTrue,
      );
      expect((await delete('/sdcard/safe')).isError, isTrue);
      approve = (_, _) async => true;
      for (final path in [
        '/sdcard',
        '/sdcard/../system',
        '/sdcard/link',
        '/sdcard/missing',
        '/other',
      ]) {
        expect((await delete(path)).isError, isTrue);
      }
      expect(
        (await call('developer_settings', {
          'serial': 'a',
          'setting': 'wireless_debugging',
        })).isError,
        isTrue,
      );
      expect(app.actions, isEmpty);
      expect(
        (await call('launch_app', {
          'serial': 'a',
          'package': 'com.example',
        })).isError,
        isFalse,
      );
      expect((await delete('/sdcard/safe')).isError, isFalse);
      approve = (_, _) async {
        app.selectedDevice = app.devices.last;
        return true;
      };
      expect((await delete('/sdcard/safe')).isError, isTrue);
      expect(app.actions, ['com.example', '/sdcard/safe']);
    },
  );

  test('restores only listed Peloton items after approval', () async {
    const home = PelotonRestoreItem(
      PelotonRestoreAction.savedHome,
      'com.peloton.launcher/.Home',
      changedSinceSnapshot: true,
    );
    const plugin = PelotonRestoreItem(
      PelotonRestoreAction.enable,
      'com.onepeloton.systempluginui',
      changedSinceSnapshot: false,
    );
    const pluginId = 'enable:com.onepeloton.systempluginui';
    app.restoreItems = [plugin, home];
    await start(control: true);
    Future<CallToolResult> restore(List<String> items) =>
        call('restore_peloton', {'serial': 'a', 'items': items});

    // Only Peloton tablets have a snapshot.
    expect((await call('peloton_changes', {'serial': 'a'})).isError, isTrue);
    app.devices = [
      DeviceModel(
        serial: 'a',
        status: 'device',
        transport: 'usb',
        manufacturer: 'Peloton',
      ),
    ];
    app.selectedDevice = app.devices.first;
    final changes = (await call('peloton_changes', {
      'serial': 'a',
    })).structuredContent!;
    expect(changes['items'], [
      {'id': pluginId, 'action': plugin.label, 'changedSinceSnapshot': false},
      {
        'id': 'savedHome:com.peloton.launcher/.Home',
        'action': home.label,
        'changedSinceSnapshot': true,
      },
    ]);

    expect((await restore([pluginId])).isError, isTrue);
    expect(app.actions, isEmpty);
    approve = (_, _) async => true;
    expect((await restore(['enable:com.android.shell'])).isError, isTrue);
    expect((await restore([pluginId, 'enable:gone'])).isError, isTrue);
    expect(app.actions, isEmpty);
    expect((await restore([pluginId])).isError, isFalse);
    expect(app.actions, [plugin.label]);
    app.restoreWorks = false;
    expect((await restore([pluginId])).isError, isTrue);
  });

  test(
    'malformed package, extra arguments and missing serial fail before execution',
    () async {
      await start(control: true);
      for (final args in [
        {'serial': 'a', 'package': 'com.example;id'},
        {'serial': 'a', 'package': 'com.example', 'extra': 'bad'},
        {'package': 'com.example'},
      ]) {
        try {
          expect((await call('launch_app', args)).isError, isTrue);
        } on McpError {
          // Invalid parameters can also be rejected by the protocol layer.
        }
      }
      expect(app.actions, isEmpty);
    },
  );
}
