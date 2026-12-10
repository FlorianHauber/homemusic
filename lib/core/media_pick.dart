/// Picking photos and videos for upload, including whole folders.
/// Native platforms list the folder with dart:io, the web build uses a
/// directory <input> (media_pick_web.dart).
library;

import 'package:cross_file/cross_file.dart';

export 'media_pick_web.dart' if (dart.library.io) 'media_pick_io.dart';

/// A file to upload: readable in ranges through [file], with its name and size.
class PickedMedia {
  PickedMedia(this.file, this.name, this.size);
  final XFile file;
  final String name;
  final int size;
}

const mediaExtensions = {
  'jpg', 'jpeg', 'png', 'webp', 'gif', 'heic', 'heif', 'bmp', 'tif', 'tiff', 'avif', //
  'mp4', 'm4v', 'mov', 'mkv', 'webm', 'avi', '3gp', 'mpg', 'mpeg', 'ts', 'wmv',
};

bool isMediaName(String name) {
  final i = name.lastIndexOf('.');
  return i > 0 && !name.startsWith('.') && mediaExtensions.contains(name.substring(i + 1).toLowerCase());
}
