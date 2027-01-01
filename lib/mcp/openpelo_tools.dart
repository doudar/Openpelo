import 'dart:convert';
import 'dart:io';

import 'package:mcp_dart/mcp_dart.dart';

import '../models/device_model.dart';
import '../models/device_file_model.dart';
import '../providers/app_provider.dart';
import '../services/adb_service.dart';
import '../services/device_file_parser.dart';
import '../services/peloton_restore.dart';

part 'app_tools.dart';
part 'device_tools.dart';
part 'file_tools.dart';

typedef _Args = Map<String, dynamic>;
typedef _Action = Future<Object> Function(_Args args, void Function() check);

class _ToolError implements Exception {
  final String message;
  const _ToolError(this.message);
}

final _serial = JsonSchema.string(
  minLength: 1,
  maxLength: 255,
  description:
      'Exact online ADB serial from list_devices. Must match the selection.',
);
final _package = JsonSchema.string(
  maxLength: 255,
  pattern: r'^[A-Za-z]\w*(?:\.[A-Za-z]\w*)*$',
);
final _flag = JsonSchema.boolean();

void _require(bool condition, String message) {
  if (!condition) throw _ToolError(message);
}

/// Binds one SDK session to the running desktop app. Tools share the GUI's
/// catalog, ADB client, device selection, consent UI and download preferences.
class OpenPeloTools {
  OpenPeloTools(
    this.app, {
    required this.active,
    required this.approve,
    required this.openMirror,
    required this.previewReport,
  });

  final AppProvider app;
  final bool Function() active;
  final Future<bool> Function(String action, String details) approve;
  final void Function() openMirror;
  final void Function(DeviceModel device) previewReport;
  late final McpServer _server;

  McpServer build() {
    _server = McpServer(
      Implementation(name: 'openpelo', version: app.currentAppVersion ?? 'dev'),
    );
    _connections();
    _apps();
    _device();
    _files();
    _guides();
    return _server;
  }

  void _tool(
    String name,
    String description,
    _Action run, {
    Map<String, JsonSchema> fields = const {},
    Set<String> optional = const {},
    bool targeted = true,
    bool write = false,
    String? confirm,
    String? Function(_Args)? approvalNote,
    bool destructive = false,
  }) {
    final properties = {if (targeted) 'serial': _serial, ...fields};
    final control = write || confirm != null || destructive;
    assert(!destructive || confirm != null);
    _server.registerTool(
      name,
      description: [
        description,
        if (control) 'Requires control mode.',
        if (confirm != null) 'Requires approval in OpenPelo.',
      ].join(' '),
      inputSchema: JsonSchema.object(
        properties: properties,
        required: properties.keys.where((k) => !optional.contains(k)).toList(),
        additionalProperties: false,
      ),
      annotations: ToolAnnotations(
        readOnlyHint: !control,
        destructiveHint: destructive,
      ),
      callback: (args, extra) async {
        final host = app.mcp;
        CallToolResult error(String message) => CallToolResult(
          isError: true,
          content: [TextContent(text: message)],
        );
        if (!active()) return error('Server stopped.');
        if (control && !host.control) {
          return error('Read-only session. Restart with control enabled.');
        }
        if (!host.begin(name)) {
          return error('Another OpenPelo tool is running. Retry later.');
        }
        try {
          final target = app.selectedDevice;
          // Recheck after every prompt or asynchronous lookup, before work
          // that would otherwise act on a newly selected tablet.
          void check() {
            _require(active(), 'Session ended.');
            _require(
              !app.isBusy && !app.usingLocalDevice,
              'OpenPelo is busy or in local mode.',
            );
            if (targeted) {
              _require(
                target != null &&
                    target.serial == args['serial'] &&
                    target.status == 'device' &&
                    target == app.selectedDevice &&
                    app.devices.contains(target),
                'Select the online device first. Check list_devices.',
              );
            }
          }

          check();
          if (confirm != null) {
            final details = [
              for (final item in args.entries)
                if (item.key != 'code')
                  '${item.key} = ${jsonEncode(item.value)}',
            ].join('\n');
            final action = [confirm, ?approvalNote?.call(args)].join('\n\n');
            _require(await approve(action, details), 'Declined in OpenPelo.');
            check();
          }
          final result = await run(args, check);
          if (result is CallToolResult) return result;
          if (result == false) {
            return error(
              'Operation failed or canceled. Check OpenPelo activity.',
            );
          }
          return CallToolResult.fromStructuredContent(
            result is _Args ? result : {'result': result},
          );
        } on _ToolError catch (e) {
          return error(e.message);
        } catch (_) {
          // Never return raw process arguments, local paths or exception traces.
          return error(
            'OpenPelo could not complete $name. Check the desktop activity panel.',
          );
        } finally {
          host.finish();
        }
      },
    );
  }

  void _connections() {
    _tool(
      'list_devices',
      'List devices, serials, connection states and current selection.',
      (a, check) async {
        if (a['refresh'] == true) await app.refresh();
        return {
          'mode': app.mcp.control ? 'control' : 'read-only',
          'selected': app.selectedDevice?.serial,
          'devices': [
            for (final d in app.devices)
              {
                'serial': d.serial,
                'model': d.name,
                'status': d.status,
                'transport': d.transport,
                'android': d.androidVersion,
                'api': d.apiLevel,
                'abis': d.supportedAbis,
              },
          ],
        };
      },
      targeted: false,
      fields: {'refresh': _flag},
      optional: {'refresh'},
    );

    _tool(
      'select_device',
      'Select one of the online devices in OpenPelo.',
      (a, check) async {
        final device = app.devices
            .where((d) => d.serial == a['serial'] && d.status == 'device')
            .firstOrNull;
        _require(
          device != null && !app.isRecording,
          'Device unavailable or recording active.',
        );
        app.selectDevice(device!);
        return {'selected': app.selectedDevice?.serial};
      },
      targeted: false,
      write: true,
      fields: {'serial': JsonSchema.string(minLength: 1, maxLength: 255)},
    );

    _tool(
      'usb_diagnostics',
      'Check USB detection and ADB authorization.',
      (a, check) async {
        final state = await app.inspectUsbConnection();
        return {
          'usb': state.usb.name,
          'adb': state.adb.name,
          'model': state.targetName,
          'windows': state.isWindows,
        };
      },
      targeted: false,
    );
    _tool(
      'connect_usb',
      'Detect authorized USB devices using desktop ADB and refresh the selection.',
      (a, check) async {
        await app.refresh();
        return {
          'usb': [
            for (final device in app.devices)
              if (device.transport == 'usb') device.serial,
          ],
          'status': app.statusMessage,
          'selected': app.selectedDevice?.serial,
        };
      },
      targeted: false,
      write: true,
    );
    _tool(
      'discover_wireless',
      'List local ADB services advertised by mDNS.',
      (a, check) async => {'services': await app.discoverWirelessServices()},
      targeted: false,
    );
    _tool(
      'enable_wifi_via_usb',
      'Enable ADB over Wi-Fi on a USB target and verify it before unplugging.',
      (a, check) async {
        final ip = await app.enableWirelessViaUsb(a['serial']);
        _require(ip != null, 'Unable to verify Wi-Fi. Keep USB connected.');
        return {'verified': true, 'address': '$ip:5555'};
      },
      confirm:
          'Enable ADB on port 5555 on this tablet? Use only a trusted network.',
    );

    final port = JsonSchema.integer(minimum: 1, maximum: 65535);
    _tool(
      'connect_wireless',
      'Connect to a tablet on your LAN. For Android 11+ pairing, supply pairingPort and code together. The connection port can be supplied separately after pairing.',
      (a, check) async {
        final ip = a['ip'] as String;
        final address = InternetAddress.tryParse(ip);
        final bytes = address?.rawAddress;
        _require(
          bytes != null &&
              bytes.length == 4 &&
              address!.address == ip &&
              (bytes[0] == 10 ||
                  (bytes[0] == 172 && bytes[1] >= 16 && bytes[1] <= 31) ||
                  (bytes[0] == 192 && bytes[1] == 168)),
          'Use the private IPv4 address shown on your tablet.',
        );
        _require(
          (a['pairingPort'] == null) == (a['code'] == null) &&
              (a['port'] != null || a['code'] != null),
          'Supply a connection port or both pairing values.',
        );
        final result = await app.connectWireless(
          ip,
          a['pairingPort']?.toString() ?? '',
          a['code'] ?? '',
          a['port']?.toString() ?? '',
        );
        _require(
          !result.startsWith('Wireless connection failed'),
          'Could not pair or connect. Check OpenPelo.',
        );
        if (a['port'] != null) {
          _require(
            app.devices.any(
              (d) => d.serial == '$ip:${a["port"]}' && d.status == 'device',
            ),
            'The connection was requested but is not online. Refresh list_devices.',
          );
        }
        return {'status': result};
      },
      targeted: false,
      confirm: 'Pair or connect to this Android tablet?',
      fields: {
        'ip': JsonSchema.string(maxLength: 15, pattern: r'^[0-9.]+$'),
        'port': port,
        'pairingPort': port,
        'code': JsonSchema.string(pattern: r'^[0-9]{6}$'),
      },
      optional: {'port', 'pairingPort', 'code'},
    );
  }

  void _guides() {
    for (final entry in {
      'usb': 'usb_debug_steps.json',
      'wireless': 'wireless_adb_steps.json',
    }.entries) {
      final url = 'openpelo://guides/${entry.key}';
      _server.registerResource(
        '${entry.key} setup',
        url,
        (
          mimeType: 'application/json',
          description: 'OpenPelo connection guide',
        ),
        (uri, extra) async => ReadResourceResult(
          contents: [
            ResourceContents.fromJson({
              'uri': url,
              'mimeType': 'application/json',
              'text': jsonEncode(await app.loadGuide(entry.value)),
            }),
          ],
        ),
      );
    }
    _server.registerPrompt(
      'troubleshoot_connection',
      description:
          'Diagnose authorization and Wi-Fi setup without changing the device.',
      callback: (args, extra) async => GetPromptResult(
        messages: [
          PromptMessage(
            role: PromptMessageRole.user,
            content: TextContent(
              text:
                  'Run list_devices and usb_diagnostics. Consult openpelo://guides/usb and openpelo://guides/wireless. Explain the least disruptive next step for this Android version. Keep USB connected until verified. Do not change settings.',
            ),
          ),
        ],
      ),
    );
    _server.registerPrompt(
      'review_device',
      description: 'Review packages, launcher and overlay status privately.',
      callback: (args, extra) async => GetPromptResult(
        messages: [
          PromptMessage(
            role: PromptMessageRole.user,
            content: TextContent(
              text:
                  'Use list_devices and device_report for the selected tablet. Summarize launcher, storage, Netflix plugin and Grupetto overlay. Distinguish unavailable from missing. Omit device IDs, addresses and unrelated apps. Make no changes.',
            ),
          ),
        ],
      ),
    );
  }
}
