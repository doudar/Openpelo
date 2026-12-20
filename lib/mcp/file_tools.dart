part of 'openpelo_tools.dart';

extension _FileTools on OpenPeloTools {
  // Resolve from a real listing, rejecting links at every level. Do not
  // accept host paths, normalized traversal, or a mutable storage root.
  Future<DeviceFileEntry> _entry(
    _Args args,
    void Function() check, {
    bool directory = false,
  }) async {
    final path = args['path'] as String;
    final parts = path.split('/');
    _require(
      parts.length >= 2 &&
          parts.length <= 34 &&
          parts[0].isEmpty &&
          parts[1] == 'sdcard' &&
          parts.skip(2).every(_validName),
      'Use a path under /sdcard without traversal.',
    );
    var entry = const DeviceFileEntry(
      name: 'sdcard',
      path: '/sdcard',
      isDirectory: true,
    );
    for (final name in parts.skip(2)) {
      _require(entry.isDirectory, 'Expected a folder.');
      final listing = await app.listDeviceFiles(args['serial'], entry.path);
      check();
      final child = listing
          .where(
            (f) => f.name == name && f.path == joinRemotePath(entry.path, name),
          )
          .firstOrNull;
      _require(
        child != null && !child.isSymlink,
        'Entry missing or a symbolic link.',
      );
      entry = child!;
    }
    _require(
      directory ? entry.isDirectory : entry.path != '/sdcard',
      'Select a valid device entry.',
    );
    return entry;
  }

  bool _validName(String name) =>
      name.isNotEmpty &&
      name != '.' &&
      name != '..' &&
      !name.contains(RegExp(r'[/\\\x00-\x1f\x7f]'));

  void _files() {
    final path = {
      'path': JsonSchema.string(
        description: 'Absolute shared storage path, starting at /sdcard.',
        maxLength: 1024,
      ),
    };
    final named = {
      ...path,
      'name': JsonSchema.string(minLength: 1, maxLength: 255),
    };
    _tool('list_files', 'List files and directories in shared storage.', (
      a,
      check,
    ) async {
      final dir = await _entry(a, check, directory: true);
      check();
      final files = await app.listDeviceFiles(a['serial'], dir.path);
      return {
        'files': [
          for (final file in files)
            {
              'path': file.path,
              'directory': file.isDirectory,
              'symlink': file.isSymlink,
              'bytes': file.sizeBytes,
              'modified': file.modified,
            },
        ],
      };
    }, fields: path);

    _tool(
      'download_file',
      'Copy a tablet file or folder to the configured desktop save folder.',
      (a, check) async {
        final entry = await _entry(a, check);
        check();
        String? destination;
        if (app.askEachDownload) {
          destination = await app.pickDownloadDirectory();
          if (destination == null) return false;
          check();
        }
        return await app.downloadDeviceEntry(
              a['serial'],
              entry,
              destination: destination,
            ) !=
            null;
      },
      fields: path,
      confirm: 'Download this file or folder to the desktop save folder?',
    );
    _tool(
      'upload_files',
      'Open a desktop file picker to upload selected files into a tablet folder.',
      (a, check) async {
        final dir = await _entry(a, check, directory: true);
        check();
        final count = await app.uploadFilesToDevice(a['serial'], dir.path);
        _require(count != null && count > 0, 'Upload canceled or failed.');
        return {'uploaded': count};
      },
      fields: path,
      confirm:
          'Choose local files to upload? Existing files with matching names may be replaced.',
      destructive: true,
    );
    _tool(
      'create_folder',
      'Create a folder named name inside path.',
      (a, check) async {
        _require(_validName(a['name']), 'Invalid folder name.');
        final dir = await _entry(a, check, directory: true);
        check();
        return app.createDeviceFolder(a['serial'], dir.path, a['name']);
      },
      fields: named,
      write: true,
    );
    _tool(
      'rename_entry',
      'Rename one entry within its current folder.',
      (a, check) async {
        _require(_validName(a['name']), 'Invalid file name.');
        final entry = await _entry(a, check);
        check();
        final siblings = await app.listDeviceFiles(
          a['serial'],
          parentRemotePath(entry.path),
        );
        check();
        _require(
          !siblings.any((f) => f.name == a['name']),
          'Destination already exists.',
        );
        return app.renameDeviceEntry(a['serial'], entry, a['name']);
      },
      fields: named,
      confirm: 'Rename this file or folder?',
    );
    _tool(
      'delete_entry',
      'Delete a tablet file or folder and all contents.',
      (a, check) async {
        final entry = await _entry(a, check);
        check();
        return app.deleteDeviceEntry(a['serial'], entry);
      },
      fields: path,
      confirm: 'Permanently delete this entry and everything inside it?',
      destructive: true,
    );
    _tool(
      'prompt_for_downloads',
      'Set whether OpenPelo asks where to save each file transfer.',
      (a, check) async {
        await app.setAskEachDownload(a['enabled']);
        return {'askEachDownload': app.askEachDownload};
      },
      fields: {'enabled': _flag},
      targeted: false,
      confirm: 'Change whether to ask for a download folder each time?',
    );
    _tool(
      'choose_save_folder',
      'Open the desktop folder chooser for downloads and recordings.',
      (a, check) async {
        await app.chooseSaveLocation();
        return {'configured': app.saveLocation.isNotEmpty};
      },
      targeted: false,
      write: true,
    );
    _tool(
      'open_save_folder',
      'Open the configured download folder on this desktop.',
      (a, check) async {
        app.openSaveLocation();
        return true;
      },
      targeted: false,
      write: true,
    );
  }
}
