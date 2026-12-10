import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:just_audio_media_kit/just_audio_media_kit.dart';
import 'package:media_kit/media_kit.dart' show MediaKit;

import 'audio/player.dart';
import 'core/api.dart';
import 'core/connect.dart';
import 'core/fs.dart';
import 'core/offline.dart';
import 'core/store.dart';
import 'core/updater.dart';
import 'homie/chat.dart';
import 'ui/browse.dart';
import 'ui/common.dart';
import 'ui/now_playing.dart';
import 'ui/settings.dart';
import 'ui/vault.dart';
import 'ui/videos.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.linux) {
    JustAudioMediaKit.ensureInitialized(linux: true);
    JustAudioMediaKit.title = 'homemusic';
  }
  await Store.init();
  await Fs.init();
  Api.I.configure();
  await Offline.I.load();
  await Updater.I.init();
  try {
    await Player.I.init();
  } catch (e) {
    debugPrint('player init: $e');
  }
  runApp(const App());
}

class App extends StatelessWidget {
  const App({super.key});

  ThemeData _theme(Brightness b) {
    final cs = ColorScheme.fromSeed(
      seedColor: const Color(0xFF2BB673),
      brightness: b,
      dynamicSchemeVariant: DynamicSchemeVariant.tonalSpot,
    ).copyWith(
      surface: b == Brightness.dark ? const Color(0xFF101211) : const Color(0xFFFBFCFB),
    );
    final linux = !kIsWeb && defaultTargetPlatform == TargetPlatform.linux;
    return ThemeData(
      // bundled on Linux: some systems have no font for letters like ä, ß or Cyrillic
      fontFamily: linux ? 'NotoSans' : null,
      fontFamilyFallback: linux ? const ['Noto Sans', 'DejaVu Sans', 'Noto Color Emoji', 'sans-serif'] : null,
      colorScheme: cs,
      useMaterial3: true,
      scaffoldBackgroundColor: cs.surface,
      appBarTheme: AppBarTheme(backgroundColor: cs.surface, surfaceTintColor: Colors.transparent, scrolledUnderElevation: 0),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: cs.surfaceContainer,
        height: 64,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        indicatorColor: cs.secondaryContainer,
      ),
      listTileTheme: const ListTileThemeData(visualDensity: VisualDensity(vertical: -1)),
      snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
      pageTransitionsTheme: const PageTransitionsTheme(builders: {
        TargetPlatform.android: FadeForwardsPageTransitionsBuilder(),
        TargetPlatform.linux: FadeForwardsPageTransitionsBuilder(),
      }),
    );
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'homemusic',
        debugShowCheckedModeBanner: false,
        theme: _theme(Brightness.light),
        darkTheme: _theme(Brightness.dark),
        themeMode: ThemeMode.system,
        home: const Root(),
      );
}

class Root extends StatefulWidget {
  const Root({super.key});
  @override
  State<Root> createState() => _RootState();
}

class _RootState extends State<Root> {
  @override
  void initState() {
    super.initState();
    Store.I.addListener(_changed);
  }

  bool _was = Store.I.loggedIn;
  void _changed() {
    if (Store.I.loggedIn != _was) setState(() => _was = Store.I.loggedIn);
  }

  @override
  Widget build(BuildContext context) =>
      Store.I.loggedIn ? const Shell() : LoginPage(onDone: () => setState(() => _was = true));
}

// ============================================================== shell
class Shell extends StatefulWidget {
  const Shell({super.key});
  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> with WidgetsBindingObserver {
  static const _share = MethodChannel('homemusic/share');
  int _tab = 0;
  bool _homie = false;
  final _keys = List.generate(5, (_) => GlobalKey<NavigatorState>());
  final _homieKey = GlobalKey<HomiePageState>();
  Timer? _syncT;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    Api.I.configure();
    Connect.I.start();
    Player.I.reloadSources().ignore();
    Api.I.me().then((m) {
      VaultGate.member = m.vault;
      if (mounted) setState(() => _homie = m.homie);
    });
    Offline.I.syncKept();
    _syncT = Timer.periodic(const Duration(minutes: 30), (_) => Offline.I.syncKept());
    Updater.I.check();
    if (!kIsWeb && isAndroid) {
      _share.setMethodCallHandler((c) async {
        if (c.method == 'share') _handleShare(Map.from(c.arguments as Map));
      });
      _share.invokeMethod('initial').then((v) {
        if (v != null) _handleShare(Map.from(v as Map));
      }, onError: (_) {});
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _syncT?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) {
      Connect.I.start();
      Connect.I.refresh();
    }
  }

  // ------------------------------------------------------------- share-in
  static final _playlistRe = RegExp(r'(open\.spotify\.com/\S*playlist/|youtube\.com/\S*[?&]list=|youtube\.com/watch_videos|youtu\.be/\S*[?&]list=)');

  Future<void> _handleShare(Map m) async {
    final text = (m['text'] as String?)?.trim();
    final files = [for (final f in m['files'] as List? ?? []) Map<String, dynamic>.from(f as Map)];
    final nav = _keys[_tab].currentState;
    if (text != null && text.startsWith('homemusic://')) {
      if (text.contains('shuffle')) Player.I.shuffleAll();
      if (text.contains('homie') && _homie) setState(() => _tab = 4);
      return;
    }
    if (text != null && (text.startsWith('magnet:?') || RegExp(r'^https?://\S+\.torrent(\?\S*)?$').hasMatch(text))) {
      nav?.push(MaterialPageRoute(builder: (_) => TorrentsPage(initial: text)));
      return;
    }
    if (text != null && _playlistRe.hasMatch(text)) {
      final url = RegExp(r'https?://\S+').firstMatch(text)?.group(0) ?? text;
      nav?.push(MaterialPageRoute(builder: (_) => SyncedPlaylistsPage(initialUrl: url)));
      return;
    }
    final torrents = files.where((f) => '${f['name']}'.endsWith('.torrent') || f['mime'] == 'application/x-bittorrent').toList();
    if (torrents.isNotEmpty) {
      for (final f in torrents) {
        final b = await Fs.readBytes('${f['path']}');
        if (b != null) {
          try {
            await Api.I.addTorrentFile(b);
            if (mounted) toast(context, 'Torrent added');
          } catch (e) {
            if (mounted) toast(context, '$e');
          }
        }
      }
      return;
    }
    if (!_homie) return;
    final loaded = <({String name, List<int> bytes, String? mime})>[];
    for (final f in files) {
      final b = await Fs.readBytes('${f['path']}');
      if (b != null) loaded.add((name: '${f['name']}', bytes: b, mime: f['mime'] as String?));
    }
    setState(() => _tab = 4);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final h = _homieKey.currentState;
      if (h != null) {
        h.receiveShare(text, loaded);
      } else {
        _pendingShare = (text, loaded);
        setState(() {});
      }
    });
  }

  (String?, List<({String name, List<int> bytes, String? mime})>)? _pendingShare;

  // ------------------------------------------------------------- layout
  List<(IconData, IconData, String)> get _dest => [
        (Icons.home_outlined, Icons.home_rounded, 'Home'),
        (Icons.search_rounded, Icons.search_rounded, 'Search'),
        (Icons.library_music_outlined, Icons.library_music_rounded, 'Library'),
        (Icons.movie_outlined, Icons.movie_rounded, 'Videos'),
        if (_homie) (Icons.auto_awesome_outlined, Icons.auto_awesome_rounded, 'Homie'),
      ];

  Widget _page(int i) => switch (i) {
        0 => const HomePage(),
        1 => const SearchPage(),
        2 => const LibraryPage(),
        3 => const VideosPage(),
        _ => HomiePage(key: _homieKey, shareText: _pendingShare?.$1, shareFiles: _pendingShare?.$2),
      };

  void _select(int i) {
    if (i == _tab) {
      _keys[i].currentState?.popUntil((r) => r.isFirst);
    } else {
      setState(() => _tab = i);
    }
  }

  @override
  Widget build(BuildContext context) {
    final dest = _dest;
    if (_tab >= dest.length) _tab = 0;
    final stack = IndexedStack(
      index: _tab,
      children: [
        for (var i = 0; i < dest.length; i++)
          HeroControllerScope.none(
            child: Navigator(
              key: _keys[i],
              onGenerateRoute: (_) => MaterialPageRoute(builder: (_) => _page(i)),
            ),
          ),
      ],
    );
    final wide = MediaQuery.sizeOf(context).width >= 900;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        final nav = _keys[_tab].currentState;
        if (nav != null && nav.canPop()) {
          nav.pop();
        } else if (_tab != 0) {
          setState(() => _tab = 0);
        } else {
          SystemNavigator.pop();
        }
      },
      child: wide
          ? Scaffold(
              body: Row(children: [
                NavigationRail(
                  selectedIndex: _tab,
                  onDestinationSelected: _select,
                  labelType: NavigationRailLabelType.all,
                  leading: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Icon(Icons.graphic_eq_rounded, color: Theme.of(context).colorScheme.primary, size: 28),
                  ),
                  destinations: [
                    for (final d in dest) NavigationRailDestination(icon: Icon(d.$1), selectedIcon: Icon(d.$2), label: Text(d.$3)),
                  ],
                ),
                const VerticalDivider(width: 1),
                Expanded(child: Column(children: [Expanded(child: stack), const MiniPlayer()])),
              ]),
            )
          : Scaffold(
              body: stack,
              bottomNavigationBar: Column(mainAxisSize: MainAxisSize.min, children: [
                const MiniPlayer(),
                NavigationBar(
                  selectedIndex: _tab,
                  onDestinationSelected: _select,
                  destinations: [
                    for (final d in dest) NavigationDestination(icon: Icon(d.$1), selectedIcon: Icon(d.$2), label: d.$3),
                  ],
                ),
              ]),
            ),
    );
  }
}
