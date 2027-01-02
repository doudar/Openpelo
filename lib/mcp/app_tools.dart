part of 'openpelo_tools.dart';

extension _AppTools on OpenPeloTools {
  void _apps() {
    _tool(
      'catalog',
      'List compatible APKs, versions, package IDs, hashes, availability and recommendations. Optionally recheck releases.',
      (a, check) async {
        if (a['refresh'] == true) {
          await app.refreshCatalog();
          check();
        }
        final recommended = app.recommendedApps.toSet();
        return {
          'checking': app.isCheckingCatalog,
          'status': app.catalogStatus,
          'unavailable': app.catalogUnavailable,
          'apps': [
            for (final item in app.availableApps.values)
              {
                'name': item.name,
                'description': item.description,
                'category': item.category,
                'needs': ?item.needs,
                if (item.worksOn.isNotEmpty) 'works_on': item.worksOn,
                if (item.unconfirmedOn.isNotEmpty)
                  'unconfirmed_on': item.unconfirmedOn,
                'recommended': recommended.contains(item),
                'package': item.packageId,
                'metadata': item.metadata?.toJson(),
                'sha256': item.sha256,
                if (item.splits.isNotEmpty)
                  'splits': item.splits.map(
                    (name, part) => MapEntry(name, part.toJson()),
                  ),
              },
          ],
        };
      },
      fields: {'refresh': _flag},
      optional: {'refresh'},
    );

    const netflixNotice =
        'Installing Netflix disables the Peloton plugin if present and allows '
        'Netflix to run in the background. Other Peloton overlays may disappear.';
    String? installNote(_Args args) {
      final names = args['names'] as List? ?? [args['name']];
      return names.any(
            (name) =>
                app.availableApps[name]?.packageId == AdbService.netflixPackage,
          )
          ? netflixNotice
          : null;
    }

    _tool(
      'install_catalog_app',
      'Install one exact compatible catalog name. Never removes a conflicting app.',
      (a, check) async {
        final item = app.availableApps[a['name']];
        _require(
          item != null && !app.isCheckingCatalog,
          'Wait for catalog and choose a compatible app by exact name.',
        );
        return await app.installCatalogApps([item!], (_) async => false) == 1;
      },
      fields: {'name': JsonSchema.string(minLength: 1, maxLength: 120)},
      confirm: 'Install or update this catalog app?',
      approvalNote: installNote,
      destructive: true,
    );

    _tool(
      'install_catalog_batch',
      'Install compatible catalog names together. Use catalog to choose recommended or other apps. Conflicting apps are kept.',
      (a, check) async {
        final names = (a['names'] as List).cast<String>();
        _require(
          !app.isCheckingCatalog && names.every(app.availableApps.containsKey),
          'Choose exact names from the current compatible catalog.',
        );
        final installed = await app.installCatalogApps([
          for (final name in names) app.availableApps[name]!,
        ], (_) async => false);
        _require(
          installed == names.length,
          'Installed $installed of ${names.length}. Check the desktop activity panel.',
        );
        return {'installed': installed};
      },
      fields: {
        'names': JsonSchema.array(
          items: JsonSchema.string(minLength: 1, maxLength: 120),
          minItems: 1,
          maxItems: 48,
          uniqueItems: true,
        ),
      },
      confirm: 'Install or update all listed apps on this tablet?',
      approvalNote: installNote,
      destructive: true,
    );
    _tool(
      'install_local_apk',
      'Open a local APK picker in OpenPelo and install the chosen file after compatibility checks.',
      (a, check) async => app.installLocalApk((_) async => false),
      confirm: 'Choose an APK to install on this tablet?\n\n$netflixNotice',
      destructive: true,
    );
    final filter = {'includeSystem': _flag};
    _tool(
      'list_apps',
      'List installed packages and labels. Defaults to user apps.',
      (a, check) async {
        final apps = await app.listInstalledApps(
          includeSystemApps: a['includeSystem'] == true,
        );
        return {
          'apps': [
            for (final item in apps)
              {
                'package': item.packageName,
                'label': item.label,
                'system': item.isSystemApp,
              },
          ],
        };
      },
      fields: filter,
      optional: filter.keys.toSet(),
    );
    _tool(
      'export_apps',
      'Save installed app details to the desktop download folder.',
      (a, check) async {
        final apps = await app.listInstalledApps(
          includeSystemApps: a['includeSystem'] == true,
        );
        check();
        return await app.exportInstalledApps(apps) != null;
      },
      fields: filter,
      optional: filter.keys.toSet(),
      confirm: 'Save the installed apps list locally?',
    );

    final package = {'package': _package};
    _tool(
      'launch_app',
      'Launch a package by ID.',
      (a, check) async => app.launchInstalledApp(a['package']),
      fields: package,
      write: true,
    );
    _tool(
      'open_app_settings',
      'Open Android app info for a package.',
      (a, check) async => app.openAppSettings(a['package']),
      fields: package,
      write: true,
    );
    _tool(
      'force_stop_app',
      'Stop a running package.',
      (a, check) async => app.forceStopInstalledApp(a['package']),
      fields: package,
      confirm: 'Force stop this app? Unsaved progress can be lost.',
      destructive: true,
    );
    Future<void> userPackage(String id, void Function() check) async {
      final apps = await app.listInstalledApps();
      check();
      _require(
        apps.any((p) => p.packageName == id && !p.isSystemApp),
        'Choose a user-installed package from list_apps.',
      );
    }

    _tool(
      'clear_app_data',
      'Erase all local data for a user-installed package.',
      (a, check) async {
        await userPackage(a['package'], check);
        check();
        return app.clearInstalledAppData(a['package']);
      },
      fields: package,
      confirm: 'Permanently erase all data and settings for this app?',
      destructive: true,
    );
    _tool(
      'uninstall_app',
      'Remove a user-installed app and its data.',
      (a, check) async {
        await userPackage(a['package'], check);
        check();
        return app.uninstallInstalledApp(a['package']);
      },
      fields: package,
      confirm: 'Uninstall this app and erase its data?',
      destructive: true,
    );

    _tool(
      'list_peloton_packages',
      'List candidates using OpenPelo’s Peloton uninstaller filters.',
      (a, check) async => {'packages': await app.scanPelotonPackages()},
    );
    _tool(
      'uninstall_peloton_package',
      'Remove one filtered Peloton package, falling back to Android user 0.',
      (a, check) async {
        final packages = await app.scanPelotonPackages();
        check();
        _require(
          packages.contains(a['package']),
          'Package excluded or unavailable.',
        );
        final result = await app.uninstallPelotonPackages([a['package']]);
        _require(result['success'] == 1, 'Could not remove this package.');
        return result;
      },
      fields: package,
      confirm:
          'Remove this Peloton package? This can break the launcher, updates or tablet features.',
      destructive: true,
    );

    _tool(
      'list_launchers',
      'Get installed HOME activities and the current default.',
      (a, check) async {
        final launchers = await app.getInstalledLaunchers();
        check();
        return {
          'available': launchers,
          'current': await app.getDefaultLauncherComponent(),
        };
      },
    );
    _tool(
      'set_launcher',
      'Set a HOME component from list_launchers.',
      (a, check) async {
        final launchers = await app.getInstalledLaunchers();
        check();
        _require(
          launchers.any((l) => l['component'] == a['component']),
          'Choose an installed launcher.',
        );
        return app.setDefaultLauncher(a['component']);
      },
      fields: {
        'component': JsonSchema.string(
          pattern: r'^[\w.]+/[\w.]+$',
          maxLength: 512,
        ),
      },
      confirm: 'Change the default Home launcher?',
    );

    _tool(
      'check_updates',
      'Check OpenPelo releases and report update availability.',
      (a, check) async {
        await app.checkForUpdates();
        _require(app.updateCheckError == null, 'Update check failed.');
        return {
          'current': app.currentAppVersion,
          'latest': app.latestAppVersion,
          'available': app.isUpdateAvailable,
          'ready': app.updateReady,
          'release': app.latestReleasePageUrl.toString(),
        };
      },
      targeted: false,
    );
    _tool(
      'prepare_update',
      'Use the OpenPelo updater to download the available release or open its installer.',
      (a, check) async {
        _require(
          app.isUpdateAvailable && !app.isPreparingUpdate,
          'Check updates first.',
        );
        await app.prepareOrOpenUpdate();
        return {'status': app.updateMessage, 'ready': app.updateReady};
      },
      targeted: false,
      confirm: 'Download the OpenPelo update or open its installer?',
    );
  }
}
