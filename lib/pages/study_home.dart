// 学习首页最上面那一块：今天要做什么、做到哪了、一点就开始。
// 只读各处现成的数据（错题、单词、计划、打卡、专注），不改复习和计划的算法。
import 'package:flutter/material.dart';

import '../adapt.dart';
import '../ai_study.dart';
import '../gaokao.dart';
import '../lesson.dart';
import '../notebook.dart';
import '../study_focus.dart';
import '../study_plan.dart';
import '../ui.dart';
import '../words.dart';
import 'focus_page.dart';
import 'gaokao_page.dart';
import 'lesson_page.dart';
import 'player_page.dart';
import 'study_kit.dart';
import 'study_page.dart';
import 'study_plan_page.dart';
import 'words_page.dart';
import 'wrong_review_page.dart';

/// 今天的一件事
class TodayTask {
  final String id;
  final IconData icon;
  final String title;
  final String sub;

  /// 大按钮上的字
  final String cta;
  final int done;
  final int total;
  final int minutes;
  final Future<void> Function(BuildContext context) start;
  const TodayTask({
    required this.id,
    required this.icon,
    required this.title,
    required this.sub,
    required this.cta,
    required this.done,
    required this.total,
    required this.minutes,
    required this.start,
  });

  bool get finished => done >= total;
  double get ratio => total == 0 ? 1 : (done / total).clamp(0, 1).toDouble();
}

Future<void> _go(BuildContext c, Widget page) =>
    Navigator.push<void>(c, MaterialPageRoute(builder: (_) => page));

/// 今天的清单，按「先还旧账、再学新的」排
List<TodayTask> todayTasks({DateTime? now}) {
  final t = now ?? DateTime.now();
  bool isToday(int ms) =>
      ms > 0 && dayKey(DateTime.fromMillisecondsSinceEpoch(ms)) == dayKey(t);
  final wb = WordBook.I;
  final fresh = wb.todayNew();
  final graded = wb.gradedToday;
  final freshKeys = {for (final c in fresh) c.key};
  final freshLeft = [
    for (final c in fresh)
      if (!graded.contains(c.key)) c,
  ];
  final wDue = WrongBook.due(now: t).length;
  final wDone = [
    ...WrongBook.all(),
    ...WrongBook.archived(),
  ].where((w) => isToday(w.last) && !dayKeyOfMs(w.ts, t)).length;
  final rDue = wb.dueReview();
  final rDone = graded.where((k) => !freshKeys.contains(k)).length;
  final plan = StudyPlan.current(now: t);
  final lessons = Lessons.all();
  final next = plan?.items
      .where((v) => !StudyPlan.isDone(plan, v, lessons: lessons))
      .firstOrNull;
  final vDue = Review.due(Notebooks.all(), now: t);
  return [
    if (wDue + wDone > 0)
      TodayTask(
        id: 'wrong',
        icon: Icons.replay_rounded,
        title: '复习错题',
        sub: wDue == 0 ? '今天的都做过了' : '到期 $wDue 道',
        cta: '复习 $wDue 道错题',
        done: wDone,
        total: wDone + wDue,
        minutes: wDue * 2,
        start: (c) => _go(c, const WrongReviewPage()),
      ),
    if (rDue.isNotEmpty || rDone > 0)
      TodayTask(
        id: 'review',
        icon: Icons.event_repeat_rounded,
        title: '复习单词',
        sub: rDue.isEmpty ? '今天的都过了一遍' : '到期 ${rDue.length} 个',
        cta: '复习 ${rDue.length} 个单词',
        done: rDone,
        total: rDone + rDue.length,
        minutes: (rDue.length * 8 / 60).ceil(),
        start: (c) =>
            _go(c, WordSessionPage(cards: rDue, quiz: false, title: '复习')),
      ),
    if (fresh.isNotEmpty)
      TodayTask(
        id: 'words',
        icon: Icons.style_outlined,
        title: '今天的新词',
        sub: freshLeft.isEmpty
            ? '${fresh.length} 个背完了'
            : '还剩 ${freshLeft.length} 个',
        cta: '背 ${freshLeft.length} 个新词',
        done: fresh.length - freshLeft.length,
        total: fresh.length,
        minutes: (freshLeft.length * 12 / 60).ceil(),
        start: (c) => freshLeft.isEmpty
            ? _go(c, const WordsPage())
            : _go(
                c,
                WordSessionPage(cards: freshLeft, quiz: false, title: '今天的新词'),
              ),
      ),
    if (plan != null && next != null)
      TodayTask(
        id: 'lesson',
        icon: Icons.play_circle_outline_rounded,
        title: next.title,
        sub: [
          next.subject,
          if (next.sec > 0) '${(next.sec / 60).ceil()} 分钟',
          '这周 ${StudyPlan.progress(plan, lessons: lessons).$1}/${plan.items.length} 节',
        ].join(' · '),
        cta: '看下一节${next.subject}课',
        done: 0,
        total: 1,
        minutes: (next.sec / 60).ceil(),
        start: (c) => _go(c, PlayerPage.online(next.video, cid: next.cid)),
      ),
    if (vDue.isNotEmpty)
      TodayTask(
        id: 'video',
        icon: Icons.history_edu_rounded,
        title: '回看学过的视频',
        sub: '${vDue.length} 个该再看一眼',
        cta: '回看「${vDue.first.$2.title}」',
        done: 0,
        total: 1,
        minutes: 5,
        start: (c) =>
            _go(c, StudyPage(vDue.first.$2.video, cid: vDue.first.$2.cid)),
      ),
  ];
}

/// 这道题是不是今天才错的（今天新错的不算「复习过」）
bool dayKeyOfMs(int ms, DateTime t) =>
    dayKey(DateTime.fromMillisecondsSinceEpoch(ms)) == dayKey(t);

/// 学习首页最上面：今天、专注和打卡、四个入口
class StudyHubCard extends StatefulWidget {
  /// 学完回来，外面也要刷新（复习列表、错题数）
  final VoidCallback? onBack;

  /// 页头最上面那一排（菜单、按钮）
  final Widget Function(Color on)? bar;

  /// 下面接着放的：回看、笔记本、AI 工具。宽屏时放到右边一栏
  final List<Widget> rest;
  const StudyHubCard({super.key, this.onBack, this.bar, this.rest = const []});
  @override
  State<StudyHubCard> createState() => _StudyHubCardState();
}

class _StudyHubCardState extends State<StudyHubCard> {
  Future<void> _run(Future<void> Function(BuildContext c) f) async {
    await f(context);
    if (!mounted) return;
    setState(() {});
    widget.onBack?.call();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: StudyFocus.I,
    builder: (context, _) {
      final now = DateTime.now();
      final tasks = todayTasks(now: now);
      final hue = context.mz.study;
      final on = headTone(context, hue).on;
      return LayoutBuilder(
        builder: (context, box) {
          final wide = box.maxWidth >= 720;
          final gap = wide
              ? 20.0 + ((box.maxWidth - 1160) / 2).clamp(0.0, 2000.0)
              : Sp.page;
          final side = EdgeInsets.symmetric(horizontal: gap);
          final today = _TodayCard(tasks: tasks, run: _run);
          final pair = _pair(context, now);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              MzHead(
                hue: hue,
                bite: 84,
                reach: wide ? 0.3 : 0.44,
                over: Padding(
                  padding: side,
                  child: wide
                      ? Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  today,
                                  const SizedBox(height: 12),
                                  pair,
                                  const SizedBox(height: 14),
                                  _entries(context),
                                ],
                              ),
                            ),
                            const SizedBox(width: 24),
                            // 右边一栏从色块下面开始
                            Expanded(
                              child: Padding(
                                padding: const EdgeInsets.only(top: 84),
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: widget.rest,
                                ),
                              ),
                            ),
                          ],
                        )
                      : today,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (widget.bar != null) widget.bar!(on),
                    Padding(
                      padding: wide
                          ? EdgeInsets.only(left: gap, right: box.maxWidth / 2)
                          : side,
                      child: _Hello(
                        now: now,
                        on: on,
                        left: tasks.where((t) => !t.finished).length,
                        any: tasks.isNotEmpty,
                        onExam: () => _run((c) => _go(c, const GaokaoPage())),
                      ),
                    ),
                  ],
                ),
              ),
              if (!wide)
                Padding(
                  padding: side,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const SizedBox(height: 12),
                      pair,
                      const SizedBox(height: 14),
                      _entries(context),
                    ],
                  ),
                ),
              if (!wide && widget.rest.isNotEmpty)
                Padding(
                  padding: side,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: widget.rest,
                  ),
                ),
            ],
          );
        },
      );
    },
  );

  /// 专注和打卡：宽够就并排，小屏、大字号就上下放
  Widget _pair(BuildContext context, DateTime now) {
    final focus = _FocusCard(
      onTap: () => _run((c) async {
        StudyFocus.I.on ? await stopFocus(c) : await showFocusStart(c);
      }),
    );
    final check = _CheckCard(
      now: now,
      onTap: () => _run((c) => _go(c, const GaokaoPage())),
    );
    return LayoutBuilder(
      builder: (context, box) {
        final k = MediaQuery.textScalerOf(context).scale(14) / 14;
        if (box.maxWidth / k < 330) {
          return Column(children: [focus, const SizedBox(height: 10), check]);
        }
        return IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: focus),
              const SizedBox(width: 10),
              Expanded(child: check),
            ],
          ),
        );
      },
    );
  }

  Widget _entries(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final z = context.mz;
    Widget cell(IconData i, Hue h, String s, Widget page) => Expanded(
      child: MzPress(
        child: InkWell(
          borderRadius: BorderRadius.circular(Rd.m),
          onTap: () => _run((c) => _go(c, page)),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 2),
            child: Column(
              children: [
                MzIcon(i, hue: h, size: 48),
                const SizedBox(height: 7),
                fitText(
                  Text(
                    s,
                    style: TextStyle(fontSize: 12.5, color: cs.onSurface),
                  ),
                  at: Alignment.center,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    return Row(
      children: [
        cell(Icons.style_rounded, z.find, '单词卡', const WordsPage()),
        cell(Icons.menu_book_rounded, z.music, '错题本', const WrongBookPage()),
        cell(Icons.event_note_rounded, z.study, '学习计划', const StudyPlanPage()),
        cell(Icons.sticky_note_2_rounded, z.down, '网课笔记', const LessonsPage()),
      ],
    );
  }
}

const _wk = ['一', '二', '三', '四', '五', '六', '日'];

class _Hello extends StatelessWidget {
  final DateTime now;
  final int left;
  final bool any;
  final Color on;
  final VoidCallback onExam;
  const _Hello({
    required this.now,
    required this.on,
    required this.left,
    required this.any,
    required this.onExam,
  });

  @override
  Widget build(BuildContext context) {
    final exam = Gaokao.next(now: now);
    final days = exam == null ? 0 : Gaokao.daysLeft(exam, now: now);
    final small = TextStyle(fontSize: 13.5, color: on.withValues(alpha: 0.86));
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 6, 6, 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  InkWell(
                    borderRadius: BorderRadius.circular(Rd.s),
                    onTap: onExam,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text.rich(
                          TextSpan(
                            text:
                                '${now.month}月${now.day}日 周${_wk[now.weekday - 1]}',
                            children: [
                              if (exam != null && days >= 0) ...[
                                TextSpan(text: ' · 距离${exam.name} '),
                                TextSpan(
                                  text: '$days',
                                  style: Ty.num(18, color: on),
                                ),
                                const TextSpan(text: ' 天'),
                              ],
                            ],
                          ),
                          style: small,
                          maxLines: 1,
                        ),
                      ),
                    ),
                  ),
                  // 窄屏、大字：缩一点也要在一行里，别把「小事」挤到下一行
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      left > 0
                          ? '今天有 $left 件小事'
                          : any
                          ? '今天的都做完了'
                          : '今天想学点什么',
                      style: Ty.hero(context, color: on),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          // 趴在今天这张卡上的橘猫
          const MzPeek(width: 100),
          const SizedBox(width: 10),
        ],
      ),
    );
  }
}

class _TodayCard extends StatelessWidget {
  final List<TodayTask> tasks;
  final Future<void> Function(Future<void> Function(BuildContext c)) run;
  const _TodayCard({required this.tasks, required this.run});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final next = tasks.where((t) => !t.finished).firstOrNull;
    if (tasks.isEmpty) {
      return SoftCard(
        margin: EdgeInsets.zero,
        radius: 24,
        child: Row(
          children: [
            MzIcon(Icons.done_all_rounded, hue: context.mz.down, size: 48),
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                '词背完了，错题也没有到期的。想看课就去「学习计划」排几节。',
                style: TextStyle(height: 1.55, color: cs.onSurfaceVariant),
              ),
            ),
          ],
        ),
      );
    }
    return SoftCard(
      margin: EdgeInsets.zero,
      padding: EdgeInsets.zero,
      radius: 24,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // 一件事一格，做多少填多少
                SlantSteps([for (final t in tasks) t.ratio]),
                const SizedBox(height: 14),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            next == null ? '收工' : '接下来',
                            style: TextStyle(
                              fontSize: 13,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            next == null ? '去歇会儿，明天再见' : next.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: Ty.title(
                              context,
                              next?.id == 'lesson' ? 20 : 27,
                            ).copyWith(height: 1.2),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            next == null
                                ? '到期的错题和单词都过了一遍'
                                : [
                                    next.sub,
                                    if (next.minutes > 0 && next.id != 'lesson')
                                      '约 ${next.minutes} 分钟',
                                  ].join(' · '),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    if (next == null)
                      const SizedBox(
                        width: 96,
                        child: LongCat(1, mood: CatMood.done, height: 46),
                      )
                    else if (next.total - next.done > 1)
                      capText(
                        RollingNum(
                          next.total - next.done,
                          size: 62,
                          color: cs.onSurface,
                        ),
                      ),
                  ],
                ),
                if (next != null) ...[
                  const SizedBox(height: 14),
                  MzButton(
                    next.cta,
                    key: const ValueKey('studyNext'),
                    icon: Icons.play_arrow_rounded,
                    wide: true,
                    height: 54,
                    onTap: () => run(next.start),
                  ),
                ],
              ],
            ),
          ),
          for (final t in tasks)
            if (t != next) ...[
              const RowLine(indent: 18),
              _TaskRow(t, () => run(t.start)),
            ],
          if (tasks.length > 1) const SizedBox(height: 4),
        ],
      ),
    );
  }
}

/// 一排斜的小格子：几件事就几格，每格填到 [v]（0~1）。看视频的分段、单词卡的第几张也用它
class SlantSteps extends StatelessWidget {
  final List<double> v;
  final double height;

  /// 每格自己的颜色；空 = 毛色
  final List<Color?>? colors;
  const SlantSteps(this.v, {super.key, this.height = 9, this.colors});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final full = v.where((x) => x >= 1).length;
    return Semantics(
      label: '一共 ${v.length} 件，做完 $full 件',
      child: Row(
        children: [
          for (final (i, x) in v.indexed) ...[
            if (i > 0) const SizedBox(width: 5),
            Expanded(
              child: TweenAnimationBuilder<double>(
                tween: Tween(end: x.clamp(0.0, 1.0)),
                duration: calm(context) ? Duration.zero : Mo.slow,
                curve: Mo.out,
                builder: (_, t, _) => CustomPaint(
                  size: Size(double.infinity, height),
                  painter: _StepPainter(
                    t,
                    colors?[i] ?? context.mz.fur,
                    cs.onSurface.withValues(alpha: 0.12),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _StepPainter extends CustomPainter {
  final double v;
  final Color fg, bg;
  _StepPainter(this.v, this.fg, this.bg);
  @override
  void paint(Canvas canvas, Size s) {
    final p = slantPath(Offset.zero & s, s.height * 0.32, k: 0.4);
    canvas.drawPath(p, Paint()..color = bg);
    if (v <= 0) return;
    canvas.save();
    canvas.clipPath(p);
    canvas.drawRect(
      Rect.fromLTWH(0, 0, s.width * v, s.height),
      Paint()..color = fg,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_StepPainter o) => o.v != v || o.fg != fg || o.bg != bg;
}

class _TaskRow extends StatelessWidget {
  final TodayTask t;
  final VoidCallback onTap;
  const _TaskRow(this.t, this.onTap);

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final fin = t.finished;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 11, 14, 11),
        child: Row(
          children: [
            SizedBox(
              width: 40,
              child: fin
                  ? Align(
                      alignment: Alignment.centerLeft,
                      child: MzIcon(
                        Icons.check_rounded,
                        hue: context.mz.down,
                        size: 32,
                      ),
                    )
                  : t.total - t.done > 1
                  ? FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        '${t.total - t.done}',
                        style: Ty.num(30, color: cs.onSurface),
                      ),
                    )
                  : Align(
                      alignment: Alignment.centerLeft,
                      child: Icon(t.icon, size: 24, color: cs.onSurface),
                    ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    t.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15,
                      height: 1.35,
                      color: fin ? cs.onSurfaceVariant : cs.onSurface,
                    ),
                  ),
                  Text(
                    t.sub,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            if (!fin)
              Icon(Icons.chevron_right_rounded, size: 20, color: cs.outline),
          ],
        ),
      ),
    );
  }
}

/// 专注：今天多久、这七天的小柱子，整张能点
class _FocusCard extends StatelessWidget {
  final VoidCallback onTap;
  const _FocusCard({required this.onTap});

  @override
  Widget build(BuildContext context) {
    final h = context.mz.ai;
    final f = StudyFocus.I;
    final l = f.left;
    final week = f.week();
    return MzBlock(
      hue: h,
      radius: 20,
      reach: 0.3,
      count: 3,
      padding: const EdgeInsets.fromLTRB(15, 13, 12, 13),
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  f.on ? '专注中' : '专注模式',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    color: h.on.withValues(alpha: 0.86),
                  ),
                ),
              ),
              Container(
                width: 30,
                height: 28,
                decoration: ShapeDecoration(
                  color: context.mz.fur,
                  shape: const SlantBorder(radius: 9),
                ),
                child: Icon(
                  f.on ? Icons.stop_rounded : Icons.play_arrow_rounded,
                  size: 20,
                  color: context.mz.onFur,
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              f.on && l != null
                  ? '还剩 ${StudyFocus.minText((l.inSeconds / 60).ceil())}'
                  : f.todayMin == 0
                  ? '点一下开始'
                  : StudyFocus.minText(f.todayMin),
              style: Ty.num(23, color: h.on),
            ),
          ),
          const SizedBox(height: 10),
          WeekBars(week, on: h.on),
        ],
      ),
    );
  }
}

/// 七根小柱子，最后一根是今天
class WeekBars extends StatelessWidget {
  final List<int> v;
  final double height;

  /// 压在色块上时，柱子跟着字的颜色走
  final Color? on;
  const WeekBars(this.v, {super.key, this.height = 30, this.on});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final top = v.fold(30, (a, b) => a > b ? a : b);
    return Semantics(
      label: '最近七天专注：${v.map((e) => '$e 分钟').join('、')}',
      child: SizedBox(
        height: height,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            for (final (i, m) in v.indexed)
              Expanded(
                child: Container(
                  margin: EdgeInsets.only(left: i == 0 ? 0 : 5),
                  height: m == 0 ? 4 : 6 + (height - 6) * m / top,
                  decoration: ShapeDecoration(
                    shape: const SlantBorder(radius: 3),
                    color: m == 0
                        ? (on ?? cs.onSurface).withValues(alpha: 0.16)
                        : i == v.length - 1
                        ? context.mz.fur
                        : (on ?? context.mz.study.base).withValues(alpha: 0.45),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 打卡：这周七个点；连着打的天数只在有的时候说，断了不提
class _CheckCard extends StatelessWidget {
  final DateTime now;
  final VoidCallback onTap;
  const _CheckCard({required this.now, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final blocks = Gaokao.blocks;
    final done = Gaokao.doneOn(now);
    final n = blocks.where((b) => done.contains(b.id)).length;
    final streak = Gaokao.streak(now: now);
    final monday = now.subtract(Duration(days: now.weekday - 1));
    return SoftCard(
      margin: EdgeInsets.zero,
      radius: 20,
      padding: const EdgeInsets.fromLTRB(14, 13, 12, 13),
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  streak > 1 ? '打卡 · 连着 $streak 天' : '打卡',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
                ),
              ),
              Icon(
                Icons.event_available_rounded,
                size: 21,
                color: context.mz.find.base,
              ),
            ],
          ),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              blocks.isEmpty ? '还没设' : '$n / ${blocks.length}',
              style: Ty.num(23, color: cs.onSurface),
            ),
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: 30,
            child: Row(
              children: [
                for (var i = 0; i < 7; i++)
                  Expanded(
                    child: Center(
                      child: _DayDot(
                        label: _wk[i],
                        today: i == now.weekday - 1,
                        v: i > now.weekday - 1
                            ? null
                            : Gaokao.ratioOn(
                                monday.add(Duration(days: i)),
                                bl: blocks,
                              ),
                      ),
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

class _DayDot extends StatelessWidget {
  final String label;
  final bool today;
  final double? v;
  const _DayDot({required this.label, required this.today, required this.v});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final x = v ?? 0;
    return FittedBox(
      child: Container(
        width: 21,
        height: 22,
        alignment: Alignment.center,
        decoration: ShapeDecoration(
          color: x == 0
              ? cs.onSurface.withValues(alpha: v == null ? 0.04 : 0.08)
              : context.mz.fur.withValues(alpha: 0.3 + 0.7 * x),
          shape: SlantBorder(
            radius: 6,
            side: today
                ? BorderSide(color: cs.onSurface, width: 1.6)
                : BorderSide.none,
          ),
        ),
        child: Text(
          label,
          textScaler: TextScaler.noScaling,
          style: TextStyle(
            fontSize: 9.5,
            height: 1,
            color: x > 0.6 ? context.mz.onFur : cs.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}
