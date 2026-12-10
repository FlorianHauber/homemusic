import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../audio/player.dart';
import '../core/api.dart';
import '../core/connect.dart';
import '../core/models.dart';
import '../core/offline.dart';
import 'detail.dart';

void toast(BuildContext context, String msg) {
  final m = ScaffoldMessenger.maybeOf(context);
  m?.hideCurrentSnackBar();
  m?.showSnackBar(SnackBar(content: Text(msg), behavior: SnackBarBehavior.floating));
}

/// Album art (or a placeholder). Cached by id so changing auth salts don't refetch.
class Cover extends StatelessWidget {
  const Cover(this.id, {super.key, this.size = 48, this.radius = 6, this.icon = Icons.music_note_rounded});
  final String? id;
  final double size, radius;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final px = size <= 64 ? 150 : (size <= 200 ? 400 : 800);
    final ph = Container(
      width: size,
      height: size,
      color: cs.surfaceContainerHighest,
      child: Icon(icon, size: size * 0.4, color: cs.onSurfaceVariant),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: id == null
          ? ph
          : CachedNetworkImage(
              imageUrl: Api.I.coverUrl(id, px)!,
              cacheKey: 'cover-$id-$px',
              width: size,
              height: size,
              fit: BoxFit.cover,
              fadeInDuration: const Duration(milliseconds: 150),
              placeholder: (_, _) => ph,
              errorWidget: (_, _, _) => ph,
            ),
    );
  }
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key, this.trailing});
  final String text;
  final Widget? trailing;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 20, 8, 8),
        child: Row(children: [
          Expanded(child: Text(text, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600))),
          ?trailing,
        ]),
      );
}

class EmptyState extends StatelessWidget {
  const EmptyState(this.text, {super.key, this.icon = Icons.inbox_outlined, this.action});
  final String text;
  final IconData icon;
  final Widget? action;
  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 40, color: Theme.of(context).colorScheme.outline),
            const SizedBox(height: 12),
            Text(text, textAlign: TextAlign.center, style: TextStyle(color: Theme.of(context).colorScheme.outline)),
            if (action != null) ...[const SizedBox(height: 12), action!],
          ]),
        ),
      );
}

/// Loads [load] and shows a spinner, an error with retry, or [builder].
class Loader<T> extends StatefulWidget {
  const Loader({super.key, required this.load, required this.builder});
  final Future<T> Function() load;
  final Widget Function(BuildContext, T, Future<void> Function() reload) builder;
  @override
  State<Loader<T>> createState() => _LoaderState<T>();
}

class _LoaderState<T> extends State<Loader<T>> {
  T? _data;
  Object? _err;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    setState(() => _loading = _data == null);
    try {
      final d = await widget.load();
      if (mounted) setState(() {_data = d; _err = null; _loading = false;});
    } catch (e) {
      if (mounted) setState(() {_err = e; _loading = false;});
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    if (_data == null) {
      return RefreshIndicator(
        onRefresh: _reload,
        child: ListView(children: [
          const SizedBox(height: 120),
          EmptyState('Server not reachable.\nPull to retry, or use the Offline tab.\n\n${_err ?? ''}',
              icon: Icons.cloud_off_rounded, action: TextButton(onPressed: _reload, child: const Text('Retry'))),
        ]),
      );
    }
    return widget.builder(context, _data as T, _reload);
  }
}

class SongTile extends StatelessWidget {
  const SongTile(this.song, {super.key, required this.onTap, this.showCover = true, this.leadingNumber, this.trailing});
  final Song song;
  final VoidCallback onTap;
  final bool showCover;
  final int? leadingNumber;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: Listenable.merge([Player.I, Offline.I]),
      builder: (context, _) {
        final isCurrent = Player.I.current?.id == song.id;
        final saved = Offline.I.isSaved(song.id);
        final prog = Offline.I.progress[song.id];
        return ListTile(
          onTap: onTap,
          onLongPress: () => showSongMenu(context, song),
          contentPadding: const EdgeInsets.only(left: 16, right: 4),
          leading: showCover
              ? Cover(song.coverArt, size: 44)
              : SizedBox(
                  width: 28,
                  child: Text(leadingNumber == null || leadingNumber == 0 ? '' : '$leadingNumber',
                      textAlign: TextAlign.center, style: TextStyle(color: cs.outline))),
          title: Text(song.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: isCurrent ? cs.primary : null, fontWeight: isCurrent ? FontWeight.w600 : null)),
          subtitle: Row(children: [
            if (prog != null)
              Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: SizedBox(width: 10, height: 10, child: CircularProgressIndicator(strokeWidth: 1.5, value: prog > 0 ? prog : null)))
            else if (saved)
              Padding(padding: const EdgeInsets.only(right: 4), child: Icon(Icons.download_done_rounded, size: 14, color: cs.primary)),
            Expanded(child: Text(song.artist, maxLines: 1, overflow: TextOverflow.ellipsis)),
          ]),
          trailing: trailing ??
              IconButton(icon: const Icon(Icons.more_vert_rounded, size: 20), onPressed: () => showSongMenu(context, song)),
        );
      },
    );
  }
}

class AlbumCard extends StatelessWidget {
  const AlbumCard(this.album, {super.key, this.size = 148});
  final Album album;
  final double size;
  @override
  Widget build(BuildContext context) => InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => AlbumPage(album.id))),
        child: SizedBox(
          width: size,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Cover(album.coverArt, size: size, radius: 8, icon: Icons.album_rounded),
            const SizedBox(height: 6),
            Text(album.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w500)),
            Text(album.artist,
                maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: Theme.of(context).colorScheme.outline, fontSize: 12)),
          ]),
        ),
      );
}

class AlbumRow extends StatelessWidget {
  const AlbumRow(this.albums, {super.key});
  final List<Album> albums;
  @override
  Widget build(BuildContext context) => SizedBox(
        height: 200,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          itemCount: albums.length,
          separatorBuilder: (_, _) => const SizedBox(width: 12),
          itemBuilder: (_, i) => AlbumCard(albums[i]),
        ),
      );
}

Future<void> shareLink(BuildContext context, String id, String description) async {
  try {
    final url = await Api.I.share(id, description);
    await Clipboard.setData(ClipboardData(text: url));
    if (context.mounted) toast(context, 'Link copied: $url');
    await SharePlus.instance.share(ShareParams(text: '$description\n$url'));
  } catch (e) {
    if (context.mounted) toast(context, 'Could not create link: $e');
  }
}

Future<void> addToPlaylistDialog(BuildContext context, List<Song> songs) async {
  final lists = await Api.I.playlists().catchError((_) => <Playlist>[]);
  if (!context.mounted) return;
  final chosen = await showModalBottomSheet<Object>(
    context: context,
    showDragHandle: true,
    builder: (c) => ListView(shrinkWrap: true, children: [
      ListTile(leading: const Icon(Icons.add_rounded), title: const Text('New playlist'), onTap: () => Navigator.pop(c, 'new')),
      for (final p in lists)
        ListTile(leading: Cover(p.coverArt, size: 40), title: Text(p.name), onTap: () => Navigator.pop(c, p)),
    ]),
  );
  if (chosen == null || !context.mounted) return;
  try {
    if (chosen == 'new') {
      final name = await promptText(context, 'New playlist', 'Name');
      if (name == null || name.isEmpty) return;
      await Api.I.createPlaylist(name, [for (final s in songs) s.id]);
    } else {
      await Api.I.addToPlaylist((chosen as Playlist).id, [for (final s in songs) s.id]);
    }
    if (context.mounted) toast(context, 'Added');
  } catch (e) {
    if (context.mounted) toast(context, '$e');
  }
}

Future<String?> promptText(BuildContext context, String title, String hint, {String initial = '', String ok = 'OK'}) {
  final c = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: TextField(
          controller: c,
          autofocus: true,
          decoration: InputDecoration(hintText: hint),
          onSubmitted: (v) => Navigator.pop(ctx, v.trim())),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: Text(ok)),
      ],
    ),
  );
}

Future<bool> confirm(BuildContext context, String title, String body, {String ok = 'OK'}) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(title: Text(title), content: Text(body), actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(ok)),
      ]),
    ) ??
    false;

/// Long-press / ⋮ menu for a song.
Future<void> showSongMenu(BuildContext context, Song s) async {
  final p = Player.I;
  final off = Offline.I;
  await showModalBottomSheet(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (c) {
      void go(VoidCallback f) {
        Navigator.pop(c);
        f();
      }

      return SafeArea(
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            ListTile(
              leading: Cover(s.coverArt, size: 48),
              title: Text(s.title, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text('${s.artist} · ${s.album}', maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
            const Divider(height: 1),
            ListTile(
                leading: const Icon(Icons.playlist_play_rounded),
                title: const Text('Play next'),
                onTap: () => go(() {
                      p.playNext([s]);
                      toast(context, 'Plays next');
                    })),
            ListTile(
                leading: const Icon(Icons.queue_music_rounded),
                title: const Text('Add to queue'),
                onTap: () => go(() {
                      p.addToQueue([s]);
                      toast(context, 'Added to queue');
                    })),
            ListTile(
                leading: const Icon(Icons.radio_rounded),
                title: const Text('Start radio'),
                onTap: () => go(() => p.startRadio(s))),
            ListTile(
                leading: Icon(s.starred ? Icons.favorite_rounded : Icons.favorite_border_rounded),
                title: Text(s.starred ? 'Remove from favorites' : 'Add to favorites'),
                onTap: () => go(() => p.toggleStar(s))),
            ListTile(
                leading: const Icon(Icons.playlist_add_rounded),
                title: const Text('Add to playlist'),
                onTap: () => go(() => addToPlaylistDialog(context, [s]))),
            if (off.supported)
              off.isSaved(s.id)
                  ? ListTile(
                      leading: const Icon(Icons.delete_outline_rounded),
                      title: const Text('Remove from phone'),
                      onTap: () => go(() => off.removeSong(s.id)))
                  : ListTile(
                      leading: const Icon(Icons.download_rounded),
                      title: const Text('Save on phone'),
                      onTap: () => go(() => off.saveSong(s))),
            ListTile(
                leading: const Icon(Icons.cast_rounded),
                title: const Text('Play on…'),
                onTap: () => go(() => pickDeviceAndPlay(context, [s]))),
            ListTile(
                leading: const Icon(Icons.link_rounded),
                title: const Text('Share link'),
                onTap: () => go(() => shareLink(context, s.id, '${s.title} – ${s.artist}'))),
            if (s.albumId != null)
              ListTile(
                  leading: const Icon(Icons.album_outlined),
                  title: const Text('Go to album'),
                  onTap: () => go(() => Navigator.of(context).push(MaterialPageRoute(builder: (_) => AlbumPage(s.albumId!))))),
            if (s.artistId != null)
              ListTile(
                  leading: const Icon(Icons.person_outline_rounded),
                  title: const Text('Go to artist'),
                  onTap: () =>
                      go(() => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ArtistPage(s.artistId!))))),
          ]),
        ),
      );
    },
  );
}

Future<void> pickDeviceAndPlay(BuildContext context, List<Song> songs) async {
  await Connect.I.refresh();
  if (!context.mounted) return;
  final online = Connect.I.devices.where((d) => d.online).toList();
  if (online.isEmpty) {
    toast(context, 'No other devices online');
    return;
  }
  final d = await showModalBottomSheet<Device>(
    context: context,
    showDragHandle: true,
    builder: (c) => ListView(shrinkWrap: true, children: [
      const Padding(padding: EdgeInsets.fromLTRB(16, 0, 16, 8), child: Text('Play on')),
      for (final d in online)
        ListTile(leading: Icon(deviceIcon(d.platform)), title: Text(d.name), onTap: () => Navigator.pop(c, d)),
    ]),
  );
  if (d != null) {
    try {
      await Connect.I.playOn(d, songs);
      if (context.mounted) toast(context, 'Playing on ${d.name}');
    } catch (e) {
      if (context.mounted) toast(context, 'Could not reach ${d.name}: $e');
    }
  }
}

IconData deviceIcon(String platform) => switch (platform) {
      'android' => Icons.smartphone_rounded,
      'web' => Icons.language_rounded,
      _ => Icons.computer_rounded,
    };
