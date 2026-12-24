// v1.7：学习计划页——月考成绩、弱项、每周时间，这周要看的网课和进度。
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../ai_study.dart';
import '../learn_along.dart';
import '../lesson.dart';
import '../study_plan.dart';
import 'player_page.dart';
import 'study_page.dart' show WrongBookPage, errText;
import '../adapt.dart';
import 'study_kit.dart';
import '../ui.dart';

void openStudyPlan(BuildContext context) => Navigator.push(
  context,
  MaterialPageRoute(builder: (_) => const StudyPlanPage()),
);

/// 「12月21日–27日」
String weekRange(String week) {
  final a = DateTime.parse(week);
  final b = a.add(const Duration(days: 6));
  return a.month == b.month
      ? '${a.month}月${a.day}日–${b.day}日'
      : '${a.month}月${a.day}日–${b.month}月${b.day}日';
}

String minText(int m) => m < 60
    ? '$m 分钟'
    : (m % 60 == 0 ? '${m ~/ 60} 小时' : '${m ~/ 60} 小时 ${m % 60} 分');

class StudyPlanPage extends StatefulWidget {
  const StudyPlanPage({super.key});
  @override
  State<StudyPlanPage> createState() => _StudyPlanPageState();
}

class _StudyPlanPageState extends State<StudyPlanPage> {
  WeekPlan? _p = StudyPlan.current();
  bool _busy = false;
  String _status = '';
  String _err = '';

  @override
  void initState() {
    super.initState();
    // 有成绩但这周还没排：直接排
    if (_p == null && (StudyPlan.latest != null || StudyPlan.weak.isNotEmpty)) {
      _make();
    }
  }

  Future<void> _make() async {
    setState(() {
      _busy = true;
      _err = '';
      _status = '在挑这周要看的网课…';
    });
    try {
      final p = await StudyPlan.make(
        onStatus: (s) {
          if (mounted) setState(() => _status = s);
        },
      );
      if (mounted) setState(() => _p = p);
    } catch (e) {
      if (mounted) setState(() => _err = errText(e));
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _editExam([ExamScore? old]) async {
    final e = await showDialog<ExamScore>(
      context: context,
      builder: (_) => _ExamDialog(old: old ?? StudyPlan.latest),
    );
    if (e == null) return;
    await StudyPlan.addExam(e);
    if (mounted) setState(() {});
    await _make();
  }

  Future<void> _editWeekMin() async {
    final c = TextEditingController(text: '${StudyPlan.weekMin}');
    final v = await showDialog<int>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('每周能学多少分钟'),
        content: TextField(
          controller: c,
          autofocus: true,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: const InputDecoration(
            suffixText: '分钟',
            helperText: '只算看网课的时间。周六两小时就填 120',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, int.tryParse(c.text)),
            child: const Text('好'),
          ),
        ],
      ),
    );
    if (v == null) return;
    await StudyPlan.setWeekMin(v);
    await _make();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final p = _p;
    final exam = StudyPlan.latest;
    final weak = StudyPlan.weak;
    final lessons = Lessons.all();
    final due = WrongBook.due().length;
    final (done, total) = p == null
        ? (0, 0)
        : StudyPlan.progress(p, lessons: lessons);
    final subs = p == null
        ? const <String, (int, int)>{}
        : StudyPlan.bySubject(p, lessons: lessons);
    return Scaffold(
      appBar: AppBar(
        title: const Text('学习计划'),
        actions: [
          IconButton(
            tooltip: '重新排这周',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _busy ? null : _make,
          ),
        ],
      ),
      body: WideSplit(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 40),
        parts: [
          WidePart.left([
            // ---- 这周进度 ----
            SoftCard(
              radius: Rd.xl,
              padding: const EdgeInsets.fromLTRB(18, 18, 18, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Ring(
                        value: total == 0 ? 0 : done / total,
                        size: 82,
                        child: p == null
                            ? Icon(
                                Icons.event_note_rounded,
                                size: 28,
                                color: context.mz.study.base,
                              )
                            : Text(
                                '$done/$total',
                                textScaler: TextScaler.noScaling,
                                style: Ty.num(21, color: cs.onSurface),
                              ),
                      ),
                      const SizedBox(width: 18),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              p == null ? '这周还没排' : '这周（${weekRange(p.week)}）',
                              style: Ty.sub(context),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              p == null ? '录入成绩就能排' : '看完 $done / $total 节',
                              style: Ty.card(context),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  if (subs.isNotEmpty) const SizedBox(height: 14),
                  for (final e in subs.entries)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 9),
                      child: Row(
                        children: [
                          ConstrainedBox(
                            constraints: const BoxConstraints(minWidth: 44),
                            child: Text(e.key, style: Ty.row(context)),
                          ),
                          Expanded(
                            child: MzBar(
                              e.value.$2 == 0 ? 0 : e.value.$1 / e.value.$2,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Text(
                            '${e.value.$1}/${e.value.$2}',
                            style: Ty.sub(context).copyWith(fontFeatures: kTab),
                          ),
                        ],
                      ),
                    ),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '每周 ${minText(StudyPlan.weekMin)}',
                          style: TextStyle(color: cs.onSurfaceVariant),
                        ),
                      ),
                      TextButton(
                        onPressed: _busy ? null : _editWeekMin,
                        child: const Text('改'),
                      ),
                    ],
                  ),
                  if (_busy) ...[
                    const MzBar(null),
                    const SizedBox(height: 6),
                    Text(_status, style: Ty.sub(context)),
                    const SizedBox(height: 6),
                  ],
                  if (_err.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(
                        _err,
                        style: TextStyle(color: badColor(context), height: 1.5),
                      ),
                    ),
                ],
              ),
            ),
          ]),
          WidePart.right([
            // ---- 错题复习 ----
            MzGroup(
              children: [
                MzRow(
                  icon: Icons.replay_rounded,
                  hue: context.mz.music,
                  title: due == 0 ? '今天没有该复习的错题' : '今天要复习 $due 道错题',
                  sub: '做错的题第二天推给你，做对了隔得越来越久',
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const WrongBookPage(today: true),
                    ),
                  ).then((_) => setState(() {})),
                ),
              ],
            ),
            // ---- 月考成绩 ----
            MzSection(
              '月考成绩',
              sub: exam == null
                  ? null
                  : '${exam.name} · ${DateTime.fromMillisecondsSinceEpoch(exam.at).month}月${DateTime.fromMillisecondsSinceEpoch(exam.at).day}日',
              trailing: TextButton(
                onPressed: _busy ? null : () => _editExam(),
                child: Text(exam == null ? '录入' : '录一次新的'),
              ),
            ),
            SoftCard(
              child: exam == null
                  ? Text(
                      '录入最近一次月考的各科分数，分数低的科目这周多分时间。没考的科目空着就行。',
                      style: TextStyle(height: 1.6, color: cs.onSurfaceVariant),
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // 分数低的不标红，只是条短一点，旁边写着这周多分了多少时间
                        for (final s in gaokaoSubjects)
                          if (exam.scores[s] case final v?)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 5),
                              child: Row(
                                children: [
                                  ConstrainedBox(
                                    constraints: const BoxConstraints(
                                      minWidth: 44,
                                    ),
                                    child: Text(s, style: Ty.row(context)),
                                  ),
                                  Expanded(
                                    child: MzBar(
                                      exam.ratio(s).clamp(0.0, 1.0),
                                      height: 8,
                                      gradient: LinearGradient(
                                        colors: [
                                          context.mz.study.base.withValues(
                                            alpha: 0.6,
                                          ),
                                          context.mz.study.base,
                                        ],
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Text(
                                    '$v/${exam.fullOf(s)}',
                                    style: Ty.sub(
                                      context,
                                    ).copyWith(fontFeatures: kTab),
                                  ),
                                ],
                              ),
                            ),
                        if (p != null && p.minutes.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Text(
                            '这周时间：${p.minutes.entries.map((e) => '${e.key} ${e.value} 分钟').join(' · ')}',
                            style: Ty.sub(context),
                          ),
                        ],
                      ],
                    ),
            ),
            // ---- 弱项 ----
            const MzSection('弱项（多分时间）'),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                for (final s in gaokaoSubjects)
                  FilterChip(
                    showCheckmark: false,
                    label: Text(s),
                    selected: weak.contains(s),
                    onSelected: _busy
                        ? null
                        : (on) async {
                            final w = {...weak};
                            on ? w.add(s) : w.remove(s);
                            await StudyPlan.setWeak(w);
                            setState(() {});
                          },
                  ),
              ],
            ),
            if (weak.isNotEmpty || exam != null)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: _busy ? null : _make,
                  child: const Text('按这个重新排'),
                ),
              ),
          ]),
          WidePart.left([
            // ---- 这周要看的 ----
            if (p != null) ...[
              const MzSection('这周要看'),
              if (p.items.isEmpty)
                const Text(
                  '没挑到视频。先在专注主页「挑收藏夹」选放网课的收藏夹 / 合集，或者建个学习笔记本，再点右上角重新排。',
                ),
              for (final g in p.gaps)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text(
                    '$g：收藏里没找到$g网课，可以去「发现」搜一搜，收藏到网课收藏夹里再重新排。',
                    style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
                  ),
                ),
              if (p.items.isNotEmpty)
                SoftCard(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Column(
                    children: [
                      for (final (i, v) in p.items.indexed) ...[
                        if (i > 0) const RowLine(indent: 54),
                        _planRow(p, v, lessons),
                      ],
                    ],
                  ),
                ),
              const SizedBox(height: 6),
              Text(
                '看到九成、出了课后小结就自动算看完；在别处看的可以自己勾。没看完的下周接着排。',
                style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
              ),
            ],
          ]),
        ],
      ),
    );
  }

  /// 一节课：左边勾，中间标题点了就看，右边播放
  Widget _planRow(WeekPlan p, PlanVid v, List<LessonRec> lessons) {
    final cs = Theme.of(context).colorScheme;
    final done = StudyPlan.isDone(p, v, lessons: lessons);
    void play() => Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => PlayerPage.online(v.video, cid: v.cid)),
    ).then((_) => setState(() => _p = StudyPlan.current()));
    return InkWell(
      onTap: play,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(6, 6, 8, 6),
        child: Row(
          children: [
            Checkbox(
              value: done,
              shape: const CircleBorder(),
              activeColor: goodColor(context),
              checkColor: context.mz.card,
              onChanged: (on) async {
                await StudyPlan.tick(v.bvid, on ?? false);
                setState(() => _p = StudyPlan.current());
              },
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    v.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Ty.row(
                      context,
                      color: done ? cs.onSurfaceVariant : cs.onSurface,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    [
                      v.subject,
                      if (v.sec > 0) '${(v.sec / 60).ceil()} 分钟',
                      if (v.up.isNotEmpty) v.up,
                    ].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Ty.sub(context),
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: '去看',
              icon: Icon(
                Icons.play_circle_rounded,
                size: 28,
                color: context.mz.study.base,
              ),
              onPressed: play,
            ),
          ],
        ),
      ),
    );
  }
}

class _ExamDialog extends StatefulWidget {
  final ExamScore? old;
  const _ExamDialog({this.old});
  @override
  State<_ExamDialog> createState() => _ExamDialogState();
}

class _ExamDialogState extends State<_ExamDialog> {
  late final _name = TextEditingController(text: '${DateTime.now().month}月月考');
  late final _c = {
    for (final s in gaokaoSubjects)
      s: TextEditingController(
        text: widget.old?.scores[s] == null ? '' : '${widget.old!.scores[s]}',
      ),
  };
  String _err = '';

  void _ok() {
    final sc = <String, int>{};
    for (final e in _c.entries) {
      final t = e.value.text.trim();
      if (t.isEmpty) continue;
      final v = int.tryParse(t);
      if (v == null || v < 0 || v > fullMark(e.key)) {
        setState(() => _err = '${e.key} 的分数不对（0～${fullMark(e.key)}）');
        return;
      }
      sc[e.key] = v;
    }
    if (sc.isEmpty) {
      setState(() => _err = '至少填一科');
      return;
    }
    Navigator.pop(
      context,
      ExamScore(
        _name.text.trim().isEmpty ? '月考' : _name.text.trim(),
        DateTime.now().millisecondsSinceEpoch,
        sc,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('录入月考成绩'),
      content: SizedBox(
        width: 320,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: _name,
                decoration: const InputDecoration(labelText: '哪次考试'),
              ),
              const SizedBox(height: 6),
              const Text('没考的科目空着。', style: TextStyle(fontSize: 12)),
              for (final s in gaokaoSubjects)
                TextField(
                  controller: _c[s],
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: InputDecoration(
                    labelText: s,
                    suffixText: '/ ${fullMark(s)}',
                    isDense: true,
                  ),
                ),
              if (_err.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    _err,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(onPressed: _ok, child: const Text('排计划')),
      ],
    );
  }
}

/// 首页、专注主页上的小卡片：这周看了几节、今天要复习几道错题
class StudyPlanTile extends StatelessWidget {
  const StudyPlanTile({super.key});

  @override
  Widget build(BuildContext context) {
    final p = StudyPlan.current();
    final due = WrongBook.due().length;
    final (r, n) = LiveQuiz.today();
    final String title;
    final String sub;
    double? v;
    if (p == null) {
      title = '学习计划';
      sub = '录入月考成绩，按弱项排每周要看的网课';
    } else {
      final (d, t) = StudyPlan.progress(p);
      title = '这周网课 $d / $t 节';
      v = t == 0 ? 0 : d / t;
      final subs = StudyPlan.bySubject(p);
      sub = subs.entries
          .map((e) => '${e.key} ${e.value.$1}/${e.value.$2}')
          .join(' · ');
    }
    return MzRow(
      icon: Icons.event_note_rounded,
      hue: context.mz.study,
      title: title,
      sub: [
        sub,
        if (due > 0) '今天复习 $due 道错题',
        if (n > 0) '今天边看边测对 $r/$n',
      ].where((x) => x.isNotEmpty).join('\n'),
      trailing: v == null
          ? null
          : Ring(value: v, size: 34, stroke: 4, color: context.mz.study.base),
      onTap: () => openStudyPlan(context),
    );
  }
}
