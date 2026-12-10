import 'dart:async';

import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';

import '../audio/player.dart';
import '../core/connect.dart';
import '../core/lyrics.dart';
import '../core/models.dart';
import '../core/store.dart';
import 'common.dart';
import 'detail.dart';

// ============================================================== mini player
class MiniPlayer extends StatelessWidget {
  const MiniPlayer({super.key});
  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Player.I,
        builder: (context, _) {
          final p = Player.I;
          final s = p.current;
          if (s == null) return const SizedBox.shrink();
          final cs = Theme.of(context).colorScheme;
          return Material(
            color: cs.surfaceContainer,
            child: InkWell(
              onTap: () => openNowPlaying(context),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                StreamBuilder<Duration>(
                  stream: p.positionStream,
                  builder: (_, snap) {
                    final d = p.duration.inMilliseconds;
                    final v = d > 0 ? (snap.data?.inMilliseconds ?? 0) / d : 0.0;
                    return LinearProgressIndicator(value: v.clamp(0.0, 1.0), minHeight: 2, backgroundColor: Colors.transparent);
                  },
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 6, 4, 6),
                  child: Row(children: [
                    Hero(tag: 'cover', child: Cover(s.coverArt, size: 44)),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(s.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
                        Text(s.artist, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: cs.outline, fontSize: 13)),
                      ]),
                    ),
                    const _DevicesButton(),
                    IconButton(
                      icon: p.loading
                          ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
                          : Icon(p.playing ? Icons.pause_rounded : Icons.play_arrow_rounded, size: 30),
                      onPressed: p.toggle,
                    ),
                    IconButton(icon: const Icon(Icons.skip_next_rounded), onPressed: p.next),
                  ]),
                ),
              ]),
            ),
          );
        },
      );
}

void openNowPlaying(BuildContext context) {
  Navigator.of(context, rootNavigator: true).push(PageRouteBuilder(
    opaque: true,
    transitionDuration: const Duration(milliseconds: 280),
    pageBuilder: (_, _, _) => const NowPlayingPage(),
    transitionsBuilder: (_, a, _, child) => SlideTransition(
      position: Tween(begin: const Offset(0, 1), end: Offset.zero).animate(CurvedAnimation(parent: a, curve: Curves.easeOutCubic)),
      child: child,
    ),
  ));
}

// ============================================================== full player
class NowPlayingPage extends StatefulWidget {
  const NowPlayingPage({super.key});
  @override
  State<NowPlayingPage> createState() => _NowPlayingPageState();
}

class _NowPlayingPageState extends State<NowPlayingPage> {
  int _view = 0; // 0 cover, 1 lyrics, 2 queue

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: Player.I,
      builder: (context, _) {
        final p = Player.I;
        final s = p.current;
        if (s == null) {
          return Scaffold(appBar: AppBar(), body: const EmptyState('Nothing playing', icon: Icons.music_off_rounded));
        }
        final wide = MediaQuery.sizeOf(context).width > 800;
        final controls = _Controls(song: s);
        Widget main = switch (_view) {
          1 => LyricsView(song: s),
          2 => const QueueView(),
          _ => Center(
              child: LayoutBuilder(builder: (c, box) {
                final size = (box.maxWidth < box.maxHeight ? box.maxWidth : box.maxHeight) - 16;
                return GestureDetector(
                  onHorizontalDragEnd: (d) {
                    if ((d.primaryVelocity ?? 0) < -300) p.next();
                    if ((d.primaryVelocity ?? 0) > 300) p.prev();
                  },
                  child: Hero(tag: 'cover', child: Cover(s.coverArt, size: size.clamp(120, 520), radius: 12)),
                );
              }),
            ),
        };
        return Scaffold(
          appBar: AppBar(
            leading: IconButton(icon: const Icon(Icons.keyboard_arrow_down_rounded), onPressed: () => Navigator.pop(context)),
            title: Text(s.album, style: TextStyle(fontSize: 14, color: cs.outline)),
            centerTitle: true,
            actions: [
              IconButton(icon: const Icon(Icons.more_vert_rounded), onPressed: () => _more(context, s)),
            ],
          ),
          body: SafeArea(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: wide
                  ? Row(children: [
                      Expanded(child: main),
                      const SizedBox(width: 32),
                      SizedBox(width: 420, child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [controls, _bottomBar()])),
                    ])
                  : Column(children: [
                      Expanded(child: main),
                      const SizedBox(height: 16),
                      controls,
                      _bottomBar(),
                      const SizedBox(height: 8),
                    ]),
            ),
          ),
        );
      },
    );
  }

  Widget _bottomBar() => Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        const _DevicesButton(),
        IconButton(
          tooltip: 'Lyrics',
          isSelected: _view == 1,
          icon: const Icon(Icons.lyrics_outlined),
          selectedIcon: const Icon(Icons.lyrics_rounded),
          onPressed: () => setState(() => _view = _view == 1 ? 0 : 1),
        ),
        _SleepButton(),
        IconButton(
          tooltip: 'Up next',
          isSelected: _view == 2,
          icon: const Icon(Icons.queue_music_rounded),
          onPressed: () => setState(() => _view = _view == 2 ? 0 : 2),
        ),
      ]);

  void _more(BuildContext context, Song s) {
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (isAndroid)
            ListTile(
              leading: const Icon(Icons.equalizer_rounded),
              title: const Text('Equalizer'),
              onTap: () {
                Navigator.pop(c);
                showModalBottomSheet(context: context, showDragHandle: true, builder: (_) => const EqualizerSheet());
              },
            ),
          ListTile(
            leading: const Icon(Icons.radio_rounded),
            title: const Text('Start radio from this song'),
            onTap: () {
              Navigator.pop(c);
              Player.I.startRadio(s);
            },
          ),
          ListTile(
            leading: const Icon(Icons.playlist_add_rounded),
            title: const Text('Add to playlist'),
            onTap: () {
              Navigator.pop(c);
              addToPlaylistDialog(context, [s]);
            },
          ),
          ListTile(
            leading: const Icon(Icons.link_rounded),
            title: const Text('Share link'),
            onTap: () {
              Navigator.pop(c);
              shareLink(context, s.id, '${s.title} – ${s.artist}');
            },
          ),
          if (s.albumId != null)
            ListTile(
              leading: const Icon(Icons.album_outlined),
              title: const Text('Go to album'),
              onTap: () {
                Navigator.pop(c);
                Navigator.pop(context);
                Navigator.of(context).push(MaterialPageRoute(builder: (_) => AlbumPage(s.albumId!)));
              },
            ),
          ListTile(
            leading: const Icon(Icons.stop_rounded),
            title: const Text('Stop and clear queue'),
            onTap: () {
              Navigator.pop(c);
              Navigator.pop(context);
              Player.I.stop();
            },
          ),
        ]),
      ),
    );
  }
}

class _Controls extends StatelessWidget {
  const _Controls({required this.song});
  final Song song;
  @override
  Widget build(BuildContext context) {
    final p = Player.I;
    final cs = Theme.of(context).colorScheme;
    return Column(children: [
      Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(song.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
            GestureDetector(
              onTap: song.artistId == null
                  ? null
                  : () {
                      Navigator.pop(context);
                      Navigator.of(context).push(MaterialPageRoute(builder: (_) => ArtistPage(song.artistId!)));
                    },
              child: Text(song.artist, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: cs.outline, fontSize: 16)),
            ),
          ]),
        ),
        IconButton(
          icon: Icon(song.starred ? Icons.favorite_rounded : Icons.favorite_border_rounded, color: song.starred ? cs.primary : null),
          onPressed: () => p.toggleStar(song),
        ),
      ]),
      const SizedBox(height: 8),
      const _SeekBar(),
      Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        IconButton(
          isSelected: p.shuffle,
          icon: const Icon(Icons.shuffle_rounded),
          color: p.shuffle ? cs.primary : null,
          onPressed: p.toggleShuffle,
        ),
        IconButton(iconSize: 38, icon: const Icon(Icons.skip_previous_rounded), onPressed: p.prev),
        FilledButton(
          style: FilledButton.styleFrom(shape: const CircleBorder(), padding: const EdgeInsets.all(18)),
          onPressed: p.toggle,
          child: p.loading
              ? const SizedBox(width: 34, height: 34, child: CircularProgressIndicator(strokeWidth: 2.5))
              : Icon(p.playing ? Icons.pause_rounded : Icons.play_arrow_rounded, size: 34),
        ),
        IconButton(iconSize: 38, icon: const Icon(Icons.skip_next_rounded), onPressed: p.next),
        IconButton(
          icon: Icon(p.repeat == 2 ? Icons.repeat_one_rounded : Icons.repeat_rounded),
          color: p.repeat > 0 ? cs.primary : null,
          onPressed: p.cycleRepeat,
        ),
      ]),
    ]);
  }
}

class _SeekBar extends StatefulWidget {
  const _SeekBar();
  @override
  State<_SeekBar> createState() => _SeekBarState();
}

class _SeekBarState extends State<_SeekBar> {
  double? _drag;
  @override
  Widget build(BuildContext context) => StreamBuilder<Duration>(
        stream: Player.I.positionStream,
        builder: (context, snap) {
          final d = Player.I.duration.inMilliseconds.toDouble();
          final pos = (_drag ?? (snap.data?.inMilliseconds ?? 0).toDouble()).clamp(0.0, d > 0 ? d : 1.0);
          final style = TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.outline);
          return Column(children: [
            SliderTheme(
              data: SliderTheme.of(context).copyWith(
                  trackHeight: 3, thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6), overlayShape: SliderComponentShape.noOverlay),
              child: Slider(
                value: pos,
                max: d > 0 ? d : 1,
                onChanged: (v) => setState(() => _drag = v),
                onChangeEnd: (v) {
                  Player.I.seek(Duration(milliseconds: v.round()));
                  setState(() => _drag = null);
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                Text(fmtDuration(pos ~/ 1000), style: style),
                Text(fmtDuration(d ~/ 1000), style: style),
              ]),
            ),
          ]);
        },
      );
}

// ============================================================== sleep timer
class _SleepButton extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final p = Player.I;
    final active = p.sleepAt != null || p.sleepAfterSong;
    return IconButton(
      tooltip: 'Sleep timer',
      icon: Icon(active ? Icons.bedtime_rounded : Icons.bedtime_outlined),
      color: active ? Theme.of(context).colorScheme.primary : null,
      onPressed: () => showModalBottomSheet(
        context: context,
        showDragHandle: true,
        builder: (c) {
          void set(Duration? d) {
            p.sleepIn(d);
            Navigator.pop(c);
          }

          return SafeArea(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                    p.sleepAt != null
                        ? 'Stops at ${TimeOfDay.fromDateTime(p.sleepAt!).format(context)}'
                        : (p.sleepAfterSong ? 'Stops after this song' : 'Sleep timer'),
                    style: Theme.of(context).textTheme.titleMedium),
              ),
              for (final m in [10, 20, 30, 45, 60, 90])
                ListTile(title: Text('$m minutes'), onTap: () => set(Duration(minutes: m))),
              ListTile(
                  title: const Text('End of this song'),
                  onTap: () {
                    p.sleepAfterThisSong();
                    Navigator.pop(c);
                  }),
              if (active) ListTile(title: const Text('Turn off'), onTap: () => set(null)),
            ]),
          );
        },
      ),
    );
  }
}

// ============================================================== queue
class QueueView extends StatelessWidget {
  const QueueView({super.key});
  @override
  Widget build(BuildContext context) {
    final p = Player.I;
    final cs = Theme.of(context).colorScheme;
    return ReorderableListView.builder(
      buildDefaultDragHandles: false,
      itemCount: p.queue.length,
      onReorder: (a, b) => p.move(a, b > a ? b - 1 : b),
      header: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Text('Up next · ${p.queue.length - p.index - 1} songs', style: TextStyle(color: cs.outline)),
      ),
      itemBuilder: (c, i) {
        final s = p.queue[i];
        final cur = i == p.index;
        return Dismissible(
          key: ValueKey('${s.id}-$i'),
          direction: cur ? DismissDirection.none : DismissDirection.endToStart,
          onDismissed: (_) => p.removeAt(i),
          background: Container(
              color: cs.errorContainer, alignment: Alignment.centerRight, padding: const EdgeInsets.only(right: 16), child: const Icon(Icons.delete_outline)),
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Opacity(opacity: i < p.index ? 0.4 : 1, child: Cover(s.coverArt, size: 40)),
            title: Text(s.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: cur ? cs.primary : (i < p.index ? cs.outline : null), fontWeight: cur ? FontWeight.w600 : null)),
            subtitle: Text(s.artist, maxLines: 1, overflow: TextOverflow.ellipsis),
            onTap: () => p.jump(i),
            trailing: ReorderableDragStartListener(index: i, child: const Icon(Icons.drag_handle_rounded)),
          ),
        );
      },
    );
  }
}

// ============================================================== lyrics
class LyricsView extends StatefulWidget {
  const LyricsView({super.key, required this.song});
  final Song song;
  @override
  State<LyricsView> createState() => _LyricsViewState();
}

class _LyricsViewState extends State<LyricsView> {
  Future<Lyrics?>? _f;
  String? _id;
  final _scroll = ScrollController();
  final _keys = <int, GlobalKey>{};
  int _cur = -1;

  @override
  Widget build(BuildContext context) {
    if (_id != widget.song.id) {
      _id = widget.song.id;
      _f = LyricsService.get(widget.song);
      _cur = -1;
      _keys.clear();
    }
    final cs = Theme.of(context).colorScheme;
    return FutureBuilder<Lyrics?>(
      future: _f,
      builder: (c, snap) {
        if (snap.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator(strokeWidth: 2));
        final l = snap.data;
        if (l == null) return const EmptyState('No lyrics found', icon: Icons.lyrics_outlined);
        if (l.synced.isEmpty) {
          return SingleChildScrollView(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Text(l.plain, style: const TextStyle(fontSize: 18, height: 1.6)),
          );
        }
        return StreamBuilder<Duration>(
          stream: Player.I.positionStream,
          builder: (c, ps) {
            final pos = (ps.data ?? Duration.zero) + const Duration(milliseconds: 300);
            var cur = -1;
            for (var i = 0; i < l.synced.length; i++) {
              if (l.synced[i].t <= pos) cur = i;
            }
            if (cur != _cur) {
              _cur = cur;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                final ctx = _keys[cur]?.currentContext;
                if (ctx != null) Scrollable.ensureVisible(ctx, alignment: 0.4, duration: const Duration(milliseconds: 300));
              });
            }
            return ListView.builder(
              controller: _scroll,
              padding: const EdgeInsets.symmetric(vertical: 120),
              itemCount: l.synced.length,
              itemBuilder: (_, i) {
                final line = l.synced[i];
                return InkWell(
                  key: _keys.putIfAbsent(i, GlobalKey.new),
                  onTap: () => Player.I.seek(line.t),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: AnimatedDefaultTextStyle(
                      duration: const Duration(milliseconds: 200),
                      style: TextStyle(
                        fontSize: 22,
                        height: 1.3,
                        fontWeight: FontWeight.w700,
                        color: i == cur ? cs.onSurface : cs.outline.withValues(alpha: i < cur ? 0.5 : 0.8),
                      ),
                      child: Text(line.text.isEmpty ? '♪' : line.text),
                    ),
                  ),
                );
              },
            );
          },
        );
      },
    );
  }
}

// ============================================================== equalizer
class EqualizerSheet extends StatefulWidget {
  const EqualizerSheet({super.key});
  @override
  State<EqualizerSheet> createState() => _EqualizerSheetState();
}

class _EqualizerSheetState extends State<EqualizerSheet> {
  AndroidEqualizerParameters? _p;
  List<double> _g = [];

  static const presets = {
    'Flat': [0.0, 0.0, 0.0, 0.0, 0.0],
    'Bass boost': [6.0, 4.0, 0.0, 0.0, 0.0],
    'Treble': [0.0, 0.0, 0.0, 3.0, 6.0],
    'Vocal': [-2.0, 0.0, 4.0, 2.0, -1.0],
    'Rock': [4.0, 2.0, -1.0, 2.0, 4.0],
  };

  @override
  void initState() {
    super.initState();
    if (Player.I.current == null) return;
    Player.I.eq!.parameters.timeout(const Duration(seconds: 3)).then((p) {
      if (!mounted) return;
      setState(() {
        _p = p;
        _g = [for (final b in p.bands) b.gain];
      });
    }, onError: (_) {});
  }

  Future<void> _set(int i, double v) async {
    setState(() => _g[i] = v);
    await _p!.bands[i].setGain(v);
    Store.I.eqGains = _g;
  }

  Future<void> _preset(List<double> vals) async {
    for (var i = 0; i < _g.length; i++) {
      final v = i < vals.length ? vals[(i * vals.length / _g.length).floor()] : 0.0;
      await _set(i, v.clamp(_p!.minDecibels, _p!.maxDecibels));
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_p == null) {
      return const Padding(padding: EdgeInsets.all(32), child: Text('Start playing a song first, then open the equalizer.'));
    }
    final p = _p!;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          SwitchListTile(
            title: const Text('Equalizer'),
            value: Store.I.eqEnabled,
            onChanged: (v) {
              Store.I.eqEnabled = v;
              Player.I.applyEffects();
              setState(() {});
            },
          ),
          Wrap(spacing: 8, children: [
            for (final e in presets.entries) ActionChip(label: Text(e.key), onPressed: Store.I.eqEnabled ? () => _preset(e.value) : null),
          ]),
          const SizedBox(height: 12),
          SizedBox(
            height: 200,
            child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
              for (var i = 0; i < p.bands.length; i++)
                Column(children: [
                  Expanded(
                    child: RotatedBox(
                      quarterTurns: 3,
                      child: Slider(
                        value: _g[i].clamp(p.minDecibels, p.maxDecibels),
                        min: p.minDecibels,
                        max: p.maxDecibels,
                        onChanged: Store.I.eqEnabled ? (v) => _set(i, v) : null,
                      ),
                    ),
                  ),
                  Text(_hz(p.bands[i].centerFrequency), style: const TextStyle(fontSize: 11)),
                ]),
            ]),
          ),
        ]),
      ),
    );
  }

  String _hz(double f) => f >= 1000 ? '${(f / 1000).toStringAsFixed(f >= 10000 ? 0 : 1)}k' : f.toStringAsFixed(0);
}

// ============================================================== devices (Connect)
class _DevicesButton extends StatelessWidget {
  const _DevicesButton();
  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Connect.I,
        builder: (c, _) {
          final n = Connect.I.devices.where((d) => d.online).length;
          return IconButton(
            tooltip: 'Devices',
            icon: Badge(isLabelVisible: n > 0, label: Text('$n'), child: const Icon(Icons.devices_rounded)),
            onPressed: () => showModalBottomSheet(
                context: context, showDragHandle: true, isScrollControlled: true, builder: (_) => const DevicesSheet()),
          );
        },
      );
}

class DevicesSheet extends StatefulWidget {
  const DevicesSheet({super.key});
  @override
  State<DevicesSheet> createState() => _DevicesSheetState();
}

class _DevicesSheetState extends State<DevicesSheet> {
  Timer? _t;
  @override
  void initState() {
    super.initState();
    Connect.I.refresh();
    _t = Timer.periodic(const Duration(seconds: 3), (_) => Connect.I.refresh());
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: Connect.I,
      builder: (c, _) {
        final devs = Connect.I.devices;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              ListTile(
                leading: Icon(deviceIcon(Store.platform), color: cs.primary),
                title: Text('${Store.I.deviceName} (this device)', style: TextStyle(color: cs.primary)),
              ),
              if (devs.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text('No other devices yet. Open homemusic on your phone or computer (same account) and it shows up here.'),
                )
              else ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                  child: Text('Tap a device to move your music there. The remote icon controls it without moving anything.',
                      style: TextStyle(color: cs.outline, fontSize: 12)),
                ),
                for (final d in devs)
                  ListTile(
                    enabled: d.online,
                    leading: Icon(deviceIcon(d.platform)),
                    title: Text(d.name),
                    subtitle: Text(!d.online
                        ? 'Offline'
                        : (d.song == null ? 'Nothing playing' : '${d.playing ? '▶' : '❚❚'} ${d.song!.title} · ${d.song!.artist}'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis),
                    onTap: () async {
                      Navigator.pop(context);
                      if (Player.I.current != null) {
                        try {
                          await Connect.I.transferTo(d);
                          if (context.mounted) toast(context, 'Playing on ${d.name}');
                        } catch (e) {
                          if (context.mounted) toast(context, 'Could not reach ${d.name}: $e');
                        }
                      } else {
                        Navigator.of(context).push(MaterialPageRoute(builder: (_) => RemotePage(deviceId: d.id)));
                      }
                    },
                    trailing: IconButton(
                      tooltip: 'Remote control',
                      icon: const Icon(Icons.settings_remote_rounded),
                      onPressed: d.online
                          ? () {
                              Navigator.pop(context);
                              Navigator.of(context).push(MaterialPageRoute(builder: (_) => RemotePage(deviceId: d.id)));
                            }
                          : null,
                    ),
                  ),
              ],
            ]),
          ),
        );
      },
    );
  }
}

/// Control another device without moving the music.
class RemotePage extends StatefulWidget {
  const RemotePage({super.key, required this.deviceId});
  final String deviceId;
  @override
  State<RemotePage> createState() => _RemotePageState();
}

class _RemotePageState extends State<RemotePage> {
  Timer? _t;
  double? _drag;

  @override
  void initState() {
    super.initState();
    Connect.I.refresh();
    _t = Timer.periodic(const Duration(seconds: 1), (_) {
      if (DateTime.now().second % 3 == 0) Connect.I.refresh();
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = Connect.I;
    final cs = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final d = c.devices.where((x) => x.id == widget.deviceId).firstOrNull;
        if (d == null) return Scaffold(appBar: AppBar(), body: const EmptyState('Device is gone.'));
        final s = d.song;
        void cmd(String name, [Map<String, dynamic> extra = const {}]) =>
            c.send(d.id, {'cmd': name, ...extra}).catchError((Object e) {
              if (context.mounted) toast(context, 'Could not reach ${d.name}: $e');
            });
        final shuffle = d.state?['shuffle'] == true;
        final repeat = (d.state?['repeat'] as num?)?.toInt() ?? 0;
        final dur = (d.state?['duration_ms'] as num?)?.toDouble() ?? (s?.duration ?? 0) * 1000.0;
        final pos = (_drag ?? d.positionMs(c.serverNow(), c.clockOffset).toDouble()).clamp(0.0, dur > 0 ? dur : 1.0);
        return Scaffold(
          appBar: AppBar(title: Text(d.name)),
          body: !d.online
              ? const EmptyState('This device is offline.', icon: Icons.cloud_off_rounded)
              : s == null
                  ? const EmptyState('Nothing playing there.\nPick songs here and tap the device to send them.')
                  : Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(children: [
                        Expanded(child: Center(child: LayoutBuilder(builder: (_, b) => Cover(s.coverArt, size: (b.biggest.shortestSide - 8).clamp(100, 420), radius: 12)))),
                        const SizedBox(height: 16),
                        Text(s.title, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700), textAlign: TextAlign.center),
                        Text(s.artist, style: TextStyle(color: cs.outline)),
                        Slider(
                          value: pos,
                          max: dur > 0 ? dur : 1,
                          onChanged: (v) => setState(() => _drag = v),
                          onChangeEnd: (v) {
                            cmd('seek', {'position_ms': v.round()});
                            _drag = null;
                          },
                        ),
                        Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                          IconButton(
                            icon: const Icon(Icons.shuffle_rounded),
                            color: shuffle ? cs.primary : null,
                            onPressed: () => cmd('shuffle', {'on': !shuffle}),
                          ),
                          IconButton(iconSize: 36, icon: const Icon(Icons.skip_previous_rounded), onPressed: () => cmd('prev')),
                          FilledButton(
                            style: FilledButton.styleFrom(shape: const CircleBorder(), padding: const EdgeInsets.all(18)),
                            onPressed: () => cmd(d.playing ? 'pause' : 'play'),
                            child: Icon(d.playing ? Icons.pause_rounded : Icons.play_arrow_rounded, size: 34),
                          ),
                          IconButton(iconSize: 36, icon: const Icon(Icons.skip_next_rounded), onPressed: () => cmd('next')),
                          IconButton(
                            icon: Icon(repeat == 2 ? Icons.repeat_one_rounded : Icons.repeat_rounded),
                            color: repeat > 0 ? cs.primary : null,
                            onPressed: () => cmd('repeat', {'mode': (repeat + 1) % 3}),
                          ),
                        ]),
                        const SizedBox(height: 16),
                        Wrap(spacing: 8, alignment: WrapAlignment.center, children: [
                          FilledButton.tonalIcon(
                            icon: const Icon(Icons.download_for_offline_outlined),
                            label: const Text('Continue here'),
                            onPressed: () async {
                              await c.continueHere(d);
                              if (context.mounted) Navigator.pop(context);
                            },
                          ),
                          if (d.playing)
                            OutlinedButton.icon(
                                icon: const Icon(Icons.pause_rounded), label: const Text('Pause there'), onPressed: () => cmd('pause')),
                        ]),
                      ]),
                    ),
        );
      },
    );
  }
}
