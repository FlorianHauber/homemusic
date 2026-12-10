/// File access for offline songs, video downloads, caches and self-update.
/// The web build gets the stub: no local files there.
export 'fs_stub.dart' if (dart.library.io) 'fs_io.dart';
