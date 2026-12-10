// Web: no file system. Every caller checks Fs.supported first.
class Fs {
  static const bool supported = false;
  static Future<void> init() async {}
  static String get docs => '';
  static String get cache => '';
  static bool exists(String path) => false;
  static int size(String path) => 0;
  static Future<void> delete(String path) async {}
  static Future<void> deleteDir(String path) async {}
  static int dirSize(String path) => 0;
  static List<(String path, int size, int modified)> listFiles(String dir) => const [];
  static Future<String?> readString(String path) async => null;
  static Future<void> writeString(String path, String s) async {}
  static Future<void> writeBytes(String path, List<int> b) async {}
  static Future<List<int>?> readBytes(String path) async => null;
  static void touch(String path) {}
  static Future<void> download(String url, String path,
      {void Function(int got, int total)? onProgress, bool Function()? cancelled, bool resume = false}) async {
    throw UnsupportedError('downloads need the app');
  }

  static String get executableDir => '';
  static Future<bool> extractTarGz(String archive, String dir) async => false;
  static Future<void> restart() async {}
}
