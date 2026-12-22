// v1.5：高考打卡页。最上面倒计时，中间今天的几小块（勾一下就算做完），下面是连续天数和最近 8 周的格子。
import 'package:flutter/material.dart';

import '../gaokao.dart';
import '../study_focus.dart';
import '../ui.dart';
import '../words.dart';
import 'words_page.dart';
import '../adapt.dart';

Future<void> openGaokao(BuildContext context) => Navigator.push<void>(
  context,
  MaterialPageRoute(builder: (_) => const GaokaoPage()),
);

class GaokaoPage extends StatefulWidget {
  const GaokaoPage({super.key});
  @override
  State<GaokaoPage> createState() => _GaokaoPageState();
}

class _GaokaoPageState extends State<GaokaoPage> {
  Future<void> _editExams() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const _ExamsPage()),
    );
    if (mounted) setState(() {});
  }

  Future<void> _editBlocks() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const _BlocksPage()),
    );
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final now = DateTime.now();
    final e = Gaokao.next(now: now);
    final days = e == null ? 0 : Gaokao.daysLeft(e, now: now);
    final blocks = Gaokao.blocks;
    final done = Gaokao.doneOn(now);
    final doneN = blocks.where((b) => done.contains(b.id)).length;
    final streak = Gaokao.streak(now: now);
    final focusMin = StudyFocus.I.todayMin;
    final wordsToday = WordBook.I.todayDone;
    return Scaffold(
      appBar: AppBar(
        title: const Text('高考打卡'),
        actions: [
          IconButton(
            tooltip: '改每天的小块',
            icon: const Icon(Icons.edit_note_rounded),
            onPressed: _editBlocks,
          ),
        ],
      ),
      body: ListView(
        padding: padSafe(context, const EdgeInsets.fromLTRB(14, 6, 14, 40)),
        children: [
          // ---- 倒计时 ----
          Card(
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: _editExams,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 18, 18, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      e == null ? '还没设考试' : '距离${e.name}',
                      style: TextStyle(color: cs.onSurfaceVariant),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          e == null ? '-' : (days < 0 ? '已经考完' : '$days'),
                          style: serifStyle(
                            days < 0 ? 28 : 56,
                            color: cs.primary,
                            height: 1,
                          ),
                        ),
                        if (e != null && days >= 0)
                          Padding(
                            padding: const EdgeInsets.only(left: 6, bottom: 6),
                            child: Text(
                              '天',
                              style: serifStyle(20, color: cs.onSurface),
                            ),
                          ),
                        const Spacer(),
                        Icon(
                          Icons.edit_calendar_outlined,
                          color: cs.onSurfaceVariant,
                        ),
                      ],
                    ),
                    if (e != null) ...[
                      const SizedBox(height: 6),
                      Text(
                        '${e.at.year} 年 ${e.at.month} 月 ${e.at.day} 日'
                        '${days > 0 ? ' · 约 ${(days / 7).floor()} 周' : ''}',
                        style: TextStyle(
                          color: cs.onSurfaceVariant,
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          // ---- 今天 ----
          Row(
            children: [
              Expanded(
                child: Text(
                  doneN == blocks.length && blocks.isNotEmpty
                      ? '今天全部打卡 ✓'
                      : '今天 $doneN / ${blocks.length}',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              if (focusMin > 0)
                Text(
                  '今天专注 ${StudyFocus.minText(focusMin)}',
                  style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
                ),
            ],
          ),
          const SizedBox(height: 4),
          Card(
            child: Column(
              children: [
                if (blocks.isEmpty)
                  ListTile(
                    title: const Text('还没有每天的小块'),
                    trailing: TextButton(
                      onPressed: _editBlocks,
                      child: const Text('去加'),
                    ),
                  ),
                for (final b in blocks)
                  CheckboxListTile(
                    value: done.contains(b.id),
                    title: Text(b.label),
                    subtitle: b.link == 'words'
                        ? Text(wordsToday ? '今天的单词卡背完了' : '背完今天的单词卡会自动勾上')
                        : null,
                    secondary: b.link == 'words' && !done.contains(b.id)
                        ? TextButton(
                            onPressed: () async {
                              await openWords(context);
                              if (mounted) setState(() {});
                            },
                            child: const Text('去背'),
                          )
                        : null,
                    onChanged: (v) async {
                      await Gaokao.tick(b.id, v ?? false);
                      if (mounted) setState(() {});
                    },
                  ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          // ---- 连续 + 格子 ----
          Text(
            streak > 0 ? '连续全部打卡 $streak 天' : '全部打完一天就开始算连续天数',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          _Heat(now: now, blocks: blocks),
          const SizedBox(height: 6),
          Text(
            '颜色越深，那天打的卡越多。高考打卡、单词卡、专注时间都只存在这台手机上。',
            style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
          ),
        ],
      ),
    );
  }
}

/// 最近 8 周的格子（一列一周，从周一到周日）
class _Heat extends StatelessWidget {
  final DateTime now;
  final List<StudyBlock> blocks;
  const _Heat({required this.now, required this.blocks});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final today = DateTime(now.year, now.month, now.day);
    // 这周一
    final monday = today.subtract(Duration(days: today.weekday - 1));
    final start = monday.subtract(const Duration(days: 7 * 7));
    const wk = ['一', '二', '三', '四', '五', '六', '日'];
    return LayoutBuilder(
      builder: (context, box) {
        final cell = ((box.maxWidth - 24) / 8 - 4).clamp(10.0, 30.0);
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Column(
              children: [
                for (final w in wk)
                  SizedBox(
                    width: 20,
                    height: cell + 4,
                    child: Center(
                      child: Text(
                        w,
                        style: TextStyle(
                          fontSize: 10,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(width: 4),
            for (var c = 0; c < 8; c++)
              Column(
                children: [
                  for (var r = 0; r < 7; r++)
                    Builder(
                      builder: (context) {
                        final d = start.add(Duration(days: c * 7 + r));
                        final future = d.isAfter(today);
                        final v = future ? 0.0 : Gaokao.ratioOn(d, bl: blocks);
                        return Container(
                          width: cell,
                          height: cell,
                          margin: const EdgeInsets.all(2),
                          decoration: BoxDecoration(
                            color: future
                                ? Colors.transparent
                                : v == 0
                                ? cs.surfaceContainerHighest
                                : cs.primary.withValues(alpha: 0.25 + 0.75 * v),
                            borderRadius: BorderRadius.circular(4),
                            border: d == today
                                ? Border.all(color: cs.primary, width: 1.5)
                                : null,
                          ),
                        );
                      },
                    ),
                ],
              ),
          ],
        );
      },
    );
  }
}

// =========================== 改考试 ===========================

class _ExamsPage extends StatefulWidget {
  const _ExamsPage();
  @override
  State<_ExamsPage> createState() => _ExamsPageState();
}

class _ExamsPageState extends State<_ExamsPage> {
  List<Exam> l = Gaokao.exams;

  Future<void> _save() async {
    l.sort((a, b) => a.at.compareTo(b.at));
    await Gaokao.setExams(l);
    if (mounted) setState(() {});
  }

  Future<void> _edit([int? i]) async {
    final old = i == null ? null : l[i];
    final name = TextEditingController(text: old?.name ?? '');
    var at = old?.at ?? DateTime.now().add(const Duration(days: 30));
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          scrollable: true,
          title: Text(old == null ? '加一个考试' : '改考试'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: name,
                decoration: const InputDecoration(labelText: '名字，比如：期末考试'),
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                icon: const Icon(Icons.event_rounded),
                label: Text('${at.year} 年 ${at.month} 月 ${at.day} 日'),
                onPressed: () async {
                  final d = await showDatePicker(
                    context: ctx,
                    initialDate: at,
                    firstDate: DateTime(2020),
                    lastDate: DateTime(2040),
                  );
                  if (d != null)
                    set(() => at = DateTime(d.year, d.month, d.day, 9));
                },
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('好'),
            ),
          ],
        ),
      ),
    );
    final n = name.text.trim();
    name.dispose();
    if (ok != true || n.isEmpty) return;
    if (i == null) {
      l.add(Exam(n, at));
    } else {
      l[i] = Exam(n, at);
    }
    await _save();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('考试倒计时')),
      floatingActionButton: FloatingActionButton.extended(
        icon: const Icon(Icons.add_rounded),
        label: const Text('加考试'),
        onPressed: _edit,
      ),
      body: ListView(
        padding: padSafe(context, const EdgeInsets.fromLTRB(8, 4, 8, 96)),
        children: [
          const Padding(
            padding: EdgeInsets.all(8),
            child: Text('可以加好几个（比如期末、模考），打卡页上显示最近的一个。'),
          ),
          for (var i = 0; i < l.length; i++)
            ListTile(
              leading: const Icon(Icons.flag_outlined),
              title: Text(l[i].name),
              subtitle: Text(
                '${l[i].at.year}-${l[i].at.month}-${l[i].at.day} · 还有 ${Gaokao.daysLeft(l[i])} 天',
              ),
              onTap: () => _edit(i),
              trailing: IconButton(
                tooltip: '删掉',
                icon: const Icon(Icons.delete_outline_rounded),
                onPressed: () async {
                  l.removeAt(i);
                  await _save();
                },
              ),
            ),
          if (!l.any((e) => e.name == Gaokao.defaultExam.name))
            TextButton(
              onPressed: () async {
                l.add(Gaokao.defaultExam);
                await _save();
              },
              child: const Text('加回 2027 年高考（6 月 7 日）'),
            ),
        ],
      ),
    );
  }
}

// =========================== 改每天的小块 ===========================

class _BlocksPage extends StatefulWidget {
  const _BlocksPage();
  @override
  State<_BlocksPage> createState() => _BlocksPageState();
}

class _BlocksPageState extends State<_BlocksPage> {
  List<StudyBlock> l = [...Gaokao.blocks];

  Future<void> _save() async {
    await Gaokao.setBlocks(l);
    if (mounted) setState(() {});
  }

  Future<void> _edit([int? i]) async {
    final old = i == null ? null : l[i];
    final name = TextEditingController(text: old?.name ?? '');
    final mins = TextEditingController(
      text: old == null || old.minutes == 0 ? '' : '${old.minutes}',
    );
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: Text(old == null ? '加一小块' : '改这一块'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: name,
              decoration: const InputDecoration(labelText: '做什么，比如：物理错题'),
            ),
            TextField(
              controller: mins,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: '多少分钟（可以不填）',
                suffixText: '分钟',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('好'),
          ),
        ],
      ),
    );
    final n = name.text.trim();
    final m = int.tryParse(mins.text.trim()) ?? 0;
    name.dispose();
    mins.dispose();
    if (ok != true || n.isEmpty) return;
    final b = StudyBlock(
      old?.id ?? Gaokao.newId(),
      n,
      minutes: m.clamp(0, 600),
      link: old?.link ?? '',
    );
    if (i == null) {
      l.add(b);
    } else {
      l[i] = b;
    }
    await _save();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('每天的小块')),
      floatingActionButton: FloatingActionButton.extended(
        icon: const Icon(Icons.add_rounded),
        label: const Text('加一块'),
        onPressed: _edit,
      ),
      body: ReorderableListView(
        padding: padSafe(context, const EdgeInsets.fromLTRB(8, 4, 8, 96)),
        header: Padding(
          padding: const EdgeInsets.all(8),
          child: Text(
            '默认放了物理、英语、数学、语文和单词卡，点一下改名字和分钟数，拖动可以排顺序。',
            style: TextStyle(color: cs.onSurfaceVariant),
          ),
        ),
        onReorderItem: (a, b) async {
          final x = l.removeAt(a);
          l.insert(b, x);
          await _save();
        },
        children: [
          for (var i = 0; i < l.length; i++)
            ListTile(
              key: ValueKey(l[i].id),
              title: Text(l[i].label),
              subtitle: l[i].link == 'words' ? const Text('背完单词卡自动勾上') : null,
              onTap: () => _edit(i),
              trailing: IconButton(
                tooltip: '删掉',
                icon: const Icon(Icons.delete_outline_rounded),
                onPressed: () async {
                  l.removeAt(i);
                  await _save();
                },
              ),
            ),
        ],
      ),
    );
  }
}
