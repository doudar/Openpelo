import 'package:flutter/material.dart';

Future<bool> showReinstallConfirmDialog(
  BuildContext context,
  String appName,
) async {
  if (!context.mounted) return false;
  final colorScheme = Theme.of(context).colorScheme;
  return await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Signature Mismatch'),
          scrollable: true,
          content: Text(
            'An installed app shares the package ID of $appName but has a different signature. '
            'It may be a different app or fork.\n\n'
            'Choose Cancel to keep your data and look for an update from the original source. '
            'Uninstall & Reinstall deletes the installed app and its local data, even if the new installation fails.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(true),
              style: TextButton.styleFrom(foregroundColor: colorScheme.error),
              child: const Text('Uninstall & Reinstall'),
            ),
          ],
        ),
      ) ??
      false;
}
