import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart' as mk;
import 'package:media_kit_video/media_kit_video.dart' as mkv;

import '../audio/player.dart';
import '../core/api.dart';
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

class _Upload {
  _Upload(this.name, this.total);
  final String name;
  final int total;
  int sent = 0;
  String? error;
}

class _VaultPageState extends State<VaultPage> with WidgetsBindingObserver {
  final _items = <VaultItem>[];
  int _total = 0;
  bool _loading = false, _done = false;
  String? _err;
  final _pool = _Pool();
  final _keys = <String, GlobalKey>{};
  final _listKey = GlobalKey();
  String? _active;
  bool _scheduled = false;
  final _uploads = <_Upload>[];
  Timer? _poll;

  String get _vt => widget.token;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load(reset: true);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _poll?.cancel();
    _pool.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    // leaving the app locks the space again
    if ((s == AppLifecycleState.paused || s == AppLifecycleState.hidden) && mounted) _lock();
  }

  Future<void> _load({bool reset = false}) async {
    if (_loading || (_done && !reset)) return;
    setState(() => _loading = true);
    try {
      final r = await Api.I.vaultFeed(_vt, offset: reset ? 0 : _items.length);
      if (!mounted) return;
      setState(() {
        if (reset) _items.clear();
        final have = _items.map((e) => e.id).toSet();
        _items.addAll(r.items.where((e) => !have.contains(e.id)));
        _total = r.total;
        _done = _items.length >= r.total;
        _err = null;
      });
      _schedulePick();
      _precache();
      _poll?.cancel();
      if (_items.any((e) => e.status == 'processing')) {
        _poll = Timer(const Duration(seconds: 5), _refreshProcessing);
      }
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

  Future<void> _refreshProcessing() async {
    try {
      final r = await Api.I.vaultFeed(_vt, limit: max(20, _items.length));
      if (!mounted) return;
      setState(() {
        _items
          ..clear()
          ..addAll(r.items);
        _total = r.total;
      });
      _schedulePick();
      if (_items.any((e) => e.status == 'processing')) _poll = Timer(const Duration(seconds: 5), _refreshProcessing);
    } catch (_) {}
  }

  void _precache() {
    for (final it in _items.take(12)) {
      if (it.ready) precacheImage(NetworkImage(Api.I.vaultThumbUrl(_vt, it.id)), context).ignore();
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
    final listBox = _listKey.currentContext?.findRenderObject() as RenderBox?;
    if (listBox == null || !listBox.hasSize) return;
    final view = listBox.localToGlobal(Offset.zero) & listBox.size;
    String? best;
    var bestFrac = 0.55;
    var bestIdx = -1;
    for (var i = 0; i < _items.length; i++) {
      final it = _items[i];
      final box = _keys[it.id]?.currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.attached || !box.hasSize || !it.isVideo || !it.ready) continue;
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
    // the next video in the feed gets opened (paused) so it starts instantly
    String? next;
    for (var i = bestIdx + 1; bestIdx >= 0 && i < _items.length; i++) {
      if (_items[i].isVideo && _items[i].ready) {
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

  String _sig = '';

  /// Close the space and anything opened from it (viewer, settings).
  void _lock() {
    final route = ModalRoute.of(context);
    if (route == null || !route.isActive) return;
    _pool.pauseAll();
    final nav = Navigator.of(context);
    nav.popUntil((r) => r == route);
    nav.pop();
  }

  void _toggleMute() {
    final m = !_pool.muted;
    if (!m) Player.I.pause();
    setState(() => _pool.setMuted(m));
  }

  // ----- upload: 16 MB chunks (Cloudflare refuses requests over 100 MB), resumable
  Future<void> _upload() async {
    final files = await FilePicker.pickFiles(type: FileType.media);
    if (files.isEmpty || !mounted) return;
    final caption = await promptText(context, files.length == 1 ? 'Caption' : 'Caption for ${files.length} posts', 'Optional',
        ok: 'Post');
    if (caption == null) return;
    for (final f in files) {
      final u = _Upload(f.name, await f.length() ?? 0);
      setState(() => _uploads.add(u));
      try {
        await _send(f, u, caption.trim());
        if (mounted) setState(() => _uploads.remove(u));
      } catch (e) {
        if (mounted) setState(() => u.error = '$e');
      }
    }
    _load(reset: true);
  }

  Future<void> _send(PlatformFile f, _Upload u, String caption) async {
    const chunk = 16 << 20;
    final r = Random.secure();
    final id = List.generate(16, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
    var offset = 0, fails = 0;
    while (true) {
      final end = min(offset + chunk, u.total);
      final b = BytesBuilder(copy: false);
      await for (final c in f.xFile.openRead(offset, end)) {
        b.add(c);
      }
      final done = end >= u.total;
      try {
        final got = await Api.I.vaultUploadChunk(_vt, id, offset, b.takeBytes(), done: done, name: f.name, caption: caption);
        fails = 0;
        if (done && got >= offset) return;
        offset = got;
      } on ApiError catch (e) {
        if (e.code == 413 || e.code == 400 || ++fails > 4) rethrow;
        await Future.delayed(Duration(seconds: 2 * fails));
      } on TimeoutException {
        if (++fails > 4) rethrow;
      }
      if (mounted) setState(() => u.sent = offset);
    }
  }

  Future<void> _delete(VaultItem it) async {
    if (!await confirm(context, 'Delete post?', 'It is removed from the server for everyone.', ok: 'Delete')) return;
    try {
      await Api.I.vaultDelete(_vt, it.id);
      if (mounted) setState(() => _items.removeWhere((e) => e.id == it.id));
      _schedulePick();
    } catch (e) {
      if (mounted) toast(context, '$e');
    }
  }

  void _open(VaultItem it) {
    _pool.pauseAll();
    Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => _Viewer(vt: _vt, item: it)))
        .then((_) => mounted ? _schedulePick() : null);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Space', style: TextStyle(fontWeight: FontWeight.w700)),
        actions: [
          IconButton(
              tooltip: _pool.muted ? 'Sound on' : 'Sound off',
              icon: Icon(_pool.muted ? Icons.volume_off_rounded : Icons.volume_up_rounded),
              onPressed: _toggleMute),
          if (widget.owner)
            IconButton(
                tooltip: 'Members and unlock',
                icon: const Icon(Icons.manage_accounts_outlined),
                onPressed: () {
                  _pool.pauseAll();
                  Navigator.of(context).push(MaterialPageRoute(builder: (_) => VaultSettingsPage(vt: _vt)));
                }),
          IconButton(tooltip: 'Lock', icon: const Icon(Icons.lock_outline_rounded), onPressed: _lock),
        ],
      ),
      floatingActionButton: FloatingActionButton(onPressed: _upload, tooltip: 'Post', child: const Icon(Icons.add_rounded)),
      body: Column(children: [
        for (final u in _uploads)
          ListTile(
            dense: true,
            leading: u.error != null
                ? Icon(Icons.error_outline_rounded, color: cs.error)
                : SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(strokeWidth: 2.5, value: u.total > 0 ? u.sent / u.total : null)),
            title: Text(u.name, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(u.error ?? 'Uploading ${fmtBytes(u.sent)} of ${fmtBytes(u.total)}'),
            trailing: u.error != null
                ? IconButton(icon: const Icon(Icons.close_rounded), onPressed: () => setState(() => _uploads.remove(u)))
                : null,
          ),
        Expanded(
          child: _items.isEmpty
              ? (_loading
                  ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
                  : EmptyState(_err ?? 'Nothing here yet.\nTap + to post a video or photo.', icon: Icons.lock_open_rounded))
              : NotificationListener<ScrollNotification>(
                  onNotification: (n) {
                    _schedulePick();
                    if (n.metrics.pixels > n.metrics.maxScrollExtent - 1200) _load();
                    return false;
                  },
                  child: RefreshIndicator(
                    onRefresh: () => _load(reset: true),
                    child: ListView.builder(
                      key: _listKey,
                      padding: const EdgeInsets.only(bottom: 96),
                      // build ahead so thumbnails are decoded before they scroll in
                      cacheExtent: 1500,
                      itemCount: _items.length + 1,
                      itemBuilder: (c, i) {
                        if (i == _items.length) {
                          return Padding(
                            padding: const EdgeInsets.all(24),
                            child: Center(
                                child: _done
                                    ? Text('$_total posts', style: TextStyle(color: cs.outline))
                                    : const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))),
                          );
                        }
                        final it = _items[i];
                        return _PostCard(
                          key: _keys.putIfAbsent(it.id, GlobalKey.new),
                          vt: _vt,
                          item: it,
                          player: _pool.peek(it.id),
                          active: it.id == _active,
                          muted: _pool.muted,
                          onTap: () => _open(it),
                          onMute: _toggleMute,
                          onDelete: it.canDelete ? () => _delete(it) : null,
                        );
                      },
                    ),
                  ),
                ),
        ),
      ]),
    );
  }
}

String _ago(int created) {
  final s = DateTime.now().millisecondsSinceEpoch ~/ 1000 - created;
  if (s < 60) return 'just now';
  if (s < 3600) return '${s ~/ 60} min ago';
  if (s < 86400) return '${s ~/ 3600} h ago';
  if (s < 86400 * 30) return '${s ~/ 86400} d ago';
  final d = DateTime.fromMillisecondsSinceEpoch(created * 1000);
  return '${d.day}.${d.month}.${d.year}';
}

/// One post: caption, the picture or video at its own aspect ratio (space is
/// reserved before anything loads, so the feed never jumps), time.
class _PostCard extends StatelessWidget {
  const _PostCard({
    super.key,
    required this.vt,
    required this.item,
    required this.player,
    required this.active,
    required this.muted,
    required this.onTap,
    required this.onMute,
    this.onDelete,
  });
  final String vt;
  final VaultItem item;
  final (mk.Player, mkv.VideoController)? player;
  final bool active, muted;
  final VoidCallback onTap, onMute;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final w = MediaQuery.sizeOf(context).width;
    final maxH = MediaQuery.sizeOf(context).height * 0.72;
    // tall videos are letterboxed at 72 % of the screen height
    final aspect = max(item.aspect, min(w, 720.0) / maxH);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: Card(
          margin: const EdgeInsets.fromLTRB(8, 6, 8, 6),
          clipBehavior: Clip.antiAlias,
          elevation: 0,
          color: cs.surfaceContainerLow,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 8, 4, 8),
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    if (item.caption.isNotEmpty)
                      Text(item.caption, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                    Text(
                        '${_ago(item.created)}${item.kind == 'video' && item.dur > 0 ? ' · ${fmtDuration(item.dur.round())}' : ''}',
                        style: TextStyle(color: cs.outline, fontSize: 12)),
                  ]),
                ),
                if (onDelete != null)
                  PopupMenuButton<int>(
                    icon: Icon(Icons.more_vert_rounded, color: cs.outline),
                    itemBuilder: (_) => const [PopupMenuItem(value: 1, child: Text('Delete'))],
                    onSelected: (_) => onDelete!(),
                  ),
              ]),
            ),
            if (!item.ready)
              Container(
                height: 160,
                color: cs.surfaceContainerHighest,
                alignment: Alignment.center,
                child: item.status == 'failed'
                    ? Text('Could not process this file${item.error != null ? '\n${item.error}' : ''}',
                        textAlign: TextAlign.center, style: TextStyle(color: cs.error))
                    : const Column(mainAxisSize: MainAxisSize.min, children: [
                        SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2)),
                        SizedBox(height: 8),
                        Text('Processing (only you see this)'),
                      ]),
              )
            else
              GestureDetector(
                onTap: onTap,
                child: AspectRatio(
                  aspectRatio: aspect,
                  child: Container(
                    color: Colors.black,
                    child: Stack(fit: StackFit.expand, children: [
                      Image.network(Api.I.vaultThumbUrl(vt, item.id),
                          fit: BoxFit.contain, gaplessPlayback: true, errorBuilder: (_, _, _) => const SizedBox()),
                      if (item.kind == 'image')
                        Image.network(Api.I.vaultFileUrl(vt, item.id),
                            fit: BoxFit.contain,
                            gaplessPlayback: true,
                            frameBuilder: (_, child, frame, sync) => AnimatedOpacity(
                                opacity: frame == null ? 0 : 1, duration: const Duration(milliseconds: 150), child: child),
                            errorBuilder: (_, _, _) => const SizedBox()),
                      if (item.isVideo && player != null) _InlineVideo(player: player!, active: active),
                      if (item.isVideo)
                        Positioned(
                          right: 8,
                          bottom: 8,
                          child: item.kind == 'gif'
                              ? const _Pill(child: Text('GIF', style: TextStyle(color: Colors.white, fontSize: 11)))
                              : GestureDetector(
                                  onTap: onMute,
                                  child: _Pill(
                                      child: Icon(muted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
                                          color: Colors.white, size: 18))),
                        ),
                    ]),
                  ),
                ),
              ),
          ]),
        ),
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(14)),
        child: child,
      );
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

// ============================================================== full screen
class _Viewer extends StatefulWidget {
  const _Viewer({required this.vt, required this.item});
  final String vt;
  final VaultItem item;
  @override
  State<_Viewer> createState() => _ViewerState();
}

class _ViewerState extends State<_Viewer> {
  mk.Player? _p;
  mkv.VideoController? _c;

  @override
  void initState() {
    super.initState();
    if (widget.item.isVideo) {
      Player.I.pause();
      _p = mk.Player(configuration: const mk.PlayerConfiguration(bufferSize: 32 << 20, title: 'homemusic'));
      _c = mkv.VideoController(_p!);
      _p!.setPlaylistMode(mk.PlaylistMode.single);
      _p!.open(mk.Media(Api.I.vaultFileUrl(widget.vt, widget.item.id)));
    }
  }

  @override
  void dispose() {
    _p?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(backgroundColor: Colors.black, foregroundColor: Colors.white, title: Text(widget.item.caption)),
        body: _c != null
            ? mkv.Video(controller: _c!)
            : InteractiveViewer(
                maxScale: 6,
                child: Center(
                    child: Image.network(Api.I.vaultFileUrl(widget.vt, widget.item.id),
                        fit: BoxFit.contain, gaplessPlayback: true))),
      );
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
