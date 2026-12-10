import 'dart:async';
import 'package:flutter/material.dart';
import '../core/api.dart';
import '../core/models.dart';
import 'common.dart';
import 'videos.dart' show TorrentsPage;

/// Searches torrent sites through the server's qBittorrent plugins and starts
/// downloads there. Music lands in the library (and optionally a playlist),
/// videos in Movies / Shows.
class TorrentSearchPage extends StatefulWidget {
  const TorrentSearchPage({super.key, required this.music, this.initial = ''});
  final bool music;
  final String initial;
  @override
  State<TorrentSearchPage> createState() => _TorrentSearchPageState();
}

class _TorrentSearchPageState extends State<TorrentSearchPage> {
  late final _c = TextEditingController(text: widget.initial);
  late String _cat = widget.music ? 'music' : 'movies';
  int? _id;
  bool _running = false;
  int _total = 0;
  List<TorrentHit>? _hits;
  String? _err;
  Timer? _poll;
  int _polls = 0;

  @override
  void initState() {
    super.initState();
    if (widget.initial.isNotEmpty) WidgetsBinding.instance.addPostFrameCallback((_) => _search());
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  void _stop() {
    _poll?.cancel();
    if (_id != null) Api.I.stopSearch(_id!);
    _id = null;
  }

  Future<void> _search() async {
    final q = _c.text.trim();
    if (q.length < 2) return;
    _stop();
    setState(() {
      _hits = null;
      _err = null;
      _running = true;
      _total = 0;
    });
    try {
      _id = await Api.I.searchTorrents(q, _cat);
      _polls = 0;
      _poll = Timer.periodic(const Duration(seconds: 2), (_) => _fetch());
    } catch (e) {
      if (mounted) setState(() {_err = '$e'; _running = false;});
    }
  }

  Future<void> _fetch() async {
    final id = _id;
    if (id == null) return;
    try {
      final r = await Api.I.searchResults(id);
      if (!mounted || id != _id) return;
      _polls++;
      final done = !r.running || _polls > 30;
      setState(() {
        _hits = r.hits;
        _total = r.total;
        _running = !done;
      });
      if (done) _poll?.cancel();
    } catch (e) {
      if (mounted) setState(() {_err = '$e'; _running = false;});
      _poll?.cancel();
    }
  }

  Future<void> _get(TorrentHit h) async {
    String? playlist, playlistName;
    if (widget.music) {
      final pick = await showModalBottomSheet<(String?, String?)>(
        context: context,
        showDragHandle: true,
        isScrollControlled: true,
        builder: (ctx) => _PlaylistPicker(h),
      );
      if (pick == null) return;
      (playlist, playlistName) = pick;
    } else if (!await confirm(context, 'Download?', '${h.name}\n\n${fmtBytes(h.size)}. It shows up in Movies or Shows when it is done.',
        ok: 'Download')) {
      return;
    }
    try {
      await Api.I.addTorrent(h.url, kind: widget.music ? 'music' : 'video', playlist: playlist, playlistName: playlistName);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(widget.music
            ? 'Downloading. The songs appear in your library${playlistName != null ? ' and in "$playlistName"' : ''} when done.'
            : 'Downloading on the server.'),
        action: SnackBarAction(
            label: 'Show', onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const TorrentsPage()))),
      ));
    } catch (e) {
      if (mounted) toast(context, '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final cats = widget.music
        ? const [('music', 'Music'), ('all', 'Everything')]
        : const [('movies', 'Movies'), ('tv', 'Shows'), ('all', 'Everything')];
    final hits = _hits;
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: TextField(
          controller: _c,
          autofocus: widget.initial.isEmpty,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            hintText: widget.music ? 'Artist or album on torrent sites' : 'Movie or show on torrent sites',
            border: InputBorder.none,
          ),
          onSubmitted: (_) => _search(),
        ),
        actions: [
          IconButton(onPressed: _search, icon: const Icon(Icons.search_rounded)),
          IconButton(
            tooltip: 'Downloads',
            icon: const Icon(Icons.downloading_rounded),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const TorrentsPage())),
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(52),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: Row(children: [
              for (final (k, label) in cats)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(label),
                    selected: _cat == k,
                    onSelected: (_) {
                      setState(() => _cat = k);
                      if (_c.text.trim().length >= 2) _search();
                    },
                  ),
                ),
              const Spacer(),
              if (_running) const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
              if (hits != null) Padding(padding: const EdgeInsets.only(left: 8), child: Text('$_total found', style: TextStyle(color: cs.outline))),
            ]),
          ),
        ),
      ),
      body: _err != null
          ? EmptyState(_err!, icon: Icons.cloud_off_rounded)
          : hits == null
              ? (_running
                  ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
                  : EmptyState(
                      widget.music
                          ? 'Find albums the library does not have yet.\nThe server downloads them and adds them to your music.'
                          : 'Find movies and shows.\nThe server downloads them into Movies and Shows.',
                      icon: Icons.travel_explore_rounded))
              : hits.isEmpty && !_running
                  ? const EmptyState('Nothing found', icon: Icons.search_off_rounded)
                  : ListView.builder(
                      padding: const EdgeInsets.only(bottom: 24),
                      itemCount: hits.length,
                      itemBuilder: (c, i) {
                        final h = hits[i];
                        return ListTile(
                          title: Text(h.name, maxLines: 2, overflow: TextOverflow.ellipsis),
                          subtitle: Text('${fmtBytes(h.size)} · ${h.seeds} seeds · ${h.site}'),
                          trailing: Icon(Icons.download_rounded, color: h.seeds > 0 ? cs.primary : cs.outline),
                          onTap: () => _get(h),
                        );
                      },
                    ),
    );
  }
}

/// Bottom sheet: where the downloaded songs go. Returns (playlistId, playlistName),
/// (null, null) for "library only", or null when cancelled.
class _PlaylistPicker extends StatelessWidget {
  const _PlaylistPicker(this.hit);
  final TorrentHit hit;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .75),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text('${hit.name}\n${fmtBytes(hit.size)}',
                maxLines: 3, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.bodySmall),
          ),
          _OnServer(hit.name),
          ListTile(
            leading: const Icon(Icons.library_music_outlined),
            title: const Text('Library only'),
            onTap: () => Navigator.pop(context, (null, null)),
          ),
          ListTile(
            leading: const Icon(Icons.playlist_add_rounded),
            title: const Text('New playlist'),
            onTap: () async {
              final name = await promptText(context, 'New playlist', 'Name', ok: 'Create');
              if (name == null || name.trim().isEmpty || !context.mounted) return;
              try {
                final id = await Api.I.newPlaylist(name.trim());
                if (context.mounted) Navigator.pop(context, (id, name.trim()));
              } catch (e) {
                if (context.mounted) toast(context, '$e');
              }
            },
          ),
          const Divider(),
          Flexible(
            child: FutureBuilder<List<Playlist>>(
              future: Api.I.playlists(),
              builder: (c, s) {
                final mine = (s.data ?? []).where((p) => p.owner.isEmpty || p.owner == Api.I.user).toList();
                if (!s.hasData) return const Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator(strokeWidth: 2));
                return ListView(shrinkWrap: true, children: [
                  for (final p in mine)
                    ListTile(
                      leading: Cover(p.coverArt, size: 40),
                      title: Text(p.name),
                      subtitle: Text('${p.songCount} songs'),
                      onTap: () => Navigator.pop(context, (p.id, p.name)),
                    ),
                ]);
              },
            ),
          ),
        ]),
      );
}

/// What of this torrent the server has already (any user's library), judged by
/// the torrent name. Songs your library has are not copied again on import.
class _OnServer extends StatelessWidget {
  const _OnServer(this.name);
  final String name;

  @override
  Widget build(BuildContext context) => FutureBuilder<({List<LibraryMatch> albums, int songs})>(
        future: Api.I.libraryCheck(name),
        builder: (c, s) {
          final r = s.data;
          if (r == null || r.albums.isEmpty) return const SizedBox();
          final cs = Theme.of(context).colorScheme;
          final yours = r.albums.where((a) => a.yours).toList();
          final a = r.albums.first;
          return Container(
            margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: cs.tertiaryContainer, borderRadius: BorderRadius.circular(12)),
            child: Row(children: [
              Icon(Icons.inventory_2_outlined, color: cs.onTertiaryContainer),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  yours.isNotEmpty
                      ? 'Already in your library: "${yours.first.album}" by ${yours.first.artist} (${yours.first.songs} songs). '
                          'Those songs are not copied again.'
                      : 'Already on the server: "${a.album}" by ${a.artist} (${a.songs} songs, in someone else\'s library).',
                  style: TextStyle(color: cs.onTertiaryContainer),
                ),
              ),
            ]),
          );
        },
      );
}
