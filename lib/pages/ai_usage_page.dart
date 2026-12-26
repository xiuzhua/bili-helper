// v1.4-C1：AI 用量。今天 / 最近 30 天每天用了多少 token，按模型分；还有 AI 结果缓存的大小和清空。
import 'package:flutter/material.dart';

import '../ai.dart';
import '../ai_cache.dart';
import '../ai_usage.dart';
import '../widgets.dart';
import '../adapt.dart';
import '../ui.dart';

class AiUsagePage extends StatefulWidget {
  const AiUsagePage({super.key});

  @override
  State<AiUsagePage> createState() => _AiUsagePageState();
}

class _AiUsagePageState extends State<AiUsagePage> {
  (int, int)? _cache;

  @override
  void initState() {
    super.initState();
    _loadCache();
  }

  Future<void> _loadCache() async {
    final s = await AiCache.size();
    if (mounted) setState(() => _cache = s);
  }

  String _mb(int b) => b >= 1 << 20
      ? '${(b / (1 << 20)).toStringAsFixed(1)} MB'
      : '${(b / 1024).ceil()} KB';

  Future<bool> _sure(String title, String body) async =>
      await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          scrollable: true,
          title: Text(title),
          content: Text(body),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('算了'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('清空'),
            ),
          ],
        ),
      ) ??
      false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final today = AiUsage.ofDay(DateTime.now());
    final sumToday = AiUse();
    for (final u in today.values) {
      sumToday.addAll(u);
    }
    final days = AiUsage.lastDays(30);
    final max = days.fold<int>(1, (m, d) => d.$2.total > m ? d.$2.total : m);
    final models = AiUsage.byModel().entries.toList()
      ..sort((a, b) => b.value.total.compareTo(a.value.total));
    final anyEst = models.any((e) => e.value.est > 0);
    final small = TextStyle(fontSize: 12, color: cs.onSurfaceVariant);
    return Scaffold(
      appBar: HueBar((z) => z.ai, title: const Text('AI 用量')),
      body: ListView(
        padding: padWide(context, const EdgeInsets.all(16)),
        children: [
          Text('今天', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 6),
          Text(
            '${sumToday.calls} 次 · 输入 ${AiUsage.fmt(sumToday.inTok)} · 输出 ${AiUsage.fmt(sumToday.outTok)} token',
          ),
          if (AiConfig.current.fastModel.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                '小活走「${AiConfig.current.fastModel}」，对话走「${AiConfig.current.label}」',
                style: small,
              ),
            ),
          const SizedBox(height: 18),
          Text('最近 30 天', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 6),
          for (final (d, u) in days.reversed)
            if (u.calls > 0)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  children: [
                    SizedBox(
                      width: 52,
                      child: Text(d.substring(5), style: small),
                    ),
                    Expanded(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: u.total / max,
                          minHeight: 8,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      width: 64,
                      child: Text(
                        AiUsage.fmt(u.total),
                        textAlign: TextAlign.right,
                        style: small,
                      ),
                    ),
                  ],
                ),
              ),
          if (days.every((d) => d.$2.calls == 0)) Text('还没用过 AI', style: small),
          const SizedBox(height: 18),
          Text('按模型', style: Theme.of(context).textTheme.titleMedium),
          for (final e in models)
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: Text(e.key),
              subtitle: Text(
                '${e.value.calls} 次 · 输入 ${AiUsage.fmt(e.value.inTok)} · 输出 ${AiUsage.fmt(e.value.outTok)}'
                '${e.value.est > 0 ? '（${e.value.est} 次是估的）' : ''}',
              ),
            ),
          if (anyEst) Text('有的接口不报用量，这几次按字数估了个大概。', style: small),
          const Divider(height: 32),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.save_outlined),
            title: const Text('AI 结果缓存'),
            subtitle: Text(
              _cache == null
                  ? '计算中…'
                  : '${_cache!.$1} 份 · ${_mb(_cache!.$2)}。同一个视频的总结、章节、导图再看不用再花钱',
            ),
            trailing: TextButton(
              onPressed: () async {
                if (!await _sure('清空 AI 结果缓存？', '以后再看这些视频的总结要重新让 AI 写。'))
                  return;
                await AiCache.clear();
                await _loadCache();
                if (mounted) toast(context, 'AI 缓存清空了');
              },
              child: const Text('清空'),
            ),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.bar_chart),
            title: const Text('清空用量记录'),
            onTap: () async {
              if (!await _sure('清空 AI 用量记录？', '只删统计数字，不影响别的。')) return;
              await AiUsage.clear();
              if (mounted) setState(() {});
            },
          ),
        ],
      ),
    );
  }
}
