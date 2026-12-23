// v1.3：互动视频。一段一段走剧情，记住你走过哪些分支；
// 重看时可以「跳过看过的」，只显示还没走过的选项。
// 每一段可以在 App 里放，也可以去 B站 打开用官方的互动播放器。
import 'package:flutter/material.dart';

import '../api.dart';
import '../native.dart';
import '../store.dart';
import 'player_page.dart';
import '../adapt.dart';
import '../ui.dart';

/// 走过的分支（节点 id），按视频存
Set<int> steinSeen(String bvid) => Store.I
    .str('stein_$bvid')
    .split(',')
    .map((e) => int.tryParse(e) ?? 0)
    .where((e) => e > 0)
    .toSet();

Future<void> steinMark(String bvid, int edgeId) {
  final s = steinSeen(bvid)..add(edgeId);
  return Store.I.setStr('stein_$bvid', s.join(','));
}

/// 要显示的选项：跳过看过的时只留没走过的；全都走过就全部显示（不然卡住）
(List<SteinChoice>, bool allSeen) steinVisible(
  List<SteinChoice> cs,
  Set<int> seen,
  bool skipSeen,
) {
  final fresh = cs.where((c) => !seen.contains(c.id)).toList();
  if (!skipSeen) return (cs, cs.isNotEmpty && fresh.isEmpty);
  return fresh.isEmpty ? (cs, cs.isNotEmpty) : (fresh, false);
}

class SteinPage extends StatefulWidget {
  final VideoItem video;
  const SteinPage({super.key, required this.video});

  @override
  State<SteinPage> createState() => _SteinPageState();
}

class _SteinPageState extends State<SteinPage> {
  int _gv = 0;
  int _cid = 0; // 当前这段的视频
  SteinNode? _node;
  final _path = <(SteinNode, int)>[]; // 走过来的路，可以返回
  bool _loading = true;
  String _err = '';
  bool get _skip => Store.I.flag('steinSkipSeen', true);

  String get _bv => widget.video.bvid;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    setState(() {
      _loading = true;
      _err = '';
      _path.clear();
    });
    try {
      final s = await BiliApi.I.steinStart(_bv);
      if (s == null) {
        _err = '这个视频不是互动视频喵';
      } else {
        _gv = s.$1;
        _cid = s.$2;
        _node = await BiliApi.I.steinEdge(_bv, _gv, 0);
        await steinMark(_bv, _node!.edgeId);
      }
    } catch (e) {
      _err = friendly(e);
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _go(SteinChoice c) async {
    setState(() => _loading = true);
    try {
      final n = await BiliApi.I.steinEdge(_bv, _gv, c.id);
      _path.add((_node!, _cid));
      _node = n;
      if (c.cid > 0) _cid = c.cid;
      await steinMark(_bv, c.id);
    } catch (e) {
      _err = friendly(e);
    }
    if (mounted) setState(() => _loading = false);
  }

  void _back() {
    if (_path.isEmpty) return;
    final (n, cid) = _path.removeLast();
    setState(() {
      _node = n;
      _cid = cid;
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final n = _node;
    final seen = steinSeen(_bv);
    final (shown, allSeen) = n == null
        ? (const <SteinChoice>[], false)
        : steinVisible(n.choices, seen, _skip);
    return Scaffold(
      appBar: AppBar(
        title: const Text('互动视频'),
        actions: [
          IconButton(
            tooltip: '去 B站 用官方播放器打开',
            icon: const Icon(Icons.open_in_new),
            onPressed: () =>
                Native.openLink('https://www.bilibili.com/video/$_bv'),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: MzLoading())
          : _err.isNotEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(_err),
              ),
            )
          : ListView(
              padding: padWide(context, const EdgeInsets.all(16)),
              children: [
                Text(
                  widget.video.title,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 4),
                Text(
                  '这一段：${n!.title.isEmpty ? '开头' : n.title} · 已走过 ${seen.length} 个分支',
                  style: TextStyle(color: cs.onSurfaceVariant),
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) =>
                          PlayerPage.online(widget.video, cid: _cid),
                    ),
                  ),
                  icon: const Icon(Icons.play_arrow),
                  label: const Text('在 App 里看这一段'),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('跳过看过的分支'),
                  subtitle: const Text('只显示还没走过的选项'),
                  value: _skip,
                  onChanged: (v) =>
                      setState(() => Store.I.setFlag('steinSkipSeen', v)),
                ),
                const Divider(),
                if (n.choices.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(12),
                    child: Text('到结局啦 (｡•̀ᴗ-)✧'),
                  )
                else ...[
                  if (allSeen)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(
                        '这里的分支都走过了',
                        style: TextStyle(color: cs.onSurfaceVariant),
                      ),
                    ),
                  for (final c in shown)
                    ListTile(
                      leading: Icon(
                        seen.contains(c.id)
                            ? Icons.check_circle
                            : Icons.call_split,
                      ),
                      title: Text(c.option.isEmpty ? '继续' : c.option),
                      trailing: seen.contains(c.id) ? const Text('看过') : null,
                      onTap: () => _go(c),
                    ),
                ],
                const SizedBox(height: 12),
                Row(
                  children: [
                    if (_path.isNotEmpty)
                      TextButton.icon(
                        onPressed: _back,
                        icon: const Icon(Icons.undo),
                        label: const Text('上一步'),
                      ),
                    TextButton.icon(
                      onPressed: _start,
                      icon: const Icon(Icons.restart_alt),
                      label: const Text('从头开始'),
                    ),
                    const Spacer(),
                    TextButton(
                      onPressed: () async {
                        await Store.I.setStr('stein_$_bv', '');
                        setState(() {});
                      },
                      child: const Text('清掉记录'),
                    ),
                  ],
                ),
              ],
            ),
    );
  }
}
