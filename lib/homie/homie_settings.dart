import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/api.dart';
import '../ui/common.dart';

class HomieSettingsPage extends StatefulWidget {
  const HomieSettingsPage({super.key});
  @override
  State<HomieSettingsPage> createState() => _HomieSettingsPageState();
}

class _HomieSettingsPageState extends State<HomieSettingsPage> {
  Map _s = {}, _status = {}, _wa = {};
  List<Map> _models = [], _mem = [], _auto = [], _rem = [], _appr = [];
  bool _loading = true;
  String? _err;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await Future.wait([
        Api.I.homieGet('/api/settings'),
        Api.I.homieGet('/api/status'),
        Api.I.homieGet('/api/models'),
        Api.I.homieGet('/api/memories'),
        Api.I.homieGet('/api/automations'),
        Api.I.homieGet('/api/reminders'),
        Api.I.homieGet('/api/approvals', {'status': 'pending'}),
      ]);
      if (!mounted) return;
      setState(() {
        _s = r[0] as Map;
        _status = r[1] as Map;
        _wa = (_status['wa'] as Map?) ?? {};
        _models = [for (final m in (r[2] as Map)['models'] as List) m as Map];
        _mem = [for (final m in r[3] as List) m as Map];
        _auto = [for (final m in r[4] as List) m as Map];
        _rem = [for (final m in r[5] as List) m as Map];
        _appr = [for (final m in r[6] as List) m as Map];
        _loading = false;
        _err = null;
      });
    } catch (e) {
      if (mounted) setState(() {_loading = false; _err = '$e';});
    }
  }

  Future<void> _set(String k, Object v) async {
    try {
      final r = await Api.I.homiePost('/api/settings', {k: v}) as Map;
      setState(() => _s = r);
    } catch (e) {
      if (mounted) toast(context, '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    Widget head(String t) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 24, 16, 4),
          child: Text(t, style: TextStyle(color: cs.primary, fontWeight: FontWeight.w600, fontSize: 13)),
        );
    if (_loading) return Scaffold(appBar: AppBar(title: const Text('Homie settings')), body: const Center(child: CircularProgressIndicator()));
    if (_err != null) {
      return Scaffold(appBar: AppBar(title: const Text('Homie settings')), body: EmptyState(_err!, icon: Icons.cloud_off_rounded));
    }
    final rig = (_status['rig'] as Map?) ?? {};
    final plugins = (_s['plugins'] as Map?) ?? {};
    final pcModels = _models.where((m) => m['where'] == 'pc').toList();
    return Scaffold(
      appBar: AppBar(title: const Text('Homie settings')),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(padding: const EdgeInsets.only(bottom: 32), children: [
          if (_appr.isNotEmpty) ...[
            head('Waiting for your OK'),
            for (final a in _appr)
              ListTile(
                leading: const Icon(Icons.mark_chat_unread_outlined),
                title: Text(a['kind'] == 'message' ? 'To ${a['chat_name']}' : 'React ${a['emoji']} in ${a['chat_name']}'),
                subtitle: Text('${a['kind'] == 'message' ? a['text'] : a['reason']}', maxLines: 3, overflow: TextOverflow.ellipsis),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  IconButton(icon: const Icon(Icons.close_rounded), onPressed: () => _decide(a, false)),
                  IconButton(icon: Icon(Icons.send_rounded, color: cs.primary), onPressed: () => _decide(a, true)),
                ]),
              ),
          ],
          head('Status'),
          ListTile(
            leading: const Icon(Icons.memory_rounded),
            title: const Text('Gaming PC'),
            subtitle: Text(rig['online'] == true
                ? (rig['gaming'] == true ? 'Online · gaming (${rig['game'] ?? 'game'})' : 'Online')
                : 'Sleeping or off. Otherwise the slower server model answers while it sleeps.'),
            trailing: rig['online'] == true
                ? null
                : TextButton(
                    onPressed: () async {
                      toast(context, 'Waking the PC…');
                      try {
                        await Api.I.homiePost('/api/rig/wake', {}, const Duration(seconds: 120));
                      } catch (_) {}
                      _load();
                    },
                    child: const Text('Wake')),
          ),
          ListTile(
            leading: const Icon(Icons.chat_outlined),
            title: const Text('WhatsApp'),
            subtitle: Text(_wa['logged_in'] == true ? 'Linked as ${_wa['name'] ?? _wa['jid']}' : 'Not linked'),
            trailing: _wa['logged_in'] == true ? null : TextButton(onPressed: _pair, child: const Text('Link')),
          ),
          ListTile(
            leading: const Icon(Icons.speed_rounded),
            title: const Text('Server load'),
            subtitle: Text(((_status['server'] as Map?)?['load'] as List? ?? []).join(' · ')),
          ),
          head('Models'),
          ListTile(
            leading: const Icon(Icons.auto_awesome_outlined),
            title: const Text('Default model'),
            subtitle: Text('${_models.where((m) => m['id'] == (_s['default_model'] ?? 'auto')).firstOrNull?['name'] ?? _s['default_model']}'),
            onTap: () => _choose('Default model', _models, '${_s['default_model'] ?? 'auto'}', (id) => _set('default_model', id)),
          ),
          if (pcModels.isNotEmpty)
            ListTile(
              leading: const Icon(Icons.memory_rounded),
              title: const Text('Model for "Auto"'),
              subtitle: Text('${_s['rig_default_model']}'),
              onTap: () => _choose('Default PC model', pcModels, 'pc:${_s['rig_default_model']}',
                  (id) => _set('rig_default_model', id.substring(3))),
            ),
          SwitchListTile(
            secondary: const Icon(Icons.power_settings_new_rounded),
            title: const Text('Wake the PC for AI work'),
            subtitle: const Text('Otherwise the slower server model answers while it sleeps'),
            value: _s['wake_rig'] == true,
            onChanged: (v) => _set('wake_rig', v),
          ),
          head('Tools'),
          for (final (k, l, i) in [
            ('web', 'Web search & pages', Icons.travel_explore_rounded),
            ('files', 'Files (read, create PDFs and documents)', Icons.description_outlined),
            ('whatsapp', 'WhatsApp (read, drafts need your OK)', Icons.chat_outlined),
            ('music', 'Music control', Icons.music_note_rounded),
            ('reminders', 'Reminders', Icons.alarm_rounded),
            ('weather', 'Weather', Icons.wb_sunny_outlined),
            ('memory', 'Memory', Icons.bookmark_outline_rounded),
            ('automations', 'Automations (scheduled agents)', Icons.schedule_rounded),
          ])
            SwitchListTile(
              secondary: Icon(i),
              title: Text(l),
              value: plugins[k] != false,
              onChanged: (v) => _set('plugins', {k: v}),
            ),
          head('Notifications'),
          SwitchListTile(
            secondary: const Icon(Icons.mic_none_rounded),
            title: const Text('Push voice-note transcripts'),
            subtitle: const Text('Via the ntfy app (server ntfy.hauber.beer)'),
            value: _s['notify_voice_notes'] == true,
            onChanged: (v) => _set('notify_voice_notes', v),
          ),
          SwitchListTile(
            secondary: const Icon(Icons.groups_outlined),
            title: const Text('…also from group chats'),
            value: _s['notify_voice_groups'] == true,
            onChanged: _s['notify_voice_notes'] == true ? (v) => _set('notify_voice_groups', v) : null,
          ),
          head('Automations & reminders'),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 16),
            child: Text(
                'Homie runs these on its own at the set time (it wakes the PC if needed) and pushes the result to your phone. You can also just ask in chat: "Jeden Morgen um 7 das Wetter und meine Termine".',
                style: TextStyle(fontSize: 12)),
          ),
          for (final a in _auto)
            ListTile(
              leading: Switch(
                value: a['enabled'] == 1 || a['enabled'] == true,
                onChanged: (v) async {
                  await Api.I.homiePost('/api/automations/${a['id']}/toggle', {'enabled': v});
                  _load();
                },
              ),
              title: Text('${a['name']}'),
              subtitle: Text('${_days('${a['days']}')} · ${a['time']}'),
              trailing: PopupMenuButton<String>(
                onSelected: (v) async {
                  if (v == 'edit') return _editAutomation(a);
                  await Api.I.homiePost('/api/automations/${a['id']}/$v');
                  if (v == 'run' && mounted) toast(context, 'Running. The result arrives as a notification.');
                  _load();
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'edit', child: Text('Edit')),
                  PopupMenuItem(value: 'run', child: Text('Run now')),
                  PopupMenuItem(value: 'delete', child: Text('Delete')),
                ],
              ),
              onTap: () => _editAutomation(a),
            ),
          ListTile(leading: const Icon(Icons.add_rounded), title: const Text('New automation'), onTap: () => _editAutomation(null)),
          if (_rem.isNotEmpty) ...[
            head('Upcoming reminders'),
            for (final r in _rem)
              ListTile(
                leading: const Icon(Icons.alarm_rounded),
                title: Text('${r['text']}'),
                subtitle: Text(_fmtTs((r['due'] as num).toInt())),
                trailing: IconButton(
                  icon: const Icon(Icons.close_rounded),
                  onPressed: () async {
                    await Api.I.homiePost('/api/reminders/${r['id']}/cancel');
                    _load();
                  },
                ),
              ),
          ],
          head('Memory'),
          if (_mem.isEmpty)
            const ListTile(title: Text('Nothing saved yet. Tell Homie things like "merk dir, dass ich in Wien studiere".')),
          for (final m in _mem)
            ListTile(
              title: Text('${m['text']}'),
              trailing: IconButton(
                icon: const Icon(Icons.delete_outline_rounded),
                onPressed: () async {
                  await Api.I.homiePost('/api/memories/${m['id']}/delete');
                  _load();
                },
              ),
            ),
          ListTile(
            leading: const Icon(Icons.add_rounded),
            title: const Text('Add memory'),
            onTap: () async {
              final t = await promptText(context, 'Add memory', 'Something Homie should know');
              if (t != null && t.isNotEmpty) {
                await Api.I.homiePost('/api/memories', {'text': t});
                _load();
              }
            },
          ),
        ]),
      ),
    );
  }

  String _days(String d) => switch (d) {
        'daily' => 'Every day',
        'mon,tue,wed,thu,fri' => 'Weekdays',
        'sat,sun' => 'Weekends',
        _ => d,
      };

  String _fmtTs(int ts) {
    final d = DateTime.fromMillisecondsSinceEpoch(ts * 1000);
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(d.day)}.${two(d.month)}. ${two(d.hour)}:${two(d.minute)}';
  }

  Future<void> _decide(Map a, bool ok) async {
    try {
      await Api.I.homiePost('/api/approvals/${a['id']}/${ok ? 'approve' : 'reject'}');
    } catch (e) {
      if (mounted) toast(context, '$e');
    }
    _load();
  }

  Future<void> _choose(String title, List<Map> models, String cur, void Function(String) set) async {
    final id = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 8), child: Text(title)),
          for (final m in models)
            ListTile(
              title: Text('${m['name']}'),
              subtitle: Text('${m['desc'] ?? ''}'),
              trailing: m['id'] == cur ? const Icon(Icons.check_rounded) : null,
              onTap: () => Navigator.pop(c, '${m['id']}'),
            ),
        ]),
      ),
    );
    if (id != null) set(id);
  }

  Future<void> _pair() async {
    final phone = await promptText(context, 'Link WhatsApp', 'Your number with country code, e.g. 4367012345678', ok: 'Get link code');
    if (phone == null || phone.isEmpty) return;
    try {
      final r = await Api.I.homiePost('/api/wa/pair', {'phone': phone.replaceAll(RegExp(r'\D'), '')}, const Duration(seconds: 70)) as Map;
      if (!mounted) return;
      await showDialog(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Link code'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            SelectableText('${r['code']}', style: const TextStyle(fontSize: 32, fontWeight: FontWeight.w800, letterSpacing: 2)),
            const SizedBox(height: 12),
            const Text('WhatsApp → Settings → Linked devices → Link a device → Link with phone number instead. Enter this code. Link to read chats and transcribe voice notes.'),
          ]),
          actions: [
            TextButton(onPressed: () => Clipboard.setData(ClipboardData(text: '${r['code']}')), child: const Text('Copy')),
            FilledButton(onPressed: () => Navigator.pop(c), child: const Text('Done')),
          ],
        ),
      );
      _load();
    } catch (e) {
      if (mounted) toast(context, '$e');
    }
  }

  Future<void> _editAutomation(Map? a) async {
    final name = TextEditingController(text: '${a?['name'] ?? 'Morning briefing'}');
    final prompt = TextEditingController(text: '${a?['prompt'] ?? (a == null ? 'Wetter in Wien, wichtigste News und was ich in WhatsApp verpasst habe' : '')}');
    var time = '${a?['time'] ?? '07:00'}';
    var days = '${a?['days'] ?? 'daily'}';
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: Text(a == null ? 'New automation' : 'Edit automation'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(controller: name, decoration: const InputDecoration(labelText: 'Name')),
              const SizedBox(height: 8),
              TextField(controller: prompt, maxLines: 4, minLines: 2, decoration: const InputDecoration(labelText: 'What should Homie do?')),
              const SizedBox(height: 12),
              Row(children: [
                const Text('Time'),
                const Spacer(),
                TextButton(
                  onPressed: () async {
                    final p = time.split(':');
                    final t = await showTimePicker(
                        context: c, initialTime: TimeOfDay(hour: int.parse(p[0]), minute: int.parse(p[1])), helpText: 'Enter time');
                    if (t != null) set(() => time = '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}');
                  },
                  child: Text(time),
                ),
              ]),
              Wrap(spacing: 6, children: [
                for (final (k, l) in [('daily', 'Every day'), ('mon,tue,wed,thu,fri', 'Weekdays'), ('sat,sun', 'Weekends')])
                  ChoiceChip(label: Text(l), selected: days == k, onSelected: (_) => set(() => days = k)),
              ]),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Save')),
          ],
        ),
      ),
    );
    if (ok != true || prompt.text.trim().isEmpty) return;
    final body = {'name': name.text.trim(), 'prompt': prompt.text.trim(), 'time': time, 'days': days};
    try {
      if (a == null) {
        await Api.I.homiePost('/api/automations', body);
      } else {
        await Api.I.homiePost('/api/automations/${a['id']}/update', body);
      }
    } catch (e) {
      if (mounted) toast(context, '$e');
    }
    _load();
  }
}
