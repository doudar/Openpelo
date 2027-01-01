import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import 'wizard_media_card.dart';

class WizardWelcomeView extends StatelessWidget {
  final VoidCallback onStartGuidedSetup;
  final VoidCallback onManageMyself;

  const WizardWelcomeView({
    super.key,
    required this.onStartGuidedSetup,
    required this.onManageMyself,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 780),
          child: Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const WizardMediaCard(
                    assetPath: 'assets/wizard/welcome_hero.webp',
                    altText:
                        'OpenPelo Guided Peloton Setup connecting your computer to your Peloton tablet',
                    maxHeight: 240,
                    enableZoom: false,
                  ),
                  const SizedBox(height: 20),
                  Text(
                    'Welcome to OpenPelo',
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                      color: colorScheme.onSurface,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Install third-party cycling, streaming, and utility apps on your Peloton Bike or Bike+ while keeping your normal Peloton workouts intact.',
                    style: theme.textTheme.bodyLarge?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 18),
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: colorScheme.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: colorScheme.outlineVariant),
                    ),
                    child: const Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _WelcomeStepRow(
                          number: '1',
                          text:
                              'Turn on USB Debugging on your Peloton touchscreen with visual step-by-step clips',
                        ),
                        SizedBox(height: 10),
                        _WelcomeStepRow(
                          number: '2',
                          text:
                              'Plug in the right data port (Bike vs Bike+) and confirm connection live',
                        ),
                        SizedBox(height: 10),
                        _WelcomeStepRow(
                          number: '3',
                          text:
                              'Review recommended apps category by category — pre-selected and customizable',
                        ),
                        SizedBox(height: 10),
                        _WelcomeStepRow(
                          number: '4',
                          text:
                              'Install automatically, set your home screen launcher, and enable Wi-Fi ADB in one click',
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 22),
                  Wrap(
                    spacing: 12,
                    runSpacing: 10,
                    alignment: WrapAlignment.end,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      OutlinedButton(
                        onPressed: onManageMyself,
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 18,
                            vertical: 14,
                          ),
                        ),
                        child: const Text('Manage Bike Myself'),
                      ),
                      FilledButton.icon(
                        onPressed: onStartGuidedSetup,
                        icon: const Icon(Icons.auto_fix_high_outlined),
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 22,
                            vertical: 14,
                          ),
                        ),
                        label: const Text(
                          'Start Guided Peloton Setup',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'You can reopen Guided Setup anytime from the main OpenPelo screen.',
                    textAlign: TextAlign.right,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _WelcomeStepRow extends StatelessWidget {
  final String number;
  final String text;

  const _WelcomeStepRow({required this.number, required this.text});

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 24,
          height: 24,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: AppColors.primary.withValues(alpha: 0.12),
            shape: BoxShape.circle,
          ),
          child: Text(
            number,
            style: const TextStyle(
              color: AppColors.primary,
              fontWeight: FontWeight.w700,
              fontSize: 12,
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(text, style: Theme.of(context).textTheme.bodyMedium),
        ),
      ],
    );
  }
}
