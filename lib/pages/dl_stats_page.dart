// v1.3：下载统计。按月份（最近 6 个月）和 UP 主（前 10）数一数下过的东西。
import 'dart:io';

import 'package:flutter/material.dart';

import 'package:path_provider/path_provider.dart';

import '../plat.dart';
import '../api.dart';
import '../store.dart';
import '../ui.dart';
import '../usage.dart';
import '../widgets.dart';
import '../adapt.dart';

/// 纯函数，方便测：返回 (月份列表[(yyyy-mm, 数量)], UP 前 N[(名字, 数量)])
(List<(String, int)>, List<(String, int)>) dlStats(
  List<DlRecord> hist, {
  DateTime? now,
  int months = 6,
  int topN = 10,
}) {
  final n = now ?? DateTime.now();
  final keys = <String>[
    for (var i = months - 1; i >= 0; i--)
      () {
        final d = DateTime(n.year, n.month - i);
        return '${d.year}-${d.month.toString().padLeft(2, '0')}';
      }(),
  ];
  final byMonth = {for (final k in keys) k: 0};
  final byUp = <String, int>{};
  for (final r in hist) {
    final d = DateTime.fromMillisecondsSinceEpoch(r.ts);
    final k = '${d.year}-${d.month.toString().padLeft(2, '0')}';
    if (byMonth.containsKey(k)) byMonth[k] = byMonth[k]! + 1;
    final up = r.upName.trim();
    if (up.isNotEmpty) byUp[up] = (byUp[up] ?? 0) + 1;
  }
  final ups = byUp.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
  return (
    [for (final k in keys) (k, byMonth[k]!)],
    [for (final e in ups.take(topN)) (e.key, e.value)],
  );
}

class DlStatsPage extends StatefulWidget {
  const DlStatsPage({super.key});

  @override
  State<DlStatsPage> createState() => _DlStatsPageState();
}

class _DlStatsPageState extends State<DlStatsPage> {
  List<(String, int)>? _watched; // 最常看的 UP（观看历史前 100 条）
  String _watchErr = '';

  Future<void> _loadWatched() async {
    setState(() => _watchErr = '加载中…');
    try {
      final names = <String>[];
      var max = 0, at = 0;
      for (var i = 0; i < 5; i++) {
        final (l, m, a) = await BiliApi.I.historyPage(max, at);
        names.addAll(l.map((v) => v.upName));
        if (m == 0) break;
        max = m;
        at = a;
        await Future.delayed(const Duration(milliseconds: 400));
      }
      _watched = topUps(names);
      _watchErr = '';
    } catch (e) {
      _watchErr = friendly(e);
    }
    if (mounted) setState(() {});
  }

  Future<void> _exportDays() async {
    try {
      final dir = await getTemporaryDirectory();
      final f = File('${dir.path}/喵载每天用量.csv');
      await f.writeAsString(Usage.csv(Usage.lastDays(90)));
      if (mounted) await shareFiles(context, [f.path]);
    } catch (e) {
      if (mounted) toast(context, '分享没成功：${friendly(e)}');
    }
  }

  @override
  Widget build(BuildContext context) {
    final hist = Store.I.dlHistory;
    final (months, ups) = dlStats(hist);
    final cs = Theme.of(context).colorScheme;
    final maxM = months.fold<int>(1, (m, e) => e.$2 > m ? e.$2 : m);
    final maxU = ups.isEmpty ? 1 : ups.first.$2;
    final z = context.mz;
    final muted = Ty.sub(context).copyWith(color: cs.onSurfaceVariant);
    // 名字、条、数：三段对齐成一行
    Widget bar(
      String label,
      int n,
      int max, {
      Hue? hue,
      String? right,
      double lead = 92,
    }) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          SizedBox(
            width: lead,
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Ty.sub(context).copyWith(color: cs.onSurface),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: MzBar(
              max <= 0 ? 0 : n / max,
              height: 10,
              gradient: hue == null
                  ? null
                  : LinearGradient(colors: [hue.base, hue.base]),
            ),
          ),
          SizedBox(
            width: right == null ? 44 : 78,
            child: Text(
              right ?? '$n',
              textAlign: TextAlign.end,
              maxLines: 1,
              style: Ty.sub(context).copyWith(
                color: cs.onSurface,
                fontWeight: FontWeight.w700,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
    Widget group(List<Widget> kids) => MzCard(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: kids,
      ),
    );
    final days = Usage.lastDays(14).reversed.toList();
    final w = _watched;
    var bytes = 0, files = 0, coins = 0, likes = 0, maxB = 1;
    for (final (_, d) in days) {
      bytes += d.bytes;
      files += d.files;
      coins += d.coins;
      likes += d.likes;
      if (d.bytes > maxB) maxB = d.bytes;
    }
    Widget num4(String n, String l, Hue h) => Expanded(
      child: Column(
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(n, style: Ty.num(24, color: h.base)),
          ),
          const SizedBox(height: 2),
          Text(l, style: muted),
        ],
      ),
    );
    return Scaffold(
      appBar: HueBar(
        (z) => z.down,
        title: const Text('统计'),
        actions: [
          IconButton(
            tooltip: '导出每天用量（表格）',
            icon: const Icon(Icons.table_view_outlined),
            onPressed: _exportDays,
          ),
        ],
      ),
      body: WideSplit(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        parts: [
          WidePart.left([
            HeadLap(
              (z) => z.down,
              bite: 40,
              child: MzCard(
                padding: const EdgeInsets.fromLTRB(10, 18, 10, 16),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    num4(mbText(bytes), '流量', z.down),
                    num4('$files', '下载', z.find),
                    // 电脑版、iPhone 版没有批量点赞投币，这两个永远是 0
                    if (!Plat.noBulk || coins + likes > 0) ...[
                      num4('$coins', '投币', z.study),
                      num4('$likes', '点赞', z.music),
                    ],
                  ],
                ),
              ),
            ),
            const MzSection('最近 14 天', sub: '条是流量；只在本机记，右上角能导出 90 天的表格'),
            group([
              for (final (k, d) in days) ...[
                bar(
                  k.substring(5),
                  d.bytes,
                  maxB,
                  hue: z.down,
                  right: mbText(d.bytes),
                  lead: 48,
                ),
                if (d.files + d.coins + d.likes > 0)
                  Padding(
                    padding: const EdgeInsets.only(left: 58, bottom: 4),
                    child: Text(
                      '下载 ${d.files} · 投币 ${d.coins} · 点赞 ${d.likes}',
                      style: muted.copyWith(fontSize: 12),
                    ),
                  ),
              ],
            ]),
          ]),
          WidePart.right([
            const MzSection('最常看的 UP 主'),
            if (w == null)
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton(
                  onPressed: _watchErr == '加载中…' ? null : _loadWatched,
                  child: Text(
                    _watchErr.isEmpty ? '按观看历史算一下（最近 100 条）' : _watchErr,
                  ),
                ),
              )
            else if (w.isEmpty)
              const Text('观看历史里没东西')
            else
              group([
                for (final u in w) bar(u.$1, u.$2, w.first.$2, hue: z.find),
              ]),
            MzSection('下载记录', sub: '一共 ${hist.length} 条'),
            if (hist.isNotEmpty) ...[
              group([
                Text('最近 6 个月', style: muted),
                const SizedBox(height: 4),
                for (final m in months) bar(m.$1, m.$2, maxM, hue: z.down),
              ]),
              const SizedBox(height: Sp.m),
              group([
                Text('下得最多的 UP 主', style: muted),
                const SizedBox(height: 4),
                for (final u in ups) bar(u.$1, u.$2, maxU, hue: z.find),
              ]),
            ],
          ]),
        ],
      ),
    );
  }
}
