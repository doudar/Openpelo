import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../providers/app_provider.dart';
import '../../theme/app_theme.dart';
import 'wizard_device_notice.dart';
import 'wizard_media_card.dart';

class WizardStepUsbDebugging extends StatelessWidget {
  static final Uri tutorialVideoUri = Uri.parse(
    'https://www.youtube.com/watch?v=Fc8EaQflems',
  );

  final VoidCallback onNext;
  final VoidCallback onSkipToChooseApps;

  const WizardStepUsbDebugging({
    super.key,
    required this.onNext,
    required this.onSkipToChooseApps,
  });

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<AppProvider>();
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final connectedDevice = provider.selectedDevice;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 960),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (connectedDevice != null &&
                        !connectedDevice.isPeloton) ...[
                      WizardDeviceNotice(device: connectedDevice),
                      const SizedBox(height: 16),
                    ] else if (connectedDevice != null) ...[
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 12,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.success.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: AppColors.success.withValues(alpha: 0.4),
                          ),
                        ),
                        child: Wrap(
                          spacing: 12,
                          runSpacing: 10,
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.check_circle,
                                  color: AppColors.success,
                                ),
                                const SizedBox(width: 10),
                                Flexible(
                                  child: Text(
                                    'Connected to ${connectedDevice.displayName}',
                                    style: theme.textTheme.titleSmall?.copyWith(
                                      color: AppColors.success,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            FilledButton.icon(
                              onPressed: onSkipToChooseApps,
                              style: FilledButton.styleFrom(
                                backgroundColor: AppColors.success,
                                foregroundColor: Colors.white,
                              ),
                              icon: const Icon(Icons.fast_forward, size: 18),
                              label: const Text(
                                'Peloton detected — Skip to Choose Apps',
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                    ],
                    Wrap(
                      spacing: 12,
                      runSpacing: 8,
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Step 1: Enable USB Debugging on Your Peloton',
                              style: theme.textTheme.titleLarge?.copyWith(
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Follow these 3 quick steps on your Peloton touchscreen so OpenPelo can communicate with it.',
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                        TextButton.icon(
                          onPressed: () => launchUrl(
                            tutorialVideoUri,
                            mode: LaunchMode.externalApplication,
                          ),
                          icon: const Icon(Icons.ondemand_video, size: 18),
                          label: const Text('Watch Video Walkthrough'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    const _UsbDebugInstructionCard(
                      stepNumber: '1',
                      title: 'Open Android Device Settings',
                      description:
                          'From the Peloton screen, tap the top-right Settings / three-dots (⋮) menu and choose Device Settings.',
                      assetPath: 'assets/wizard/step1_device_settings.webp',
                      altText:
                          'Peloton screen top-right Settings menu opening Device Settings',
                    ),
                    const SizedBox(height: 14),
                    const _UsbDebugInstructionCard(
                      stepNumber: '2',
                      title: 'Unlock Developer Options',
                      description:
                          'Open About tablet (or Device Preferences → About) and tap Build number 7 times until "You are now a developer" appears.',
                      assetPath: 'assets/wizard/step1_build_number.webp',
                      altText:
                          'Android About tablet screen tapping Build number seven times',
                    ),
                    const SizedBox(height: 14),
                    const _UsbDebugInstructionCard(
                      stepNumber: '3',
                      title: 'Turn On USB Debugging',
                      description:
                          'Go back to Device Settings → Developer options (or System → Developer options) and toggle USB debugging ON. Your switch should look like the one in the red box.',
                      assetPath: 'assets/wizard/step1_usb_debugging.webp',
                      altText:
                          'Developer options screen with the USB debugging switch ON',
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          decoration: BoxDecoration(
            color: colorScheme.surfaceContainerLowest,
            border: Border(top: BorderSide(color: colorScheme.outlineVariant)),
          ),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 960),
              child: Align(
                alignment: Alignment.centerRight,
                child: FilledButton.icon(
                  onPressed: onNext,
                  icon: const Icon(Icons.arrow_forward, size: 18),
                  label: const Text(
                    'Next: Connect Peloton',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _UsbDebugInstructionCard extends StatelessWidget {
  final String stepNumber;
  final String title;
  final String description;
  final String assetPath;
  final String altText;

  const _UsbDebugInstructionCard({
    required this.stepNumber,
    required this.title,
    required this.description,
    required this.assetPath,
    required this.altText,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= 660;
            final textSide = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    CircleAvatar(
                      radius: 14,
                      backgroundColor: colorScheme.primary,
                      foregroundColor: colorScheme.onPrimary,
                      child: Text(
                        stepNumber,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        title,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  description,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                    height: 1.4,
                  ),
                ),
              ],
            );

            final mediaSide = WizardMediaCard(
              assetPath: assetPath,
              altText: altText,
              maxHeight: 220,
            );

            if (!wide) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [textSide, const SizedBox(height: 12), mediaSide],
              );
            }

            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 5, child: textSide),
                const SizedBox(width: 16),
                Expanded(flex: 6, child: mediaSide),
              ],
            );
          },
        ),
      ),
    );
  }
}
