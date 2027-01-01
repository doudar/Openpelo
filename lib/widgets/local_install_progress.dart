import 'package:flutter/material.dart';

import '../providers/app_provider.dart';

/// Progress of the current local APK install. A null value is indeterminate.
class LocalInstallProgress extends StatelessWidget {
  const LocalInstallProgress({super.key, required this.install});

  final LocalApkInstall install;

  @override
  Widget build(BuildContext context) {
    final value = install.value;
    final style = Theme.of(context).textTheme.bodySmall;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                install.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: style,
              ),
            ),
            if (value != null) ...[
              const SizedBox(width: 12),
              Text('${(value * 100).floor()}%', style: style),
            ],
          ],
        ),
        const SizedBox(height: 6),
        LinearProgressIndicator(value: value, semanticsLabel: install.label),
      ],
    );
  }
}
