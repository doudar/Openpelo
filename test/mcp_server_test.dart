import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mcp_dart/mcp_dart.dart';
import 'package:openpelo/mcp/openpelo_tools.dart';
import 'package:openpelo/models/app_model.dart';
import 'package:openpelo/models/device_file_model.dart';
import 'package:openpelo/models/device_model.dart';
import 'package:openpelo/providers/app_provider.dart';
import 'package:openpelo/services/device_report.dart';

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
    app = _App();
    approve = (_, _) async => false;
  });
  tearDown(() async {
    await app.mcp.stop();
    app.dispose();
  });
  Future<void> start({
    bool control = false,
    McpProtocol protocol = McpProtocol.stable,
  }) async {
    await app.mcp.start(
      port: 0,
      allowControl: control,
      createServer: (active) => OpenPeloTools(
        app,
        active: active,
        approve: (action, details) => approve(action, details),
        openMirror: () {},
        previewReport: (_) {},
      ).build(),
    );
    client = McpClient(
      const Implementation(name: 'test', version: '1'),
      options: McpClientOptions(protocol: protocol),
    );
    addTearDown(client.close);
    await client.connect(
      StreamableHttpClientTransport(
        app.mcp.endpoint!,
        opts: StreamableHttpClientTransportOptions(
          requestInit: {
            'headers': {'Authorization': 'Bearer ${app.mcp.token}'},
          },
        ),
      ),
    );
  }

  Future<CallToolResult> call(
    String name, [
    Map<String, dynamic> args = const {},
  ]) => client.callTool(CallToolRequest(name: name, arguments: args));

  test(
    'loopback requires this start’s token and rejects browser origins',
    () async {
      await start();
      final token = app.mcp.token;
      final http = HttpClient();
      addTearDown(() => http.close(force: true));
      Future<int> send({String? key, String? origin}) async {
        final req = await http.postUrl(app.mcp.endpoint!);
        if (key != null) req.headers.set('authorization', 'Bearer $key');
        if (origin != null) req.headers.set('origin', origin);
        final response = await req.close();
        await response.drain<void>();
        return response.statusCode;
      }

      expect(app.mcp.endpoint!.host, '127.0.0.1');
      expect(await send(), 403);
      expect(await send(key: 'wrong'), 403);
      expect(await send(key: token, origin: 'https://example.org'), 403);
      await client.close();
      await app.mcp.stop();
      expect(app.mcp.token, isNull);
      await start();
      expect(app.mcp.token, isNot(token));
      expect(await send(key: token), 403);
    },
  );

  for (final protocol in [McpProtocol.stable, McpProtocol.legacy]) {
    test(
      '$protocol client discovers tools, guides, prompts and structured results',
      () async {
        await start(protocol: protocol);
        final tools = (await client.listTools()).tools;
        expect(tools, hasLength(48));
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
      expect(
        (await call('screenshot', {'serial': 'a'})).content.single,
        isA<ImageContent>(),
      );
      approve = (_, _) async {
        app.selectedDevice = app.devices.last;
        return true;
      };
      expect((await delete('/sdcard/safe')).isError, isTrue);
      expect(app.actions, ['com.example', '/sdcard/safe']);
    },
  );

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
