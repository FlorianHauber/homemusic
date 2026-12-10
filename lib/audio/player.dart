import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';

import '../core/api.dart';
import '../core/models.dart';
import '../core/offline.dart';
import '../core/store.dart';

bool get isAndroid => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
bool get isIOS => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

/// The music player: queue, shuffle/repeat, ReplayGain, fades, equalizer,
/// sleep timer. One instance; UI listens to it (ChangeNotifier) and to
/// [positionStream].
class Player extends ChangeNotifier {
  Player._();
  static final Player I = Player._();

  late final AudioPlayer ap;
  AndroidEqualizer? eq;
  AndroidLoudnessEnhancer? loudness;
  _Handler? _handler;

  List<Song> queue = [];
  int index = 0;
  List<Song>? _unshuffled;
  String? _scrobbled;
  bool _cached = false;
  double _fade = 1;
  Timer? _saveT, _sleepT;
  DateTime? sleepAt;
  bool sleepAfterSong = false;

  /// Remote (Connect) hook: called on every state change worth reporting.
  void Function()? onStateChanged;

  Song? get current => queue.isEmpty || index >= queue.length ? null : queue[index];
  bool get playing => ap.playing;
  bool get shuffle => _unshuffled != null;
  int get repeat => Store.I.repeatMode;
  Duration get position => ap.position;
  Duration get duration => ap.duration ?? Duration(seconds: current?.duration ?? 0);
  Stream<Duration> get positionStream => ap.positionStream;
  bool get loading =>
      ap.processingState == ProcessingState.loading || ap.processingState == ProcessingState.buffering;

  Future<void> init() async {
    if (isAndroid) {
      eq = AndroidEqualizer();
      loudness = AndroidLoudnessEnhancer();
    }
    ap = AudioPlayer(
      audioPipeline: isAndroid ? AudioPipeline(androidAudioEffects: [loudness!, eq!]) : null,
    );
    try {
      final session = await AudioSession.instance;
      await session.configure(const AudioSessionConfiguration.music());
    } catch (_) {}
    // lock screen / notification controls and background playback
    if (kIsWeb || isAndroid || isIOS) {
      try {
        _handler = await AudioService.init(
          builder: () => _Handler(this),
          config: const AudioServiceConfig(
            androidNotificationChannelId: 'at.homemusic.homemusic.audio',
            androidNotificationChannelName: 'Music playback',
            androidNotificationOngoing: true,
            androidStopForegroundOnPause: true,
          ),
        );
      } catch (e) {
        debugPrint('audio_service: $e');
      }
    }

    ap.currentIndexStream.listen((i) {
      // Skip indexes from the middle of a queue rebuild (toggleShuffle) and
      // stale ones; some backends repeat the same index, only a new track counts.
      if (_rebuilding || i == null || i != ap.currentIndex) return;
      if (i >= queue.length || (i == index && queue[i].id == _trackId)) return;
      index = i;
      _scrobbled = null;
      _cached = false;
      _onTrack();
    });
    ap.playerStateStream.listen((s) {
      if (s.processingState == ProcessingState.completed && repeat == 0) {
        ap.pause();
        ap.seek(Duration.zero, index: 0);
      }
      _changed();
    });
    ap.positionStream.listen(_onPosition);
    ap.setLoopMode(const [LoopMode.off, LoopMode.all, LoopMode.one][repeat]);
    applyEffects();
    await _restore();
  }

  void _changed() {
    notifyListeners();
    _handler?.sync();
    onStateChanged?.call();
    _saveQueueSoon();
  }

  String? _trackId;
  bool _rebuilding = false;

  void _onTrack() {
    final s = current;
    if (s != null && s.id == _trackId && _scrobbled != null) return;
    _trackId = s?.id;
    _applyVolume();
    if (sleepAfterSong && _sleepPrev != null && _sleepPrev != s?.id) {
      sleepAfterSong = false;
      ap.pause();
    }
    _sleepPrev = s?.id;
    if (s != null) Api.I.scrobble(s.id, submission: false);
    _changed();
  }

  String? _sleepPrev;

  void _onPosition(Duration p) {
    final s = current;
    if (s == null) return;
    final dur = duration.inMilliseconds;
    // scrobble at half the song (or 4 min), cache after 30 s
    if (_scrobbled != s.id && dur > 0 && (p.inMilliseconds > dur / 2 || p.inSeconds > 240)) {
      _scrobbled = s.id;
      Api.I.scrobble(s.id);
    }
    if (!_cached && p.inSeconds > 30) {
      _cached = true;
      Offline.I.cacheSong(s);
    }
    // fade out near the end and in at the start
    final f = Store.I.fadeSec;
    if (f > 0 && dur > 0) {
      final left = dur - p.inMilliseconds;
      final fm = f * 1000;
      double v = 1;
      if (left < fm && repeat != 2) v = (left / fm).clamp(0.0, 1.0);
      if (p.inMilliseconds < fm / 2) v = min(v, (p.inMilliseconds / (fm / 2)).clamp(0.05, 1.0));
      if ((v - _fade).abs() > 0.02 || v == 1 && _fade != 1) {
        _fade = v;
        _applyVolume();
      }
    } else if (_fade != 1) {
      _fade = 1;
      _applyVolume();
    }
  }

  /// ReplayGain (never above full volume) times the fade factor.
  void _applyVolume() {
    final s = current;
    var g = 1.0;
    if (Store.I.replayGain && s != null) {
      final db = s.trackGain ?? s.albumGain;
      if (db != null) g = pow(10, (db - 2) / 20).toDouble().clamp(0.05, 1.0);
    }
    ap.setVolume(g * _fade);
  }

  Future<void> applyEffects() async {
    _applyVolume();
    if (!isAndroid) return;
    try {
      await loudness!.setEnabled(Store.I.loudnessBoost);
      await loudness!.setTargetGain(Store.I.loudnessBoost ? 0.6 : 0);
      await eq!.setEnabled(Store.I.eqEnabled);
    } catch (_) {}
  }

  Future<void> restoreEq() async {
    if (eq == null) return;
    final p = await eq!.parameters;
    final g = Store.I.eqGains;
    for (var i = 0; i < p.bands.length && i < g.length; i++) {
      await p.bands[i].setGain(g[i]);
    }
  }

  // ------------------------------------------------------------- sources
  AudioSource _source(Song s) {
    final tag = mediaItem(s);
    final local = Offline.I.localPath(s);
    if (local != null) return AudioSource.file(local, tag: tag);
    return AudioSource.uri(Uri.parse(Api.I.streamUrl(s.id)), tag: tag);
  }

  MediaItem mediaItem(Song s) => MediaItem(
        id: s.id,
        title: s.title,
        artist: s.artist,
        album: s.album,
        duration: s.duration > 0 ? Duration(seconds: s.duration) : null,
        artUri: s.coverArt == null ? null : Uri.parse(Api.I.coverUrl(s.coverArt, 600)!),
      );

  // ------------------------------------------------------------- queue
  Future<void> play(List<Song> songs, {int start = 0, bool shuffle = false, Duration? position, bool autoplay = true}) async {
    if (songs.isEmpty) return;
    var list = List.of(songs);
    _unshuffled = null;
    if (shuffle) {
      // start == 0 means "shuffle the list"; another index keeps that song first
      _unshuffled = List.of(list);
      if (start == 0) {
        list.shuffle();
      } else {
        final first = list.removeAt(start);
        list.shuffle();
        list = [first, ...list];
      }
      start = 0;
    }
    queue = list;
    index = start.clamp(0, list.length - 1);
    _scrobbled = null;
    _changed();
    try {
      await ap.setAudioSources([for (final s in queue) _source(s)], initialIndex: index, initialPosition: position);
      if (autoplay) unawaited(ap.play());
    } catch (e) {
      debugPrint('play: $e');
    }
    _onTrack();
  }

  Future<void> playNext(List<Song> songs) async {
    if (queue.isEmpty) return play(songs);
    final at = index + 1;
    queue.insertAll(at, songs);
    _unshuffled?.addAll(songs);
    await ap.insertAudioSources(at, [for (final s in songs) _source(s)]);
    _changed();
  }

  Future<void> addToQueue(List<Song> songs) async {
    if (queue.isEmpty) return play(songs);
    queue.addAll(songs);
    _unshuffled?.addAll(songs);
    await ap.addAudioSources([for (final s in songs) _source(s)]);
    _changed();
  }

  Future<void> removeAt(int i) async {
    if (i == index || i < 0 || i >= queue.length) return;
    final s = queue.removeAt(i);
    _unshuffled?.remove(s);
    if (i < index) index--;
    await ap.removeAudioSourceAt(i);
    _changed();
  }

  Future<void> move(int from, int to) async {
    if (from == to) return;
    final s = queue.removeAt(from);
    queue.insert(to, s);
    if (from == index) {
      index = to;
    } else if (from < index && to >= index) {
      index--;
    } else if (from > index && to <= index) {
      index++;
    }
    await ap.moveAudioSource(from, to);
    _changed();
  }

  Future<void> jump(int i) async {
    await ap.seek(Duration.zero, index: i);
    if (!ap.playing) unawaited(ap.play());
  }

  Future<void> toggle() => ap.playing ? ap.pause() : ap.play();
  Future<void> resume() => ap.play();
  Future<void> pause() => ap.pause();
  Future<void> next() => ap.hasNext ? ap.seekToNext() : (repeat == 1 ? jump(0) : Future.value());
  Future<void> prev() async {
    if (ap.position.inSeconds > 3 || !ap.hasPrevious) return ap.seek(Duration.zero);
    return ap.seekToPrevious();
  }

  Future<void> seek(Duration d) => ap.seek(d);

  Future<void> toggleShuffle() async {
    if (queue.isEmpty) return;
    final cur = current!;
    List<Song> list;
    if (_unshuffled != null) {
      list = _unshuffled!;
      _unshuffled = null;
    } else {
      _unshuffled = List.of(queue);
      final rest = List.of(queue)..removeAt(index);
      rest.shuffle();
      list = [cur, ...rest];
    }
    final ni = list.indexWhere((s) => s.id == cur.id);
    final pos = ap.position;
    final wasPlaying = ap.playing;
    queue = list;
    index = ni < 0 ? 0 : ni;
    // Replace everything except the playing item so playback doesn't stutter.
    final before = [for (final s in queue.sublist(0, index)) _source(s)];
    final after = [for (final s in queue.sublist(index + 1)) _source(s)];
    final oldIndex = ap.currentIndex ?? 0;
    final oldLen = ap.sequence.length;
    Future<void> reload() async {
      await ap.setAudioSources([for (final s in queue) _source(s)], initialIndex: index, initialPosition: pos);
      if (wasPlaying) unawaited(ap.play());
    }

    _rebuilding = true;
    try {
      // just_audio_media_kit (Linux) inserts several sources in reverse order,
      // then reports the wrong current index, and restarts the song when
      // sources before it go away: reload the queue at the position there.
      if (kIsWeb || isAndroid || isIOS) {
        if (oldIndex + 1 < oldLen) await ap.removeAudioSourceRange(oldIndex + 1, oldLen);
        if (oldIndex > 0) await ap.removeAudioSourceRange(0, oldIndex);
        await ap.addAudioSources(after);
        await ap.insertAudioSources(0, before);
      } else {
        await reload();
      }
    } catch (_) {
      await reload();
    } finally {
      _rebuilding = false;
    }
    Store.I.shuffle = shuffle;
    _changed();
  }

  void cycleRepeat() {
    final r = (repeat + 1) % 3;
    Store.I.repeatMode = r;
    ap.setLoopMode(const [LoopMode.off, LoopMode.all, LoopMode.one][r]);
    _changed();
  }

  Future<void> startRadio(Song seed) async {
    final list = await Api.I.radio(seed);
    await play([seed, ...list]);
  }

  Future<void> shuffleAll() async => play(await Api.I.randomSongs(200));

  void toggleStar(Song s) {
    s.starred = !s.starred;
    for (final q in queue) {
      if (q.id == s.id) q.starred = s.starred;
    }
    Api.I.star(s.id, s.starred);
    _changed();
  }

  // ------------------------------------------------------------- sleep timer
  void sleepIn(Duration? d) {
    _sleepT?.cancel();
    sleepAfterSong = false;
    sleepAt = null;
    if (d != null) {
      sleepAt = DateTime.now().add(d);
      _sleepT = Timer(d, () async {
        sleepAt = null;
        for (var v = 1.0; v > 0; v -= 0.1) {
          await ap.setVolume(v);
          await Future.delayed(const Duration(milliseconds: 300));
        }
        await ap.pause();
        _applyVolume();
        notifyListeners();
      });
    }
    notifyListeners();
  }

  void sleepAfterThisSong() {
    sleepIn(null);
    sleepAfterSong = true;
    _sleepPrev = current?.id;
    notifyListeners();
  }

  // ------------------------------------------------------------- persistence
  void _saveQueueSoon() {
    _saveT?.cancel();
    _saveT = Timer(const Duration(seconds: 2), () {
      if (queue.isEmpty) return;
      Store.I.savedQueue = jsonEncode({
        'songs': [for (final s in queue.take(500)) s.toJson()],
        'index': index,
        'pos': ap.position.inMilliseconds,
      });
    });
  }

  Future<void> _restore() async {
    try {
      final s = Store.I.savedQueue;
      if (s.isEmpty) return;
      final j = jsonDecode(s) as Map;
      final songs = [for (final e in j['songs'] as List) Song.fromJson(e as Map)];
      await play(songs,
          start: (j['index'] as int? ?? 0).clamp(0, songs.length - 1),
          position: Duration(milliseconds: j['pos'] as int? ?? 0),
          autoplay: false);
    } catch (_) {}
  }

  /// Rebuilds sources (e.g. after login or when songs were downloaded).
  Future<void> reloadSources() async {
    if (queue.isEmpty) return;
    final pos = ap.position, wasPlaying = ap.playing;
    await ap.setAudioSources([for (final s in queue) _source(s)], initialIndex: index, initialPosition: pos);
    if (wasPlaying) unawaited(ap.play());
  }

  Future<void> stop() async {
    await ap.stop();
    queue = [];
    index = 0;
    Store.I.savedQueue = '';
    _changed();
  }
}

/// Lock screen / notification / headset controls (Android) and the browser's
/// media session (web).
class _Handler extends BaseAudioHandler with SeekHandler {
  _Handler(this.p) {
    p.ap.playbackEventStream.listen((_) => sync());
  }
  final Player p;

  void sync() {
    final s = p.current;
    if (s != null && mediaItem.value?.id != s.id) mediaItem.add(p.mediaItem(s));
    final ps = p.ap.processingState;
    playbackState.add(PlaybackState(
      controls: [
        MediaControl.skipToPrevious,
        p.playing ? MediaControl.pause : MediaControl.play,
        MediaControl.skipToNext,
      ],
      systemActions: const {MediaAction.seek, MediaAction.seekForward, MediaAction.seekBackward},
      androidCompactActionIndices: const [0, 1, 2],
      processingState: switch (ps) {
        ProcessingState.idle => AudioProcessingState.idle,
        ProcessingState.loading => AudioProcessingState.loading,
        ProcessingState.buffering => AudioProcessingState.buffering,
        ProcessingState.ready => AudioProcessingState.ready,
        ProcessingState.completed => AudioProcessingState.completed,
      },
      playing: p.playing,
      updatePosition: p.ap.position,
      bufferedPosition: p.ap.bufferedPosition,
      speed: p.ap.speed,
      queueIndex: p.index,
    ));
  }

  @override
  Future<void> play() => p.resume();
  @override
  Future<void> pause() => p.pause();
  @override
  Future<void> stop() => p.pause();
  @override
  Future<void> seek(Duration position) => p.seek(position);
  @override
  Future<void> skipToNext() => p.next();
  @override
  Future<void> skipToPrevious() => p.prev();
  @override
  Future<void> skipToQueueItem(int index) => p.jump(index);
}
