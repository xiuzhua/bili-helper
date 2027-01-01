// v1.5：高考打卡页。最上面倒计时，中间今天的几小块（勾一下就算做完），下面是连续天数和最近 8 周的格子。
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../gaokao.dart';
import '../study_focus.dart';
import '../ui.dart';
import '../words.dart';
import 'words_page.dart';
import '../adapt.dart';
import 'study_kit.dart';
import '../plat.dart';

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
      appBar: HueBar(
        (z) => z.study,
        title: const Text('高考打卡'),
        actions: [
          IconButton(
            tooltip: '改每天的小块',
            icon: const Icon(Icons.edit_note_rounded),
            onPressed: _editBlocks,
          ),
        ],
      ),
      body: WideSplit(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 40),
        parts: [
          WidePart.left([
            // ---- 倒计时 ----
            HeadLap(
              (z) => z.study,
              top: (on) => InkWell(
                onTap: _editExams,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.bottomLeft,
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.baseline,
                          textBaseline: TextBaseline.alphabetic,
                          children: [
                            Text(
                              e == null ? '-' : (days < 0 ? '已经考完' : '$days'),
                              style: days < 0
                                  ? Ty.title(context, 36, color: on)
                                  : Ty.num(96, color: on),
                            ),
                            if (e != null && days >= 0)
                              Text(
                                ' 天',
                                style: Ty.title(context, 24, color: on),
                              ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    // 小屏放大字时，右边这几行自己换行，不往外挤
                    Container(
                      constraints: BoxConstraints(
                        maxWidth: Plat.ios
                            ? MediaQuery.sizeOf(context).width * 0.58
                            : double.infinity,
                      ),
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Icon(Icons.edit_calendar_rounded, color: on),
                          const SizedBox(height: 6),
                          Text(
                            e == null ? '还没设考试' : '距离${e.name}',
                            textAlign: TextAlign.end,
                            style: Ty.title(context, 18, color: on),
                          ),
                          if (e != null) ...[
                            const SizedBox(height: 2),
                            Text(
                              '${e.at.year}.${e.at.month}.${e.at.day}'
                              '${days > 0 ? ' · 约 ${(days / 7).floor()} 周' : ''}',
                              textAlign: TextAlign.end,
                              style: TextStyle(
                                color: on.withValues(alpha: 0.84),
                                fontSize: 13,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            // ---- 今天 ----
            MzSection(
              doneN == blocks.length && blocks.isNotEmpty
                  ? '今天全部打卡 ✓'
                  : '今天 $doneN / ${blocks.length}',
              sub: focusMin > 0 ? '今天专注 ${StudyFocus.minText(focusMin)}' : null,
            ),
            SoftCard(
              padding: const EdgeInsets.symmetric(vertical: 4),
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
                  for (final (i, b) in blocks.indexed) ...[
                    if (i > 0) const RowLine(indent: 58),
                    _BlockRow(
                      b,
                      done: done.contains(b.id),
                      sub: b.link != 'words'
                          ? null
                          : wordsToday
                          ? '今天的单词卡背完了'
                          : '背完今天的单词卡会自动勾上',
                      onGo: b.link == 'words' && !done.contains(b.id)
                          ? () async {
                              await openWords(context);
                              if (mounted) setState(() {});
                            }
                          : null,
                      onTick: (v) async {
                        await Gaokao.tick(b.id, v);
                        if (mounted) setState(() {});
                      },
                    ),
                  ],
                ],
              ),
            ),
          ]),
          WidePart.right([
            // ---- 连续 + 格子 ----
            MzSection(
              streak > 0 ? '连续全部打卡 $streak 天' : '最近 8 周',
              sub: streak > 0 ? '最近 8 周' : '全部打完一天就开始算连续天数',
            ),
            SoftCard(
              padding: const EdgeInsets.fromLTRB(12, 14, 12, 12),
              child: _Heat(now: now, blocks: blocks),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Text(
                Plat.words('颜色越深，那天打的卡越多。高考打卡、单词卡、专注时间都只存在这台手机上。'),
                style: TextStyle(
                  color: cs.onSurfaceVariant,
                  fontSize: 12,
                  height: 1.6,
                ),
              ),
            ),
          ]),
        ],
      ),
    );
  }
}

/// 一小块：整行都能点，勾上时圆圈弹一下
class _BlockRow extends StatelessWidget {
  final StudyBlock b;
  final bool done;
  final String? sub;
  final VoidCallback? onGo;
  final ValueChanged<bool> onTick;
  const _BlockRow(
    this.b, {
    required this.done,
    required this.sub,
    required this.onGo,
    required this.onTick,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final good = goodColor(context);
    return Semantics(
      checked: done,
      child: InkWell(
        onTap: () {
          HapticFeedback.selectionClick();
          onTick(!done);
        },
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 11, 10, 11),
          child: Row(
            children: [
              AnimatedContainer(
                duration: calmMs(context, 220),
                curve: Curves.easeOutBack,
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: done ? good : Colors.transparent,
                  border: Border.all(
                    color: done ? good : cs.outlineVariant,
                    width: 2,
                  ),
                ),
                child: done
                    ? Icon(
                        Icons.check_rounded,
                        size: 18,
                        color: context.mz.card,
                      )
                    : null,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      b.label,
                      style: Ty.row(context).copyWith(
                        fontSize: 15.5,
                        color: done ? cs.onSurfaceVariant : cs.onSurface,
                      ),
                    ),
                    if (sub != null) Text(sub!, style: Ty.sub(context)),
                  ],
                ),
              ),
              if (onGo != null)
                TextButton(onPressed: onGo, child: const Text('去背')),
            ],
          ),
        ),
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
        final cell = ((box.maxWidth - 24) / 8 - 4).clamp(10.0, 44.0);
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
                                ? cs.onSurface.withValues(alpha: 0.06)
                                : context.mz.study.base.withValues(
                                    alpha: 0.22 + 0.78 * v,
                                  ),
                            borderRadius: BorderRadius.circular(7),
                            border: d == today
                                ? Border.all(color: cs.onSurface, width: 1.5)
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
      appBar: HueBar((z) => z.study, title: const Text('考试倒计时')),
      floatingActionButton: FloatingActionButton.extended(
        icon: const Icon(Icons.add_rounded),
        label: const Text('加考试'),
        onPressed: _edit,
      ),
      body: ListView(
        padding: padWide(context, const EdgeInsets.fromLTRB(8, 4, 8, 96)),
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
      appBar: HueBar((z) => z.study, title: const Text('每天的小块')),
      floatingActionButton: FloatingActionButton.extended(
        icon: const Icon(Icons.add_rounded),
        label: const Text('加一块'),
        onPressed: _edit,
      ),
      body: ReorderableListView(
        padding: padWide(context, const EdgeInsets.fromLTRB(8, 4, 8, 96)),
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
