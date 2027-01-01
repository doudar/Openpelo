import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../models/device_model.dart';
import '../providers/app_provider.dart';
import '../services/peloton_restore.dart';
import '../theme/app_theme.dart';

class PelotonRestoreDialog extends StatefulWidget {
  const PelotonRestoreDialog({
    super.key,
    required this.provider,
    required this.device,
  });
  final AppProvider provider;
  final DeviceModel device;

  @override
  State<PelotonRestoreDialog> createState() => _PelotonRestoreDialogState();
}

class _PelotonRestoreDialogState extends State<PelotonRestoreDialog> {
  PelotonRestorePlan? _plan;
  Map<String, bool>? _results;
  final _selected = <PelotonRestoreItem>{};
  bool _working = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final plan = await widget.provider.readPelotonRestorePlan(widget.device);
    if (!mounted) return;
    setState(() {
      _plan = plan;
      _selected
        ..clear()
        ..addAll(plan?.items.where((i) => i.changedSinceSnapshot) ?? const []);
      _working = false;
    });
  }

  Future<void> _restore() async {
    setState(() => _working = true);
    final results = await widget.provider.restorePeloton(widget.device, [
      for (final item in _plan!.items)
        if (_selected.contains(item)) item,
    ]);
    if (!mounted) return;
    setState(() {
      _results = results;
      _working = false;
    });
  }

  Future<void> _replaceSnapshot() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Replace the snapshot?'),
        content: const Text(
          'OpenPelo will treat the tablet as it is now as the original. Do this '
          'only when Peloton works normally. The old snapshot is deleted.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Replace'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _working = true);
    final saved = await widget.provider.replacePelotonSnapshot(widget.device);
    if (!mounted) return;
    if (!saved) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not save a new snapshot.')),
      );
    }
    await _load();
  }

  Widget _item(PelotonRestoreItem item) => CheckboxListTile(
    dense: true,
    contentPadding: EdgeInsets.zero,
    controlAffinity: ListTileControlAffinity.leading,
    value: _selected.contains(item),
    title: Text(item.label),
    onChanged: (value) => setState(
      () => value == true ? _selected.add(item) : _selected.remove(item),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final plan = _plan;
    final results = _results;
    const bold = TextStyle(fontWeight: FontWeight.w600);
    final List<Widget> content;
    if (_working) {
      content = const [Center(child: CircularProgressIndicator())];
    } else if (results != null) {
      content = [
        for (final result in results.entries)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(
              children: [
                Icon(
                  result.value ? Icons.check : Icons.close,
                  size: 18,
                  color: result.value
                      ? AppColors.success
                      : Theme.of(context).colorScheme.error,
                ),
                const SizedBox(width: 8),
                Expanded(child: Text(result.key)),
              ],
            ),
          ),
        const SizedBox(height: 12),
        Text(
          results.isNotEmpty && !results.containsValue(false)
              ? 'Restart the tablet, then check that Peloton opens.'
              : 'Some items could not be restored. Check the connection and ADB '
                    'activity. For Home, try Tools → Set Default Launcher.',
        ),
      ];
    } else if (plan == null) {
      content = const [
        Text('Could not read the tablet. Reconnect it and try again.'),
      ];
    } else {
      final changed = plan.items.where((i) => i.changedSinceSnapshot).toList();
      final other = plan.items.where((i) => !i.changedSinceSnapshot).toList();
      content = [
        Text(
          'Snapshot saved ${DateFormat.yMMMd().add_jm().format(plan.snapshot.readAt.toLocal())}.',
        ),
        const SizedBox(height: 12),
        if (changed.isEmpty)
          const Text('Nothing has changed since the snapshot.')
        else ...[
          const Text('Changed since the snapshot', style: bold),
          ...changed.map(_item),
        ],
        if (other.isNotEmpty) ...[
          const SizedBox(height: 12),
          const Text('Already off or changed in the snapshot', style: bold),
          const Text(
            'These were already this way in the snapshot, or are not in it. '
            'Your tablet may have come like this. Choose them only if Peloton '
            'is not working.',
          ),
          ...other.map(_item),
        ],
        const SizedBox(height: 12),
        const Text(
          'This does not remove other apps or bring back Peloton app data and '
          'updates.',
        ),
      ];
    }
    final choosing = !_working && results == null && plan != null;
    return AlertDialog(
      title: const Text('Restore Peloton'),
      scrollable: true,
      content: SizedBox(
        width: 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: content,
        ),
      ),
      actions: [
        if (choosing)
          TextButton(
            onPressed: _replaceSnapshot,
            child: const Text('Replace snapshot'),
          ),
        TextButton(
          onPressed: _working ? null : () => Navigator.pop(context),
          child: const Text('Close'),
        ),
        if (choosing)
          ElevatedButton(
            onPressed: _selected.isEmpty ? null : _restore,
            child: const Text('Restore selected'),
          ),
      ],
    );
  }
}
