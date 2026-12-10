import 'dart:convert';

import 'package:http/http.dart' as http;

import 'api.dart';
import 'fs.dart';
import 'models.dart';

class LyricLine {
  final Duration t;
  final String text;
  LyricLine(this.t, this.text);
}

class Lyrics {
  final List<LyricLine> synced;
  final String plain;
  Lyrics(this.synced, this.plain);
  bool get isEmpty => synced.isEmpty && plain.trim().isEmpty;
}

/// Lyrics from the song file (Navidrome), else from lrclib.net. Cached on disk.
class LyricsService {
  static final Map<String, Lyrics?> _mem = {};

  static Future<Lyrics?> get(Song s) async {
    if (_mem.containsKey(s.id)) return _mem[s.id];
    final cacheFile = '${Fs.cache}/lyrics/${s.id}.json';
    if (Fs.supported) {
      final c = await Fs.readString(cacheFile);
      if (c != null) {
        final j = jsonDecode(c) as Map;
        return _mem[s.id] = _make(j['synced'] as String?, j['plain'] as String?);
      }
    }
    String? synced, plain;
    final fromServer = await Api.I.serverLyrics(s.id);
    synced = fromServer.synced;
    plain = fromServer.plain;
    if (synced == null) {
      try {
        final q = {
          'artist_name': s.artist,
          'track_name': s.title,
          if (s.album.isNotEmpty) 'album_name': s.album,
          if (s.duration > 0) 'duration': '${s.duration}',
        };
        var r = await http
            .get(Uri.https('lrclib.net', '/api/get', q), headers: {'User-Agent': 'homemusic (https://hauber.beer)'})
            .timeout(const Duration(seconds: 10));
        Map? j;
        if (r.statusCode == 200) {
          j = jsonDecode(utf8.decode(r.bodyBytes)) as Map;
        } else {
          r = await http
              .get(Uri.https('lrclib.net', '/api/search', {'track_name': s.title, 'artist_name': s.artist}))
              .timeout(const Duration(seconds: 10));
          final l = r.statusCode == 200 ? jsonDecode(utf8.decode(r.bodyBytes)) as List : const [];
          j = l.isEmpty ? null : l.first as Map;
        }
        if (j != null) {
          synced = j['syncedLyrics'] as String?;
          plain ??= j['plainLyrics'] as String?;
        }
      } catch (_) {
        if (plain == null) return null; // offline: don't cache the miss
      }
    }
    if (Fs.supported) await Fs.writeString(cacheFile, jsonEncode({'synced': synced, 'plain': plain}));
    return _mem[s.id] = _make(synced, plain);
  }

  static final _re = RegExp(r'^\[(\d+):(\d+(?:\.\d+)?)\](.*)$');

  static Lyrics? _make(String? synced, String? plain) {
    final lines = <LyricLine>[];
    for (final l in (synced ?? '').split('\n')) {
      final m = _re.firstMatch(l.trim());
      if (m == null) continue;
      final ms = int.parse(m.group(1)!) * 60000 + (double.parse(m.group(2)!) * 1000).round();
      lines.add(LyricLine(Duration(milliseconds: ms), m.group(3)!.trim()));
    }
    final l = Lyrics(lines, plain ?? '');
    return l.isEmpty ? null : l;
  }
}
