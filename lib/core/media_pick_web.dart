import 'dart:async';
import 'dart:js_interop';

import 'package:cross_file/cross_file.dart';
import 'package:web/web.dart' as web;

import 'media_pick.dart';

/// Folder picker of the browser (<input webkitdirectory>): every photo and video in it.
Future<List<PickedMedia>?> pickMediaFolder() {
  final c = Completer<List<PickedMedia>?>();
  final input = web.document.createElement('input') as web.HTMLInputElement
    ..type = 'file'
    ..multiple = true;
  input.setAttribute('webkitdirectory', '');
  input.addEventListener(
      'change',
      ((web.Event _) {
        final files = input.files;
        final out = <PickedMedia>[];
        for (var i = 0; files != null && i < files.length; i++) {
          final f = files.item(i)!;
          if (!isMediaName(f.name) && !f.type.startsWith('image/') && !f.type.startsWith('video/')) continue;
          out.add(PickedMedia(
              XFile(web.URL.createObjectURL(f), name: f.name, length: f.size, mimeType: f.type), f.name, f.size));
        }
        if (!c.isCompleted) c.complete(out);
      }).toJS);
  input.addEventListener('cancel', ((web.Event _) => c.isCompleted ? null : c.complete(null)).toJS);
  input.click();
  return c.future;
}
