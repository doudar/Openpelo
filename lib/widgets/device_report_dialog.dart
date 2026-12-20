import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../services/device_report.dart';
import 'draggable_dialog.dart';

Future<bool> exportDeviceReport(DeviceReport report) async {
  final saved = await FilePicker.saveFile(
    dialogTitle: 'Export device report',
    fileName: 'openpelo-device-report.txt',
    bytes: Uint8List.fromList(utf8.encode(report.text)),
    mimeType: 'text/plain',
    type: FileType.custom,
    allowedExtensions: ['txt'],
  );
  return saved != null;
}

class DeviceReportDialog extends StatelessWidget {
  const DeviceReportDialog({super.key, required this.report});
  final Future<DeviceReport> report;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget heading(String text) => Padding(
      padding: const EdgeInsets.only(top: 16, bottom: 6),
      child: Text(
        text,
        style: theme.textTheme.titleMedium?.copyWith(
          color: theme.colorScheme.primary,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
    Widget row(MapEntry<String, String> item) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            flex: 2,
            child: Text(
              item.key,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(flex: 5, child: Text(item.value)),
        ],
      ),
    );

    return FutureBuilder<DeviceReport>(
      future: report,
      builder: (context, snapshot) {
        final data = snapshot.data;
        return DraggableDialog(
          width: 720,
          height: 690,
          leading: const Icon(Icons.fact_check_outlined),
          title: Text('Device report', style: theme.textTheme.titleLarge),
          actions: [const CloseButton()],
          footer: Padding(
            padding: const EdgeInsets.all(12),
            child: Align(
              alignment: Alignment.centerRight,
              child: FilledButton.icon(
                onPressed: data == null
                    ? null
                    : () async {
                        try {
                          await exportDeviceReport(data);
                        } catch (_) {
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('Could not save report.'),
                              ),
                            );
                          }
                        }
                      },
                icon: const Icon(Icons.save_alt),
                label: const Text('Export text'),
              ),
            ),
          ),
          child: snapshot.hasError
              ? const Center(
                  child: Text(
                    'Could not read the device. Reconnect and try again.',
                  ),
                )
              : data == null
              ? const Center(child: CircularProgressIndicator())
              : SelectionArea(
                  child: ListView(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 12,
                    ),
                    children: [
                      const Text(
                        'Review the app list before sharing. The report omits device IDs, network addresses and logs.',
                      ),
                      heading('Device'),
                      ...data.details.entries.map(row),
                      heading('Peloton services · Android user 0'),
                      ...data.services.entries.map(row),
                      heading(
                        'Third-party apps · package / version / installer',
                      ),
                      if (data.apps == null)
                        const Text('Unavailable')
                      else if (data.apps!.isEmpty)
                        const Text('None')
                      else
                        for (final app in data.apps!) Text(app),
                    ],
                  ),
                ),
        );
      },
    );
  }
}
