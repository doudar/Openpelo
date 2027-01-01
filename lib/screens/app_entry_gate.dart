import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/app_provider.dart';
import '../widgets/mcp_server_dialog.dart';
import 'guided_setup_wizard_screen.dart';
import 'home_screen.dart';

class AppEntryGate extends StatefulWidget {
  final Future<void> Function(BuildContext context, AppProvider provider)?
  onRestoreMcp;
  final bool? isDesktopOverride;

  const AppEntryGate({super.key, this.onRestoreMcp, this.isDesktopOverride});

  @override
  State<AppEntryGate> createState() => _AppEntryGateState();
}

class _AppEntryGateState extends State<AppEntryGate> {
  @override
  void initState() {
    super.initState();
    final isDesktop =
        widget.isDesktopOverride ?? (!Platform.isAndroid && !Platform.isIOS);
    if (isDesktop) {
      final restore = widget.onRestoreMcp ?? restoreMcpServer;
      unawaited(restore(context, context.read<AppProvider>()));
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<AppProvider>();
    if (!provider.isStartupReady) {
      return Scaffold(
        appBar: AppBar(title: const Text('OpenPelo')),
        body: const Center(
          child: SizedBox(
            width: 28,
            height: 28,
            child: CircularProgressIndicator(strokeWidth: 2.5),
          ),
        ),
      );
    }

    if (provider.launchWizardOpen) {
      return const GuidedSetupWizardScreen(isFirstLaunchFlow: true);
    }

    return const HomeScreen();
  }
}
