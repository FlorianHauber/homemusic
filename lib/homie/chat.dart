import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:just_audio/just_audio.dart' as ja;
import 'package:record/record.dart';
import 'package:url_launcher/url_launcher.dart';

import '../audio/player.dart';
import '../core/api.dart';
import '../core/fs.dart';
import '../core/models.dart';
import '../core/store.dart';
import '../ui/common.dart';
import 'homie_settings.dart';

class HMsg {
  int? id;
  final String role;
  String content;
  Map<String, dynamic> meta;
  String thinking = '';
  final List<Map<String, dynamic>> tools = [];
  String? status;
  bool streaming;
  HMsg(this.role, this.content, {this.id, Map<String, dynamic>? meta, this.streaming = false}) : meta = meta ?? {} {
    thinking = '${this.meta['thinking'] ?? ''}';
    for (final t in this.meta['tools'] as List? ?? []) {
      tools.add({...(t as Map).cast<String, dynamic>(), 'done': true});
    }
  }
  List<Map> get files => [for (final f in meta['files'] as List? ?? []) f as Map];
  List<String> get approvals => [for (final a in meta['approvals'] as List? ?? []) '$a'];
}

class HomiePage extends StatefulWidget {
  const HomiePage({super.key, this.shareText, this.shareFiles});
  final String? shareText;
  final List<({String name, List<int> bytes, String? mime})>? shareFiles;
  @override
  State<HomiePage> createState() => HomiePageState();
}

class HomiePageState extends State<HomiePage> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final _scaffold = GlobalKey<ScaffoldState>();
  final List<HMsg> _msgs = [];
  final List<Map> _attach = [];
  final Map<String, Map> _approvals = {};
  List<Map> _convs = [];
  List<Map> _models = [];
  String? _cid;
  String _mode = 'chat';
  bool _busy = false, _uploading = false, _offline = false;
  String _search = '';
  int _pending = 0;
  Timer? _flushT, _runningT;
  StreamSubscription? _stream;
  final _rec = AudioRecorder();
  bool _recording = false, _holdToTalk = false;
  final _tts = ja.AudioPlayer();
  String? _speaking;

  @override
  void initState() {
    super.initState();
    _loadMeta();
    if (widget.shareText != null) _input.text = widget.shareText!;
    if (widget.shareFiles != null) {
      for (final f in widget.shareFiles!) {
        _upload(f.name, f.bytes, f.mime);
      }
    }
  }

  /// Called by the app when something is shared into Homie while it is open.
  void receiveShare(String? text, List<({String name, List<int> bytes, String? mime})> files) {
    if (text != null) _input.text = text;
    for (final f in files) {
      _upload(f.name, f.bytes, f.mime);
    }
  }

  @override
  void dispose() {
    _flushT?.cancel();
    _runningT?.cancel();
    _stream?.cancel();
    _rec.dispose();
    _tts.dispose();
    super.dispose();
  }

  Future<void> _loadMeta() async {
    try {
      final m = await Api.I.homieGet('/api/models') as Map;
      final st = await Api.I.homieGet('/api/status') as Map;
      if (!mounted) return;
      setState(() {
        _models = [for (final x in m['models'] as List) x as Map];
        _pending = (st['approvals'] as num?)?.toInt() ?? 0;
        _offline = false;
      });
      await _loadConvs();
    } catch (e) {
      if (mounted) setState(() => _offline = true);
    }
  }

  Future<void> _loadConvs() async {
    try {
      final l = await Api.I.homieGet('/api/conversations', {'q': _search}) as List;
      if (mounted) setState(() => _convs = [for (final c in l) c as Map]);
    } catch (_) {}
  }

  Future<void> _open(String id) async {
    _stream?.cancel();
    _runningT?.cancel();
    try {
      final c = await Api.I.homieGet('/api/conversations/$id') as Map;
      await _loadApprovals();
      if (!mounted) return;
      setState(() {
        _cid = id;
        _busy = false;
        _mode = '${c['mode'] ?? 'chat'}' == 'voice' ? 'chat' : '${c['mode'] ?? 'chat'}';
        _msgs
          ..clear()
          ..addAll([
            for (final m in c['messages'] as List)
              HMsg('${(m as Map)['role']}', '${m['content'] ?? ''}', id: m['id'] as int?, meta: (m['meta'] as Map?)?.cast<String, dynamic>())
          ]);
      });
      _toBottom(jump: true);
      if (c['running'] == true) {
        setState(() => _msgs.add(HMsg('assistant', '', streaming: true)..status = 'Still answering…'));
        _runningT = Timer(const Duration(seconds: 2), () => _open(id));
      }
    } catch (e) {
      if (mounted) toast(context, '$e');
    }
  }

  Future<void> _loadApprovals() async {
    for (final s in ['pending', 'sent', 'rejected', 'failed']) {
      try {
        for (final a in await Api.I.homieGet('/api/approvals', {'status': s}) as List) {
          _approvals['${(a as Map)['id']}'] = a;
        }
      } catch (_) {}
    }
  }

  void _newChat() {
    _stream?.cancel();
    _runningT?.cancel();
    setState(() {
      _cid = null;
      _msgs.clear();
      _busy = false;
      _attach.clear();
    });
  }

  void _toBottom({bool jump = false}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      final max = _scroll.position.maxScrollExtent;
      if (jump) {
        _scroll.jumpTo(max);
      } else if (max - _scroll.offset < 400) {
        _scroll.animateTo(max, duration: const Duration(milliseconds: 150), curve: Curves.easeOut);
      }
    });
  }

  void _flush() {
    if (_flushT?.isActive ?? false) return;
    _flushT = Timer(const Duration(milliseconds: 60), () {
      if (mounted) setState(() {});
      _toBottom();
    });
  }

  // ------------------------------------------------------------- sending
  Future<void> _send([String? override]) async {
    final text = (override ?? _input.text).trim();
    if ((text.isEmpty && _attach.isEmpty) || _busy || _uploading) return;
    final files = List.of(_attach);
    _input.clear();
    final user = HMsg('user', text, meta: {'files': files});
    final bot = HMsg('assistant', '', streaming: true)..status = 'Thinking…';
    setState(() {
      _msgs.addAll([user, bot]);
      _attach.clear();
      _busy = true;
    });
    _toBottom(jump: true);
    final body = {
      'conversation_id': _cid,
      'text': text,
      'files': [for (final f in files) f['id']],
      'model': Store.I.homieModel.isEmpty ? null : Store.I.homieModel,
      'mode': _mode,
    };
    final done = Completer<void>();
    _stream = Api.I.homieChat(body).listen(
      (ev) => _event(ev, user, bot),
      onError: (e) {
        bot.meta['error'] = e is ApiError ? e.message : 'Can\'t reach Homie. Check your internet connection.';
        if (!done.isCompleted) done.complete();
      },
      onDone: () {
        if (!done.isCompleted) done.complete();
      },
      cancelOnError: true,
    );
    await done.future;
    bot.streaming = false;
    bot.status = null;
    if (mounted) setState(() => _busy = false);
    _loadConvs();
    if (Store.I.voiceReplies && bot.content.isNotEmpty && bot.meta['error'] == null) _speak(bot);
  }

  void _event(Map<String, dynamic> ev, HMsg user, HMsg bot) {
    switch (ev['type']) {
      case 'conversation':
        _cid = '${ev['id']}';
      case 'user_saved':
        user.id = ev['id'] as int?;
      case 'status':
        bot.status = '${ev['text']}';
      case 'compute':
        bot.meta['model_name'] = ev['model_name'];
        bot.meta['compute'] = ev['where'];
        bot.status = null;
      case 'thinking':
        bot.thinking += '${ev['text']}';
      case 'delta':
        bot.content += '${ev['text']}';
        bot.status = null;
      case 'retract':
        final n = (ev['chars'] as num? ?? 0).toInt();
        bot.content = bot.content.substring(0, (bot.content.length - n).clamp(0, bot.content.length));
        bot.thinking += '${ev['as_thinking'] ?? ''}';
      case 'tool':
        bot.tools.add({'name': ev['name'], 'label': ev['label'], 'done': false});
        bot.status = null;
      case 'tool_done':
        final t = bot.tools.lastWhere((t) => t['name'] == ev['name'] && t['done'] == false, orElse: () => {});
        t['done'] = true;
      case 'file':
        (bot.meta['files'] ??= <dynamic>[]) as List;
        (bot.meta['files'] as List).add(ev['file']);
      case 'approval':
        (bot.meta['approvals'] ??= <dynamic>[]) as List;
        (bot.meta['approvals'] as List).add(ev['id']);
        _loadApprovals().then((_) => mounted ? setState(() {}) : null);
      case 'action':
        _runAction((ev['action'] as Map).cast<String, dynamic>());
      case 'memory':
        if (mounted) toast(context, 'Remembered: ${ev['text']}');
      case 'error':
        bot.meta['error'] = ev['error'];
      case 'done':
        final m = (ev['message'] as Map).cast<String, dynamic>();
        bot.id = m['id'] as int?;
        bot.content = '${m['content'] ?? bot.content}';
        bot.meta = (m['meta'] as Map).cast<String, dynamic>();
        if (bot.thinking.isEmpty) bot.thinking = '${bot.meta['thinking'] ?? ''}';
    }
    _flush();
  }

  Future<void> _stop() async {
    if (_cid != null) {
      try {
        await Api.I.homiePost('/api/chat/stop', {'conversation_id': _cid});
      } catch (_) {}
    }
  }

  // ------------------------------------------------------------- music actions
  Future<void> _runAction(Map<String, dynamic> a) async {
    if (a['type'] != 'music') return;
    final p = Player.I;
    final q = '${a['query'] ?? ''}';
    try {
      switch (a['command']) {
        case 'play':
          final kind = '${a['kind'] ?? 'any'}';
          final shuffle = a['shuffle'] == true;
          final r = await Api.I.search(q);
          List<Song> songs = [];
          if (kind == 'playlist') {
            final pl = (await Api.I.playlists()).where((x) => x.name.toLowerCase().contains(q.toLowerCase())).firstOrNull;
            if (pl != null) songs = (await Api.I.playlist(pl.id)).$2;
          } else if (kind == 'album' && r.albums.isNotEmpty) {
            songs = (await Api.I.album(r.albums.first.id)).$2;
          } else if ((kind == 'artist' || (kind == 'any' && r.artists.isNotEmpty && r.artists.first.name.toLowerCase() == q.toLowerCase())) &&
              r.artists.isNotEmpty) {
            final (_, albums) = await Api.I.artist(r.artists.first.id);
            for (final al in albums) {
              songs.addAll((await Api.I.album(al.id)).$2);
            }
            songs.shuffle();
          } else {
            songs = r.songs;
            if (songs.isEmpty && r.albums.isNotEmpty) songs = (await Api.I.album(r.albums.first.id)).$2;
          }
          if (songs.isEmpty) {
            if (mounted) toast(context, 'Nothing found for "$q"');
          } else {
            await p.play(songs, shuffle: shuffle);
          }
        case 'radio':
          final r = await Api.I.search(q);
          if (r.songs.isNotEmpty) await p.startRadio(r.songs.first);
        default:
          switch ('${a['command']}'.toLowerCase()) {
            case 'pause' || 'stop':
              await p.pause();
            case 'resume' || 'play':
              await p.resume();
            case 'next' || 'skip':
              await p.next();
            case 'previous' || 'prev' || 'back':
              await p.prev();
            case 'shuffle':
              await p.toggleShuffle();
          }
      }
    } catch (e) {
      if (mounted) toast(context, 'Music: $e');
    }
  }

  // ------------------------------------------------------------- attachments
  Future<void> _upload(String name, List<int> bytes, String? mime) async {
    setState(() => _uploading = true);
    try {
      final r = await Api.I.homieUpload('/api/files', bytes, name: name, mime: mime, q: {if (_cid != null) 'conv': _cid!}) as Map;
      if (mounted) setState(() => _attach.add(r));
    } catch (e) {
      if (mounted) toast(context, 'Upload failed: $e');
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  Future<void> _pickAttachment() async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (!kIsWeb && (isAndroid || isIOS))
            ListTile(leading: const Icon(Icons.photo_camera_outlined), title: const Text('Camera'), onTap: () => Navigator.pop(c, 'camera')),
          ListTile(leading: const Icon(Icons.photo_outlined), title: const Text('Photos'), onTap: () => Navigator.pop(c, 'photos')),
          ListTile(leading: const Icon(Icons.attach_file_rounded), title: const Text('File'), onTap: () => Navigator.pop(c, 'file')),
        ]),
      ),
    );
    if (choice == null) return;
    if (choice == 'file') {
      for (final f in await FilePicker.pickFiles()) {
        await _upload(f.name, await f.readAsBytes(), null);
      }
    } else {
      final picker = ImagePicker();
      final imgs = choice == 'camera'
          ? [if (await picker.pickImage(source: ImageSource.camera, maxWidth: 2400, imageQuality: 85) case final x?) x]
          : await picker.pickMultiImage(maxWidth: 2400, imageQuality: 85);
      for (final x in imgs) {
        await _upload(x.name, await x.readAsBytes(), x.mimeType ?? 'image/jpeg');
      }
    }
  }

  // ------------------------------------------------------------- voice
  Future<void> _recStart({bool hold = false}) async {
    if (_recording || _busy) return;
    if (!await _rec.hasPermission()) {
      if (mounted) toast(context, 'Microphone permission needed');
      return;
    }
    final path = Fs.supported ? '${Fs.cache}/homie-rec.m4a' : '';
    await _rec.start(const RecordConfig(encoder: kIsWeb ? AudioEncoder.opus : AudioEncoder.aacLc, numChannels: 1), path: path);
    setState(() {_recording = true; _holdToTalk = hold;});
  }

  Future<void> _recStop() async {
    if (!_recording) return;
    final hold = _holdToTalk;
    final out = await _rec.stop();
    setState(() => _recording = false);
    if (out == null) return;
    List<int>? bytes;
    if (kIsWeb) {
      bytes = (await http.get(Uri.parse(out))).bodyBytes;
    } else {
      bytes = await Fs.readBytes(out);
    }
    if (bytes == null || bytes.length < 2000) return;
    setState(() => _uploading = true);
    try {
      final r = await Api.I.homieUpload('/api/transcribe', bytes, mime: kIsWeb ? 'audio/webm' : 'audio/mp4') as Map;
      final text = '${r['text'] ?? ''}'.trim();
      if (text.isEmpty) {
        if (mounted) toast(context, 'Didn\'t catch that');
      } else if (hold) {
        setState(() => _uploading = false);
        await _send(text);
      } else {
        _input.text = (_input.text.isEmpty ? '' : '${_input.text} ') + text;
      }
    } catch (e) {
      if (mounted) toast(context, '$e');
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  Future<void> _speak(HMsg m) async {
    if (_speaking == m.content) {
      await _tts.stop();
      setState(() => _speaking = null);
      return;
    }
    setState(() => _speaking = m.content);
    try {
      final r = await Api.I.homiePost('/api/tts', {'text': _plain(m.content)}, const Duration(minutes: 2)) as Map;
      if (r['audio'] == null) throw ApiError('No voice available');
      final wasPlaying = Player.I.playing;
      if (wasPlaying) await Player.I.pause();
      await _tts.setUrl(Api.I.homieUrl('${r['audio']}'));
      await _tts.play();
      await _tts.processingStateStream.firstWhere((s) => s == ja.ProcessingState.completed || s == ja.ProcessingState.idle);
      if (wasPlaying) await Player.I.resume();
    } catch (e) {
      if (mounted) toast(context, '$e');
    } finally {
      if (mounted && _speaking == m.content) setState(() => _speaking = null);
    }
  }

  String _plain(String md) => md.replaceAll(RegExp(r'[*_`#>|]'), '').replaceAll(RegExp(r'\[([^\]]*)\]\([^)]*\)'), r'$1');

  // ------------------------------------------------------------- message actions
  Future<void> _editResend(HMsg m) async {
    if (m.id == null || _cid == null || _busy) return;
    final t = await promptText(context, 'Edit & resend', 'Message', initial: m.content, ok: 'Send');
    if (t == null || t.isEmpty) return;
    await Api.I.homiePost('/api/conversations/$_cid/truncate', {'message_id': m.id});
    final i = _msgs.indexOf(m);
    setState(() => _msgs.removeRange(i, _msgs.length));
    await _send(t);
  }

  Future<void> _regenerate(HMsg m) async {
    final i = _msgs.indexOf(m);
    final user = _msgs.sublist(0, i).lastWhere((x) => x.role == 'user', orElse: () => HMsg('user', ''));
    if (user.id == null || _cid == null || _busy) return;
    await Api.I.homiePost('/api/conversations/$_cid/truncate', {'message_id': user.id});
    final ui = _msgs.indexOf(user);
    setState(() => _msgs.removeRange(ui, _msgs.length));
    _attach.addAll(user.files);
    await _send(user.content);
  }

  // ------------------------------------------------------------- UI
  String get _modelName {
    final id = Store.I.homieModel.isEmpty ? 'auto' : Store.I.homieModel;
    return '${_models.where((m) => m['id'] == id).firstOrNull?['name'] ?? 'Auto'}';
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      key: _scaffold,
      drawer: _drawer(),
      appBar: AppBar(
        title: InkWell(
          onTap: _pickModel,
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              const Text('Homie', style: TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(width: 8),
              Text(_modelName, style: TextStyle(fontSize: 14, color: cs.outline)),
              Icon(Icons.expand_more_rounded, size: 18, color: cs.outline),
            ]),
          ),
        ),
        actions: [
          IconButton(
            tooltip: Store.I.voiceReplies ? 'Voice replies on' : 'Voice replies off',
            icon: Icon(Store.I.voiceReplies ? Icons.volume_up_rounded : Icons.volume_off_outlined),
            onPressed: () => setState(() => Store.I.voiceReplies = !Store.I.voiceReplies),
          ),
          IconButton(tooltip: 'New chat', icon: const Icon(Icons.edit_square), onPressed: _newChat),
          IconButton(
            tooltip: 'Homie settings',
            icon: Badge(isLabelVisible: _pending > 0, label: Text('$_pending'), child: const Icon(Icons.tune_rounded)),
            onPressed: () async {
              await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const HomieSettingsPage()));
              _loadMeta();
            },
          ),
        ],
      ),
      body: _offline
          ? EmptyState('Can\'t reach Homie. Check your internet connection.',
              icon: Icons.cloud_off_rounded, action: TextButton(onPressed: _loadMeta, child: const Text('Retry')))
          : Column(children: [
              Expanded(
                child: _msgs.isEmpty
                    ? _empty()
                    : ListView.builder(
                        controller: _scroll,
                        padding: const EdgeInsets.fromLTRB(12, 8, 12, 16),
                        itemCount: _msgs.length,
                        itemBuilder: (_, i) => _bubble(_msgs[i]),
                      ),
              ),
              _composer(),
            ]),
    );
  }

  Widget _empty() {
    final cs = Theme.of(context).colorScheme;
    const ideas = ['Wie wird das Wetter morgen?', 'Spiel was Entspanntes', 'Fass meine WhatsApp-Chats zusammen', 'Erinnere mich morgen um 9 an den Müll'];
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.auto_awesome_rounded, size: 40, color: cs.primary),
          const SizedBox(height: 12),
          Text('Message Homie', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 16),
          Wrap(spacing: 8, runSpacing: 8, alignment: WrapAlignment.center, children: [
            for (final t in ideas) ActionChip(label: Text(t), onPressed: () => _send(t)),
          ]),
        ]),
      ),
    );
  }

  Widget _bubble(HMsg m) {
    final cs = Theme.of(context).colorScheme;
    if (m.role == 'user') {
      return Align(
        alignment: Alignment.centerRight,
        child: GestureDetector(
          onLongPress: () => _userMenu(m),
          child: Container(
            margin: const EdgeInsets.only(left: 48, top: 8, bottom: 8),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(color: cs.primaryContainer, borderRadius: BorderRadius.circular(18)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              if (m.files.isNotEmpty) Wrap(spacing: 6, runSpacing: 6, children: [for (final f in m.files) _fileChip(f)]),
              if (m.content.isNotEmpty) SelectableText(m.content, style: TextStyle(color: cs.onPrimaryContainer)),
            ]),
          ),
        ),
      );
    }
    final err = m.meta['error'];
    final secs = m.meta['seconds'];
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 8, right: 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (m.thinking.trim().isNotEmpty)
          Theme(
            data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
            child: ExpansionTile(
              tilePadding: EdgeInsets.zero,
              dense: true,
              visualDensity: VisualDensity.compact,
              leading: Icon(Icons.psychology_outlined, size: 18, color: cs.outline),
              title: Text(m.streaming && m.content.isEmpty ? 'Thinking…' : 'Thoughts', style: TextStyle(color: cs.outline, fontSize: 13)),
              children: [
                Text(m.thinking.trim(), style: TextStyle(color: cs.outline, fontSize: 13)),
              ],
            ),
          ),
        if (m.tools.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Wrap(spacing: 6, runSpacing: 4, children: [
              for (final t in m.tools)
                Chip(
                  visualDensity: VisualDensity.compact,
                  avatar: t['done'] == true
                      ? Icon(Icons.check_rounded, size: 16, color: cs.primary)
                      : const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
                  label: Text('${t['label'] ?? t['name']}', style: const TextStyle(fontSize: 12)),
                ),
            ]),
          ),
        if (m.status != null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(children: [
              const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
              const SizedBox(width: 8),
              Flexible(child: Text(m.status!, style: TextStyle(color: cs.outline))),
            ]),
          ),
        if (m.content.isNotEmpty)
          MarkdownBody(
            data: m.content,
            selectable: true,
            onTapLink: (_, href, _) => href == null ? null : launchUrl(Uri.parse(href), mode: LaunchMode.externalApplication),
            styleSheet: MarkdownStyleSheet.fromTheme(Theme.of(context)).copyWith(
              p: const TextStyle(fontSize: 15, height: 1.45),
              code: TextStyle(fontFamily: 'monospace', backgroundColor: cs.surfaceContainerHighest, fontSize: 13),
              codeblockDecoration: BoxDecoration(color: cs.surfaceContainerHighest, borderRadius: BorderRadius.circular(8)),
            ),
          ),
        if (m.files.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Wrap(spacing: 6, runSpacing: 6, children: [for (final f in m.files) _fileChip(f)]),
          ),
        for (final a in m.approvals) _approvalCard(a),
        if (err != null && err != 'stopped')
          Padding(padding: const EdgeInsets.only(top: 6), child: Text('$err', style: TextStyle(color: cs.error))),
        if (!m.streaming)
          Row(children: [
            Text(
              [
                if (m.meta['model_name'] != null) '${m.meta['model_name']}',
                if (m.meta['compute'] != null) {'rig': 'PC', 'local': 'server', 'pc': 'PC', 'server': 'server'}['${m.meta['compute']}'] ?? '${m.meta['compute']}',
                if (secs != null) '${secs}s',
                if (err == 'stopped') 'stopped',
              ].join(' · '),
              style: TextStyle(color: cs.outline, fontSize: 11),
            ),
            const Spacer(),
            if (m.content.isNotEmpty) ...[
              IconButton(
                visualDensity: VisualDensity.compact,
                iconSize: 18,
                tooltip: 'Copy',
                icon: const Icon(Icons.copy_rounded),
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: m.content));
                  toast(context, 'Copied');
                },
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                iconSize: 18,
                tooltip: 'Read aloud',
                icon: Icon(_speaking == m.content ? Icons.stop_rounded : Icons.volume_up_outlined),
                onPressed: () => _speak(m),
              ),
            ],
            if (m == _msgs.last && !_busy)
              IconButton(
                visualDensity: VisualDensity.compact,
                iconSize: 18,
                tooltip: 'Regenerate',
                icon: const Icon(Icons.refresh_rounded),
                onPressed: () => _regenerate(m),
              ),
          ]),
      ]),
    );
  }

  Widget _fileChip(Map f) {
    final isImg = f['kind'] == 'image';
    final url = Api.I.homieUrl('${f['url']}');
    return InkWell(
      onTap: () => launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication),
      borderRadius: BorderRadius.circular(8),
      child: isImg
          ? ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Image.network(Api.I.homieUrl('${f['url']}?thumb=1'), width: 140, height: 140, fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => Chip(label: Text('${f['name']}'))),
            )
          : Chip(avatar: const Icon(Icons.description_outlined, size: 18), label: Text('${f['name']}')),
    );
  }

  Widget _approvalCard(String id) {
    final a = _approvals[id];
    if (a == null) return const SizedBox();
    final cs = Theme.of(context).colorScheme;
    final pending = a['status'] == 'pending';
    final msg = a['kind'] == 'message';
    final text = TextEditingController(text: '${a['text'] ?? ''}');
    return Card(
      margin: const EdgeInsets.only(top: 8),
      elevation: 0,
      color: cs.surfaceContainerHigh,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(msg ? 'WhatsApp to ${a['chat_name']}' : 'React ${a['emoji']} in ${a['chat_name']}',
              style: const TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          if (msg && pending)
            TextField(controller: text, maxLines: null, decoration: const InputDecoration(isDense: true))
          else
            Text(msg ? '${a['text']}' : '${a['reason'] ?? ''}'),
          const SizedBox(height: 8),
          if (pending)
            Row(mainAxisAlignment: MainAxisAlignment.end, children: [
              TextButton(onPressed: () => _decide(id, false), child: const Text('Discard')),
              const SizedBox(width: 8),
              FilledButton(onPressed: () => _decide(id, true, msg ? text.text : null), child: Text(msg ? 'Send' : 'React')),
            ])
          else
            Text({'sent': 'Sent', 'rejected': 'Discarded', 'failed': 'Failed: ${a['result']}'}['${a['status']}'] ?? '${a['status']}',
                style: TextStyle(color: cs.outline)),
        ]),
      ),
    );
  }

  Future<void> _decide(String id, bool ok, [String? text]) async {
    try {
      final r = await Api.I.homiePost('/api/approvals/$id/${ok ? 'approve' : 'reject'}', {if (text != null) 'text': text}) as Map;
      setState(() => _approvals[id] = r);
    } catch (e) {
      if (mounted) toast(context, '$e');
    }
  }

  void _userMenu(HMsg m) {
    showModalBottomSheet(
      context: context,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
              leading: const Icon(Icons.copy_rounded),
              title: const Text('Copy'),
              onTap: () {
                Navigator.pop(c);
                Clipboard.setData(ClipboardData(text: m.content));
              }),
          if (m.id != null && !_busy)
            ListTile(
                leading: const Icon(Icons.edit_outlined),
                title: const Text('Edit & resend'),
                onTap: () {
                  Navigator.pop(c);
                  _editResend(m);
                }),
        ]),
      ),
    );
  }

  Widget _composer() {
    final cs = Theme.of(context).colorScheme;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (_attach.isNotEmpty || _uploading)
            SizedBox(
              height: 44,
              child: ListView(scrollDirection: Axis.horizontal, children: [
                for (final f in _attach)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: InputChip(
                      label: Text('${f['name']}', overflow: TextOverflow.ellipsis),
                      onDeleted: () => setState(() => _attach.remove(f)),
                    ),
                  ),
                if (_uploading) const Padding(padding: EdgeInsets.all(12), child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))),
              ]),
            ),
          Row(children: [
            for (final (k, l, i) in [('reasoning', 'Think harder', Icons.psychology_outlined), ('research', 'Deep research', Icons.travel_explore_rounded)])
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: FilterChip(
                  visualDensity: VisualDensity.compact,
                  avatar: Icon(i, size: 16),
                  label: Text(l, style: const TextStyle(fontSize: 12)),
                  selected: _mode == k,
                  onSelected: (v) => setState(() => _mode = v ? k : 'chat'),
                ),
              ),
          ]),
          const SizedBox(height: 4),
          Container(
            decoration: BoxDecoration(color: cs.surfaceContainerHigh, borderRadius: BorderRadius.circular(24)),
            child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              IconButton(icon: const Icon(Icons.add_rounded), onPressed: _busy ? null : _pickAttachment),
              Expanded(
                child: TextField(
                  controller: _input,
                  minLines: 1,
                  maxLines: 6,
                  textInputAction: TextInputAction.newline,
                  decoration: InputDecoration(
                    hintText: _recording ? 'Listening…' : 'Message Homie',
                    border: InputBorder.none,
                    contentPadding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  onSubmitted: (_) => _send(),
                ),
              ),
              if (_busy)
                IconButton(icon: const Icon(Icons.stop_circle_rounded), color: cs.primary, onPressed: _stop)
              else
                ListenableBuilder(
                  listenable: _input,
                  builder: (c, _) => _input.text.trim().isEmpty && _attach.isEmpty
                      ? Tooltip(
                          message: 'Tap to dictate, hold to talk',
                          child: GestureDetector(
                            onLongPressStart: (_) => _recStart(hold: true),
                            onLongPressEnd: (_) => _recStop(),
                            child: IconButton(
                              icon: Icon(_recording ? Icons.stop_rounded : Icons.mic_none_rounded, color: _recording ? cs.error : null),
                              onPressed: () => _recording ? _recStop() : _recStart(),
                            ),
                          ),
                        )
                      : IconButton(icon: const Icon(Icons.arrow_upward_rounded), color: cs.primary, onPressed: _send),
                ),
            ]),
          ),
        ]),
      ),
    );
  }

  Future<void> _pickModel() async {
    if (_models.isEmpty) await _loadMeta();
    if (!mounted) return;
    final cur = Store.I.homieModel.isEmpty ? 'auto' : Store.I.homieModel;
    final id = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (c) => SafeArea(
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            for (final m in _models)
              ListTile(
                leading: Icon(switch ('${m['where']}') {
                  'pc' => Icons.memory_rounded,
                  'server' => Icons.dns_outlined,
                  _ => Icons.auto_awesome_outlined,
                }),
                title: Text('${m['name']}'),
                subtitle: Text([
                  switch ('${m['where']}') { 'pc' => 'On your PC (GPU)', 'server' => 'On the server (CPU)', _ => '' },
                  '${m['desc'] ?? ''}',
                ].where((s) => s.isNotEmpty).join(' · ')),
                trailing: m['id'] == cur ? const Icon(Icons.check_rounded) : null,
                onTap: () => Navigator.pop(c, '${m['id']}'),
              ),
          ]),
        ),
      ),
    );
    if (id != null) setState(() => Store.I.homieModel = id == 'auto' ? '' : id);
  }

  Widget _drawer() => Drawer(
        child: SafeArea(
          child: Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
              child: SearchBar(
                hintText: 'Search chats',
                elevation: const WidgetStatePropertyAll(0),
                leading: const Icon(Icons.search_rounded),
                onChanged: (v) {
                  _search = v;
                  _loadConvs();
                },
              ),
            ),
            ListTile(
                leading: const Icon(Icons.edit_square),
                title: const Text('New chat'),
                onTap: () {
                  Navigator.pop(context);
                  _newChat();
                }),
            const Divider(height: 1),
            Expanded(
              child: _convs.isEmpty
                  ? const EmptyState('No chats yet')
                  : ListView(children: [
                      for (final c in _convs)
                        ListTile(
                          selected: c['id'] == _cid,
                          title: Text('${c['title'] ?? 'Chat'}'.isEmpty ? 'Chat' : '${c['title']}', maxLines: 1, overflow: TextOverflow.ellipsis),
                          subtitle: Text(_ago((c['updated'] as num?)?.toInt() ?? 0)),
                          onTap: () {
                            Navigator.pop(context);
                            _open('${c['id']}');
                          },
                          onLongPress: () => _convMenu(c),
                        ),
                    ]),
            ),
          ]),
        ),
      );

  String _ago(int ts) {
    final d = DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(ts * 1000));
    if (d.inDays >= 30) return 'Older';
    if (d.inDays >= 7) return 'Last 30 days';
    if (d.inDays >= 2) return 'Last 7 days';
    if (d.inDays >= 1) return 'Yesterday';
    return 'Today';
  }

  void _convMenu(Map c) {
    showModalBottomSheet(
      context: context,
      builder: (s) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            leading: const Icon(Icons.edit_outlined),
            title: const Text('Rename chat'),
            onTap: () async {
              Navigator.pop(s);
              final t = await promptText(context, 'Rename chat', 'Title', initial: '${c['title'] ?? ''}');
              if (t != null && t.isNotEmpty) {
                await Api.I.homiePost('/api/conversations/${c['id']}/rename', {'title': t});
                _loadConvs();
              }
            },
          ),
          ListTile(
            leading: const Icon(Icons.delete_outline_rounded),
            title: const Text('Delete'),
            onTap: () async {
              Navigator.pop(s);
              await Api.I.homiePost('/api/conversations/${c['id']}/delete');
              if (c['id'] == _cid) _newChat();
              _loadConvs();
            },
          ),
        ]),
      ),
    );
  }
}
