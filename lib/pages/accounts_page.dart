// v1.3：多账号切换（只切换，不在账号之间做任何操作）
import 'package:flutter/material.dart';

import '../api.dart';
import '../accounts.dart';
import '../adapt.dart';
import '../login_renew.dart';
import '../ui.dart';

class AccountsPage extends StatefulWidget {
  const AccountsPage({super.key});

  @override
  State<AccountsPage> createState() => _AccountsPageState();
}

class _AccountsPageState extends State<AccountsPage> {
  bool _busy = false;

  Future<void> _do(Future<void> Function() f, {bool home = false}) async {
    setState(() => _busy = true);
    final m = ScaffoldMessenger.of(context);
    final nav = Navigator.of(context);
    try {
      await f();
      if (home) nav.popUntil((r) => r.isFirst);
    } catch (e) {
      m.showSnackBar(SnackBar(content: Text('没成功：${friendly(e)}')));
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<bool> _ask(String title, String body) async =>
      await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          scrollable: true,
          title: Text(title),
          content: Text(body),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('好'),
            ),
          ],
        ),
      ) ==
      true;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final list = Accounts.all;
    return Scaffold(
      appBar: HueBar((z) => z.data, title: const Text('切换账号')),
      body: ListView(
        padding: padWide(context, const EdgeInsets.all(12)),
        children: [
          Text(
            '只是切换登录：不会在账号之间互相点赞、投币或做别的事。切换时会停掉没做完的点赞 / 投币 / 评论任务，下载不受影响。登录信息加密存在这台设备上，不进备份。',
            style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
          ),
          const SizedBox(height: 12),
          if (_busy) const LinearProgressIndicator(),
          const _LoginLife(),
          for (final a in list)
            ListTile(
              leading: CircleAvatar(
                backgroundImage: a.face.isEmpty
                    ? null
                    : NetworkImage(
                        a.face.startsWith('//') ? 'https:${a.face}' : a.face,
                      ),
                child: a.face.isEmpty ? const Icon(Icons.person) : null,
              ),
              title: Text(a.name),
              subtitle: Text('UID ${a.mid}'),
              trailing: IconButton(
                tooltip: '从这台设备移除',
                icon: const Icon(Icons.delete_outline),
                onPressed: () async {
                  if (await _ask('移除「${a.name}」？', '只是从切换列表里删掉，不影响这个账号本身。')) {
                    await Accounts.remove(a.mid);
                    setState(() {});
                  }
                },
              ),
              onTap: _busy
                  ? null
                  : () async {
                      if (await _ask('切换到「${a.name}」？', '当前账号会先存好，随时能切回来。')) {
                        await _do(() => Accounts.switchTo(a), home: true);
                      }
                    },
            ),
          const Divider(),
          ListTile(
            leading: const Icon(Icons.save_outlined),
            title: const Text('把当前账号存进列表'),
            onTap: _busy
                ? null
                : () => _do(() async {
                    final a = await Accounts.saveCurrent();
                    if (a == null) throw '现在没登录';
                  }),
          ),
          ListTile(
            leading: const Icon(Icons.person_add_alt),
            title: const Text('登录另一个账号'),
            subtitle: const Text('先存好当前账号，再回主页登录新的'),
            onTap: _busy
                ? null
                : () async {
                    if (await _ask('登录另一个账号？', '当前账号会先存进列表，然后退出登录（设置不清）。')) {
                      await _do(Accounts.addAnother, home: true);
                    }
                  },
          ),
        ],
      ),
    );
  }
}

/// 现在这份登录能用到哪天、会不会自己续。只看本机存的，不联网
class _LoginLife extends StatefulWidget {
  const _LoginLife();
  @override
  State<_LoginLife> createState() => _LoginLifeState();
}

class _LoginLifeState extends State<_LoginLife> {
  late final _f = () async {
    final s = (await BiliApi.I.loginCookies())['SESSDATA'];
    return (s == null ? null : sessExpiry(s), await LoginRenew.I.ready());
  }();

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _f,
    builder: (context, s) {
      final (till, renew) = s.data ?? (null, false);
      if (till == null) return const SizedBox.shrink();
      return ListTile(
        leading: const Icon(Icons.autorenew_rounded),
        title: Text('现在的登录能用到 ${till.year} 年 ${till.month} 月 ${till.day} 日'),
        subtitle: Text(
          renew
              ? '到时候喵载会自己续，不用重新登录'
              : '这份登录是旧版登的，或者是用 B站 登录页登的，不会自己续。重新登录一次就会了',
        ),
      );
    },
  );
}
