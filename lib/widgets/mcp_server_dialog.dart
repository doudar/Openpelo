import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../mcp/openpelo_tools.dart';
import '../models/device_model.dart';
import '../providers/app_provider.dart';
import 'device_report_dialog.dart';
import 'screen_mirror_dialog.dart';

void showDeviceReport(
  BuildContext context,
  AppProvider app,
  DeviceModel device,
) {
  final report = app.readDeviceReport(device);
  showDialog<void>(
    context: context,
    builder: (_) => DeviceReportDialog(report: report),
  );
}

void showMcpSettings(BuildContext home, AppProvider app) {
  final host = app.mcp;
  var allowControl = false;
  String? error;
  String? copied;

  Future<bool> approve(String action, String details) async {
    if (!home.mounted) return false;
    return await showDialog<bool>(
          context: home,
          barrierDismissible: false,
          builder: (context) => AlertDialog(
            scrollable: true,
            title: const Text('MCP request'),
            content: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(action),
                if (details.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  SelectableText(
                    details,
                    style: const TextStyle(fontFamily: 'monospace'),
                  ),
                ],
              ],
            ),
            actions: [
              TextButton(
                autofocus: true,
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Deny'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Allow once'),
              ),
            ],
          ),
        ) ??
        false;
  }

  showDialog<void>(
    context: home,
    builder: (dialog) => StatefulBuilder(
      builder: (context, update) {
        Future<void> toggle() async {
          update(() {
            error = null;
            copied = null;
          });
          try {
            if (host.running) {
              await host.stop();
            } else {
              await host.start(
                allowControl: allowControl,
                createServer: (active) => OpenPeloTools(
                  app,
                  active: () => active() && home.mounted,
                  approve: approve,
                  openMirror: () => unawaited(
                    showDialog<void>(
                      context: home,
                      builder: (_) => const ScreenMirrorDialog(),
                    ),
                  ),
                  previewReport: (device) =>
                      showDeviceReport(home, app, device),
                ).build(),
              );
            }
          } on SocketException {
            if (context.mounted) {
              update(
                () => error =
                    'Could not listen on 127.0.0.1:4768. Check whether another instance is running.',
              );
            }
          } catch (_) {
            if (context.mounted) {
              update(
                () => error = 'Could not change server status. Try again.',
              );
            }
          }
        }

        Widget copy(String label, String value) => OutlinedButton.icon(
          icon: Icon(copied == label ? Icons.check : Icons.copy, size: 18),
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: value));
            if (context.mounted) update(() => copied = label);
          },
          label: Text(copied == label ? 'Copied $label' : 'Copy $label'),
        );
        return ListenableBuilder(
          listenable: host,
          builder: (context, _) {
            final theme = Theme.of(context);
            return AlertDialog(
              scrollable: true,
              title: const Text('MCP server'),
              content: SizedBox(
                width: 470,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Icon(
                          host.running ? Icons.link : Icons.link_off,
                          color: theme.colorScheme.primary,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            host.running
                                ? (host.control
                                      ? 'Running · Control enabled'
                                      : 'Running · Read only')
                                : 'Stopped',
                            style: theme.textTheme.titleMedium,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    if (!host.running) ...[
                      const Text(
                        'Let a trusted assistant on this computer use OpenPelo. Read-only access includes device serials, installed apps, shared file names and diagnostics.',
                      ),
                      const SizedBox(height: 12),
                      SwitchListTile.adaptive(
                        contentPadding: EdgeInsets.zero,
                        value: allowControl,
                        onChanged: host.transitioning
                            ? null
                            : (v) => update(() => allowControl = v),
                        title: const Text('Allow control'),
                        subtitle: const Text(
                          'Clients can operate the screen and change the tablet. Sensitive tools such as uninstall, file deletion and screenshots ask for approval here.',
                        ),
                      ),
                      const SizedBox(height: 12),
                      const Text(
                        'The server listens only on this computer. Starting creates a new bearer token.',
                      ),
                    ] else ...[
                      const Text(
                        'Choose Streamable HTTP in your MCP client and use this endpoint.',
                      ),
                      const SizedBox(height: 8),
                      SelectableText(
                        host.endpoint.toString(),
                        style: theme.textTheme.titleMedium,
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 10,
                        runSpacing: 6,
                        children: [
                          copy('URL', host.endpoint.toString()),
                          copy('token', host.token!),
                        ],
                      ),
                      const SizedBox(height: 12),
                      const Text(
                        'Use the token as the bearer credential. Keep it private. Closing this dialog leaves the server running. Stop the server to revoke access.',
                      ),
                      if (host.operation != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: Text('In progress · ${host.operation}'),
                        ),
                    ],
                    if (error != null)
                      Text(
                        error!,
                        style: TextStyle(color: theme.colorScheme.error),
                      ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Close'),
                ),
                FilledButton(
                  onPressed: host.transitioning ? null : toggle,
                  child: Text(host.running ? 'Stop server' : 'Start server'),
                ),
              ],
            );
          },
        );
      },
    ),
  );
}
