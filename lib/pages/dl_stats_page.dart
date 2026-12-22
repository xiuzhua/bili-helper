// v1.3：下载统计。按月份（最近 6 个月）和 UP 主（前 10）数一数下过的东西。
import 'dart:io';

import 'package:flutter/material.dart';

import 'package:path_provider/path_provider.dart';

import '../api.dart';
import '../store.dart';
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
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final hist = Store.I.dlHistory;
    final (months, ups) = dlStats(hist);
    final cs = Theme.of(context).colorScheme;
    final maxM = months.fold<int>(1, (m, e) => e.$2 > m ? e.$2 : m);
    final maxU = ups.isEmpty ? 1 : ups.first.$2;
    Widget bar(String label, int n, int max) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          SizedBox(
            width: 96,
            child: Text(label, overflow: TextOverflow.ellipsis),
          ),
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: n / max,
                minHeight: 14,
                color: cs.primary,
                backgroundColor: cs.surfaceContainerHighest,
              ),
            ),
          ),
          SizedBox(width: 44, child: Text('$n', textAlign: TextAlign.end)),
        ],
      ),
    );
    final days = Usage.lastDays(14).reversed.toList();
    final w = _watched;
    return Scaffold(
      appBar: AppBar(
        title: const Text('统计'),
        actions: [
          IconButton(
            tooltip: '导出每天用量（表格）',
            icon: const Icon(Icons.table_view_outlined),
            onPressed: _exportDays,
          ),
        ],
      ),
      body: ListView(
        padding: padSafe(context, const EdgeInsets.all(16)),
        children: [
          Text(
            '每天用量（最近 14 天，本机记的）',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 6),
          Table(
            columnWidths: const {0: FlexColumnWidth(1.3)},
            children: [
              const TableRow(
                children: [
                  Text('日期'),
                  Text('流量'),
                  Text('下载'),
                  Text('投币'),
                  Text('点赞'),
                ],
              ),
              for (final (k, d) in days)
                TableRow(
                  children: [
                    Text(k.substring(5)),
                    Text(mbText(d.bytes)),
                    Text('${d.files}'),
                    Text('${d.coins}'),
                    Text('${d.likes}'),
                  ],
                ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '右上角可以导出最近 90 天的表格',
            style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
          ),
          const SizedBox(height: 20),
          Text('最常看的 UP 主', style: Theme.of(context).textTheme.titleMedium),
          if (w == null)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: _watchErr == '加载中…' ? null : _loadWatched,
                child: Text(
                  _watchErr.isEmpty ? '按观看历史算一下（最近 100 条）' : _watchErr,
                ),
              ),
            )
          else if (w.isEmpty)
            const Text('观看历史里没东西')
          else
            for (final u in w) bar(u.$1, u.$2, w.first.$2),
          const SizedBox(height: 20),
          Text(
            '下载记录：一共 ${hist.length} 条',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          if (hist.isNotEmpty) ...[
            const SizedBox(height: 8),
            const Text('最近 6 个月'),
            for (final m in months) bar(m.$1, m.$2, maxM),
            const SizedBox(height: 20),
            const Text('下得最多的 UP 主'),
            for (final u in ups) bar(u.$1, u.$2, maxU),
          ],
        ],
      ),
    );
  }
}
