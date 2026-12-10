import 'package:flutter/material.dart';
import '../core/api.dart';
import '../core/models.dart';
import '../core/store.dart';
import 'common.dart';

/// Change the logged-in account's password; the app keeps working with the new one.
Future<void> changeOwnPassword(BuildContext context) async {
  final cur = TextEditingController(), next = TextEditingController(), again = TextEditingController();
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Change password'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(controller: cur, obscureText: true, decoration: const InputDecoration(labelText: 'Current password')),
        TextField(controller: next, obscureText: true, decoration: const InputDecoration(labelText: 'New password')),
        TextField(controller: again, obscureText: true, decoration: const InputDecoration(labelText: 'New password again')),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Change')),
      ],
    ),
  );
  if (ok != true || !context.mounted) return;
  if (next.text != again.text) return toast(context, 'The new passwords differ');
  if (next.text.length < 4) return toast(context, 'Use at least 4 characters');
  try {
    await Api.I.changePassword(cur.text, next.text);
    final s = Store.I;
    await s.setLogin(s.server, s.user, next.text);
    Api.I.configure();
    if (context.mounted) toast(context, 'Password changed');
  } catch (e) {
    if (context.mounted) toast(context, '$e');
  }
}

/// Admins: list, add, edit and delete music accounts.
class AccountsPage extends StatefulWidget {
  const AccountsPage({super.key});
  @override
  State<AccountsPage> createState() => _AccountsPageState();
}

class _AccountsPageState extends State<AccountsPage> {
  late Future<List<Account>> _f = Api.I.users();

  void _reload() => setState(() => _f = Api.I.users());

  Future<void> _edit([Account? a]) async {
    final user = TextEditingController(text: a?.userName ?? '');
    final name = TextEditingController(text: a?.name ?? '');
    final pass = TextEditingController();
    var admin = a?.isAdmin ?? false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: Text(a == null ? 'New account' : a.userName),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            if (a == null)
              TextField(
                controller: user,
                autofocus: true,
                decoration: const InputDecoration(labelText: 'User name', helperText: 'Used to log in. Lowercase, no spaces.'),
              ),
            TextField(controller: name, decoration: const InputDecoration(labelText: 'Display name')),
            TextField(
              controller: pass,
              obscureText: true,
              decoration: InputDecoration(labelText: a == null ? 'Password' : 'New password', helperText: a == null ? null : 'Empty keeps the old one'),
            ),
            if (a == null || (!a.protected && a.userName != Api.I.user))
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Admin'),
                subtitle: const Text('Can manage accounts and the Navidrome web UI'),
                value: admin,
                onChanged: (v) => set(() => admin = v),
              ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(a == null ? 'Create' : 'Save')),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    try {
      if (a == null) {
        await Api.I.createUser(user.text.trim().toLowerCase(), pass.text, name: name.text.trim(), admin: admin);
      } else {
        await Api.I.updateUser(a.id, name: name.text.trim(), password: pass.text, admin: admin == a.isAdmin ? null : admin);
        if (a.userName == Api.I.user && pass.text.isNotEmpty) {
          await Store.I.setLogin(Store.I.server, Store.I.user, pass.text);
          Api.I.configure();
        }
      }
      if (mounted) toast(context, a == null ? 'Account created' : 'Saved');
      _reload();
    } catch (e) {
      if (mounted) toast(context, '$e');
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Accounts')),
        floatingActionButton: FloatingActionButton.extended(
            onPressed: _edit, icon: const Icon(Icons.person_add_alt_rounded), label: const Text('Add')),
        body: FutureBuilder<List<Account>>(
          future: _f,
          builder: (c, s) {
            if (s.hasError) return EmptyState('${s.error}', icon: Icons.lock_outline_rounded);
            if (!s.hasData) return const Center(child: CircularProgressIndicator(strokeWidth: 2));
            return ListView(padding: const EdgeInsets.only(bottom: 88), children: [
              for (final a in s.data!)
                ListTile(
                  leading: CircleAvatar(child: Text(a.userName.substring(0, 1).toUpperCase())),
                  title: Text(a.name.isEmpty ? a.userName : '${a.name} (${a.userName})'),
                  subtitle: Text([
                    if (a.isAdmin) 'Admin',
                    a.lastAccess == null ? 'Never used' : 'Last used ${a.lastAccess!.substring(0, 10)}',
                  ].join(' · ')),
                  onTap: () => _edit(a),
                  trailing: a.protected || a.userName == Api.I.user
                      ? null
                      : IconButton(
                          icon: const Icon(Icons.delete_outline_rounded),
                          onPressed: () async {
                            if (!await confirm(context, 'Delete ${a.userName}?',
                                'The account can no longer log in. Its music files on the server stay.',
                                ok: 'Delete')) {
                              return;
                            }
                            try {
                              await Api.I.deleteUser(a.id);
                              _reload();
                            } catch (e) {
                              if (context.mounted) toast(context, '$e');
                            }
                          },
                        ),
                ),
            ]);
          },
        ),
      );
}
