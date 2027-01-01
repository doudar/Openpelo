import 'package:flutter/material.dart';

/// Android leaves protected windows black in screenshots and mirrored video,
/// which looks like a broken app when it plays normally on the tablet.
class ProtectedVideoHint extends StatelessWidget {
  const ProtectedVideoHint({super.key});

  @override
  Widget build(BuildContext context) => Text(
    "Black video? Some streaming apps block screen capture. Check the tablet's own screen.",
    maxLines: 2,
    overflow: TextOverflow.ellipsis,
    textAlign: TextAlign.center,
    style: Theme.of(context).textTheme.bodySmall,
  );
}
