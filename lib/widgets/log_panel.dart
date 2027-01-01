import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/app_provider.dart';

class LogPanel extends StatefulWidget {
  const LogPanel({super.key});

  @override
  State<LogPanel> createState() => _LogPanelState();
}

class _LogPanelState extends State<LogPanel> {
  static const _muted = Color(0xFF9EADC2);
  static const _output = Color(0xFFDBE5F2);
  final ScrollController _scrollController = ScrollController();
  bool _autoScroll = true;
  LogEntry? _lastEntry;

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _scrollToBottom() {
    if (_autoScroll && _scrollController.hasClients) {
      _scrollController.jumpTo(_scrollController.position.maxScrollExtent);
    }
  }

  Color _colorForTag(String tag) => switch (tag) {
    'error' || 'stderr' => const Color(0xFFFFA9AD),
    'command' => const Color(0xFF9CCAFF),
    'status' => const Color(0xFF82E1C0),
    'download' => const Color(0xFFC9B9FF),
    _ => _output,
  };

  Future<void> _export(AppProvider provider) async {
    final saved = await provider.exportAdbActivity();
    if (!mounted || saved == null) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text('ADB activity saved to $saved')));
  }

  Widget _toolbar(AppProvider provider) {
    final exporting = provider.isExportingAdbActivity;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 2, 6, 2),
      child: Row(
        children: [
          const Icon(Icons.terminal_rounded, color: _muted, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              provider.usingLocalDevice
                  ? 'Installation activity'
                  : 'ADB activity',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.titleSmall?.copyWith(
                color: Colors.white,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          TextButton.icon(
            onPressed: provider.logs.isEmpty || exporting
                ? null
                : () => _export(provider),
            style: TextButton.styleFrom(
              foregroundColor: _output,
              disabledForegroundColor: _muted,
              padding: const EdgeInsets.symmetric(horizontal: 10),
            ),
            icon: const Icon(Icons.file_download_outlined, size: 17),
            label: Text(exporting ? 'Exporting…' : 'Export'),
          ),
          IconButton(
            tooltip: _autoScroll ? 'Auto-scroll ON' : 'Auto-scroll OFF',
            iconSize: 18,
            color: _autoScroll ? _output : _muted,
            icon: Icon(
              _autoScroll
                  ? Icons.vertical_align_bottom_rounded
                  : Icons.pause_circle_outline,
            ),
            onPressed: () {
              setState(() => _autoScroll = !_autoScroll);
              _scrollToBottom();
            },
          ),
        ],
      ),
    );
  }

  Widget _line(LogEntry entry) {
    final progress = entry.progress;
    Widget text() => Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: '${entry.timestamp}  ',
            style: const TextStyle(color: _muted),
          ),
          TextSpan(
            text: entry.message,
            style: TextStyle(color: _colorForTag(entry.tag)),
          ),
        ],
      ),
      maxLines: progress == null ? null : 1,
      style: const TextStyle(
        fontFamily: 'Consolas',
        fontFamilyFallback: ['Menlo', 'monospace'],
        fontSize: 13,
        height: 1.55,
      ),
    );
    if (progress == null) return text();
    return ValueListenableBuilder<String>(
      valueListenable: progress,
      builder: (context, value, child) => FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: text(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<AppProvider>();
    final logs = provider.logs;
    // The activity log rotates once full, so its length can stay fixed.
    if (logs.lastOrNull != _lastEntry) {
      _lastEntry = logs.lastOrNull;
      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToBottom());
    }

    return Material(
      color: const Color(0xFF172337),
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          _toolbar(provider),
          const Divider(height: 1, color: Color(0x25FFFFFF)),
          Expanded(
            child: logs.isEmpty
                ? const Center(
                    child: Text(
                      'No activity yet',
                      style: TextStyle(color: _muted),
                    ),
                  )
                : ScrollbarTheme(
                    data: const ScrollbarThemeData(
                      thumbColor: WidgetStatePropertyAll(Color(0x669EADC2)),
                    ),
                    child: Scrollbar(
                      thumbVisibility: true,
                      controller: _scrollController,
                      child: ListView.builder(
                        controller: _scrollController,
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                        itemCount: logs.length,
                        itemBuilder: (context, index) => _line(logs[index]),
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}
