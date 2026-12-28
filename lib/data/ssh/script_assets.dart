/// The app reads a bundle and the console binary reads the disk.
/// `dart.library.ui` tells them apart.
library;

export 'script_assets_files.dart'
    if (dart.library.ui) 'script_assets_bundle.dart';
