import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import 'models.dart';
import 'store.dart';

class ApiError implements Exception {
  final String message;
  final int code;
  ApiError(this.message, [this.code = 0]);
  @override
  String toString() => message;
}

/// Talks to the server. With the default https://hauber.beer everything is one
/// origin: Navidrome at /rest, the homemusic API at /api, Homie at /homie.
/// An old-style address with port 4533 (LAN / Tailscale) still works: the API
/// is then on port 4534 and Homie on 4535.
class Api {
  Api._();
  static final Api I = Api._();
  final http.Client _c = http.Client();

  String _salt = '';
  String _token = '';
  String _user = '';
  String _pass = '';
  String base = kDefaultServer;

  void configure() {
    final s = Store.I;
    base = normalizeServer(s.server);
    if (_user != s.user || _pass != s.password || _salt.isEmpty) {
      _user = s.user;
      _pass = s.password;
      final r = Random.secure();
      _salt = List.generate(12, (_) => r.nextInt(36).toRadixString(36)).join();
      _token = md5.convert(utf8.encode(_pass + _salt)).toString();
    }
  }

  static String normalizeServer(String s) {
    var v = s.trim();
    if (v.isEmpty) return kDefaultServer;
    if (!v.startsWith('http://') && !v.startsWith('https://')) {
      v = (v.contains(':') || !v.contains('.') ? 'http://' : 'https://') + v;
    }
    while (v.endsWith('/')) {
      v = v.substring(0, v.length - 1);
    }
    return v;
  }

  Uri get _b => Uri.parse(base);
  bool get legacy => _b.hasPort && _b.port == 4533;
  String get _apiBase => legacy ? _b.replace(port: 4534).toString() : base;
  String get homieBase => legacy ? _b.replace(port: 4535).toString() : '$base/homie';

  String get user => _user;
  Map<String, String> get auth => {'u': _user, 't': _token, 's': _salt, 'v': '1.16.1', 'c': 'homemusic', 'f': 'json'};
  String get authQuery => Uri(queryParameters: auth).query;

  // ------------------------------------------------------------- Subsonic
  Uri rest(String method, [Map<String, dynamic> p = const {}]) {
    final q = <String, dynamic>{...auth};
    p.forEach((k, v) {
      if (v != null) q[k] = v is List ? v.map((e) => '$e').toList() : '$v';
    });
    return Uri.parse('$base/rest/$method').replace(queryParameters: q);
  }

  Future<Map<String, dynamic>> sub(String method, [Map<String, dynamic> p = const {}]) async {
    final r = await _c.get(rest(method, p)).timeout(const Duration(seconds: 20));
    if (r.statusCode != 200) throw ApiError('Server error ${r.statusCode}', r.statusCode);
    final j = jsonDecode(utf8.decode(r.bodyBytes))['subsonic-response'] as Map<String, dynamic>;
    if (j['status'] != 'ok') {
      final e = j['error'] as Map? ?? {};
      throw ApiError('${e['message'] ?? 'Request failed'}', (e['code'] as num?)?.toInt() ?? 0);
    }
    return j;
  }

  Future<void> ping() => sub('ping');

  String streamUrl(String id) => rest('stream', {'id': id}).toString();
  String downloadUrl(String id) => rest('download', {'id': id}).toString();
  String? coverUrl(String? id, [int size = 300]) => id == null ? null : rest('getCoverArt', {'id': id, 'size': size}).toString();

  List<T> _list<T>(dynamic v, T Function(Map) f) =>
      v == null ? <T>[] : [for (final e in (v is List ? v : [v])) f(e as Map)];

  Future<List<Album>> albums(String type, {int size = 30, int offset = 0}) async {
    final j = await sub('getAlbumList2', {'type': type, 'size': size, 'offset': offset});
    return _list(j['albumList2']?['album'], Album.fromJson);
  }

  Future<(Album, List<Song>)> album(String id) async {
    final j = (await sub('getAlbum', {'id': id}))['album'] as Map;
    return (Album.fromJson(j), _list(j['song'], Song.fromJson));
  }

  Future<List<Artist>> artists() async {
    final j = await sub('getArtists');
    return [
      for (final idx in (j['artists']?['index'] as List? ?? [])) ..._list((idx as Map)['artist'], Artist.fromJson)
    ];
  }

  Future<(Artist, List<Album>)> artist(String id) async {
    final j = (await sub('getArtist', {'id': id}))['artist'] as Map;
    return (Artist.fromJson(j), _list(j['album'], Album.fromJson));
  }

  Future<List<Song>> topSongs(String artistName) async {
    try {
      final j = await sub('getTopSongs', {'artist': artistName, 'count': 20});
      return _list(j['topSongs']?['song'], Song.fromJson);
    } catch (_) {
      return [];
    }
  }

  Future<List<Playlist>> playlists() async {
    final j = await sub('getPlaylists');
    return _list(j['playlists']?['playlist'], Playlist.fromJson);
  }

  Future<(Playlist, List<Song>)> playlist(String id) async {
    final j = (await sub('getPlaylist', {'id': id}))['playlist'] as Map;
    return (Playlist.fromJson(j), _list(j['entry'], Song.fromJson));
  }

  Future<void> createPlaylist(String name, List<String> songIds) =>
      sub('createPlaylist', {'name': name, 'songId': songIds});
  Future<void> addToPlaylist(String id, List<String> songIds) =>
      sub('updatePlaylist', {'playlistId': id, 'songIdToAdd': songIds});
  Future<String> newPlaylist(String name) async =>
      '${((await sub('createPlaylist', {'name': name}))['playlist'] as Map)['id']}';
  Future<void> renamePlaylist(String id, String name) => sub('updatePlaylist', {'playlistId': id, 'name': name});
  Future<void> deletePlaylist(String id) => sub('deletePlaylist', {'id': id});

  /// Replaces the playlist's songs (order and removals) with [songIds].
  Future<void> setPlaylistSongs(String id, List<String> songIds) =>
      sub('createPlaylist', {'playlistId': id, 'songId': songIds});

  Future<({List<Song> songs, List<Album> albums, List<Artist> artists})> search(String q) async {
    final j = (await sub('search3', {'query': q, 'songCount': 40, 'albumCount': 20, 'artistCount': 10}))['searchResult3'] as Map? ?? {};
    return (
      songs: _list(j['song'], Song.fromJson),
      albums: _list(j['album'], Album.fromJson),
      artists: _list(j['artist'], Artist.fromJson),
    );
  }

  Future<List<Song>> randomSongs([int size = 50]) async {
    final j = await sub('getRandomSongs', {'size': size});
    return _list(j['randomSongs']?['song'], Song.fromJson);
  }

  /// Songs for a radio started from [seed]: similar songs (Last.fm agent), else
  /// the artist's songs mixed with random ones.
  Future<List<Song>> radio(Song seed) async {
    try {
      final j = await sub('getSimilarSongs2', {'id': seed.artistId ?? seed.id, 'count': 50});
      final s = _list(j['similarSongs2']?['song'], Song.fromJson);
      if (s.length >= 10) return s..shuffle();
    } catch (_) {}
    final out = <Song>[];
    if (seed.artistId != null) {
      try {
        final (_, albums) = await artist(seed.artistId!);
        for (final a in albums.take(6)) {
          out.addAll((await album(a.id)).$2);
        }
      } catch (_) {}
    }
    out.shuffle();
    final rnd = await randomSongs(40);
    final mixed = <Song>[...out.take(25), ...rnd]..shuffle();
    mixed.removeWhere((s) => s.id == seed.id);
    return mixed;
  }

  Future<List<Song>> starredSongs() async {
    final j = await sub('getStarred2');
    return _list(j['starred2']?['song'], Song.fromJson);
  }

  Future<List<Album>> starredAlbums() async {
    final j = await sub('getStarred2');
    return _list(j['starred2']?['album'], Album.fromJson);
  }

  Future<void> star(String id, bool on) => sub(on ? 'star' : 'unstar', {'id': id});

  Future<void> scrobble(String id, {bool submission = true}) =>
      sub('scrobble', {'id': id, 'submission': submission}).then((_) {}, onError: (_) {});

  Future<({String? synced, String? plain})> serverLyrics(String id) async {
    try {
      final j = await sub('getLyricsBySongId', {'id': id});
      final list = j['lyricsList']?['structuredLyrics'] as List? ?? [];
      for (final l in list) {
        final lines = (l as Map)['line'] as List? ?? [];
        if (lines.isEmpty) continue;
        if (l['synced'] == true) {
          final b = StringBuffer();
          for (final ln in lines) {
            final ms = ((ln as Map)['start'] as num? ?? 0).toInt();
            final m = ms ~/ 60000, s = (ms % 60000) / 1000;
            b.writeln('[${m.toString().padLeft(2, '0')}:${s.toStringAsFixed(2).padLeft(5, '0')}]${ln['value']}');
          }
          return (synced: b.toString(), plain: null);
        }
        return (synced: null, plain: lines.map((e) => (e as Map)['value']).join('\n'));
      }
    } catch (_) {}
    return (synced: null, plain: null);
  }

  /// Public link (Navidrome share) for songs, an album or a playlist.
  Future<String> share(String id, String description) async {
    final j = await sub('createShare', {'id': id, 'description': description});
    final s = (j['shares']?['share'] as List?)?.first as Map?;
    final url = s?['url'] as String?;
    if (url == null) throw ApiError('Sharing is not enabled on the server');
    return url;
  }

  // ------------------------------------------------------------- homemusic API
  Uri api(String path, [Map<String, String>? q]) =>
      Uri.parse('$_apiBase$path').replace(queryParameters: {...auth, ...?q});

  Future<dynamic> apiGet(String path, [Map<String, String>? q]) => _json(_c.get(api(path, q)));
  Future<dynamic> apiPost(String path, Object body) =>
      _json(_c.post(api(path), body: jsonEncode(body), headers: {'Content-Type': 'application/json'}));
  Future<dynamic> apiPostBytes(String path, List<int> body) => _json(_c.post(api(path), body: body));
  Future<dynamic> apiDelete(String path) => _json(_c.delete(api(path)));

  Future<dynamic> _json(Future<http.Response> f, [Duration t = const Duration(seconds: 30)]) async {
    final r = await f.timeout(t);
    dynamic j;
    try {
      j = jsonDecode(utf8.decode(r.bodyBytes));
    } catch (_) {
      j = null;
    }
    if (r.statusCode >= 400) {
      throw ApiError(j is Map && j['error'] != null ? '${j['error']}' : 'Server error ${r.statusCode}', r.statusCode);
    }
    return j;
  }

  Future<({String user, bool homie, bool admin, bool vault})> me() async {
    try {
      final j = await apiGet('/api/me') as Map;
      return (user: '${j['user']}', homie: j['homie'] == true, admin: j['admin'] == true, vault: j['vault'] == true);
    } catch (_) {
      return (user: _user, homie: false, admin: false, vault: false);
    }
  }

  // ---- songs already on the server, song details
  /// What of a torrent (by its name) or a search text is on the server already.
  Future<LibraryCheck> libraryCheck(String q) async => LibraryCheck.fromJson(await apiPost('/api/library/check', {'q': q}) as Map);

  /// [libraryCheck] for many torrent names in one request.
  Future<List<LibraryCheck>> libraryCheckMany(List<String> names) async {
    final j = await apiPost('/api/library/check', {'names': names}) as Map;
    return [for (final r in j['results'] as List? ?? []) LibraryCheck.fromJson(r as Map)];
  }

  /// What syncing a Spotify / YouTube playlist would download.
  Future<PlaylistCheck> playlistCheck(String url) async =>
      PlaylistCheck.fromJson(await _json(_c.post(api('/api/playlists/check'),
          body: jsonEncode({'url': url}), headers: {'Content-Type': 'application/json'}), const Duration(seconds: 90)) as Map);

  Future<SongInfo> songInfo(String id) async =>
      SongInfo.fromJson(await apiGet('/api/songinfo/${Uri.encodeComponent(id)}') as Map);

  Future<Song> song(String id) async => Song.fromJson((await sub('getSong', {'id': id}))['song'] as Map);

  // ---- hidden space (the server answers 404 to non-members)
  Future<({String token, bool owner})?> vaultUnlock(String secret) async {
    try {
      final j = await apiPost('/api/vault/unlock', {'secret': secret}) as Map;
      return (token: '${j['token']}', owner: j['owner'] == true);
    } on ApiError catch (e) {
      if (e.code == 403 || e.code == 404) return null;
      rethrow;
    }
  }

  Future<({List<VaultItem> items, int total})> vaultFeed(String vt, {int offset = 0, int limit = 20}) async {
    final j = await apiGet('/api/vault/feed', {'vt': vt, 'offset': '$offset', 'limit': '$limit'}) as Map;
    return (
      items: [for (final e in j['items'] as List? ?? []) VaultItem.fromJson(e as Map)],
      total: (j['total'] as num? ?? 0).toInt(),
    );
  }

  String vaultFileUrl(String vt, String id) => api('/api/vault/file/$id', {'vt': vt}).toString();
  String vaultThumbUrl(String vt, String id) => api('/api/vault/thumb/$id', {'vt': vt}).toString();
  Future<void> vaultDelete(String vt, String id) => _json(_c.delete(api('/api/vault/item/$id', {'vt': vt})));

  /// One chunk of an upload. Returns the size the server has (on an offset mismatch too)
  /// and whether the finished file was on the server already.
  Future<({int size, bool duplicate})> vaultUploadChunk(String vt, String id, int offset, List<int> bytes,
      {bool done = false, String name = '', String caption = ''}) async {
    final r = await _c
        .post(
            api('/api/vault/upload', {
              'vt': vt,
              'id': id,
              'offset': '$offset',
              if (done) 'done': '1',
              if (done) 'name': name,
              if (done && caption.isNotEmpty) 'caption': caption,
            }),
            body: bytes,
            headers: {'Content-Type': 'application/octet-stream'})
        .timeout(const Duration(minutes: 10));
    dynamic j;
    try {
      j = jsonDecode(utf8.decode(r.bodyBytes));
    } catch (_) {}
    if (r.statusCode == 409 && j is Map && j['size'] is num) return (size: (j['size'] as num).toInt(), duplicate: false);
    if (r.statusCode >= 400) {
      throw ApiError(j is Map && j['error'] != null ? '${j['error']}' : 'Upload failed (${r.statusCode})', r.statusCode);
    }
    return (
      size: j is Map && j['size'] is num ? (j['size'] as num).toInt() : offset + bytes.length,
      duplicate: j is Map && j['duplicate'] == true,
    );
  }

  Future<Map> vaultSettings(String vt) async => await apiGet('/api/vault/settings', {'vt': vt}) as Map;
  Future<Map> vaultSaveSettings(String vt, Map<String, dynamic> body) async =>
      await _json(_c.post(api('/api/vault/settings', {'vt': vt}),
          body: jsonEncode(body), headers: {'Content-Type': 'application/json'})) as Map;

  // ---- accounts
  Future<List<Account>> users() async => [for (final u in await apiGet('/api/users') as List) Account.fromJson(u as Map)];
  Future<void> createUser(String userName, String password, {String? name, bool admin = false}) => apiPost(
      '/api/users', {'userName': userName, 'password': password, if (name != null && name.isNotEmpty) 'name': name, 'isAdmin': admin});
  Future<void> updateUser(String id, {String? name, String? password, bool? admin}) => apiPost('/api/users/$id', {
        if (name != null) 'name': name,
        if (password != null && password.isNotEmpty) 'password': password,
        if (admin != null) 'isAdmin': admin,
      });
  Future<void> deleteUser(String id) => apiDelete('/api/users/$id');
  Future<void> changePassword(String current, String next) =>
      apiPost('/api/account/password', {'current': current, 'password': next});

  // ---- torrent search
  Future<int> searchTorrents(String q, String kind) async =>
      ((await apiPost('/api/search', {'q': q, 'kind': kind})) as Map)['id'] as int;
  Future<({bool running, int total, List<TorrentHit> hits})> searchResults(int id) async {
    final j = await apiGet('/api/search/$id') as Map;
    return (
      running: j['running'] == true,
      total: (j['total'] as num? ?? 0).toInt(),
      hits: [for (final r in j['results'] as List? ?? []) TorrentHit.fromJson(r as Map)],
    );
  }

  Future<void> stopSearch(int id) => apiDelete('/api/search/$id').then((_) {}, onError: (_) {});

  Future<List<SyncedPlaylist>> syncedPlaylists() async =>
      [for (final e in await apiGet('/api/playlists') as List) SyncedPlaylist.fromJson(e as Map)];
  Future<String> addSyncedPlaylist(String url, [String? name]) async =>
      '${(await apiPost('/api/playlists', {'url': url, if (name != null && name.isNotEmpty) 'name': name}) as Map)['name']}';
  Future<void> removeSyncedPlaylist(String name) => apiDelete('/api/playlists/${Uri.encodeComponent(name)}');

  Future<List<Video>> videos() async => [for (final e in await apiGet('/api/videos') as List) Video.fromJson(e as Map)];
  String videoUrl(String id) => api('/api/video/file', {'id': id}).toString();
  String posterUrl(String id) => api('/api/video/poster', {'id': id}).toString();
  String subUrl(String id) => api('/api/video/sub', {'id': id}).toString();

  Future<List<Torrent>> torrents() async =>
      [for (final e in await apiGet('/api/torrents') as List) Torrent.fromJson(e as Map)];
  Future<void> addTorrent(String url, {String? kind, String? playlist, String? playlistName}) => apiPost('/api/torrents', {
        'url': url,
        if (kind != null) 'kind': kind,
        if (playlist != null) 'playlist': playlist,
        if (playlistName != null) 'playlistName': playlistName,
      });
  Future<void> addTorrentFile(List<int> data) => apiPostBytes('/api/torrents/file', data);
  Future<void> removeTorrent(String hash) => apiDelete('/api/torrents/$hash');

  Future<Map> appVersion() async => await apiGet('/api/app/version') as Map;
  String get apkUrl => api('/api/app/apk').toString();
  String get linuxUrl => api('/api/app/linux').toString();

  // ------------------------------------------------------------- Homie
  Uri homie(String path, [Map<String, String>? q]) =>
      Uri.parse('$homieBase$path').replace(queryParameters: {...auth, ...?q});
  String homieUrl(String path) {
    final u = Uri.parse(path.startsWith('http') ? path : '$homieBase$path');
    return u.replace(queryParameters: {...u.queryParameters, ...auth}).toString();
  }

  Future<dynamic> homieGet(String path, [Map<String, String>? q]) => _json(_c.get(homie(path, q)));
  Future<dynamic> homiePost(String path, [Object? body, Duration t = const Duration(seconds: 60)]) => _json(
      _c.post(homie(path), body: jsonEncode(body ?? {}), headers: {'Content-Type': 'application/json'}), t);
  Future<dynamic> homieUpload(String path, List<int> bytes, {String? name, String? mime, Map<String, String>? q}) =>
      _json(
          _c.post(homie(path, q), body: bytes, headers: {
            'Content-Type': mime ?? 'application/octet-stream',
            if (name != null) 'X-Filename': Uri.encodeComponent(name),
          }),
          const Duration(minutes: 5));

  /// POST /api/chat; yields NDJSON events as they arrive.
  Stream<Map<String, dynamic>> homieChat(Map<String, dynamic> body) async* {
    final req = http.Request('POST', homie('/api/chat'))
      ..headers['Content-Type'] = 'application/json'
      ..body = jsonEncode(body);
    final client = http.Client();
    try {
      final r = await client.send(req).timeout(const Duration(seconds: 60));
      if (r.statusCode != 200) {
        final t = await r.stream.bytesToString();
        String msg = 'Homie error ${r.statusCode}';
        try {
          msg = '${(jsonDecode(t) as Map)['error'] ?? msg}';
        } catch (_) {}
        throw ApiError(msg, r.statusCode);
      }
      final lines = r.stream.transform(utf8.decoder).transform(const LineSplitter());
      await for (final l in lines) {
        if (l.trim().isEmpty) continue;
        yield jsonDecode(l) as Map<String, dynamic>;
      }
    } finally {
      client.close();
    }
  }

  http.Client get client => _c;
}
