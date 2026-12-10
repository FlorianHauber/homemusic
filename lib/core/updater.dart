import 'package:flutter/foundation.dart';
import 'package:open_filex/open_filex.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:permission_handler/permission_handler.dart';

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

  /// Public APK link (Caddy /dl): the fallback when the in-app update fails.
  String get browserApkUrl => '${Api.I.base}/dl/homemusic.apk';

  Future<void> install() async {
    if (progress != null) return;
    final linux = defaultTargetPlatform == TargetPlatform.linux;
    error = null;
    if (!linux) {
      // Android only starts the installer for apps allowed to "install unknown apps".
      // Ask before the download, so the install is not lost in the settings detour.
      if (!await Permission.requestInstallPackages.isGranted &&
          !await Permission.requestInstallPackages.request().isGranted) {
        error = 'Allow "Install unknown apps" for homemusic (Android settings > Apps > homemusic), then tap again.';
        notifyListeners();
        return;
      }
    }
    progress = 0;
    notifyListeners();
    try {
      // version in the name: a broken download resumes, an older one is never reused
      final name = linux ? 'homemusic-linux-$available.tar.gz' : 'homemusic-$available.apk';
      final path = '${Fs.cache}/$name';
      await Fs.delete(path);
      for (var attempt = 1;; attempt++) {
        try {
          await Fs.download(linux ? Api.I.linuxUrl : Api.I.apkUrl, path, resume: true, onProgress: (g, t) {
            if (t > 0) {
              progress = g / t;
              notifyListeners();
            }
          });
          break;
        } catch (e) {
          if (attempt >= 4) rethrow;
          await Future.delayed(Duration(seconds: 2 * attempt));
        }
      }
      for (final (f, _, _) in Fs.listFiles(Fs.cache)) {
        final base = f.split('/').last;
        if (base.startsWith('homemusic') && !base.startsWith(name)) await Fs.delete(f);
      }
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
