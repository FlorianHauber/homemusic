import 'package:flutter/material.dart';

import '../audio/player.dart';
import '../core/api.dart';
import '../core/models.dart';
import '../core/offline.dart';
import 'common.dart';

/// Header + play/shuffle/offline/share actions + song list. Used by albums,
/// playlists, favorites and offline collections.
class SongListPage extends StatelessWidget {
  const SongListPage({
    super.key,
    required this.title,
    required this.subtitle,
    required this.coverArt,
    required this.songs,
    this.keepType,
    this.keepId,
    this.shareId,
    this.numbered = false,
    this.onRefresh,
    this.icon = Icons.album_rounded,
    this.scaffold = true,
  });
  final bool scaffold;
  final String title, subtitle;
  final String? coverArt, keepType, keepId, shareId;
  final List<Song> songs;
  final bool numbered;
  final Future<void> Function()? onRefresh;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final wide = MediaQuery.sizeOf(context).width > 700;
    final header = Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Flex(
        direction: wide ? Axis.horizontal : Axis.vertical,
        crossAxisAlignment: wide ? CrossAxisAlignment.end : CrossAxisAlignment.center,
        children: [
          Cover(coverArt, size: wide ? 200 : 220, radius: 10, icon: icon),
          const SizedBox(width: 20, height: 16),
          Flexible(
            fit: FlexFit.loose,
            child: Column(
              crossAxisAlignment: wide ? CrossAxisAlignment.start : CrossAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(title,
                    textAlign: wide ? TextAlign.start : TextAlign.center,
                    style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                Text(subtitle, style: TextStyle(color: cs.outline)),
                const SizedBox(height: 12),
                Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  FilledButton.icon(
                      onPressed: songs.isEmpty ? null : () => Player.I.play(songs),
                      icon: const Icon(Icons.play_arrow_rounded),
                      label: const Text('Play')),
                  FilledButton.tonalIcon(
                      onPressed: songs.isEmpty ? null : () => Player.I.play(songs, shuffle: true),
                      icon: const Icon(Icons.shuffle_rounded),
                      label: const Text('Shuffle')),
                  if (keepId != null && Offline.I.supported) _KeepButton(keepType!, keepId!, title, coverArt, songs),
                  if (shareId != null)
                    IconButton(
                        tooltip: 'Share link',
                        onPressed: () => shareLink(context, shareId!, title),
                        icon: const Icon(Icons.link_rounded)),
                  PopupMenuButton<String>(
                    onSelected: (v) {
                      if (v == 'next') Player.I.playNext(songs);
                      if (v == 'queue') Player.I.addToQueue(songs);
                      if (v == 'playlist') addToPlaylistDialog(context, songs);
                      if (v == 'on') pickDeviceAndPlay(context, songs);
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: 'next', child: Text('Play next')),
                      PopupMenuItem(value: 'queue', child: Text('Add to queue')),
                      PopupMenuItem(value: 'playlist', child: Text('Add to playlist')),
                      PopupMenuItem(value: 'on', child: Text('Play on…')),
                    ],
                  ),
                ]),
              ],
            ),
          ),
        ],
      ),
    );
    final list = ListView.builder(
      itemCount: songs.length + 2,
      itemBuilder: (c, i) {
        if (i == 0) return header;
        if (i == songs.length + 1) return const SizedBox(height: 24);
        final s = songs[i - 1];
        return SongTile(s,
            showCover: !numbered, leadingNumber: numbered ? s.track : null, onTap: () => Player.I.play(songs, start: i - 1));
      },
    );
    final body = onRefresh == null ? list : RefreshIndicator(onRefresh: onRefresh!, child: list);
    return scaffold ? Scaffold(appBar: AppBar(), body: body) : body;
  }
}

class _KeepButton extends StatelessWidget {
  const _KeepButton(this.type, this.id, this.name, this.cover, this.songs);
  final String type, id, name;
  final String? cover;
  final List<Song> songs;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Offline.I,
        builder: (context, _) {
          final kept = Offline.I.isKept(id);
          final pending = songs.where((s) => Offline.I.progress.containsKey(s.id)).length;
          return IconButton(
            tooltip: kept ? 'Kept offline' : 'Keep offline',
            isSelected: kept,
            onPressed: () async {
              if (kept) {
                if (await confirm(context, 'Remove from phone?', 'Stop keeping "$name" offline. Songs saved on their own stay.',
                    ok: 'Remove')) {
                  Offline.I.unkeep(id);
                }
              } else {
                Offline.I.keep(type, id, name, cover, songs);
                if (context.mounted) toast(context, 'Downloading ${songs.length} songs. New songs follow automatically.');
              }
            },
            icon: pending > 0
                ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                : Icon(kept ? Icons.download_done_rounded : Icons.download_rounded),
          );
        },
      );
}

class AlbumPage extends StatelessWidget {
  const AlbumPage(this.id, {super.key});
  final String id;
  @override
  Widget build(BuildContext context) => Scaffold(appBar: AppBar(), body: Loader<(Album, List<Song>)>(
        load: () => Api.I.album(id),
        builder: (c, d, reload) {
          final (a, songs) = d;
          final mins = songs.fold<int>(0, (n, s) => n + s.duration) ~/ 60;
          return SongListPage(
            title: a.name,
            subtitle: [a.artist, if (a.year > 0) '${a.year}', '${songs.length} songs · $mins min'].join(' · '),
            coverArt: a.coverArt,
            songs: songs,
            keepType: 'album',
            keepId: a.id,
            shareId: a.id,
            numbered: true,
            onRefresh: reload,
            scaffold: false,
          );
        },
      ));
}

class PlaylistPage extends StatelessWidget {
  const PlaylistPage(this.id, {super.key});
  final String id;
  @override
  Widget build(BuildContext context) => Scaffold(appBar: AppBar(), body: Loader<(Playlist, List<Song>)>(
        load: () => Api.I.playlist(id),
        builder: (c, d, reload) {
          final (p, songs) = d;
          return SongListPage(
            title: p.name,
            subtitle: '${songs.length} songs · ${fmtDuration(p.duration)}',
            coverArt: p.coverArt,
            songs: songs,
            keepType: 'playlist',
            keepId: p.id,
            shareId: p.id,
            onRefresh: reload,
            icon: Icons.queue_music_rounded,
            scaffold: false,
          );
        },
      ));
}

class FavoritesPage extends StatelessWidget {
  const FavoritesPage({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(appBar: AppBar(), body: Loader<List<Song>>(
        load: Api.I.starredSongs,
        builder: (c, songs, reload) => SongListPage(
          title: 'Favorites',
          subtitle: '${songs.length} songs',
          coverArt: null,
          songs: songs,
          onRefresh: reload,
          icon: Icons.favorite_rounded,
          scaffold: false,
        ),
      ));
}

class KeptPage extends StatelessWidget {
  const KeptPage(this.kept, {super.key});
  final Kept kept;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Offline.I,
        builder: (c, _) {
          final songs = Offline.I.keptSongs(kept);
          return SongListPage(
            title: kept.name,
            subtitle: 'Saved on phone · ${songs.length} of ${kept.songIds.length} songs',
            coverArt: kept.coverArt,
            songs: songs,
            keepType: kept.type,
            keepId: kept.id,
          );
        },
      );
}

class DownloadedPage extends StatelessWidget {
  const DownloadedPage({super.key});
  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Offline.I,
        builder: (c, _) {
          final songs = Offline.I.songs.values.toList()..sort((a, b) => a.title.compareTo(b.title));
          return SongListPage(
            title: 'All downloaded songs',
            subtitle: '${songs.length} songs · ${fmtBytes(Offline.I.usedBytes)}',
            coverArt: null,
            songs: songs,
            icon: Icons.download_done_rounded,
          );
        },
      );
}

class ArtistPage extends StatelessWidget {
  const ArtistPage(this.id, {super.key});
  final String id;
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(),
        body: Loader<(Artist, List<Album>, List<Song>)>(
          load: () async {
            final (a, albums) = await Api.I.artist(id);
            return (a, albums, await Api.I.topSongs(a.name));
          },
          builder: (c, d, reload) {
            final (a, albums, top) = d;
            final w = MediaQuery.sizeOf(context).width;
            final cols = (w / 170).floor().clamp(2, 8);
            return CustomScrollView(slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Row(children: [
                    Cover(a.coverArt, size: 88, radius: 44, icon: Icons.person_rounded),
                    const SizedBox(width: 16),
                    Expanded(
                        child: Text(a.name,
                            style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700))),
                  ]),
                ),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Wrap(spacing: 8, children: [
                    FilledButton.icon(
                        onPressed: () async {
                          final all = <Song>[];
                          for (final al in albums) {
                            all.addAll((await Api.I.album(al.id)).$2);
                          }
                          Player.I.play(all, shuffle: true);
                        },
                        icon: const Icon(Icons.shuffle_rounded),
                        label: const Text('Shuffle')),
                    if (top.isNotEmpty)
                      FilledButton.tonalIcon(
                          onPressed: () => Player.I.startRadio(top.first),
                          icon: const Icon(Icons.radio_rounded),
                          label: const Text('Radio')),
                  ]),
                ),
              ),
              if (top.isNotEmpty) ...[
                const SliverToBoxAdapter(child: SectionTitle('Top songs')),
                SliverList.builder(
                  itemCount: top.length.clamp(0, 5),
                  itemBuilder: (_, i) => SongTile(top[i], onTap: () => Player.I.play(top, start: i)),
                ),
              ],
              const SliverToBoxAdapter(child: SectionTitle('Albums')),
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                sliver: SliverGrid.builder(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: cols, childAspectRatio: 0.78, crossAxisSpacing: 12, mainAxisSpacing: 12),
                  itemCount: albums.length,
                  itemBuilder: (_, i) => LayoutBuilder(builder: (_, cs) => AlbumCard(albums[i], size: cs.maxWidth)),
                ),
              ),
              const SliverToBoxAdapter(child: SizedBox(height: 24)),
            ]);
          },
        ),
      );
}
