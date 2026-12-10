import 'package:flutter/foundation.dart';
import 'package:open_filex/open_filex.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'api.dart';
import 'fs.dart';
import 'store.dart';

/// Self-update: the server hosts the newest APK and Linux build
/// (GET /api/app/version, /api/app/apk, /api/app/linux).
class Updater extends ChangeNotifier {
  Updater._();
  static final Updater I = Updater._();

  int current = 0;
  String currentName = '';
  int? available;
  String? availableName;
  double? progress;
  String? error;

  bool get supported =>
      !kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.linux);
  bool get hasUpdate => available != null && available! > current;

  Future<void> init() async {
    final i = await PackageInfo.fromPlatform();
    current = int.tryParse(i.buildNumber) ?? 0;
    currentName = i.version;
  }

  Future<bool> check({bool force = false}) async {
    if (!supported) return false;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (!force && now - Store.I.lastUpdateCheck < 6 * 3600 * 1000) return hasUpdate;
    Store.I.lastUpdateCheck = now;
    try {
      final v = await Api.I.appVersion();
      final src = defaultTargetPlatform == TargetPlatform.linux ? v['linux'] as Map? : v;
      if (src != null) {
        available = (src['versionCode'] as num?)?.toInt();
        availableName = src['versionName'] as String?;
      }
      error = null;
    } catch (e) {
      error = '$e';
    }
    notifyListeners();
    return hasUpdate;
  }

  Future<void> install() async {
    if (progress != null) return;
    progress = 0;
    error = null;
    notifyListeners();
    try {
      final linux = defaultTargetPlatform == TargetPlatform.linux;
      final path = '${Fs.cache}/${linux ? 'homemusic-linux.tar.gz' : 'homemusic.apk'}';
      await Fs.delete(path);
      await Fs.delete('$path.part');
      await Fs.download(linux ? Api.I.linuxUrl : Api.I.apkUrl, path, onProgress: (g, t) {
        if (t > 0) {
          progress = g / t;
          notifyListeners();
        }
      });
      if (linux) {
        if (!await Fs.extractTarGz(path, Fs.executableDir)) throw Exception('could not unpack the update');
        await Fs.restart();
      } else {
        final r = await OpenFilex.open(path, type: 'application/vnd.android.package-archive');
        if (r.type != ResultType.done) throw Exception(r.message);
      }
    } catch (e) {
      error = 'Update failed: $e';
    } finally {
      progress = null;
      notifyListeners();
    }
  }
}
