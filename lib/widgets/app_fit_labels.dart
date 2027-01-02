import 'package:flutter/material.dart';

import '../models/app_model.dart';

/// Says what else an app needs and which equipment it works on.
class AppFitLabels extends StatelessWidget {
  const AppFitLabels({super.key, required this.app});

  final AppModel app;

  static IconData _equipmentIcon(String text) {
    final equipment = text.toLowerCase();
    if (equipment.contains('bike')) return Icons.pedal_bike;
    if (equipment.contains('tread')) return Icons.directions_run;
    if (equipment.contains('row')) return Icons.rowing;
    return Icons.fitness_center;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final labels = [
      if (app.needsLabel case final text?) (Icons.add_circle_outline, text),
      if (app.worksOnLabel case final text?) (_equipmentIcon(text), text),
    ];
    if (labels.isEmpty) return const SizedBox.shrink();
    final style = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurface,
      fontWeight: FontWeight.w600,
    );
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Wrap(
        spacing: 14,
        runSpacing: 2,
        children: [
          for (final (icon, text) in labels)
            Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: Icon(icon, size: 14, color: theme.colorScheme.primary),
                ),
                const SizedBox(width: 5),
                Flexible(child: Text(text, style: style)),
              ],
            ),
        ],
      ),
    );
  }
}
