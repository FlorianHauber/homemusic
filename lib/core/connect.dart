import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../audio/player.dart';
import 'api.dart';
import 'models.dart';
import 'store.dart';

class Device {
  final String id, name, platform;
  final bool online;
  final Map<String, dynamic>? state;
  final List<Song> queue;
  Device(this.id, this.name, this.platform, this.online, this.state, this.queue);

  Song? get song => state?['song'] is Map ? Song.fromJson(state!['song'] as Map) : null;
  bool get playing => state?['playing'] == true;
  int get index => (state?['index'] as num?)?.toInt() ?? 0;

  /// Position now, from the reported position and when it was reported.
  int positionMs(int serverNow, int localOffset) {
    final pos = (state?['position_ms'] as num?)?.toInt() ?? 0;
    if (!playing) return pos;
    final at = (state?['at'] as num?)?.toInt() ?? serverNow;
    return pos + (DateTime.now().millisecondsSinceEpoch + localOffset - at);
  }
}

/// Connect: every device of an account reports its playback state to the
/// server and long-polls for commands, so one device can control another or
/// move the music there. Works from anywhere through https://hauber.beer.
class Connect extends ChangeNotifier {
  Connect._();
  static final Connect I = Connect._();

  List<Device> devices = [];
  int clockOffset = 0; // server ms - local ms
  bool _running = false;
  int _gen = 0;
  Timer? _stateT, _heartbeat;

  void start() {
    if (_running) return;
    _running = true;
    final gen = ++_gen;
    Player.I.onStateChanged = _scheduleState;
    _poll(gen);
    _heartbeat = Timer.periodic(const Duration(seconds: 20), (_) => _sendState());
    _sendState();
  }

  void stop() {
    _running = false;
    _gen++;
    _heartbeat?.cancel();
    _stateT?.cancel();
  }

  Future<void> _poll(int gen) async {
    var backoff = 2;
    var failed = false;
    while (_running && gen == _gen) {
      List cmds;
      try {
        final r = await Api.I.client
            .get(Api.I.api('/api/connect/poll', {
              'device': Store.I.deviceId,
              'name': Store.I.deviceName,
              'platform': Store.platform,
            }))
            .timeout(const Duration(seconds: 40));
        if (r.statusCode != 200) throw Exception('poll ${r.statusCode}');
        cmds = (await _decode(r.bodyBytes))['commands'] as List? ?? [];
      } catch (_) {
        failed = true;
        await Future.delayed(Duration(seconds: backoff));
        backoff = (backoff * 2).clamp(2, 10);
        continue;
      }
      backoff = 2;
      // The server may have restarted and forgotten this device's state.
      if (failed) unawaited(_sendState());
      failed = false;
      // Commands first: they are already taken off the server's queue.
      for (final c in cmds) {
        if (c is! Map) continue;
        try {
          await _run(c);
        } catch (e) {
          debugPrint('connect ${c['cmd']}: $e');
        }
      }
      unawaited(refresh()); // keep the device list fresh
    }
  }

  Future<Map> _decode(List<int> b) async {
    try {
      return jsonDecode(utf8.decode(b)) as Map;
    } catch (_) {
      return {};
    }
  }

  void _scheduleState() {
    _stateT?.cancel();
    _stateT = Timer(const Duration(milliseconds: 400), _sendState);
  }

  Map<String, dynamic> get myState {
    final p = Player.I;
    // At most 300 songs around the playing one, so continueHere gets what follows.
    final start = max(0, min(p.index - 50, p.queue.length - 300));
    return {
      'song': p.current?.toJson(),
      'playing': p.playing,
      'position_ms': p.position.inMilliseconds,
      'duration_ms': p.duration.inMilliseconds,
      'index': p.index,
      'shuffle': p.shuffle,
      'repeat': p.repeat,
      'queue_start': start,
      'queue': [for (final s in p.queue.skip(start).take(300)) s.toJson()],
    };
  }

  Future<void> _sendState() async {
    if (!_running || !Store.I.loggedIn) return;
    try {
      final r = await Api.I.apiPost('/api/connect/state', {
        'device': Store.I.deviceId,
        'name': Store.I.deviceName,
        'platform': Store.platform,
        'state': myState,
      }) as Map;
      final now = (r['now'] as num?)?.toInt();
      if (now != null) clockOffset = now - DateTime.now().millisecondsSinceEpoch;
    } catch (_) {}
  }

  Future<void> refresh() async {
    try {
      _setDevices(await Api.I.apiGet('/api/connect/devices') as Map);
    } catch (_) {}
  }

  void _setDevices(Map j) {
    final now = (j['now'] as num?)?.toInt();
    if (now != null) clockOffset = now - DateTime.now().millisecondsSinceEpoch;
    devices = [
      for (final d in j['devices'] as List? ?? [])
        if ((d as Map)['id'] != Store.I.deviceId)
          Device('${d['id']}', '${d['name']}', '${d['platform']}', d['online'] == true,
              d['state'] is Map ? Map<String, dynamic>.from(d['state'] as Map) : null, [
            for (final s in d['queue'] as List? ?? []) Song.fromJson(s as Map),
          ])
    ]..sort((a, b) => (b.online ? 1 : 0) - (a.online ? 1 : 0));
    notifyListeners();
  }

  int serverNow() => DateTime.now().millisecondsSinceEpoch + clockOffset;

  Future<void> send(String target, Map<String, dynamic> cmd) async {
    await Api.I.apiPost('/api/connect/command', {'target': target, ...cmd});
    Future.delayed(const Duration(milliseconds: 800), refresh);
  }

  /// Move playback to [d]: it continues where this device is, this one pauses.
  Future<void> transferTo(Device d) async {
    final p = Player.I;
    if (p.current == null) return;
    await send(d.id, {
      'cmd': 'load',
      'songs': [for (final s in p.queue) s.toJson()],
      'index': p.index,
      'position_ms': p.position.inMilliseconds,
      'play': true,
    });
    await p.pause();
  }

  /// Send songs to [d] and play them there; this device pauses, as in
  /// [transferTo], so only one device plays.
  Future<void> playOn(Device d, List<Song> songs, {int index = 0}) async {
    await send(d.id, {
      'cmd': 'load',
      'songs': [for (final s in songs) s.toJson()],
      'index': index,
      'position_ms': 0,
      'play': true,
    });
    if (Player.I.playing) await Player.I.pause();
  }

  /// Take over what [d] is playing; it pauses.
  Future<void> continueHere(Device d) async {
    final song = d.song;
    if (song == null) return;
    // The reported queue is a window of at most 300 songs: find the playing
    // song in it, or play that song alone.
    var q = d.queue, i = d.index - ((d.state?['queue_start'] as num?)?.toInt() ?? 0);
    if (i < 0 || i >= q.length || q[i].id != song.id) {
      i = q.indexWhere((s) => s.id == song.id);
      if (i < 0) (q, i) = ([song], 0);
    }
    final pos = Duration(milliseconds: d.positionMs(serverNow(), clockOffset));
    // Pause there first so both never play at once; play here even if the
    // other device is unreachable.
    try {
      await send(d.id, {'cmd': 'pause'});
    } catch (_) {}
    await Player.I.play(q, start: i, position: pos);
  }

  Future<void> _run(Map c) async {
    final p = Player.I;
    // just_audio's play() completes only when playback stops again (and never
    // with an empty queue), so it is not awaited: that would stall the poll.
    switch (c['cmd']) {
      case 'play':
        if (p.current != null) unawaited(p.resume());
      case 'pause':
        await p.pause();
      case 'toggle':
        if (p.playing) {
          await p.pause();
        } else if (p.current != null) {
          unawaited(p.resume());
        }
      case 'next':
        await p.next();
      case 'prev':
        await p.prev();
      case 'seek':
        await p.seek(Duration(milliseconds: (c['position_ms'] as num? ?? 0).toInt()));
      case 'jump':
        final i = (c['index'] as num? ?? 0).toInt();
        if (i >= 0 && i < p.queue.length) await p.jump(i);
      case 'shuffle':
        // 'on' sets the mode, so two controllers tapping at once agree
        if (c['on'] is! bool || c['on'] != p.shuffle) await p.toggleShuffle();
      case 'repeat':
        final m = (c['mode'] as num?)?.toInt();
        if (m == null) {
          p.cycleRepeat();
        } else {
          for (var n = 0; n < 3 && p.repeat != m.clamp(0, 2); n++) {
            p.cycleRepeat();
          }
        }
      case 'load':
        final songs = [for (final s in c['songs'] as List? ?? []) Song.fromJson(s as Map)];
        await p.play(songs,
            start: (c['index'] as num? ?? 0).toInt().clamp(0, songs.isEmpty ? 0 : songs.length - 1),
            position: Duration(milliseconds: (c['position_ms'] as num? ?? 0).toInt()),
            autoplay: c['play'] != false);
      case 'queue':
        await p.addToQueue([for (final s in c['songs'] as List? ?? []) Song.fromJson(s as Map)]);
      case '_test' when _testHooks:
        await _testHook(c);
    }
    _stateT?.cancel();
    await _sendState();
  }

  /// Test builds only (--dart-define=HOMEMUSIC_CX_TEST=true): lets a test
  /// script make this device act as a controller. Release builds drop it.
  static const _testHooks = bool.fromEnvironment('HOMEMUSIC_CX_TEST');

  Future<void> _testHook(Map c) async {
    await refresh();
    final d = devices.where((x) => x.id == c['to']).firstOrNull;
    switch (c['op']) {
      case 'transfer':
        if (d != null) await transferTo(d);
      case 'continue':
        if (d != null) await continueHere(d);
      case 'playOn':
        if (d != null) {
          await playOn(d, [for (final s in c['songs'] as List) Song.fromJson(s as Map)],
              index: (c['index'] as num? ?? 0).toInt());
        }
      case 'send':
        await send('${c['to']}', Map<String, dynamic>.from(c['send'] as Map));
    }
  }
}

