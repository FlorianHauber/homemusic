import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:url_launcher/url_launcher.dart';

import '../audio/player.dart';
import '../core/api.dart';
import '../core/connect.dart';
import '../core/models.dart';
import '../core/offline.dart';
import '../core/store.dart';
import '../core/updater.dart';
import 'accounts.dart';
import 'common.dart';
import 'now_playing.dart';
import 'videos.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  bool? _battery;
  bool _admin = false;

  @override
  void initState() {
    super.initState();
    Api.I.me().then((m) => mounted ? setState(() => _admin = m.admin) : null);
    if (isAndroid) {
      Permission.ignoreBatteryOptimizations.isGranted.then((v) => mounted ? setState(() => _battery = v) : null);
    }
    Updater.I.check(force: true);
  }

  @override
  Widget build(BuildContext context) {
    final s = Store.I;
    final cs = Theme.of(context).colorScheme;
    Widget head(String t) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 24, 16, 4),
          child: Text(t, style: TextStyle(color: cs.primary, fontWeight: FontWeight.w600, fontSize: 13)),
        );
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListenableBuilder(
        listenable: Listenable.merge([s, Updater.I, Offline.I]),
        builder: (context, _) => ListView(padding: const EdgeInsets.only(bottom: 32), children: [
          head('Account'),
          ListTile(
            leading: const Icon(Icons.person_outline_rounded),
            title: Text(s.user),
            subtitle: Text(Api.I.base),
            trailing: TextButton(
              onPressed: () async {
                if (await confirm(context, 'Log out?', 'Downloads stay on this device.', ok: 'Log out')) {
                  await Player.I.pause();
                  Connect.I.stop();
                  await s.logout();
                  if (context.mounted) Navigator.of(context, rootNavigator: true).popUntil((r) => r.isFirst);
                }
              },
              child: const Text('Log out'),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.devices_rounded),
            title: const Text('Device name'),
            subtitle: Text('${s.deviceName} · shown in Connect on your other devices'),
            onTap: () async {
              final v = await promptText(context, 'Device name', 'e.g. Florian\'s phone', initial: s.deviceName);
              if (v != null) s.deviceName = v;
            },
          ),
          ListTile(
            leading: const Icon(Icons.language_rounded),
            title: const Text('Web player'),
            subtitle: Text('${Api.I.base}/player · same account, any browser'),
            onTap: () => launchUrl(Uri.parse('${Api.I.base}/player/'), mode: LaunchMode.externalApplication),
          ),
          head('Playback'),
          SwitchListTile(
            secondary: const Icon(Icons.graphic_eq_rounded),
            title: const Text('Volume leveling'),
            subtitle: const Text('All songs play equally loud (ReplayGain)'),
            value: s.replayGain,
            onChanged: (v) {
              s.replayGain = v;
              Player.I.applyEffects();
            },
          ),
          if (isAndroid) ...[
            SwitchListTile(
              secondary: const Icon(Icons.volume_up_rounded),
              title: const Text('Loudness boost'),
              subtitle: const Text('Louder overall, for quiet headphones and speakers'),
              value: s.loudnessBoost,
              onChanged: (v) {
                s.loudnessBoost = v;
                Player.I.applyEffects();
              },
            ),
            ListTile(
              leading: const Icon(Icons.equalizer_rounded),
              title: const Text('Equalizer'),
              subtitle: Text(s.eqEnabled ? 'On' : 'Off'),
              onTap: () => showModalBottomSheet(context: context, showDragHandle: true, builder: (_) => const EqualizerSheet()),
            ),
          ],
          ListTile(
            leading: const Icon(Icons.blur_linear_rounded),
            title: const Text('Fade between songs'),
            subtitle: Slider(
              value: s.fadeSec,
              max: 12,
              divisions: 12,
              label: s.fadeSec == 0 ? 'Off' : '${s.fadeSec.round()} s',
              onChanged: (v) => s.fadeSec = v,
            ),
            trailing: Text(s.fadeSec == 0 ? 'Off' : '${s.fadeSec.round()} s'),
          ),
          if (isAndroid)
            ListTile(
              leading: const Icon(Icons.battery_saver_outlined),
              title: const Text('Keep music playing'),
              subtitle: Text(_battery == true
                  ? 'Battery optimization is off for homemusic'
                  : 'Android may stop playback after a while in the background. Allow homemusic to ignore battery optimization so music keeps playing with the screen off.'),
              trailing: _battery == true ? const Icon(Icons.check_rounded) : null,
              onTap: () async {
                await Permission.ignoreBatteryOptimizations.request();
                final v = await Permission.ignoreBatteryOptimizations.isGranted;
                if (mounted) setState(() => _battery = v);
              },
            ),
          if (Offline.I.supported) ...[
            head('Storage'),
            SwitchListTile(
              secondary: const Icon(Icons.cached_rounded),
              title: const Text('Smart cache'),
              subtitle: Text('Keeps songs you play so replays need no internet · ${fmtBytes(Offline.I.cacheBytes)} used'),
              value: s.smartCache,
              onChanged: (v) => s.smartCache = v,
            ),
            ListTile(
              leading: const Icon(Icons.cleaning_services_outlined),
              title: const Text('Clear cache'),
              onTap: () async {
                await Offline.I.clearCache();
                if (context.mounted) toast(context, 'Cache cleared');
              },
            ),
            ListTile(
              leading: const Icon(Icons.download_done_rounded),
              title: const Text('Saved on phone'),
              subtitle: Text('${Offline.I.songs.length} songs · ${fmtBytes(Offline.I.usedBytes)}'),
            ),
          ],
          if (!kIsWeb || s.user.isNotEmpty)
            ListTile(
              leading: const Icon(Icons.password_rounded),
              title: const Text('Change password'),
              onTap: () => changeOwnPassword(context),
            ),
          if (_admin)
            ListTile(
              leading: const Icon(Icons.manage_accounts_outlined),
              title: const Text('Accounts'),
              subtitle: const Text('Add people, reset passwords'),
              onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AccountsPage())),
            ),
          head('Server'),
          ListTile(
            leading: const Icon(Icons.sync_rounded),
            title: const Text('Synced playlists'),
            subtitle: const Text('Spotify and YouTube playlists the server downloads'),
            onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SyncedPlaylistsPage())),
          ),
          ListTile(
            leading: const Icon(Icons.downloading_rounded),
            title: const Text('Torrents on server'),
            subtitle: const Text('Search and download music, movies and shows'),
            onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const TorrentsPage())),
          ),
          if (Updater.I.supported) ...[
            head('App'),
            _UpdateTile(),
          ],
          if (kIsWeb) ...[
            head('App'),
            ListTile(
              leading: const Icon(Icons.android_rounded),
              title: const Text('Get the app'),
              subtitle: Text('${Api.I.base}/#download'),
              onTap: () => launchUrl(Uri.parse('${Api.I.base}/#download')),
            ),
          ],
        ]),
      ),
    );
  }
}

class _UpdateTile extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final u = Updater.I;
    if (u.progress != null) {
      return ListTile(
        leading: const Icon(Icons.system_update_rounded),
        title: const Text('Downloading update'),
        subtitle: LinearProgressIndicator(value: u.progress! > 0 ? u.progress : null),
      );
    }
    final tile = ListTile(
      leading: const Icon(Icons.system_update_rounded),
      title: Text(u.hasUpdate ? 'Update available (${u.availableName})' : 'Check for updates'),
      subtitle: Text(u.error ?? (u.hasUpdate ? 'Tap to install' : 'Up to date (${u.currentName}, build ${u.current})')),
      onTap: () async {
        if (u.hasUpdate) {
          await u.install();
        } else {
          await u.check(force: true);
          if (context.mounted && !u.hasUpdate) toast(context, u.error ?? 'Up to date');
        }
      },
    );
    if (!u.hasUpdate || defaultTargetPlatform != TargetPlatform.android) return tile;
    // When Android says "App not installed", the installed app was signed with another
    // key (homemusic 1.x): uninstall it once, then install from the browser link.
    return Column(mainAxisSize: MainAxisSize.min, children: [
      tile,
      ListTile(
        leading: const Icon(Icons.open_in_browser_rounded),
        title: const Text('Download the update in the browser'),
        subtitle: const Text('If the update does not install. "App not installed": uninstall homemusic once, then install it.'),
        onTap: () => launchUrl(Uri.parse(u.browserApkUrl), mode: LaunchMode.externalApplication),
      ),
    ]);
  }
}

// ============================================================== synced playlists
class SyncedPlaylistsPage extends StatefulWidget {
  const SyncedPlaylistsPage({super.key, this.initialUrl});
  final String? initialUrl;
  @override
  State<SyncedPlaylistsPage> createState() => _SyncedPlaylistsPageState();
}

class _SyncedPlaylistsPageState extends State<SyncedPlaylistsPage> {
  Key _k = UniqueKey();

  @override
  void initState() {
    super.initState();
    if (widget.initialUrl != null) WidgetsBinding.instance.addPostFrameCallback((_) => _add(widget.initialUrl));
  }

  Future<void> _add([String? url]) async {
    final r = await showDialog<(String, String)>(context: context, builder: (_) => _AddPlaylistDialog(url: url));
    if (r == null || r.$1.isEmpty) return;
    try {
      final name = await Api.I.addSyncedPlaylist(r.$1, r.$2);
      if (mounted) {
        toast(context, 'Added "$name". Songs the server has are copied, the rest download within a few minutes.');
        setState(() => _k = UniqueKey());
      }
    } catch (e) {
      if (mounted) toast(context, '$e');
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Synced playlists')),
        floatingActionButton: FloatingActionButton.extended(
            onPressed: _add, icon: const Icon(Icons.add_rounded), label: const Text('Add playlist')),
        body: Loader<List<SyncedPlaylist>>(
          key: _k,
          load: Api.I.syncedPlaylists,
          builder: (c, list, reload) => list.isEmpty
              ? const EmptyState('Paste a Spotify or YouTube playlist link. The server downloads its songs and keeps them in sync.',
                  icon: Icons.sync_rounded)
              : RefreshIndicator(
                  onRefresh: reload,
                  child: ListView(padding: const EdgeInsets.only(bottom: 88), children: [
                    for (final p in list)
                      ListTile(
                        leading: Icon(p.url.contains('spotify') ? Icons.album_rounded : Icons.smart_display_outlined),
                        title: Text(p.name),
                        subtitle: Text('${p.songs} songs${p.reused > 0 ? ' · ${p.reused} already on the server' : ''}'
                            '${p.failed > 0 ? ' · ${p.failed} not found' : ''}'),
                        trailing: IconButton(
                          tooltip: 'Stop syncing',
                          icon: const Icon(Icons.sync_disabled_rounded),
                          onPressed: () async {
                            if (await confirm(context, 'Stop syncing "${p.name}"?', 'Already downloaded songs stay on the server.',
                                ok: 'Stop syncing')) {
                              try {
                                await Api.I.removeSyncedPlaylist(p.name);
                                reload();
                              } catch (e) {
                                if (context.mounted) toast(context, '$e');
                              }
                            }
                          },
                        ),
                        onTap: () => launchUrl(Uri.parse(p.url), mode: LaunchMode.externalApplication),
                      ),
                  ]),
                ),
        ),
      );
}

/// Link + name, and before adding: how many songs the server has already
/// (copied into the playlist) and how many would be downloaded.
class _AddPlaylistDialog extends StatefulWidget {
  const _AddPlaylistDialog({this.url});
  final String? url;
  @override
  State<_AddPlaylistDialog> createState() => _AddPlaylistDialogState();
}

class _AddPlaylistDialogState extends State<_AddPlaylistDialog> {
  late final _l = TextEditingController(text: widget.url ?? '');
  final _n = TextEditingController();
  Timer? _t;
  String _checked = '';
  PlaylistCheck? _r;
  String? _err;
  bool _busy = false;

  static final _link = RegExp(r'open\.spotify\.com/\S*playlist/|youtube\.com/\S*[?&]list=|youtube\.com/watch_videos|youtu\.be/\S*[?&]list=');

  @override
  void initState() {
    super.initState();
    if (widget.url != null) _check();
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  Future<void> _check() async {
    final url = _l.text.trim();
    if (url == _checked) return;
    _checked = url;
    if (!_link.hasMatch(url)) {
      setState(() {
        _r = null;
        _err = null;
      });
      return;
    }
    setState(() {
      _busy = true;
      _err = null;
      _r = null;
    });
    try {
      final r = await Api.I.playlistCheck(url);
      if (mounted && _checked == url) setState(() => _r = r);
    } catch (e) {
      if (mounted && _checked == url) setState(() => _err = '$e');
    } finally {
      if (mounted && _checked == url) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final r = _r;
    return AlertDialog(
      title: const Text('Add playlist'),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        TextField(
            controller: _l,
            autofocus: widget.url == null,
            decoration: const InputDecoration(labelText: 'Playlist link', hintText: 'Spotify or YouTube playlist link'),
            onChanged: (_) {
              _t?.cancel();
              _t = Timer(const Duration(milliseconds: 500), _check);
            }),
        const SizedBox(height: 8),
        TextField(controller: _n, decoration: const InputDecoration(labelText: 'Name (optional)')),
        const SizedBox(height: 16),
        if (_busy)
          const Row(children: [
            SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
            SizedBox(width: 10),
            Text('Checking which songs the server has…'),
          ])
        else if (_err != null)
          Text(_err!, style: TextStyle(color: cs.error))
        else if (r != null) ...[
          Text('${r.tracks} songs', style: const TextStyle(fontWeight: FontWeight.w700)),
          Text('${r.onServer} on the server already: copied, not downloaded'
              '${r.yours > 0 ? ' (${r.yours} in your library)' : ''}'),
          Text('${r.download} to download'),
          if (r.examples.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text('New: ${r.examples.join(', ')}${r.download > r.examples.length ? ', …' : ''}',
                  maxLines: 3, overflow: TextOverflow.ellipsis, style: TextStyle(color: cs.outline, fontSize: 12)),
            ),
        ],
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(context, (_l.text.trim(), _n.text.trim())), child: const Text('Add')),
      ],
    );
  }
}

// ============================================================== login
class LoginPage extends StatefulWidget {
  const LoginPage({super.key, required this.onDone});
  final VoidCallback onDone;
  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  late final _server = TextEditingController(text: kIsWeb ? Uri.base.origin : Store.I.server);
  late final _user = TextEditingController(text: Store.I.user);
  final _pass = TextEditingController();
  bool _busy = false, _advanced = false;
  String? _err;

  Future<void> _login() async {
    setState(() {_busy = true; _err = null;});
    final server = Api.normalizeServer(_server.text);
    await Store.I.setLogin(server, _user.text.trim(), _pass.text);
    Api.I.configure();
    try {
      await Api.I.ping();
      widget.onDone();
    } catch (e) {
      await Store.I.logout();
      setState(() => _err = e is ApiError && e.code == 40 ? 'Wrong username or password' : 'Server not reachable ($e)');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(32),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 380),
            child: AutofillGroup(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Icon(Icons.graphic_eq_rounded, size: 48, color: cs.primary),
                const SizedBox(height: 12),
                Text('homemusic',
                    textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w800)),
                const SizedBox(height: 32),
                TextField(
                  controller: _user,
                  autofillHints: const [AutofillHints.username],
                  decoration: const InputDecoration(labelText: 'Username', border: OutlineInputBorder()),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _pass,
                  obscureText: true,
                  autofillHints: const [AutofillHints.password],
                  decoration: const InputDecoration(labelText: 'Password', border: OutlineInputBorder()),
                  onSubmitted: (_) => _login(),
                ),
                if (_advanced || Api.normalizeServer(_server.text) != kDefaultServer) ...[
                  const SizedBox(height: 12),
                  TextField(
                    controller: _server,
                    keyboardType: TextInputType.url,
                    decoration: const InputDecoration(labelText: 'Server URL', border: OutlineInputBorder()),
                  ),
                ] else
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                        onPressed: () => setState(() => _advanced = true),
                        child: Text('Server: ${Uri.parse(kDefaultServer).host}', style: TextStyle(color: cs.outline))),
                  ),
                if (_err != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_err!, style: TextStyle(color: cs.error))),
                const SizedBox(height: 20),
                FilledButton(
                  onPressed: _busy ? null : _login,
                  style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 16)),
                  child: _busy
                      ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Text('Log in'),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
