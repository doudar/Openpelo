import '../models/app_model.dart';
import '../models/installed_app_model.dart';

/// Catalog names by Android package.
///
/// Builds that share a package, such as the QZ variants, can't be told apart
/// once installed. They get the words their names start with in common.
Map<String, String> catalogAppNames(Iterable<AppModel> apps) {
  final words = <String, List<String>>{};
  for (final app in apps) {
    final package = app.androidPackage;
    if (package == null) continue;
    final name = app.name.trim().split(RegExp(r'\s+'));
    final shared = words[package];
    if (shared == null) {
      words[package] = name;
      continue;
    }
    var length = 0;
    while (length < shared.length &&
        length < name.length &&
        shared[length] == name[length]) {
      length++;
    }
    words[package] = shared.sublist(0, length);
  }
  return {
    for (final MapEntry(:key, :value) in words.entries)
      if (value.join(' ').isNotEmpty) key: value.join(' '),
  };
}

/// Labels [apps] with their catalog [names] and sorts them by label. Other
/// apps keep the label made from their package name.
List<InstalledAppModel> withCatalogNames(
  List<InstalledAppModel> apps,
  Map<String, String> names,
) => [
  for (final app in apps)
    if (names[app.packageName] case final name?) app.withLabel(name) else app,
]..sort(InstalledAppModel.byLabel);
