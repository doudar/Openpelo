import 'package:flutter/material.dart';

import '../../models/device_model.dart';
import '../../theme/app_theme.dart';

/// Warns when the wizard's target isn't identified as a Peloton, such as a
/// phone that is plugged into the same computer.
class WizardDeviceNotice extends StatelessWidget {
  const WizardDeviceNotice({super.key, required this.device});

  final DeviceModel device;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: theme.colorScheme.tertiaryContainer.withValues(alpha: 0.65),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.warning.withValues(alpha: 0.5)),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.warning_amber_rounded,
            size: 20,
            color: AppColors.warning,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              '${device.displayName} is not identified as a Peloton. '
              'If this is the tablet you want to set up, continue and choose its apps yourself. '
              'Otherwise, connect your Peloton and choose it in Step 2.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onTertiaryContainer,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
