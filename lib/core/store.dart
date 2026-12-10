import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Default server: one HTTPS address for music, API, Homie and the web player.
const kDefaultServer = 'https://hauber.beer';

/// App settings and small persistent state (shared_preferences).
class Store extends ChangeNotifier {
  Store._(this._p);
  static late Store I;
  final SharedPreferences _p;

  static Future<void> init() async {
    I = Store._(await SharedPreferences.getInstance());
    if (I.deviceId.isEmpty) {
      final r = Random.secure();
      await I._p.setString('deviceId', List.generate(16, (_) => r.nextInt(16).toRadixString(16)).join());
    }
  }

  String _s(String k, [String d = '']) => _p.getString(k) ?? d;
  bool _b(String k, [bool d = false]) => _p.getBool(k) ?? d;
  double _d(String k, [double d = 0]) => _p.getDouble(k) ?? d;

  Future<void> _set(String k, Object? v) async {
    if (v == null) {
      await _p.remove(k);
    } else if (v is String) {
      await _p.setString(k, v);
    } else if (v is bool) {
      await _p.setBool(k, v);
    } else if (v is double) {
      await _p.setDouble(k, v);
    } else if (v is int) {
      await _p.setInt(k, v);
    }
    notifyListeners();
  }

  // ---- account
  String get server => _s('server', kDefaultServer);
  String get user => _s('user');
  String get password => _s('password');
  bool get loggedIn => user.isNotEmpty && password.isNotEmpty;
  Future<void> setLogin(String server, String user, String password) async {
    await _p.setString('server', server);
    await _p.setString('user', user);
    await _p.setString('password', password);
    notifyListeners();
  }

  Future<void> logout() async {
    await _p.remove('password');
    notifyListeners();
  }

  // ---- device (Connect)
  String get deviceId => _s('deviceId');
  String get deviceName => _s('deviceName', _defaultName());
  set deviceName(String v) => _set('deviceName', v.trim().isEmpty ? null : v.trim());
  static String _defaultName() {
    if (kIsWeb) return 'Web player';
    return switch (defaultTargetPlatform) {
      TargetPlatform.android => 'Phone',
      TargetPlatform.iOS => 'iPhone',
      TargetPlatform.linux => 'Linux PC',
      _ => 'Device',
    };
  }

  static String get platform {
    if (kIsWeb) return 'web';
    return defaultTargetPlatform.name;
  }

  // ---- playback
  bool get replayGain => _b('replayGain', true);
  set replayGain(bool v) => _set('replayGain', v);
  bool get loudnessBoost => _b('loudnessBoost');
  set loudnessBoost(bool v) => _set('loudnessBoost', v);
  double get fadeSec => _d('fadeSec', 0);
  set fadeSec(double v) => _set('fadeSec', v);
  bool get eqEnabled => _b('eqEnabled');
  set eqEnabled(bool v) => _set('eqEnabled', v);
  List<double> get eqGains =>
      (jsonDecode(_s('eqGains', '[]')) as List).map((e) => (e as num).toDouble()).toList();
  set eqGains(List<double> v) => _set('eqGains', jsonEncode(v));
  bool get smartCache => _b('smartCache', true);
  set smartCache(bool v) => _set('smartCache', v);
  int get repeatMode => _p.getInt('repeatMode') ?? 0; // 0 off, 1 all, 2 one
  set repeatMode(int v) => _set('repeatMode', v);
  bool get shuffle => _b('shuffle');
  set shuffle(bool v) => _set('shuffle', v);

  // ---- saved queue (restored on start)
  String get savedQueue => _s('savedQueue');
  set savedQueue(String v) => _p.setString('savedQueue', v);

  // ---- videos: resume positions {id: [posMs, durMs, updatedEpochMs]}
  Map<String, dynamic> get videoProgress => jsonDecode(_s('videoProgress', '{}')) as Map<String, dynamic>;
  void setVideoProgress(String id, int pos, int dur) {
    final m = videoProgress;
    if (dur > 0 && pos > dur * 0.95) {
      m.remove(id);
    } else {
      m[id] = [pos, dur, DateTime.now().millisecondsSinceEpoch];
    }
    _p.setString('videoProgress', jsonEncode(m));
  }

  // ---- homie
  String get homieModel => _s('homieModel', '');
  set homieModel(String v) => _set('homieModel', v);
  bool get voiceReplies => _b('voiceReplies');
  set voiceReplies(bool v) => _set('voiceReplies', v);

  // ---- misc
  int get lastUpdateCheck => _p.getInt('lastUpdateCheck') ?? 0;
  set lastUpdateCheck(int v) => _p.setInt('lastUpdateCheck', v);
}
