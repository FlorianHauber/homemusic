import 'dart:async';
import 'dart:convert';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart' as mk;
import 'package:media_kit_video/media_kit_video.dart' as mkv;

import '../audio/player.dart';
import '../core/api.dart';
import '../core/fs.dart';
import '../core/models.dart';
import '../core/store.dart';
import 'common.dart';
import 'get.dart';

// ============================================================== downloads
/// Videos saved on the device for watching without the server.
class VideoDownloads extends ChangeNotifier {
  VideoDownloads._();
  static final VideoDownloads I = VideoDownloads._();
  final Map<String, double> progress = {};
  final Set<String> _cancel = {};

  String path(Video v) {
    final ext = v.id.contains('.') ? v.id.substring(v.id.lastIndexOf('.')) : '.mkv';
    return '${Fs.docs}/videos/${base64Url.encode(utf8.encode(v.id)).replaceAll('=', '')}$ext';
  }

  bool saved(Video v) => Fs.supported && Fs.exists(path(v));

  Future<void> download(Video v) async {
    if (progress.containsKey(v.id)) return;
    progress[v.id] = 0;
    _cancel.remove(v.id);
    notifyListeners();
    try {
      var last = 0;
      await Fs.download(Api.I.videoUrl(v.id), path(v), resume: true, cancelled: () => _cancel.contains(v.id), onProgress: (g, t) {
        final now = DateTime.now().millisecondsSinceEpoch;
        if (t > 0 && now - last > 500) {
          last = now;
          progress[v.id] = g / t;
          notifyListeners();
        }
      });
      for (final s in v.subs) {
        try {
          await Fs.download(Api.I.subUrl(s), '${path(v)}.${s.split('.').last}');
        } catch (_) {}
      }
    } catch (_) {
    } finally {
      progress.remove(v.id);
      notifyListeners();
    }
  }

  Future<void> cancel(Video v) async {
    _cancel.add(v.id);
    await Fs.delete('${path(v)}.part');
  }

  Future<void> remove(Video v) async {
    await Fs.delete(path(v));
    for (final s in v.subs) {
      await Fs.delete('${path(v)}.${s.split('.').last}');
    }
    notifyListeners();
  }
}

// ============================================================== list
class VideosPage extends StatefulWidget {
  const VideosPage({super.key});
  @override
  State<VideosPage> createState() => _VideosPageState();
}

class _VideosPageState extends State<VideosPage> {
  Key _k = UniqueKey();
  String _q = '';

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Text('Videos', style: TextStyle(fontWeight: FontWeight.w700)),
          actions: [
            IconButton(
              tooltip: 'Find movies and shows',
              icon: const Icon(Icons.travel_explore_rounded),
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const TorrentSearchPage(music: false))),
            ),
            IconButton(
              tooltip: 'Torrents on server',
              icon: const Icon(Icons.downloading_rounded),
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const TorrentsPage())),
            ),
          ],
        ),
        body: Loader<List<Video>>(
          key: _k,
          load: Api.I.videos,
          builder: (context, all, reload) {
            if (all.isEmpty) {
              return const EmptyState('No videos yet.\nCopy movies/shows into ~/media on the server (e.g. ~/media/Movies, ~/media/Shows/<Show>/).',
                  icon: Icons.movie_outlined);
            }
            final q = _q.toLowerCase();
            final list = q.isEmpty ? all : all.where((v) => '${v.title} ${v.folder}'.toLowerCase().contains(q)).toList();
            final groups = <String, List<Video>>{};
            for (final v in list) {
              groups.putIfAbsent(v.folder.isEmpty ? 'Videos' : v.folder, () => []).add(v);
            }
            final prog = Store.I.videoProgress;
            final cont = all.where((v) => prog.containsKey(v.id)).toList()
              ..sort((a, b) => ((prog[b.id] as List)[2] as num).compareTo((prog[a.id] as List)[2] as num));
            final w = MediaQuery.sizeOf(context).width;
            final cols = (w / 220).floor().clamp(2, 8);
            return RefreshIndicator(
              onRefresh: () async => setState(() => _k = UniqueKey()),
              child: CustomScrollView(slivers: [
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                    child: SearchBar(
                      hintText: 'Search videos',
                      elevation: const WidgetStatePropertyAll(0),
                      leading: const Icon(Icons.search_rounded),
                      onChanged: (v) => setState(() => _q = v),
                    ),
                  ),
                ),
                if (cont.isNotEmpty && q.isEmpty) ...[
                  const SliverToBoxAdapter(child: SectionTitle('Continue watching')),
                  SliverToBoxAdapter(
                    child: SizedBox(
                      height: 150,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        itemCount: cont.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 12),
                        itemBuilder: (_, i) => VideoCard(cont[i], width: 200),
                      ),
                    ),
                  ),
                ],
                for (final g in groups.entries) ...[
                  SliverToBoxAdapter(child: SectionTitle(g.key)),
                  SliverPadding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    sliver: SliverGrid.builder(
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: cols, childAspectRatio: 16 / 13, crossAxisSpacing: 12, mainAxisSpacing: 12),
                      itemCount: g.value.length,
                      itemBuilder: (_, i) => VideoCard(g.value[i]),
                    ),
                  ),
                ],
                const SliverToBoxAdapter(child: SizedBox(height: 24)),
              ]),
            );
          },
        ),
      );
}

class VideoCard extends StatelessWidget {
  const VideoCard(this.v, {super.key, this.width});
  final Video v;
  final double? width;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final prog = Store.I.videoProgress[v.id] as List?;
    final frac = prog == null || (prog[1] as num) <= 0 ? null : (prog[0] as num) / (prog[1] as num);
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () => openVideo(context, v),
      onLongPress: () => _menu(context),
      child: SizedBox(
        width: width,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Stack(fit: StackFit.expand, children: [
                Container(color: cs.surfaceContainerHighest, child: Icon(Icons.movie_outlined, color: cs.outline)),
                if (v.poster != null)
                  CachedNetworkImage(
                    imageUrl: Api.I.posterUrl(v.poster!),
                    cacheKey: 'poster-${v.poster}',
                    fit: BoxFit.cover,
                    errorWidget: (_, _, _) => const SizedBox(),
                  ),
                if (frac != null)
                  Align(
                      alignment: Alignment.bottomCenter,
                      child: LinearProgressIndicator(value: frac.toDouble().clamp(0, 1), minHeight: 3)),
                ListenableBuilder(
                  listenable: VideoDownloads.I,
                  builder: (_, _) {
                    final p = VideoDownloads.I.progress[v.id];
                    if (p != null) {
                      return Align(
                          alignment: Alignment.topRight,
                          child: Padding(padding: const EdgeInsets.all(6), child: CircularProgressIndicator(value: p, strokeWidth: 3)));
                    }
                    if (VideoDownloads.I.saved(v)) {
                      return const Align(
                          alignment: Alignment.topRight,
                          child: Padding(padding: EdgeInsets.all(6), child: Icon(Icons.download_done_rounded, color: Colors.white)));
                    }
                    return const SizedBox();
                  },
                ),
              ]),
            ),
          ),
          const SizedBox(height: 6),
          Text(v.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w500)),
          Text(fmtBytes(v.size), style: TextStyle(color: cs.outline, fontSize: 12)),
        ]),
      ),
    );
  }

  void _menu(BuildContext context) {
    final d = VideoDownloads.I;
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(title: Text(v.title), subtitle: Text(v.id)),
          ListTile(
              leading: const Icon(Icons.play_arrow_rounded),
              title: const Text('Play'),
              onTap: () {
                Navigator.pop(c);
                openVideo(context, v);
              }),
          if (Fs.supported)
            if (d.progress.containsKey(v.id))
              ListTile(
                  leading: const Icon(Icons.close_rounded),
                  title: const Text('Cancel download'),
                  subtitle: const Text('Cancels the download and deletes the partial files.'),
                  onTap: () {
                    Navigator.pop(c);
                    d.cancel(v);
                  })
            else if (d.saved(v))
              ListTile(
                  leading: const Icon(Icons.delete_outline_rounded),
                  title: const Text('Remove download'),
                  onTap: () {
                    Navigator.pop(c);
                    d.remove(v);
                  })
            else
              ListTile(
                  leading: const Icon(Icons.download_rounded),
                  title: Text('Save on phone (${fmtBytes(v.size)})'),
                  onTap: () {
                    Navigator.pop(c);
                    d.download(v);
                  }),
        ]),
      ),
    );
  }
}

void openVideo(BuildContext context, Video v) {
  Player.I.pause();
  Navigator.of(context, rootNavigator: true).push(MaterialPageRoute(builder: (_) => VideoPlayerPage(v)));
}

// ============================================================== player
class VideoPlayerPage extends StatefulWidget {
  const VideoPlayerPage(this.v, {super.key});
  final Video v;
  @override
  State<VideoPlayerPage> createState() => _VideoPlayerPageState();
}

class _VideoPlayerPageState extends State<VideoPlayerPage> {
  late final mk.Player player = mk.Player();
  late final mkv.VideoController controller = mkv.VideoController(player);
  StreamSubscription? _posSub;
  int _lastSave = 0;

  @override
  void initState() {
    super.initState();
    _open();
  }

  Future<void> _open() async {
    final v = widget.v;
    final local = VideoDownloads.I.saved(v) ? VideoDownloads.I.path(v) : null;
    await player.open(mk.Media(local ?? Api.I.videoUrl(v.id)), play: false);
    final prog = Store.I.videoProgress[v.id] as List?;
    if (prog != null && (prog[0] as num) > 10000) {
      await player.stream.duration.firstWhere((d) => d > Duration.zero).timeout(const Duration(seconds: 20), onTimeout: () => Duration.zero);
      await player.seek(Duration(milliseconds: (prog[0] as num).toInt() - 3000));
    }
    if (v.subs.isNotEmpty) {
      final s = v.subs.first;
      final localSub = local == null ? null : '$local.${s.split('.').last}';
      await player.setSubtitleTrack(mk.SubtitleTrack.uri(
          localSub != null && Fs.exists(localSub) ? localSub : Api.I.subUrl(s),
          title: s.split('/').last));
    }
    await player.play();
    _posSub = player.stream.position.listen((p) {
      final now = DateTime.now().millisecondsSinceEpoch;
      if (now - _lastSave > 5000) {
        _lastSave = now;
        Store.I.setVideoProgress(v.id, p.inMilliseconds, player.state.duration.inMilliseconds);
      }
    });
  }

  @override
  void dispose() {
    Store.I.setVideoProgress(widget.v.id, player.state.position.inMilliseconds, player.state.duration.inMilliseconds);
    _posSub?.cancel();
    player.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          backgroundColor: Colors.black,
          foregroundColor: Colors.white,
          title: Text(widget.v.title),
          actions: [
            IconButton(
              tooltip: 'Subtitles',
              icon: const Icon(Icons.subtitles_outlined),
              onPressed: _subs,
            ),
          ],
        ),
        body: Center(child: mkv.Video(controller: controller)),
      );

  void _subs() {
    final v = widget.v;
    showModalBottomSheet(
      context: context,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
              title: const Text('Off'),
              onTap: () {
                player.setSubtitleTrack(mk.SubtitleTrack.no());
                Navigator.pop(c);
              }),
          for (final s in v.subs)
            ListTile(
                title: Text(s.split('/').last),
                onTap: () {
                  player.setSubtitleTrack(mk.SubtitleTrack.uri(Api.I.subUrl(s), title: s.split('/').last));
                  Navigator.pop(c);
                }),
          for (final t in player.state.tracks.subtitle.where((t) => t.id != 'auto' && t.id != 'no'))
            ListTile(
                title: Text(t.title ?? t.language ?? 'Track ${t.id}'),
                onTap: () {
                  player.setSubtitleTrack(t);
                  Navigator.pop(c);
                }),
        ]),
      ),
    );
  }
}

// ============================================================== torrents
class TorrentsPage extends StatefulWidget {
  const TorrentsPage({super.key, this.initial});
  final String? initial;
  @override
  State<TorrentsPage> createState() => _TorrentsPageState();
}

class _TorrentsPageState extends State<TorrentsPage> {
  List<Torrent>? _list;
  String? _err;
  Timer? _t;

  @override
  void initState() {
    super.initState();
    _load();
    _t = Timer.periodic(const Duration(seconds: 3), (_) => _load());
    if (widget.initial != null) WidgetsBinding.instance.addPostFrameCallback((_) => _add(widget.initial));
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final l = await Api.I.torrents();
      if (mounted) setState(() {_list = l; _err = null;});
    } catch (e) {
      if (mounted) setState(() => _err = '$e');
    }
  }

  Future<void> _add([String? initial]) async {
    final c = TextEditingController(text: initial ?? '');
    final r = await showDialog<Object>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add download'),
        content: TextField(
          controller: c,
          autofocus: initial == null,
          maxLines: 3,
          minLines: 1,
          decoration: const InputDecoration(hintText: 'Magnet link or .torrent URL'),
        ),
        actions: [
          TextButton(
              onPressed: () async {
                final f = await FilePicker.pickFile();
                final b = f == null ? null : await f.readAsBytes();
                if (b != null && ctx.mounted) Navigator.pop(ctx, b);
              },
              child: const Text('.torrent file')),
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('Add')),
        ],
      ),
    );
    if (r == null || (r is String && r.isEmpty)) return;
    try {
      if (r is String) {
        await Api.I.addTorrent(r);
      } else {
        await Api.I.addTorrentFile(r as List<int>);
      }
      if (mounted) toast(context, 'Added');
      _load();
    } catch (e) {
      if (mounted) toast(context, '$e');
    }
  }

  String _musicStatus(Torrent t) => switch (t.jobStatus) {
        'scanning' => t.expected > 0
            ? 'Adding ${t.expected} songs to the library${t.reused > 0 ? ' (${t.reused} there already)' : ''}…'
            : 'All ${t.reused} songs are in your library already…',
        'done' => 'In your library: ${t.songs} songs${t.reused > 0 ? ' (${t.reused} were there already, not copied again)' : ''}'
            '${t.playlistName != null && t.playlistName!.isNotEmpty ? ' · added to "${t.playlistName}"' : ''}',
        'no-audio' => 'Done · no music files in this torrent',
        'not-found' => 'Copied, but the library scan did not find the songs',
        _ => 'Done · ${fmtBytes(t.size)}${t.jobError != null ? ' · ${t.jobError}' : ''}',
      };

  String _eta(int s) => s <= 0 || s >= 8640000 ? '' : ' · ${fmtDuration(s)} left';

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final l = _list;
    return Scaffold(
      appBar: AppBar(title: const Text('Torrents on server'), actions: [
        IconButton(
          tooltip: 'Find music',
          icon: const Icon(Icons.library_music_outlined),
          onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const TorrentSearchPage(music: true))),
        ),
        IconButton(
          tooltip: 'Find movies and shows',
          icon: const Icon(Icons.travel_explore_rounded),
          onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const TorrentSearchPage(music: false))),
        ),
      ]),
      floatingActionButton: FloatingActionButton(onPressed: _add, child: const Icon(Icons.add_rounded)),
      body: l == null
          ? (_err != null ? EmptyState(_err!, icon: Icons.cloud_off_rounded) : const Center(child: CircularProgressIndicator(strokeWidth: 2)))
          : l.isEmpty
              ? const EmptyState(
                  'No torrents.\nSearch with the buttons at the top, tap + and paste a magnet link, or open a magnet link / .torrent file with homemusic.',
                  icon: Icons.downloading_rounded)
              : ListView.builder(
                  padding: const EdgeInsets.only(bottom: 88),
                  itemCount: l.length,
                  itemBuilder: (c, i) {
                    final t = l[i];
                    final done = t.progress >= 1;
                    return ListTile(
                      title: Text(t.name, maxLines: 2, overflow: TextOverflow.ellipsis),
                      subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        const SizedBox(height: 6),
                        LinearProgressIndicator(value: t.progress, color: done ? cs.tertiary : null),
                        const SizedBox(height: 4),
                        Text(t.kind == 'music' && done
                            ? _musicStatus(t)
                            : done
                            ? 'Done · ${fmtBytes(t.size)} · ${t.state}'
                            : '${(t.progress * 100).toStringAsFixed(1)}% of ${fmtBytes(t.size)} · ${fmtBytes(t.dlspeed)}/s · ${t.seeds} seeds${_eta(t.eta)}'),
                      ]),
                      trailing: IconButton(
                        icon: const Icon(Icons.delete_outline_rounded),
                        onPressed: () async {
                          if (await confirm(context, 'Remove torrent?', t.kind == 'music' ? 'Stops seeding. The songs in your library stay.' : 'Stops seeding. The imported video in Movies stays.', ok: 'Remove')) {
                            try {
                              await Api.I.removeTorrent(t.hash);
                              _load();
                            } catch (e) {
                              if (context.mounted) toast(context, '$e');
                            }
                          }
                        },
                      ),
                    );
                  },
                ),
    );
  }
}
