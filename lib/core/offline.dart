import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'api.dart';
import 'fs.dart';
import 'models.dart';
import 'store.dart';

/// A playlist or album kept on the device; new songs in it get downloaded.
class Kept {
  final String type, id, name;
  final String? coverArt;
  List<String> songIds;
  Kept(this.type, this.id, this.name, this.coverArt, this.songIds);
  Map toJson() => {'type': type, 'id': id, 'name': name, 'coverArt': coverArt, 'songs': songIds};
  factory Kept.fromJson(Map j) =>
      Kept('${j['type']}', '${j['id']}', '${j['name']}', j['coverArt'] as String?, [for (final s in j['songs'] as List) '$s']);
}

/// Songs saved on the device ("Keep offline", "Save on phone") plus the smart
/// cache: recently played songs kept in the cache folder (size-limited).
class Offline extends ChangeNotifier {
  Offline._();
  static final Offline I = Offline._();
  static const cacheLimit = 1500 * 1024 * 1024;

  final Map<String, Song> songs = {};
  final Set<String> singles = {};
  final List<Kept> kept = [];
  final Map<String, double> progress = {};
  final List<Song> _queue = [];
  int _running = 0;
  Timer? _saveT;

  bool get supported => Fs.supported;
  String get _dir => '${Fs.docs}/offline';
  String get _index => '$_dir/index.json';

  Future<void> load() async {
    if (!supported) return;
    try {
      final s = await Fs.readString(_index);
      if (s != null) {
        final j = jsonDecode(s) as Map;
        for (final e in j['songs'] as List? ?? []) {
          final song = Song.fromJson(e as Map);
          songs[song.id] = song;
        }
        singles.addAll([for (final e in j['singles'] as List? ?? []) '$e']);
        kept.addAll([for (final e in j['kept'] as List? ?? []) Kept.fromJson(e as Map)]);
      }
    } catch (e) {
      debugPrint('offline index: $e');
    }
    songs.removeWhere((id, s) => !Fs.exists(_path(s)));
    notifyListeners();
  }

  void _save() {
    _saveT?.cancel();
    _saveT = Timer(const Duration(milliseconds: 500), () {
      Fs.writeString(
          _index,
          jsonEncode({
            'songs': [for (final s in songs.values) s.toJson()],
            'singles': singles.toList(),
            'kept': [for (final k in kept) k.toJson()],
          }));
    });
  }

  String _ext(Song s) => (s.suffix ?? 'mp3').replaceAll(RegExp(r'[^a-z0-9]'), '');
  String _path(Song s) => '$_dir/${s.id}.${_ext(s)}';
  String _cachePath(Song s) => '${Fs.cache}/songs/${s.id}.${_ext(s)}';

  bool isSaved(String id) => songs.containsKey(id);
  bool isKept(String id) => kept.any((k) => k.id == id);
  Kept? keptOf(String id) => kept.where((k) => k.id == id).firstOrNull;

  /// Local file for [s]: a saved song or a smart-cache hit.
  String? localPath(Song s) {
    if (!supported) return null;
    if (songs.containsKey(s.id)) {
      final p = _path(songs[s.id]!);
      if (Fs.exists(p)) return p;
    }
    final c = _cachePath(s);
    if (Fs.exists(c)) {
      Fs.touch(c);
      return c;
    }
    return null;
  }

  int get usedBytes => supported ? Fs.dirSize(_dir) : 0;
  int get cacheBytes => supported ? Fs.dirSize('${Fs.cache}/songs') : 0;
  Future<void> clearCache() async {
    await Fs.deleteDir('${Fs.cache}/songs');
    notifyListeners();
  }

  // ------------------------------------------------------------- saving
  Future<void> saveSong(Song s) async {
    singles.add(s.id);
    _enqueue([s]);
    _save();
  }

  Future<void> removeSong(String id) async {
    singles.remove(id);
    for (final k in kept) {
      k.songIds.remove(id);
    }
    await _drop(id);
    _save();
    notifyListeners();
  }

  Future<void> keep(String type, String id, String name, String? cover, List<Song> list) async {
    kept.removeWhere((k) => k.id == id);
    kept.add(Kept(type, id, name, cover, [for (final s in list) s.id]));
    _enqueue(list);
    _save();
    notifyListeners();
  }

  Future<void> unkeep(String id) async {
    final k = keptOf(id);
    if (k == null) return;
    kept.remove(k);
    for (final sid in k.songIds) {
      if (!singles.contains(sid) && !kept.any((o) => o.songIds.contains(sid))) await _drop(sid);
    }
    _save();
    notifyListeners();
  }

  Future<void> _drop(String id) async {
    final s = songs.remove(id);
    if (s != null) await Fs.delete(_path(s));
  }

  List<Song> keptSongs(Kept k) => [for (final id in k.songIds) if (songs[id] != null) songs[id]!];

  /// Re-reads every kept playlist/album and downloads songs added since.
  Future<void> syncKept() async {
    if (!supported) return;
    for (final k in List.of(kept)) {
      try {
        final list = k.type == 'album' ? (await Api.I.album(k.id)).$2 : (await Api.I.playlist(k.id)).$2;
        k.songIds = [for (final s in list) s.id];
        _enqueue(list);
      } catch (_) {}
    }
    _save();
    notifyListeners();
  }

  void _enqueue(List<Song> list) {
    for (final s in list) {
      if (songs.containsKey(s.id) || progress.containsKey(s.id) || _queue.any((q) => q.id == s.id)) continue;
      _queue.add(s);
      progress[s.id] = 0;
    }
    notifyListeners();
    _pump();
  }

  void _pump() {
    while (_running < 2 && _queue.isNotEmpty) {
      final s = _queue.removeAt(0);
      _running++;
      _download(s).whenComplete(() {
        _running--;
        _pump();
      });
    }
  }

  Future<void> _download(Song s) async {
    final cached = _cachePath(s);
    try {
      if (Fs.exists(cached)) {
        await Fs.writeBytes(_path(s), (await Fs.readBytes(cached))!);
        await Fs.delete(cached);
      } else {
        var last = 0;
        await Fs.download(Api.I.downloadUrl(s.id), _path(s), resume: true, onProgress: (g, t) {
          final now = DateTime.now().millisecondsSinceEpoch;
          if (t > 0 && now - last > 300) {
            last = now;
            progress[s.id] = g / t;
            notifyListeners();
          }
        });
      }
      songs[s.id] = s;
      _save();
    } catch (e) {
      debugPrint('download ${s.title}: $e');
    } finally {
      progress.remove(s.id);
      notifyListeners();
    }
  }

  // ------------------------------------------------------------- smart cache
  final Set<String> _caching = {};

  /// Called when a song has played for a while: keep a copy so replays work
  /// offline and skip the network.
  Future<void> cacheSong(Song s) async {
    if (!supported || !Store.I.smartCache || songs.containsKey(s.id) || _caching.contains(s.id)) return;
    final p = _cachePath(s);
    if (Fs.exists(p)) return;
    _caching.add(s.id);
    try {
      await Fs.download(Api.I.downloadUrl(s.id), p);
      _trimCache();
    } catch (_) {
      await Fs.delete('$p.part');
    } finally {
      _caching.remove(s.id);
    }
  }

  void _trimCache() {
    final files = Fs.listFiles('${Fs.cache}/songs')..sort((a, b) => a.$3.compareTo(b.$3));
    var total = files.fold<int>(0, (n, f) => n + f.$2);
    for (final f in files) {
      if (total <= cacheLimit) break;
      Fs.delete(f.$1);
      total -= f.$2;
    }
  }
}
