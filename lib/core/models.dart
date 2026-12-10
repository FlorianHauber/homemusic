String? _str(dynamic v) => v?.toString();
int _int(dynamic v) => v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? 0;

class Song {
  final String id, title, artist, album;
  final String? artistId, albumId, coverArt, suffix;
  final int duration, track, year;
  final double? trackGain, albumGain;
  bool starred;

  Song({
    required this.id,
    required this.title,
    this.artist = '',
    this.album = '',
    this.artistId,
    this.albumId,
    this.coverArt,
    this.suffix,
    this.duration = 0,
    this.track = 0,
    this.year = 0,
    this.trackGain,
    this.albumGain,
    this.starred = false,
  });

  factory Song.fromJson(Map j) {
    final rg = j['replayGain'] is Map ? j['replayGain'] as Map : const {};
    double? g(dynamic v) => v is num && v != 0 ? v.toDouble() : null;
    return Song(
      id: '${j['id']}',
      title: _str(j['title']) ?? '',
      artist: _str(j['artist']) ?? '',
      album: _str(j['album']) ?? '',
      artistId: _str(j['artistId']),
      albumId: _str(j['albumId']),
      coverArt: _str(j['coverArt']),
      suffix: _str(j['suffix']),
      duration: _int(j['duration']),
      track: _int(j['track']),
      year: _int(j['year']),
      trackGain: g(rg['trackGain'] ?? j['trackGain']),
      albumGain: g(rg['albumGain'] ?? j['albumGain']),
      starred: j['starred'] != null && j['starred'] != false,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'artist': artist,
        'album': album,
        if (artistId != null) 'artistId': artistId,
        if (albumId != null) 'albumId': albumId,
        if (coverArt != null) 'coverArt': coverArt,
        if (suffix != null) 'suffix': suffix,
        'duration': duration,
        'track': track,
        'year': year,
        if (trackGain != null) 'trackGain': trackGain,
        if (albumGain != null) 'albumGain': albumGain,
        if (starred) 'starred': true,
      };
}

class Album {
  final String id, name, artist;
  final String? artistId, coverArt;
  final int songCount, year, duration;
  bool starred;
  Album({
    required this.id,
    required this.name,
    this.artist = '',
    this.artistId,
    this.coverArt,
    this.songCount = 0,
    this.year = 0,
    this.duration = 0,
    this.starred = false,
  });
  factory Album.fromJson(Map j) => Album(
        id: '${j['id']}',
        name: _str(j['name'] ?? j['title']) ?? '',
        artist: _str(j['artist']) ?? '',
        artistId: _str(j['artistId']),
        coverArt: _str(j['coverArt']),
        songCount: _int(j['songCount']),
        year: _int(j['year']),
        duration: _int(j['duration']),
        starred: j['starred'] != null,
      );
}

class Artist {
  final String id, name;
  final String? coverArt;
  final int albumCount;
  Artist({required this.id, required this.name, this.coverArt, this.albumCount = 0});
  factory Artist.fromJson(Map j) => Artist(
        id: '${j['id']}',
        name: _str(j['name']) ?? '',
        coverArt: _str(j['coverArt']),
        albumCount: _int(j['albumCount']),
      );
}

class Playlist {
  final String id, name, owner;
  final String? coverArt;
  final int songCount, duration;
  Playlist({required this.id, required this.name, this.owner = '', this.coverArt, this.songCount = 0, this.duration = 0});
  factory Playlist.fromJson(Map j) => Playlist(
        id: '${j['id']}',
        name: _str(j['name']) ?? '',
        owner: _str(j['owner']) ?? '',
        coverArt: _str(j['coverArt']),
        songCount: _int(j['songCount']),
        duration: _int(j['duration']),
      );
}

/// A playlist the server keeps in sync with Spotify / YouTube.
class SyncedPlaylist {
  final String name, url;

  /// reused: songs taken from files already on the server instead of downloading them.
  final int songs, failed, reused;
  SyncedPlaylist(this.name, this.url, this.songs, this.failed, [this.reused = 0]);
  factory SyncedPlaylist.fromJson(Map j) =>
      SyncedPlaylist('${j['name']}', '${j['url']}', _int(j['songs']), _int(j['failed']), _int(j['reused']));
}

/// Where a song came from (server song index) plus file details.
class SongInfo {
  final String source, url, folder, metadata, codec, genre, albumArtist;
  final int copies, bitRate, sampleRate, size, disc;
  final String? added;
  SongInfo(this.source, this.url, this.folder, this.metadata, this.codec, this.genre, this.albumArtist, this.copies,
      this.bitRate, this.sampleRate, this.size, this.disc, this.added);
  factory SongInfo.fromJson(Map j) => SongInfo(
      _str(j['source']) ?? '',
      _str(j['url']) ?? '',
      _str(j['folder']) ?? '',
      _str(j['metadata']) ?? '',
      _str(j['codec']) ?? '',
      _str(j['genre']) ?? '',
      _str(j['albumArtist']) ?? '',
      _int(j['copies']),
      _int(j['bitRate']),
      _int(j['sampleRate']),
      _int(j['size']),
      _int(j['disc']),
      _str(j['added']));
}

/// An album of a torrent that is on the server already. yours: songs of it in your library.
class LibraryMatch {
  final String artist, album;
  final int songs, yours;
  LibraryMatch(this.artist, this.album, this.songs, this.yours);
  factory LibraryMatch.fromJson(Map j) =>
      LibraryMatch('${j['artist']}', '${j['album']}', _int(j['songs']), j['yours'] is bool ? (j['yours'] == true ? 1 : 0) : _int(j['yours']));
}

/// Server answer to "is this torrent / search on the server already?".
class LibraryCheck {
  final List<LibraryMatch> albums;
  final String? artist;
  final int artistSongs, artistYours, songs;
  LibraryCheck(this.albums, this.artist, this.artistSongs, this.artistYours, this.songs);
  factory LibraryCheck.fromJson(Map j) {
    final a = j['artist'] as Map?;
    return LibraryCheck([for (final x in j['albums'] as List? ?? []) LibraryMatch.fromJson(x as Map)], _str(a?['name']),
        _int(a?['songs']), _int(a?['yours']), _int(j['songs']));
  }
  bool get empty => albums.isEmpty && artist == null;

  /// Short line for a search result, null when nothing matches.
  String? get label {
    if (albums.isNotEmpty) {
      final a = albums.first;
      return a.yours > 0 ? 'In your library: ${a.yours} of ${a.songs} songs' : 'On the server: ${a.songs} songs of this album';
    }
    if (artist != null) return artistYours > 0 ? '$artistYours songs by $artist in your library' : '$artistSongs songs by $artist on the server';
    return null;
  }
}

/// What syncing a playlist would do: songs the server has (copied, not downloaded) and new ones.
class PlaylistCheck {
  final String source;
  final int tracks, onServer, yours, download;
  final List<String> examples;
  PlaylistCheck(this.source, this.tracks, this.onServer, this.yours, this.download, this.examples);
  factory PlaylistCheck.fromJson(Map j) => PlaylistCheck(_str(j['source']) ?? '', _int(j['tracks']), _int(j['onServer']),
      _int(j['yours']), _int(j['download']), [for (final e in j['examples'] as List? ?? []) '$e']);
}

/// A post in the hidden space. There is no uploader field: the server keeps none.
class VaultItem {
  final String id, kind, caption, status;
  final String? error;
  final int w, h, created;
  final double dur;
  final bool mine, canDelete;
  VaultItem(this.id, this.kind, this.caption, this.status, this.error, this.w, this.h, this.created, this.dur, this.mine,
      this.canDelete);
  factory VaultItem.fromJson(Map j) => VaultItem(
      '${j['id']}',
      _str(j['kind']) ?? '',
      _str(j['caption']) ?? '',
      _str(j['status']) ?? 'ready',
      _str(j['error']),
      _int(j['w']),
      _int(j['h']),
      _int(j['created']),
      (j['dur'] as num? ?? 0).toDouble(),
      j['mine'] == true,
      j['canDelete'] == true);
  bool get ready => status == 'ready';
  bool get isVideo => kind == 'video' || kind == 'gif';
  double get aspect => w > 0 && h > 0 ? (w / h).clamp(0.5, 2.4) : 1;
}

class Video {
  final String id, title, folder;
  final String? poster;
  final List<String> subs;
  final int size, mtime;
  Video(this.id, this.title, this.folder, this.poster, this.subs, this.size, this.mtime);
  factory Video.fromJson(Map j) => Video(
        '${j['id']}',
        '${j['title']}',
        _str(j['folder']) ?? '',
        _str(j['poster']),
        [for (final s in (j['subs'] as List? ?? [])) '$s'],
        _int(j['size']),
        _int(j['mtime']),
      );
}

class Torrent {
  final String hash, name, state, kind;
  final double progress;
  final int dlspeed, eta, size, seeds;

  /// Music downloads: import status (downloading, scanning, done, no-audio, not-found, removed).
  final String? jobStatus, playlistName, jobError;

  /// reused: songs the library had already (not copied again); elsewhere: also in other libraries.
  final int songs, expected, reused, elsewhere;
  Torrent(this.hash, this.name, this.state, this.progress, this.dlspeed, this.eta, this.size, this.seeds,
      {this.kind = 'video', this.jobStatus, this.playlistName, this.jobError, this.songs = 0, this.expected = 0,
      this.reused = 0, this.elsewhere = 0});
  factory Torrent.fromJson(Map j) {
    final job = j['job'] as Map?;
    return Torrent(
      '${j['hash']}',
      '${j['name']}',
      '${j['state']}',
      (j['progress'] as num? ?? 0).toDouble(),
      _int(j['dlspeed']),
      _int(j['eta']),
      _int(j['size']),
      _int(j['num_seeds']),
      kind: _str(j['kind']) ?? 'video',
      jobStatus: job == null ? null : _str(job['status']),
      playlistName: job == null ? null : _str(job['playlistName']),
      jobError: job == null ? null : _str(job['error']),
      songs: job == null ? 0 : _int(job['songs']),
      expected: job == null ? 0 : _int(job['expected']),
      reused: job == null ? 0 : _int(job['reused']),
      elsewhere: job == null ? 0 : _int(job['elsewhere']),
    );
  }
}

/// One result of a torrent site search (qBittorrent search plugins on the server).
class TorrentHit {
  final String name, url, site, page;
  final int size, seeds, leechers;
  TorrentHit(this.name, this.url, this.site, this.page, this.size, this.seeds, this.leechers);
  factory TorrentHit.fromJson(Map j) => TorrentHit('${j['name']}', '${j['url']}', _str(j['site']) ?? '',
      _str(j['page']) ?? '', _int(j['size']), _int(j['seeds']), _int(j['leechers']));
}

/// A music account on the server (admins only see the list).
class Account {
  final String id, userName, name;
  final bool isAdmin, protected;
  final String? lastAccess;
  Account(this.id, this.userName, this.name, this.isAdmin, this.protected, this.lastAccess);
  factory Account.fromJson(Map j) => Account('${j['id']}', '${j['userName']}', _str(j['name']) ?? '',
      j['isAdmin'] == true, j['protected'] == true, _str(j['lastAccessAt']));
}

String fmtDuration(int sec) {
  final h = sec ~/ 3600, m = (sec % 3600) ~/ 60, s = sec % 60;
  final ss = s.toString().padLeft(2, '0');
  return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$ss' : '$m:$ss';
}

String fmtBytes(int b) {
  if (b < 1024) return '$b B';
  const u = ['KB', 'MB', 'GB', 'TB'];
  var v = b / 1024;
  var i = 0;
  while (v >= 1024 && i < u.length - 1) {
    v /= 1024;
    i++;
  }
  return '${v.toStringAsFixed(v < 10 ? 1 : 0)} ${u[i]}';
}
