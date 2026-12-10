import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/gestures.dart';
import 'package:media_kit/media_kit.dart' as mk;
import 'package:media_kit_video/media_kit_video.dart' as mkv;

import '../audio/player.dart';
import '../core/api.dart';
import '../core/media_pick.dart';
import '../core/models.dart';
import 'common.dart';

/// Hidden space: videos, gifs and photos shared among accounts the owner picks.
/// Nothing in the app points to it. Members open it by tapping the Home title
/// 3 times and logging in (their own account password or the space password),
/// with the swipe pattern on the Home title, or by typing the password in Search.
/// For everyone else the server answers 404 and /api/me has no vault field.
/// Posts carry no uploader; the server strips metadata from every upload.
class VaultGate {
  /// From /api/me at start. Read at tap time: the Home page is built before /api/me answers.
  static bool member = false;
  static bool _opening = false;

  /// Asks the server again when the start-up check failed or was not back yet.
  static Future<bool> isMember() async {
    if (!member) member = (await Api.I.me()).vault;
    return member;
  }

  /// Tries [secret] ("swipe:UDLR…" or a password). Opens the space and returns
  /// true when it is right; returns false silently otherwise.
  static Future<bool> tryOpen(BuildContext context, String secret) async {
    if (_opening || !await isMember() || !context.mounted) return false;
    _opening = true;
    try {
      final r = await Api.I.vaultUnlock(secret);
      if (r == null || !context.mounted) return false;
      Navigator.of(context, rootNavigator: true)
          .push(MaterialPageRoute(builder: (_) => VaultPage(token: r.token, owner: r.owner)));
      return true;
    } catch (_) {
      return false;
    } finally {
      _opening = false;
    }
  }
}

/// On [child]: 3 quick taps open a login box; directional swipes (U, D, L, R)
/// go to the server as a pattern after a 0.9 s pause. Plain child for non-members.
class SwipeUnlock extends StatefulWidget {
  const SwipeUnlock({super.key, required this.child});
  final Widget child;
  @override
  State<SwipeUnlock> createState() => _SwipeUnlockState();
}

class _SwipeUnlockState extends State<SwipeUnlock> {
  final _seq = <String>[];
  Offset _d = Offset.zero;
  Timer? _t;
  int _taps = 0;
  DateTime _lastTap = DateTime(0);

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  void _tap() {
    final now = DateTime.now();
    _taps = now.difference(_lastTap) < const Duration(milliseconds: 600) ? _taps + 1 : 1;
    _lastTap = now;
    if (_taps >= 3) {
      _taps = 0;
      VaultGate.isMember().then((ok) {
        if (ok && mounted) showDialog(context: context, builder: (_) => const _LoginDialog());
      });
    }
  }

  void _end() {
    final d = _d;
    _d = Offset.zero;
    if (d.distance < 24) return;
    _seq.add(d.dx.abs() > d.dy.abs() ? (d.dx > 0 ? 'R' : 'L') : (d.dy > 0 ? 'D' : 'U'));
    if (_seq.length > 12) _seq.removeAt(0);
    _t?.cancel();
    _t = Timer(const Duration(milliseconds: 900), () {
      final p = _seq.join();
      _seq.clear();
      if (p.length >= 3 && mounted) VaultGate.tryOpen(context, 'swipe:$p');
    });
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: _tap,
          onPanStart: (_) => _d = Offset.zero,
          onPanUpdate: (u) => _d += u.delta,
          onPanEnd: (_) => _end(),
          child: widget.child,
        );
}

/// Password box behind the triple tap. Takes the member's account password or
/// the space password; opens the space when the server accepts it.
class _LoginDialog extends StatefulWidget {
  const _LoginDialog();
  @override
  State<_LoginDialog> createState() => _LoginDialogState();
}

class _LoginDialogState extends State<_LoginDialog> {
  final _c = TextEditingController();
  bool _busy = false;
  String? _err;

  Future<void> _go() async {
    final pw = _c.text;
    if (pw.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _err = null;
    });
    final r = await Api.I.vaultUnlock(pw).then<({String token, bool owner})?>((v) => v, onError: (e) {
      if (mounted) setState(() => _err = '$e');
      return null;
    });
    if (!mounted) return;
    if (r == null) {
      setState(() {
        _busy = false;
        _err ??= 'Wrong password';
      });
      return;
    }
    final nav = Navigator.of(context, rootNavigator: true);
    nav.pop();
    nav.push(MaterialPageRoute(builder: (_) => VaultPage(token: r.token, owner: r.owner)));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Log in'),
        content: TextField(
          controller: _c,
          autofocus: true,
          obscureText: true,
          decoration: InputDecoration(labelText: 'Password', errorText: _err),
          onSubmitted: (_) => _go(),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(
              onPressed: _busy ? null : _go,
              child: _busy
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Text('Log in')),
        ],
      );
}

// ============================================================== players
/// A few players kept open: the visible video plays, the next one is already
/// opened (paused) so its first seconds are buffered when it scrolls in.
class _Pool {
  static const max = 3;
  final _m = <String, (mk.Player, mkv.VideoController)>{};
  bool muted = true;

  (mk.Player, mkv.VideoController)? peek(String id) => _m[id];

  (mk.Player, mkv.VideoController) get(String id, String url, Set<String> keep) {
    final hit = _m.remove(id);
    if (hit != null) return _m[id] = hit; // most recently used last
    while (_m.length >= max) {
      final old = _m.keys.firstWhere((k) => !keep.contains(k), orElse: () => _m.keys.first);
      final (p, _) = _m.remove(old)!;
      p.dispose();
    }
    final p = mk.Player(configuration: const mk.PlayerConfiguration(bufferSize: 24 << 20, title: 'homemusic'));
    final c = mkv.VideoController(p);
    p.setPlaylistMode(mk.PlaylistMode.single);
    p.setVolume(muted ? 0 : 100);
    p.open(mk.Media(url), play: false);
    return _m[id] = (p, c);
  }

  void playOnly(String? id) {
    for (final e in _m.entries) {
      e.key == id ? e.value.$1.play() : e.value.$1.pause();
    }
  }

  void setMuted(bool m) {
    muted = m;
    for (final (p, _) in _m.values) {
      p.setVolume(m ? 0 : 100);
    }
  }

  void pauseAll() => playOnly(null);

  void dispose() {
    for (final (p, _) in _m.values) {
      p.dispose();
    }
    _m.clear();
  }
}

// ============================================================== feed
class VaultPage extends StatefulWidget {
  const VaultPage({super.key, required this.token, required this.owner});
  final String token;
  final bool owner;
  @override
  State<VaultPage> createState() => _VaultPageState();
}

/// Plain scroller: photos and videos edge to edge, newest first, no captions or
/// names. The video most on screen plays (muted until the speaker is tapped).
class _VaultPageState extends State<VaultPage> with WidgetsBindingObserver {
  final _items = <VaultItem>[];
  int _pending = 0, _failed = 0;
  bool _loading = false, _done = false;
  String? _err;
  final _pool = _Pool();
  final _keys = <String, GlobalKey>{};
  final _listKey = GlobalKey();
  String? _active;
  String _sig = '';
  bool _scheduled = false;
  Timer? _poll;

  // upload queue
  int _upTotal = 0, _upDone = 0, _upBytes = 0, _upSent = 0, _upDup = 0;
  final _upErrors = <String>[];
  bool _uploading = false;

  /// The system file picker is open: on phones it puts the app in the background,
  /// which must not lock the space (that closed it before the files came back).
  bool _picking = false;

  /// Full-screen swipe feed (one photo or video per screen) or the scrolling list.
  bool _feed = true;
  final _pc = PageController();
  int _page = 0;
  bool _paused = false;
  DateTime _wheel = DateTime(0);

  String get _vt => widget.token;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _pool.muted = false; // sound on, like TikTok; the speaker button mutes
    Player.I.pause();
    _load(reset: true);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _poll?.cancel();
    _pool.dispose();
    _pc.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    // leaving the app locks the space again (not while an upload runs)
    if ((s == AppLifecycleState.paused || s == AppLifecycleState.hidden) && mounted && !_uploading && !_picking) _lock();
  }

  /// Close the space and anything opened from it (viewer, settings).
  void _lock() {
    final route = ModalRoute.of(context);
    if (route == null || !route.isActive) return;
    _pool.pauseAll();
    final nav = Navigator.of(context);
    nav.popUntil((r) => r == route);
    nav.pop();
  }

  void _take(List<VaultItem> got, {required bool reset}) {
    if (reset) _items.clear();
    final have = _items.map((e) => e.id).toSet();
    _items.addAll(got.where((e) => e.ready && !have.contains(e.id)));
  }

  Future<void> _load({bool reset = false}) async {
    if (_loading || (_done && !reset)) return;
    setState(() => _loading = true);
    try {
      final r = await Api.I.vaultFeed(_vt, offset: reset ? 0 : _items.length + _pending + _failed, limit: 30);
      if (!mounted) return;
      final cur = _page < _items.length ? _items[_page].id : null;
      setState(() {
        if (reset) {
          _pending = r.items.where((e) => e.status == 'processing').length;
          _failed = r.items.where((e) => e.status == 'failed').length;
        }
        _take(r.items, reset: reset);
        _done = r.items.length < 30;
        _err = null;
        // new uploads arrive at the top: stay on the photo or video being watched
        final i = cur == null ? -1 : _items.indexWhere((e) => e.id == cur);
        if (i >= 0 && i != _page) {
          _page = i;
          if (_pc.hasClients) _pc.jumpToPage(i);
        }
      });
      _schedulePick();
      _precache();
      _poll?.cancel();
      if (_pending > 0) _poll = Timer(const Duration(seconds: 5), () => _load(reset: true));
    } on ApiError catch (e) {
      if (!mounted) return;
      if (e.code == 401 || e.code == 404) {
        _lock(); // token expired or membership removed
        return;
      }
      setState(() => _err = '$e');
    } catch (e) {
      if (mounted) setState(() => _err = '$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _precache() {
    for (final it in _items.take(12)) {
      precacheImage(NetworkImage(Api.I.vaultThumbUrl(_vt, it.id)), context).ignore();
    }
  }

  // ----- which video plays: the most visible one (at least 55 % on screen)
  void _schedulePick() {
    if (_scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (mounted) _pick();
    });
  }

  void _pick() {
    if (_feed) return _syncFeed();
    final listBox = _listKey.currentContext?.findRenderObject() as RenderBox?;
    if (listBox == null || !listBox.hasSize) return;
    final view = listBox.localToGlobal(Offset.zero) & listBox.size;
    String? best;
    var bestFrac = 0.55;
    var bestIdx = -1;
    for (var i = 0; i < _items.length; i++) {
      final it = _items[i];
      if (!it.isVideo) continue;
      final box = _keys[it.id]?.currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.attached || !box.hasSize) continue;
      final r = box.localToGlobal(Offset.zero) & box.size;
      final vis = r.intersect(view);
      if (vis.height <= 0) continue;
      final frac = vis.height / min(r.height, view.height);
      if (frac > bestFrac) {
        best = it.id;
        bestFrac = frac;
        bestIdx = i;
      }
    }
    // the next video is opened (paused) so its start is buffered when it scrolls in
    String? next;
    for (var i = bestIdx + 1; bestIdx >= 0 && i < _items.length; i++) {
      if (_items[i].isVideo) {
        next = _items[i].id;
        break;
      }
    }
    final keep = {?best, ?next};
    if (best != null) _pool.get(best, Api.I.vaultFileUrl(_vt, best), keep);
    if (next != null) _pool.get(next, Api.I.vaultFileUrl(_vt, next), keep);
    _pool.playOnly(best);
    final sig = '$best|$next';
    if (sig != _sig) {
      _sig = sig; // rebuild only when the playing / preloaded pair changes
      setState(() => _active = best);
    }
  }

  /// Feed: the current video plays, the next and previous ones are opened (paused).
  void _syncFeed() {
    if (_items.isEmpty) return;
    _page = _page.clamp(0, _items.length - 1);
    final cur = _items[_page];
    final ids = [
      for (final i in [_page, _page + 1, _page - 1])
        if (i >= 0 && i < _items.length && _items[i].isVideo) _items[i].id
    ];
    final keep = ids.toSet();
    for (final id in ids) {
      _pool.get(id, Api.I.vaultFileUrl(_vt, id), keep);
    }
    _pool.playOnly(cur.isVideo && !_paused ? cur.id : null);
    final sig = 'feed|${ids.join(',')}|$_paused';
    if (sig != _sig) {
      _sig = sig;
      setState(() => _active = cur.isVideo ? cur.id : null);
    }
  }

  void _onPage(int i) {
    _page = i;
    _paused = false;
    if (i >= _items.length - 5) _load();
    _syncFeed();
  }

  void _step(int d) {
    if (!_pc.hasClients) return;
    final to = (_page + d).clamp(0, max(0, _items.length - 1)).toInt();
    _pc.animateToPage(to, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
  }

  void _togglePause() {
    setState(() => _paused = !_paused);
    _syncFeed();
  }

  void _setFeed(bool feed, [int? index]) {
    _pool.pauseAll();
    _sig = '';
    setState(() {
      _feed = feed;
      if (index != null) _page = index;
      _paused = false;
    });
    if (feed) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_pc.hasClients) _pc.jumpToPage(_page);
        _syncFeed();
      });
    } else {
      _schedulePick();
    }
  }

  void _toggleMute() {
    final m = !_pool.muted;
    if (!m) Player.I.pause();
    setState(() => _pool.setMuted(m));
  }

  // ----- upload: files or a whole folder, 16 MB chunks (Cloudflare refuses requests
  // over 100 MB), resumable; the server skips files it has already
  Future<void> _pickUpload() async {
    final what = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Photos and videos'),
              onTap: () => Navigator.pop(c, 'files')),
          ListTile(
              leading: const Icon(Icons.folder_outlined),
              title: const Text('Whole folder'),
              subtitle: const Text('Every photo and video in it, subfolders too'),
              onTap: () => Navigator.pop(c, 'folder')),
        ]),
      ),
    );
    if (what == null) return;
    List<PickedMedia>? files;
    _picking = true;
    _pool.pauseAll();
    try {
      if (what == 'folder') {
        files = await pickMediaFolder();
      } else {
        files = [
          for (final f in await FilePicker.pickFiles(type: FileType.media)) PickedMedia(f.xFile, f.name, await f.length() ?? 0)
        ];
      }
    } catch (e) {
      if (mounted) toast(context, '$e');
      return;
    } finally {
      _picking = false;
      if (mounted) _schedulePick();
    }
    if (files == null || !mounted) return;
    if (files.isEmpty) {
      toast(context, 'No photos or videos found');
      return;
    }
    _uploadAll(files);
  }

  Future<void> _uploadAll(List<PickedMedia> files) async {
    setState(() {
      if (!_uploading) {
        _upTotal = _upDone = _upBytes = _upSent = _upDup = 0;
        _upErrors.clear();
      }
      _upTotal += files.length;
      _upBytes += files.fold(0, (a, f) => a + f.size);
    });
    if (_uploading) {
      _queue.addAll(files);
      return;
    }
    _uploading = true;
    _queue.addAll(files);
    var lastReload = DateTime.now();
    while (_queue.isNotEmpty && mounted) {
      final f = _queue.removeAt(0);
      try {
        if (await _send(f)) _upDup++;
      } catch (e) {
        _upErrors.add('${f.name}: $e');
      }
      if (!mounted) break;
      setState(() => _upDone++);
      if (DateTime.now().difference(lastReload).inSeconds > 15) {
        lastReload = DateTime.now();
        _load(reset: true);
      }
    }
    _uploading = false;
    if (!mounted) return;
    setState(() {});
    if (_upErrors.isNotEmpty) toast(context, '${_upErrors.length} files failed: ${_upErrors.first}');
    _load(reset: true);
  }

  final _queue = <PickedMedia>[];

  /// Uploads one file. Returns true when the server had it already.
  Future<bool> _send(PickedMedia f) async {
    const chunk = 16 << 20;
    final r = Random.secure();
    final id = List.generate(16, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
    var offset = 0, fails = 0;
    while (true) {
      final end = min(offset + chunk, f.size);
      final b = BytesBuilder(copy: false);
      await for (final c in f.file.openRead(offset, end)) {
        b.add(c);
      }
      final done = end >= f.size;
      try {
        final res = await Api.I.vaultUploadChunk(_vt, id, offset, b.takeBytes(), done: done, name: f.name);
        fails = 0;
        if (mounted) setState(() => _upSent += end - offset);
        if (done && res.size >= offset) return res.duplicate;
        offset = res.size;
      } on ApiError catch (e) {
        if (e.code == 413 || e.code == 400 || ++fails > 4) rethrow;
        await Future.delayed(Duration(seconds: 2 * fails));
      } on TimeoutException {
        if (++fails > 4) rethrow;
      }
    }
  }

  Future<void> _menu(VaultItem it) async {
    if (!it.canDelete) return;
    final del = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: ListTile(
            leading: const Icon(Icons.delete_outline_rounded),
            title: const Text('Delete'),
            subtitle: const Text('Removes it from the server for everyone'),
            onTap: () => Navigator.pop(c, true)),
      ),
    );
    if (del != true) return;
    try {
      await Api.I.vaultDelete(_vt, it.id);
      if (mounted) setState(() => _items.removeWhere((e) => e.id == it.id));
      _schedulePick();
    } catch (e) {
      if (mounted) toast(context, '$e');
    }
  }

  void _open(int index) => _setFeed(true, index);

  Widget _status(ColorScheme cs) {
    final lines = <String>[
      if (_uploading)
        'Uploading ${_upDone + 1} of $_upTotal · ${_upBytes > 0 ? (100 * _upSent / _upBytes).clamp(0, 100).round() : 0} %'
      else if (_upTotal > 0 && (_upDup > 0 || _upErrors.isNotEmpty))
        'Uploaded ${_upTotal - _upErrors.length - _upDup}${_upDup > 0 ? ', $_upDup were here already' : ''}'
            '${_upErrors.isNotEmpty ? ', ${_upErrors.length} failed' : ''}',
      if (_pending > 0) 'Preparing $_pending for smooth playback…',
      if (_failed > 0) '$_failed could not be read',
    ];
    if (lines.isEmpty) return const SizedBox();
    return Material(
      color: cs.surfaceContainerHigh,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final l in lines) Text(l, style: const TextStyle(fontSize: 13)),
          if (_uploading)
            Padding(
                padding: const EdgeInsets.only(top: 6),
                child: LinearProgressIndicator(value: _upBytes > 0 ? (_upSent / _upBytes).clamp(0.0, 1.0) : null)),
        ]),
      ),
    );
  }

  Widget _empty() => _loading
      ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
      : Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Text(_err ?? 'Nothing here yet.\nTap the photo button to upload photos, videos or a folder.',
                textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70)),
          ),
        );

  /// TikTok-style: one photo or video per screen, swipe up for the next. Mouse wheel,
  /// mouse drag and the arrow keys work too (Linux, web).
  Widget _feedView() => Focus(
        autofocus: true,
        onKeyEvent: (_, e) {
          if (e is! KeyDownEvent) return KeyEventResult.ignored;
          final k = e.logicalKey;
          if (k == LogicalKeyboardKey.arrowDown || k == LogicalKeyboardKey.keyJ || k == LogicalKeyboardKey.pageDown) {
            _step(1);
          } else if (k == LogicalKeyboardKey.arrowUp || k == LogicalKeyboardKey.keyK || k == LogicalKeyboardKey.pageUp) {
            _step(-1);
          } else if (k == LogicalKeyboardKey.space) {
            _togglePause();
          } else if (k == LogicalKeyboardKey.keyM) {
            _toggleMute();
          } else {
            return KeyEventResult.ignored;
          }
          return KeyEventResult.handled;
        },
        child: Listener(
          onPointerSignal: (e) {
            if (e is! PointerScrollEvent || e.scrollDelta.dy.abs() < 4) return;
            final now = DateTime.now();
            if (now.difference(_wheel).inMilliseconds < 350) return; // one page per wheel flick
            _wheel = now;
            _step(e.scrollDelta.dy > 0 ? 1 : -1);
          },
          child: PageView.builder(
            controller: _pc,
            scrollDirection: Axis.vertical,
            onPageChanged: _onPage,
            itemCount: _items.length,
            itemBuilder: (c, i) {
              final it = _items[i];
              return _FeedPage(
                vt: _vt,
                item: it,
                player: _pool.peek(it.id),
                active: it.id == _active,
                paused: _paused && i == _page,
                muted: _pool.muted,
                index: i,
                total: _done ? _items.length : null,
                onTap: it.isVideo ? _togglePause : null,
                onMute: _toggleMute,
                onDelete: it.canDelete ? () => _menu(it) : null,
              );
            },
          ),
        ),
      );

  Widget _listView() => NotificationListener<ScrollNotification>(
        onNotification: (n) {
          _schedulePick();
          if (n.metrics.pixels > n.metrics.maxScrollExtent - 2000) _load();
          return false;
        },
        child: RefreshIndicator(
          onRefresh: () => _load(reset: true),
          child: ListView.builder(
            key: _listKey,
            // build ahead so pictures are decoded before they scroll in
            // ignore: deprecated_member_use
            cacheExtent: 2000,
            itemCount: _items.length + (_done ? 0 : 1),
            itemBuilder: (c, i) {
              if (i == _items.length) {
                return const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))),
                );
              }
              final it = _items[i];
              return _MediaTile(
                key: _keys.putIfAbsent(it.id, GlobalKey.new),
                vt: _vt,
                item: it,
                player: _pool.peek(it.id),
                active: it.id == _active,
                muted: _pool.muted,
                onTap: () => _open(i),
                onLongPress: () => _menu(it),
                onMute: _toggleMute,
              );
            },
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: const Text('Space', style: TextStyle(fontWeight: FontWeight.w700)),
        actions: [
          IconButton(
              tooltip: _feed ? 'List' : 'Full screen',
              icon: Icon(_feed ? Icons.view_agenda_outlined : Icons.fullscreen_rounded),
              onPressed: () => _setFeed(!_feed)),
          IconButton(tooltip: 'Upload', icon: const Icon(Icons.add_photo_alternate_outlined), onPressed: _pickUpload),
          if (widget.owner)
            IconButton(
                tooltip: 'Members and unlock',
                icon: const Icon(Icons.manage_accounts_outlined),
                onPressed: () {
                  _pool.pauseAll();
                  Navigator.of(context)
                      .push(MaterialPageRoute(builder: (_) => VaultSettingsPage(vt: _vt)))
                      .then((_) => mounted ? _schedulePick() : null);
                }),
          IconButton(tooltip: 'Lock', icon: const Icon(Icons.lock_outline_rounded), onPressed: _lock),
        ],
      ),
      body: ScrollConfiguration(
        // drag with the mouse too (Flutter desktop and web only scroll with the wheel by default)
        behavior: ScrollConfiguration.of(context).copyWith(dragDevices: PointerDeviceKind.values.toSet()),
        child: Column(children: [
          _status(cs),
          Expanded(child: _items.isEmpty ? _empty() : (_feed ? _feedView() : _listView())),
        ]),
      ),
    );
  }
}

/// One screen of the feed: the photo or video fitted to the screen, buttons on the right.
class _FeedPage extends StatelessWidget {
  const _FeedPage({
    required this.vt,
    required this.item,
    required this.player,
    required this.active,
    required this.paused,
    required this.muted,
    required this.index,
    required this.total,
    required this.onTap,
    required this.onMute,
    required this.onDelete,
  });
  final String vt;
  final VaultItem item;
  final (mk.Player, mkv.VideoController)? player;
  final bool active, paused, muted;
  final int index;
  final int? total;
  final VoidCallback? onTap, onDelete;
  final VoidCallback onMute;

  Widget _button(IconData icon, String tip, VoidCallback onPressed) => Padding(
        padding: const EdgeInsets.only(top: 14),
        child: Material(
          color: Colors.black38,
          shape: const CircleBorder(),
          child: IconButton(tooltip: tip, icon: Icon(icon, color: Colors.white, size: 26), onPressed: onPressed),
        ),
      );

  @override
  Widget build(BuildContext context) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Stack(fit: StackFit.expand, children: [
          Image.network(Api.I.vaultThumbUrl(vt, item.id),
              fit: BoxFit.contain, gaplessPlayback: true, errorBuilder: (_, _, _) => const SizedBox()),
          // no zoom here: a pan gesture on the photo would stop the swipe to the next one
          if (item.kind == 'image')
            Image.network(Api.I.vaultFileUrl(vt, item.id),
                fit: BoxFit.contain,
                gaplessPlayback: true,
                frameBuilder: (_, child, frame, sync) =>
                    AnimatedOpacity(opacity: frame == null ? 0 : 1, duration: const Duration(milliseconds: 150), child: child),
                errorBuilder: (_, _, _) => const SizedBox()),
          if (item.isVideo && player != null) _InlineVideo(player: player!, active: active),
          if (paused)
            const Center(child: Icon(Icons.play_arrow_rounded, color: Colors.white70, size: 96)),
          Positioned(
            right: 12,
            bottom: 32,
            child: Column(children: [
              if (item.kind == 'video')
                _button(muted ? Icons.volume_off_rounded : Icons.volume_up_rounded, muted ? 'Sound on' : 'Sound off', onMute),
              if (onDelete != null) _button(Icons.more_horiz_rounded, 'More', onDelete!),
            ]),
          ),
          Positioned(
            left: 14,
            bottom: 14,
            child: Text(total == null ? '${index + 1}' : '${index + 1} / $total',
                style: const TextStyle(color: Colors.white60, fontSize: 12)),
          ),
        ]),
      );
}

/// One photo or video at its own aspect ratio (space reserved before it loads, so
/// the list never jumps), at most 85 % of the screen height, 2 px apart.
class _MediaTile extends StatelessWidget {
  const _MediaTile({
    super.key,
    required this.vt,
    required this.item,
    required this.player,
    required this.active,
    required this.muted,
    required this.onTap,
    required this.onLongPress,
    required this.onMute,
  });
  final String vt;
  final VaultItem item;
  final (mk.Player, mkv.VideoController)? player;
  final bool active, muted;
  final VoidCallback onTap, onLongPress, onMute;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final w = min(size.width, 900.0);
    final aspect = max(item.aspect, w / (size.height * 0.85));
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Center(
        child: SizedBox(
          width: w,
          child: GestureDetector(
            onTap: onTap,
            onLongPress: onLongPress,
            child: AspectRatio(
              aspectRatio: aspect,
              child: Stack(fit: StackFit.expand, children: [
                Image.network(Api.I.vaultThumbUrl(vt, item.id),
                    fit: BoxFit.contain, gaplessPlayback: true, errorBuilder: (_, _, _) => const SizedBox()),
                if (item.kind == 'image')
                  Image.network(Api.I.vaultFileUrl(vt, item.id),
                      fit: BoxFit.contain,
                      gaplessPlayback: true,
                      frameBuilder: (_, child, frame, sync) =>
                          AnimatedOpacity(opacity: frame == null ? 0 : 1, duration: const Duration(milliseconds: 150), child: child),
                      errorBuilder: (_, _, _) => const SizedBox()),
                if (item.isVideo && player != null) _InlineVideo(player: player!, active: active),
                if (item.kind == 'video')
                  Positioned(
                    right: 8,
                    bottom: 8,
                    child: GestureDetector(
                      onTap: onMute,
                      child: Container(
                        padding: const EdgeInsets.all(6),
                        decoration: const BoxDecoration(color: Colors.black45, shape: BoxShape.circle),
                        child: Icon(muted ? Icons.volume_off_rounded : Icons.volume_up_rounded, color: Colors.white, size: 18),
                      ),
                    ),
                  ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// The video over its thumbnail; the thumbnail stays until the first frame is drawn.
class _InlineVideo extends StatefulWidget {
  const _InlineVideo({required this.player, required this.active});
  final (mk.Player, mkv.VideoController) player;
  final bool active;
  @override
  State<_InlineVideo> createState() => _InlineVideoState();
}

class _InlineVideoState extends State<_InlineVideo> {
  bool _shown = false;

  @override
  void initState() {
    super.initState();
    _wait();
  }

  @override
  void didUpdateWidget(_InlineVideo old) {
    super.didUpdateWidget(old);
    if (old.player.$2 != widget.player.$2) {
      _shown = false;
      _wait();
    }
  }

  void _wait() {
    final c = widget.player.$2;
    c.waitUntilFirstFrameRendered.then((_) {
      if (mounted && widget.player.$2 == c) setState(() => _shown = true);
    });
  }

  @override
  Widget build(BuildContext context) {
    final (p, c) = widget.player;
    return AnimatedOpacity(
      opacity: _shown ? 1 : 0,
      duration: const Duration(milliseconds: 180),
      child: Stack(fit: StackFit.expand, children: [
        mkv.Video(
          controller: c,
          controls: mkv.NoVideoControls,
          fill: Colors.transparent,
          wakelock: widget.active,
          pauseUponEnteringBackgroundMode: true,
        ),
        if (widget.active)
          Align(
            alignment: Alignment.bottomCenter,
            child: StreamBuilder<Duration>(
              stream: p.stream.position,
              builder: (_, s) {
                final d = p.state.duration.inMilliseconds;
                final v = d > 0 ? (s.data ?? Duration.zero).inMilliseconds / d : 0.0;
                return LinearProgressIndicator(
                    value: v.clamp(0.0, 1.0), minHeight: 2, backgroundColor: Colors.transparent, color: Colors.white70);
              },
            ),
          ),
      ]),
    );
  }
}

// ============================================================== settings (owner)
class VaultSettingsPage extends StatefulWidget {
  const VaultSettingsPage({super.key, required this.vt});
  final String vt;
  @override
  State<VaultSettingsPage> createState() => _VaultSettingsPageState();
}

class _VaultSettingsPageState extends State<VaultSettingsPage> {
  Map? _s;
  String? _err;
  final _members = <String>{};
  String _gesture = '';
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final s = await Api.I.vaultSettings(widget.vt);
      if (!mounted) return;
      setState(() {
        _s = s;
        _members
          ..clear()
          ..addAll([for (final m in s['members'] as List? ?? []) '$m']);
        _gesture = '${s['gesture'] ?? ''}';
      });
    } catch (e) {
      if (mounted) setState(() => _err = '$e');
    }
  }

  Future<void> _save(Map<String, dynamic> body, String done) async {
    setState(() => _busy = true);
    try {
      final s = await Api.I.vaultSaveSettings(widget.vt, body);
      if (!mounted) return;
      setState(() => _s = s);
      toast(context, done);
    } catch (e) {
      if (mounted) toast(context, '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _setPassword() async {
    final pw = await promptText(context, 'Password', 'At least 4 characters', ok: 'Set');
    if (pw == null || pw.trim().isEmpty) return;
    await _save({'password': pw.trim()}, 'Password set');
  }

  Future<void> _recordGesture() async {
    final g = await showDialog<String>(context: context, builder: (_) => const _GestureRecorder());
    if (g != null) {
      await _save({'gesture': g}, 'Swipe pattern saved');
      if (mounted) setState(() => _gesture = g);
    }
  }

  static String arrows(String g) =>
      g.split('').map((c) => const {'U': '↑', 'D': '↓', 'L': '←', 'R': '→'}[c] ?? c).join(' ');

  @override
  Widget build(BuildContext context) {
    final s = _s;
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Members and unlock')),
      body: s == null
          ? (_err != null ? EmptyState(_err!) : const Center(child: CircularProgressIndicator(strokeWidth: 2)))
          : ListView(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Text(
                    'Only members can open this space; for everyone else it does not exist in the app or on the server. '
                    'Members tap the Home title 3 times and log in with their own account password (or the space '
                    'password below). The swipe pattern on the Home title and the password typed in Search also work. '
                    'Posts show no names.',
                    style: TextStyle(color: cs.outline)),
              ),
              ListTile(
                leading: const Icon(Icons.swipe_rounded),
                title: const Text('Swipe pattern'),
                subtitle: Text(_gesture.isEmpty ? 'Not set' : arrows(_gesture)),
                trailing: const Icon(Icons.edit_outlined),
                onTap: _busy ? null : _recordGesture,
              ),
              ListTile(
                leading: const Icon(Icons.password_rounded),
                title: const Text('Password'),
                subtitle: Text(s['hasPassword'] == true ? 'Set' : 'Not set'),
                trailing: s['hasPassword'] == true
                    ? IconButton(
                        tooltip: 'Remove password',
                        icon: const Icon(Icons.delete_outline_rounded),
                        onPressed: _busy ? null : () => _save({'clearPassword': true}, 'Password removed'))
                    : const Icon(Icons.edit_outlined),
                onTap: _busy ? null : _setPassword,
              ),
              const SectionTitle('Members'),
              for (final u in [for (final x in s['users'] as List? ?? []) '$x'])
                CheckboxListTile(
                  title: Text(u),
                  value: _members.contains(u),
                  onChanged: _busy
                      ? null
                      : (v) {
                          setState(() => v == true ? _members.add(u) : _members.remove(u));
                          _save({'members': _members.toList()}, v == true ? '$u can open the space' : '$u removed');
                        },
                ),
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text('You (the owner) are always a member.', style: TextStyle(color: cs.outline)),
              ),
            ]),
    );
  }
}

class _GestureRecorder extends StatefulWidget {
  const _GestureRecorder();
  @override
  State<_GestureRecorder> createState() => _GestureRecorderState();
}

class _GestureRecorderState extends State<_GestureRecorder> {
  final _seq = <String>[];
  Offset _d = Offset.zero;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return AlertDialog(
      title: const Text('New swipe pattern'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        const Text('Swipe 3 to 12 times in the box (up, down, left, right).'),
        const SizedBox(height: 12),
        GestureDetector(
          onPanStart: (_) => _d = Offset.zero,
          onPanUpdate: (u) => _d += u.delta,
          onPanEnd: (_) {
            if (_d.distance < 24 || _seq.length >= 12) return;
            setState(() => _seq.add(_d.dx.abs() > _d.dy.abs() ? (_d.dx > 0 ? 'R' : 'L') : (_d.dy > 0 ? 'D' : 'U')));
          },
          child: Container(
            width: 240,
            height: 240,
            decoration: BoxDecoration(color: cs.surfaceContainerHighest, borderRadius: BorderRadius.circular(16)),
            alignment: Alignment.center,
            child: Text(_seq.isEmpty ? 'Swipe here' : _VaultSettingsPageState.arrows(_seq.join()),
                textAlign: TextAlign.center, style: const TextStyle(fontSize: 28)),
          ),
        ),
      ]),
      actions: [
        TextButton(onPressed: () => setState(_seq.clear), child: const Text('Clear')),
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
            onPressed: _seq.length >= 3 ? () => Navigator.pop(context, _seq.join()) : null, child: const Text('Save')),
      ],
    );
  }
}
