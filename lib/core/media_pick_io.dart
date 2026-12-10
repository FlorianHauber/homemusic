import 'dart:io';

import 'package:cross_file/cross_file.dart';
import 'package:file_picker/file_picker.dart';
import 'package:permission_handler/permission_handler.dart';

import 'media_pick.dart';

/// Lets the user choose a folder and returns its photos and videos (subfolders too),
/// sorted by path. Null when cancelled.
Future<List<PickedMedia>?> pickMediaFolder() async {
  if (Platform.isAndroid) {
    // dart:io may read DCIM, Pictures, Download… only with these: READ_MEDIA_IMAGES /
    // READ_MEDIA_VIDEO on Android 13+, READ_EXTERNAL_STORAGE before.
    final st = await [Permission.photos, Permission.videos, Permission.storage].request();
    bool ok(Permission p) => st[p]?.isGranted == true || st[p]?.isLimited == true;
    if (!ok(Permission.photos) && !ok(Permission.videos) && !ok(Permission.storage)) {
      throw Exception('Allow homemusic to access photos and videos (Android settings > Apps > homemusic > Permissions)');
    }
  }
  // ignore: deprecated_member_use
  final dir = await FilePicker.getDirectoryPath(dialogTitle: 'Folder to upload');
  if (dir == null) return null;
  final out = <PickedMedia>[];
  await for (final e in Directory(dir).list(recursive: true, followLinks: false).handleError((_) {})) {
    if (e is! File) continue;
    final name = e.uri.pathSegments.last;
    if (e.path.contains('/.') || !isMediaName(name)) continue;
    try {
      out.add(PickedMedia(XFile(e.path), name, await e.length()));
    } catch (_) {}
  }
  out.sort((a, b) => a.file.path.compareTo(b.file.path));
  return out;
}
