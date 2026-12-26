// 整个项目都还用 material.dart（Flutter 3.47 起标了弃用），等统一迁到 material_ui 再一起换
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../api.dart';
import '../share_parse.dart';
import '../store.dart';
import '../subs.dart';
import '../widgets.dart';
import 'kw_subs_page.dart';
import 'up_rules_page.dart';
import '../adapt.dart';
import '../ui.dart';

/// v1.4.0：订阅 UP 主，有新投稿自动下载
class SubsPage extends StatefulWidget {
  const SubsPage({super.key});
  @override
  State<SubsPage> createState() => _SubsPageState();
}

class _SubsPageState extends State<SubsPage> {
  final st = Store.I;
  final w = SubWatch.I;

  @override
  void initState() {
    super.initState();
    w.addListener(_tick);
  }

  @override
  void dispose() {
    w.removeListener(_tick);
    super.dispose();
  }

  void _tick() {
    if (mounted) setState(() {});
  }

  void _toast(String s) {
    if (!mounted) return; // v1.5.1：查 UP 时退出了这页
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));
  }

  Future<void> _addByLink() async {
    final c = TextEditingController();
    final text = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: const Text('加 UP 主'),
        content: TextField(
          controller: c,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: 'UID，或 space.bilibili.com/… 空间链接',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, c.text.trim()),
            child: const Text('添加'),
          ),
        ],
      ),
    );
    if (text == null || text.isEmpty) return;
    var mid = int.tryParse(text) ?? 0;
    if (mid <= 0) {
      final hit = parseShare(text).where((t) => t.kind == ShareKind.space);
      if (hit.isNotEmpty) mid = int.tryParse(hit.first.value) ?? 0;
    }
    if (mid <= 0) {
      _toast('没认出 UID，可以填数字或空间链接');
      return;
    }
    try {
      final u = await BiliApi.I.upCard(mid);
      w.add(u);
      _toast('已订阅「${u.name}」，从现在起有新投稿就下');
    } on ApiError catch (e) {
      _toast('查不到这个 UP：${e.message}');
    } catch (e) {
      _toast('查不到这个 UP：${friendly(e)}');
    }
  }

  Future<void> _addFromFollowings() async {
    List<UpInfo> all;
    try {
      final me = await BiliApi.I.nav();
      if (!me.isLogin) {
        _toast('先登录才能看关注列表');
        return;
      }
      all = await BiliApi.I.followings(me.mid);
    } catch (e) {
      _toast('没拿到关注列表：${friendly(e)}');
      return;
    }
    if (!mounted) return;
    final picked = await Navigator.push<List<UpInfo>>(
      context,
      MaterialPageRoute(
        builder: (_) =>
            _PickUps(all: all, have: w.subs.map((s) => s.mid).toSet()),
      ),
    );
    if (picked == null) return;
    for (final u in picked) {
      w.add(u);
    }
    if (picked.isNotEmpty) _toast('订阅了 ${picked.length} 位 UP，从现在起有新投稿就下');
  }

  String _ago(int ms) {
    if (ms <= 0) return '还没有';
    final d = DateTime.now().difference(
      DateTime.fromMillisecondsSinceEpoch(ms),
    );
    if (d.inMinutes < 60) return '${d.inMinutes} 分钟前';
    if (d.inHours < 48) return '${d.inHours} 小时前';
    return '${d.inDays} 天前';
  }

  @override
  Widget build(BuildContext context) {
    final subs = w.subs;
    final next = w.nextCheck;
    final blocked = w.blockedUntil;
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: HueBar(
        (z) => z.home,
        title: Text('订阅 UP（${subs.length}）'),
        actions: [
          IconButton(
            tooltip: '关键词订阅',
            icon: const Icon(Icons.manage_search),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const KwSubsPage()),
            ),
          ),
          IconButton(
            tooltip: '按 UP 主设规则',
            icon: const Icon(Icons.rule),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const UpRulesPage()),
            ),
          ),
          IconButton(
            tooltip: '用 UID / 链接添加',
            icon: const Icon(Icons.add_link),
            onPressed: _addByLink,
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _addFromFollowings,
        icon: const Icon(Icons.person_add_alt),
        label: const Text('从关注里选'),
      ),
      body: ListView(
        padding: padWide(context, const EdgeInsets.only(bottom: 96)),
        children: [
          SwitchListTile(
            title: const Text('自动下载新投稿'),
            subtitle: const Text('App 打开着、或切回来时查一次；只下订阅之后发的，老视频不下。只下载，不点赞不投币'),
            value: st.subsOn,
            onChanged: (v) => setState(() => st.subsOn = v),
          ),
          ListTile(
            title: const Text('多久查一次'),
            trailing: DropdownButton<int>(
              value: const [3, 6, 12, 24].contains(st.subsGapH)
                  ? st.subsGapH
                  : 6,
              underline: const SizedBox(),
              items: const [
                DropdownMenuItem(value: 3, child: Text('3 小时')),
                DropdownMenuItem(value: 6, child: Text('6 小时')),
                DropdownMenuItem(value: 12, child: Text('12 小时')),
                DropdownMenuItem(value: 24, child: Text('1 天')),
              ],
              onChanged: (v) {
                if (v != null) setState(() => st.subsGapH = v);
              },
            ),
          ),
          ListTile(
            title: const Text('下成'),
            trailing: DropdownButton<String>(
              value: st.subsKind == 'mp3' ? 'mp3' : 'video',
              underline: const SizedBox(),
              items: const [
                DropdownMenuItem(value: 'video', child: Text('视频')),
                DropdownMenuItem(value: 'mp3', child: Text('只要音频')),
              ],
              onChanged: (v) {
                if (v != null) setState(() => st.subsKind = v);
              },
            ),
          ),
          ListTile(
            leading: Icon(
              blocked != null ? Icons.hourglass_top : Icons.schedule,
              color: blocked != null ? cs.error : null,
            ),
            title: Text(
              w.status.isNotEmpty
                  ? w.status
                  : next == null
                  ? '没有要查的'
                  : '上次查：${_ago(st.subsLastMs)}',
            ),
            subtitle: const Text('查得慢，UP 之间隔几秒；被 B站 限制就自动歇几小时再查'),
            trailing: w.running
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : TextButton(
                    onPressed: subs.isEmpty || blocked != null
                        ? null
                        : () async => _toast(await w.checkNow()),
                    child: const Text('现在查'),
                  ),
          ),
          const Divider(),
          if (subs.isEmpty)
            const MzEmpty(
              title: '还没订阅',
              sub: '点右下角从关注里选，或右上角填 UID / 空间链接',
              icon: Icons.notifications_active_rounded,
            ),
          for (final s in subs)
            ListTile(
              leading: Avatar(s.face),
              title: Text(s.name, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text('UID ${s.mid} · 上次有新视频：${_ago(s.lastNewMs)}'),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Switch(value: s.on, onChanged: (_) => w.toggle(s.mid)),
                  IconButton(
                    tooltip: '取消订阅',
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () => w.remove(s.mid),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _PickUps extends StatefulWidget {
  final List<UpInfo> all;
  final Set<int> have;
  const _PickUps({required this.all, required this.have});
  @override
  State<_PickUps> createState() => _PickUpsState();
}

class _PickUpsState extends State<_PickUps> {
  final Set<int> _picked = {};
  String _filter = '';

  @override
  Widget build(BuildContext context) {
    final f = _filter.toLowerCase();
    final shown = widget.all
        .where((u) => !widget.have.contains(u.mid))
        .where((u) => f.isEmpty || u.name.toLowerCase().contains(f))
        .toList();
    return Scaffold(
      appBar: HueBar(
        (z) => z.home,
        title: Text('选要订阅的 UP（${_picked.length}）'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(
              context,
              widget.all.where((u) => _picked.contains(u.mid)).toList(),
            ),
            child: const Text('订阅'),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
            child: TextField(
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: '搜索关注的 UP',
                isDense: true,
              ),
              onChanged: (v) => setState(() => _filter = v.trim()),
            ),
          ),
          Expanded(
            child: ListView(
              children: [
                for (final u in shown)
                  CheckboxListTile(
                    secondary: Avatar(u.face, r: 18),
                    title: Text(u.name),
                    value: _picked.contains(u.mid),
                    onChanged: (v) => setState(
                      () => v == true
                          ? _picked.add(u.mid)
                          : _picked.remove(u.mid),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
