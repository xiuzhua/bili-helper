// v1.3：关键词订阅 + 新发现（和 UP 订阅一起定时查，新视频弹通知，挑了再下）
import 'package:flutter/material.dart';

import '../ai.dart';
import '../kw_subs.dart';
import '../subs.dart';
import '../widgets.dart';
import '../adapt.dart';
import '../ui.dart';
import 'video_menu.dart';

class KwSubsPage extends StatefulWidget {
  const KwSubsPage({super.key});

  @override
  State<KwSubsPage> createState() => _KwSubsPageState();
}

class _KwSubsPageState extends State<KwSubsPage> {
  final _ctl = TextEditingController();
  final Set<String> _sel = {};

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    await KwSubs.add(_ctl.text);
    _ctl.clear();
    setState(() {});
  }

  Future<void> _download() async {
    final hits = KwSubs.found;
    final vs = [
      for (final h in hits)
        if (_sel.contains(h.v.bvid)) h.v,
    ];
    if (vs.isEmpty) return;
    final n = await downloadFlow(context, vs);
    if (n == null || !mounted) return;
    await KwSubs.setFound(hits.where((h) => !_sel.contains(h.v.bvid)).toList());
    setState(_sel.clear);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final subs = KwSubs.all;
    final hits = KwSubs.found;
    return PickBack(
      picking: _sel.isNotEmpty,
      onClear: () => setState(_sel.clear),
      child: Scaffold(
        appBar: HueBar(
          (z) => z.home,
          title: const Text('关键词订阅'),
          actions: [
            IconButton(
              tooltip: '现在查一次',
              icon: const Icon(Icons.refresh),
              onPressed: () async {
                final s = await SubWatch.I.checkNow();
                if (mounted) {
                  toast(context, s);
                  setState(() {});
                }
              },
            ),
          ],
        ),
        floatingActionButton: _sel.isEmpty
            ? null
            : FloatingActionButton.extended(
                onPressed: _download,
                icon: const Icon(Icons.download),
                label: Text('下载 ${_sel.length} 个'),
              ),
        body: ListView(
          padding: padWide(context, const EdgeInsets.fromLTRB(12, 12, 12, 96)),
          children: [
            Text(
              '和 UP 订阅一起按同样的间隔查，只看订阅之后新发布的。关键词结果比较杂，所以不自动下载：有新的会弹通知，在下面点开就能看，想要的勾上再下。',
              style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
            ),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _ctl,
                    decoration: const InputDecoration(hintText: '比如：猫娘 翻唱'),
                    onSubmitted: (_) => _add(),
                  ),
                ),
                IconButton(onPressed: _add, icon: const Icon(Icons.add)),
              ],
            ),
            Wrap(
              spacing: 6,
              children: [
                for (final s in subs)
                  InputChip(
                    label: Text(s.kw),
                    selected: s.on,
                    showCheckmark: false,
                    avatar: Icon(
                      s.on
                          ? Icons.notifications_active_outlined
                          : Icons.notifications_off_outlined,
                      size: 18,
                    ),
                    onPressed: () async {
                      await KwSubs.save([
                        for (final x in subs)
                          x.kw == s.kw ? x.copyWith(on: !x.on) : x,
                      ]);
                      setState(() {});
                    },
                    onDeleted: () async {
                      await KwSubs.save(
                        subs.where((x) => x.kw != s.kw).toList(),
                      );
                      setState(() {});
                    },
                  ),
              ],
            ),
            const Divider(height: 24),
            Row(
              children: [
                Text(
                  '新发现（${hits.length}）',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const Spacer(),
                if (hits.isNotEmpty)
                  TextButton(
                    onPressed: () async {
                      await KwSubs.setFound([]);
                      setState(_sel.clear);
                    },
                    child: const Text('清空'),
                  ),
              ],
            ),
            if (hits.isEmpty)
              const MzEmpty(
                title: '还没有新视频',
                icon: Icons.travel_explore_rounded,
              ),
            for (final h in hits)
              PickRow(
                title: h.v.title,
                sub: '${h.v.upName} · 关键词「${h.kw}」',
                selected: _sel.contains(h.v.bvid),
                picking: _sel.isNotEmpty,
                onTap: () => watchVideo(context, h.v),
                onPick: () => setState(
                  () => _sel.contains(h.v.bvid)
                      ? _sel.remove(h.v.bvid)
                      : _sel.add(h.v.bvid),
                ),
                onLongPress: () => videoMenu(context, h.v, AiAgent.I.userMid),
              ),
          ],
        ),
      ),
    );
  }
}
