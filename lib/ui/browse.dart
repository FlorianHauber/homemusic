import 'dart:async';

import 'package:flutter/material.dart';

import '../audio/player.dart';
import '../core/api.dart';
import '../core/models.dart';
import '../core/offline.dart';
import '../core/store.dart';
import '../core/updater.dart';
import 'common.dart';
import 'get.dart';
import 'detail.dart';
import 'settings.dart';
import 'vault.dart';
import 'videos.dart';

// ============================================================== Home
class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  Key _k = UniqueKey();

  String get _greeting {
    final h = DateTime.now().hour;
    return h < 11 ? 'Good morning' : (h < 18 ? 'Hello' : 'Good evening');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: SwipeUnlock(
          child: SizedBox(
            width: double.infinity,
            height: kToolbarHeight,
            child: Align(
                alignment: Alignment.centerLeft,
                child: Text(_greeting, style: const TextStyle(fontWeight: FontWeight.w700))),
          ),
        ),
        actions: [
          ListenableBuilder(
            listenable: Updater.I,
            builder: (c, _) => Updater.I.hasUpdate
                ? IconButton(
                    tooltip: 'Update available',
                    icon: Badge(child: const Icon(Icons.system_update_rounded)),
                    onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SettingsPage())))
                : const SizedBox(),
          ),
          IconButton(
              tooltip: 'Settings',
              icon: const Icon(Icons.settings_outlined),
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SettingsPage()))),
        ],
      ),
      body: Loader<_HomeData>(
        key: _k,
        load: _HomeData.load,
        builder: (context, d, reload) => RefreshIndicator(
          onRefresh: () async => setState(() => _k = UniqueKey()),
          child: ListView(padding: const EdgeInsets.only(bottom: 24), children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
              child: Row(children: [
                Expanded(
                  child: _QuickButton(Icons.shuffle_rounded, 'Shuffle all', () => Player.I.shuffleAll()),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _QuickButton(Icons.casino_outlined, 'Random Mix', () async => Player.I.play(await Api.I.randomSongs(50))),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _QuickButton(Icons.favorite_rounded, 'Favorites',
                      () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const FavoritesPage()))),
                ),
              ]),
            ),
            if (d.continueWatching.isNotEmpty) ...[
              const SectionTitle('Continue watching'),
              SizedBox(
                height: 150,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  itemCount: d.continueWatching.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 12),
                  itemBuilder: (_, i) => VideoCard(d.continueWatching[i], width: 200),
                ),
              ),
            ],
            if (d.recent.isNotEmpty) ...[const SectionTitle('Recently played'), AlbumRow(d.recent)],
            if (d.playlists.isNotEmpty) ...[
              const SectionTitle('Playlists'),
              SizedBox(
                height: 200,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  itemCount: d.playlists.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 12),
                  itemBuilder: (_, i) => _PlaylistCard(d.playlists[i]),
                ),
              ),
            ],
            if (d.newest.isNotEmpty) ...[const SectionTitle('Recently added'), AlbumRow(d.newest)],
            if (d.frequent.isNotEmpty) ...[const SectionTitle('Most played'), AlbumRow(d.frequent)],
            if (d.random.isNotEmpty) ...[const SectionTitle('Discover'), AlbumRow(d.random)],
          ]),
        ),
      ),
    );
  }
}

class _HomeData {
  List<Album> recent = [], newest = [], frequent = [], random = [];
  List<Playlist> playlists = [];
  List<Video> continueWatching = [];

  static Future<_HomeData> load() async {
    final d = _HomeData();
    await Api.I.ping();
    await Future.wait([
      Api.I.albums('recent', size: 20).then((v) => d.recent = v, onError: (_) {}),
      Api.I.albums('newest', size: 20).then((v) => d.newest = v, onError: (_) {}),
      Api.I.albums('frequent', size: 20).then((v) => d.frequent = v, onError: (_) {}),
      Api.I.albums('random', size: 20).then((v) => d.random = v, onError: (_) {}),
      Api.I.playlists().then((v) => d.playlists = v, onError: (_) {}),
      _videos().then((v) => d.continueWatching = v, onError: (_) {}),
    ]);
    return d;
  }

  static Future<List<Video>> _videos() async {
    final prog = Store.I.videoProgress;
    if (prog.isEmpty) return [];
    final all = await Api.I.videos();
    final list = all.where((v) => prog.containsKey(v.id)).toList()
      ..sort((a, b) => ((prog[b.id] as List)[2] as num).compareTo((prog[a.id] as List)[2] as num));
    return list.take(10).toList();
  }
}

class _QuickButton extends StatelessWidget {
  const _QuickButton(this.icon, this.label, this.onTap);
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Material(
        color: Theme.of(context).colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 14),
            child: Column(children: [Icon(icon, size: 22), const SizedBox(height: 4), Text(label, style: const TextStyle(fontSize: 12))]),
          ),
        ),
      );
}

class _PlaylistCard extends StatelessWidget {
  const _PlaylistCard(this.p);
  final Playlist p;
  @override
  Widget build(BuildContext context) => InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => PlaylistPage(p.id))),
        child: SizedBox(
          width: 148,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Cover(p.coverArt, size: 148, radius: 8, icon: Icons.queue_music_rounded),
            const SizedBox(height: 6),
            Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w500)),
            Text('${p.songCount} songs', style: TextStyle(color: Theme.of(context).colorScheme.outline, fontSize: 12)),
          ]),
        ),
      );
}

// ============================================================== Search
class SearchPage extends StatefulWidget {
  const SearchPage({super.key});
  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  final _c = TextEditingController();
  Timer? _t;
  String _q = '';
  ({List<Song> songs, List<Album> albums, List<Artist> artists})? _r;
  bool _busy = false;
  String? _err;

  void _changed(String v) {
    _t?.cancel();
    _t = Timer(const Duration(milliseconds: 300), () => _run(v.trim()));
  }

  Future<void> _run(String q) async {
    if (q == _q) return;
    _q = q;
    if (q.isEmpty) return setState(() => _r = null);
    setState(() => _busy = true);
    try {
      final r = await Api.I.search(q);
      if (mounted && q == _q) setState(() {_r = r; _err = null;});
    } catch (e) {
      // offline: search saved songs
      final off = Offline.I.songs.values
          .where((s) => '${s.title} ${s.artist} ${s.album}'.toLowerCase().contains(q.toLowerCase()))
          .toList();
      if (mounted) setState(() {_r = (songs: off, albums: <Album>[], artists: <Artist>[]); _err = off.isEmpty ? '$e' : null;});
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = _r;
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 12,
        title: SearchBar(
          controller: _c,
          hintText: 'Songs, albums, artists',
          elevation: const WidgetStatePropertyAll(0),
          leading: const Icon(Icons.search_rounded),
          trailing: [
            if (_busy) const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
            if (_c.text.isNotEmpty)
              IconButton(
                  icon: const Icon(Icons.close_rounded),
                  onPressed: () {
                    _c.clear();
                    _run('');
                  }),
          ],
          onChanged: _changed,
          onSubmitted: (v) async {
            final q = v.trim();
            if (VaultGate.member && q.length >= 4 && await VaultGate.tryOpen(context, q)) {
              _c.clear();
              _run('');
              return;
            }
            _run(q);
          },
        ),
      ),
      body: r == null
          ? const EmptyState('Search your library', icon: Icons.search_rounded)
          : (_err != null
              ? EmptyState('Server not reachable.\n$_err', icon: Icons.cloud_off_rounded)
              : ListView(padding: const EdgeInsets.only(bottom: 24), children: [
                  if (r.artists.isNotEmpty) ...[
                    const SectionTitle('Artists'),
                    for (final a in r.artists.take(5))
                      ListTile(
                        leading: Cover(a.coverArt, size: 44, radius: 22, icon: Icons.person_rounded),
                        title: Text(a.name),
                        subtitle: Text('${a.albumCount} albums'),
                        onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ArtistPage(a.id))),
                      ),
                  ],
                  if (r.albums.isNotEmpty) ...[const SectionTitle('Albums'), AlbumRow(r.albums)],
                  if (r.songs.isNotEmpty) ...[
                    SectionTitle('Songs',
                        trailing: TextButton(onPressed: () => Player.I.play(r.songs), child: const Text('Play all'))),
                    for (var i = 0; i < r.songs.length; i++)
                      SongTile(r.songs[i], onTap: () => Player.I.play([r.songs[i]])),
                  ],
                  if (r.songs.isEmpty && r.albums.isEmpty && r.artists.isEmpty) const EmptyState('Nothing in your library'),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.travel_explore_rounded),
                      label: Text('Find "${_c.text.trim()}" on torrent sites'),
                      onPressed: () => Navigator.of(context)
                          .push(MaterialPageRoute(builder: (_) => TorrentSearchPage(music: true, initial: _c.text.trim()))),
                    ),
                  ),
                ])),
    );
  }
}

// ============================================================== Library
class LibraryPage extends StatelessWidget {
  const LibraryPage({super.key});
  @override
  Widget build(BuildContext context) {
    final offline = Offline.I.supported;
    return DefaultTabController(
      length: offline ? 4 : 3,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Library', style: TextStyle(fontWeight: FontWeight.w700)),
          actions: [
            IconButton(
                tooltip: 'Synced playlists',
                icon: const Icon(Icons.sync_rounded),
                onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SyncedPlaylistsPage()))),
          ],
          bottom: TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: [
              const Tab(text: 'Playlists'),
              const Tab(text: 'Albums'),
              const Tab(text: 'Artists'),
              if (offline) const Tab(text: 'Offline'),
            ],
          ),
        ),
        body: TabBarView(children: [
          const _Playlists(),
          const _Albums(),
          const _Artists(),
          if (offline) const OfflineTab(),
        ]),
      ),
    );
  }
}

class _Playlists extends StatelessWidget {
  const _Playlists();
  @override
  Widget build(BuildContext context) => Loader<List<Playlist>>(
        load: Api.I.playlists,
        builder: (c, list, reload) => RefreshIndicator(
          onRefresh: reload,
          child: ListView(children: [
            ListTile(
              leading: const _IconBox(Icons.favorite_rounded),
              title: const Text('Favorites'),
              onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const FavoritesPage())),
            ),
            for (final p in list)
              ListTile(
                leading: Cover(p.coverArt, size: 48, icon: Icons.queue_music_rounded),
                title: Text(p.name),
                subtitle: Text('${p.songCount} songs'),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => PlaylistPage(p.id))),
              ),
          ]),
        ),
      );
}

class _IconBox extends StatelessWidget {
  const _IconBox(this.icon);
  final IconData icon;
  @override
  Widget build(BuildContext context) => Container(
        width: 48,
        height: 48,
        decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.primaryContainer, borderRadius: BorderRadius.circular(6)),
        child: Icon(icon, color: Theme.of(context).colorScheme.onPrimaryContainer),
      );
}

class _Albums extends StatefulWidget {
  const _Albums();
  @override
  State<_Albums> createState() => _AlbumsState();
}

class _AlbumsState extends State<_Albums> {
  final List<Album> _list = [];
  bool _done = false, _loading = false;
  String _sort = 'alphabeticalByName';
  Object? _err;

  @override
  void initState() {
    super.initState();
    _more();
  }

  Future<void> _more() async {
    if (_loading || _done) return;
    setState(() => _loading = true);
    try {
      final r = await Api.I.albums(_sort, size: 60, offset: _list.length);
      _list.addAll(r);
      _done = r.length < 60;
      _err = null;
    } catch (e) {
      _err = e;
    }
    if (mounted) setState(() => _loading = false);
  }

  void _setSort(String s) {
    setState(() {
      _sort = s;
      _list.clear();
      _done = false;
    });
    _more();
  }

  @override
  Widget build(BuildContext context) {
    if (_list.isEmpty && _err != null) {
      return EmptyState('Server not reachable.', icon: Icons.cloud_off_rounded, action: TextButton(onPressed: _more, child: const Text('Retry')));
    }
    final w = MediaQuery.sizeOf(context).width;
    final cols = (w / 170).floor().clamp(2, 10);
    return NotificationListener<ScrollNotification>(
      onNotification: (n) {
        if (n.metrics.pixels > n.metrics.maxScrollExtent - 600) _more();
        return false;
      },
      child: CustomScrollView(slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Wrap(spacing: 8, children: [
              for (final (k, l) in [
                ('alphabeticalByName', 'A–Z'),
                ('newest', 'Recently added'),
                ('recent', 'Recently played'),
                ('frequent', 'Most played'),
                ('starred', 'Favorites'),
              ])
                ChoiceChip(label: Text(l), selected: _sort == k, onSelected: (_) => _setSort(k)),
            ]),
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          sliver: SliverGrid.builder(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: cols, childAspectRatio: 0.78, crossAxisSpacing: 12, mainAxisSpacing: 12),
            itemCount: _list.length,
            itemBuilder: (_, i) => LayoutBuilder(builder: (_, cs) => AlbumCard(_list[i], size: cs.maxWidth)),
          ),
        ),
        SliverToBoxAdapter(
          child: _loading
              ? const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator(strokeWidth: 2)))
              : const SizedBox(height: 24),
        ),
      ]),
    );
  }
}

class _Artists extends StatelessWidget {
  const _Artists();
  @override
  Widget build(BuildContext context) => Loader<List<Artist>>(
        load: Api.I.artists,
        builder: (c, list, reload) => RefreshIndicator(
          onRefresh: reload,
          child: ListView.builder(
            itemCount: list.length,
            itemBuilder: (_, i) => ListTile(
              leading: Cover(list[i].coverArt, size: 44, radius: 22, icon: Icons.person_rounded),
              title: Text(list[i].name),
              subtitle: Text('${list[i].albumCount} albums'),
              onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ArtistPage(list[i].id))),
            ),
          ),
        ),
      );
}

class OfflineTab extends StatelessWidget {
  const OfflineTab({super.key});
  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Offline.I,
        builder: (c, _) {
          final o = Offline.I;
          if (o.songs.isEmpty && o.kept.isEmpty && o.progress.isEmpty) {
            return const EmptyState(
                'Open a playlist or album and tap the download icon to keep it offline. New songs in it get downloaded automatically.',
                icon: Icons.download_rounded);
          }
          return RefreshIndicator(
            onRefresh: o.syncKept,
            child: ListView(children: [
              if (o.progress.isNotEmpty)
                ListTile(
                  leading: const SizedBox(width: 48, child: Center(child: CircularProgressIndicator(strokeWidth: 2))),
                  title: Text('Downloading ${o.progress.length} songs'),
                ),
              ListTile(
                leading: const _IconBox(Icons.download_done_rounded),
                title: Text('All downloaded songs (${o.songs.length})'),
                subtitle: Text(fmtBytes(o.usedBytes)),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const DownloadedPage())),
              ),
              for (final k in o.kept)
                ListTile(
                  leading: Cover(k.coverArt, size: 48, icon: k.type == 'album' ? Icons.album_rounded : Icons.queue_music_rounded),
                  title: Text(k.name),
                  subtitle: Text('${o.keptSongs(k).length} of ${k.songIds.length} songs'),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => KeptPage(k))),
                ),
            ]),
          );
        },
      );
}
