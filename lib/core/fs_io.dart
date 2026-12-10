import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

class Fs {
  static const bool supported = true;
  static late String docs;
  static late String cache;

  static Future<void> init() async {
    docs = (await getApplicationSupportDirectory()).path;
    cache = (await getApplicationCacheDirectory()).path;
    await Directory('$docs/offline').create(recursive: true);
    await Directory('$docs/videos').create(recursive: true);
    await Directory('$cache/songs').create(recursive: true);
    await Directory('$cache/lyrics').create(recursive: true);
  }

  static bool exists(String path) => File(path).existsSync();
  static int size(String path) {
    final f = File(path);
    return f.existsSync() ? f.lengthSync() : 0;
  }

  static Future<void> delete(String path) async {
    final f = File(path);
    if (await f.exists()) await f.delete();
  }

  static Future<void> deleteDir(String path) async {
    final d = Directory(path);
    if (await d.exists()) {
      await d.delete(recursive: true);
      await d.create(recursive: true);
    }
  }

  static int dirSize(String path) {
    final d = Directory(path);
    if (!d.existsSync()) return 0;
    var n = 0;
    for (final e in d.listSync(recursive: true)) {
      if (e is File) n += e.lengthSync();
    }
    return n;
  }

  static List<(String, int, int)> listFiles(String dir) {
    final d = Directory(dir);
    if (!d.existsSync()) return const [];
    return [
      for (final e in d.listSync())
        if (e is File) (e.path, e.lengthSync(), e.lastModifiedSync().millisecondsSinceEpoch)
    ];
  }

  static Future<String?> readString(String path) async {
    final f = File(path);
    return await f.exists() ? f.readAsString() : null;
  }

  static Future<void> writeString(String path, String s) async {
    final tmp = File('$path.tmp');
    await tmp.writeAsString(s, flush: true);
    await tmp.rename(path);
  }

  static Future<void> writeBytes(String path, List<int> b) => File(path).writeAsBytes(b, flush: true);
  static Future<List<int>?> readBytes(String path) async {
    final f = File(path);
    return await f.exists() ? f.readAsBytes() : null;
  }

  static void touch(String path) {
    try {
      File(path).setLastModifiedSync(DateTime.now());
    } catch (_) {}
  }

  /// Streams [url] into [path] (via path.part, renamed when complete).
  static Future<void> download(String url, String path,
      {void Function(int got, int total)? onProgress, bool Function()? cancelled, bool resume = false}) async {
    final part = File('$path.part');
    var start = resume && part.existsSync() ? part.lengthSync() : 0;
    final req = http.Request('GET', Uri.parse(url));
    if (start > 0) req.headers['Range'] = 'bytes=$start-';
    final client = http.Client();
    try {
      final r = await client.send(req);
      if (r.statusCode == 200) {
        start = 0;
      } else if (r.statusCode != 206) {
        throw HttpException('HTTP ${r.statusCode}');
      }
      final total = (r.contentLength ?? 0) + start;
      final sink = part.openWrite(mode: start > 0 ? FileMode.append : FileMode.write);
      var got = start;
      try {
        await for (final chunk in r.stream) {
          if (cancelled?.call() ?? false) throw const HttpException('cancelled');
          sink.add(chunk);
          got += chunk.length;
          onProgress?.call(got, total);
        }
      } finally {
        await sink.close();
      }
      if (total > 0 && got < total) throw const HttpException('incomplete');
      await part.rename(path);
    } finally {
      client.close();
    }
  }

  static String get executableDir => File(Platform.resolvedExecutable).parent.path;

  /// Unpacks homemusic-linux.tar.gz (homemusic-linux/bundle/...) over [dir],
  /// the folder the running app was started from.
  static Future<bool> extractTarGz(String archive, String dir) async {
    final tmp = Directory('$cache/update');
    if (await tmp.exists()) await tmp.delete(recursive: true);
    await tmp.create(recursive: true);
    var r = await Process.run('tar', ['-xzf', archive, '-C', tmp.path], stdoutEncoding: utf8);
    if (r.exitCode != 0) return false;
    final bundle = Directory('${tmp.path}/homemusic-linux/bundle');
    if (!await bundle.exists()) return false;
    r = await Process.run('cp', ['-a', '${bundle.path}/.', dir]);
    return r.exitCode == 0;
  }

  static Future<void> restart() async {
    await Process.start(Platform.resolvedExecutable, [], mode: ProcessStartMode.detached);
    exit(0);
  }
}
