// v1.5：网课笔记。看完一节课：上面是 AI 的课后小结，下面是几道小测（做错的进错题本）。
// 「网课笔记」列表按天排，点进去就是那节课的小结（缓存过的不再花钱），可以全部导出成一个 Markdown。
import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';

import '../ai.dart';
import '../ai_study.dart';
import '../api.dart';
import '../lesson.dart';
import '../md_view.dart';
import '../store.dart';
import '../ui.dart';
import '../widgets.dart';
import 'ai_learn_pages.dart' show ReviewAudioPage;
import 'player_page.dart';
import 'study_page.dart';
import '../adapt.dart';
import 'study_kit.dart';

void openLesson(BuildContext context, VideoItem v, {int cid = 0}) =>
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => LessonPage(v, cid: cid)),
    );

class LessonPage extends StatefulWidget {
  final VideoItem v;
  final int cid;
  const LessonPage(this.v, {super.key, this.cid = 0});
  @override
  State<LessonPage> createState() => _LessonPageState();
}

class _LessonPageState extends State<LessonPage> {
  StudySrc? src;
  String status = '在读字幕…';
  String? err;
  CancelToken? _cancel;

  String note = '';
  bool noteBusy = false;
  String? noteErr;

  List<QuizQ> quiz = const [];
  bool quizBusy = false;
  String? quizErr;
  final picks = <int, int>{};
  int seed = newQuizSeed();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _cancel?.cancel();
    super.dispose();
  }

  Future<void> _load({bool asr = false}) async {
    _cancel?.cancel();
    final c = _cancel = CancelToken();
    setState(() {
      err = null;
      status = asr ? '准备语音转文字…' : '在读字幕…';
    });
    try {
      final s = await Study.load(
        widget.v,
        cid: widget.cid,
        asr: asr,
        cancel: c,
        onStatus: (t) {
          if (mounted) setState(() => status = t);
        },
      );
      if (!mounted) return;
      setState(() => src = s);
      await Lessons.log(s.v, s.cid);
      // 出过的直接拿缓存，没出过就自动开始写（就是为这个点进来的）
      final n = await Study.cached('lesson', s);
      final q = await Study.cached('quiz', s);
      if (!mounted) return;
      setState(() {
        if (n != null) note = n;
        if (q != null) quiz = parseQuiz(q);
      });
      if (!s.ok) return;
      if (n == null) unawaited(_genNote());
      if (q == null) unawaited(_genQuiz());
    } catch (e) {
      if (mounted && !c.isCancelled) setState(() => err = errText(e));
    }
  }

  Future<void> _genNote({bool fresh = false}) async {
    final s = src;
    if (s == null || noteBusy) return;
    if (!AiConfig.current.ready) {
      setState(() => noteErr = AiConfig.notReadyWhy);
      return;
    }
    setState(() {
      noteBusy = true;
      noteErr = null;
      if (fresh) note = '';
    });
    try {
      final t = await Study.make(
        'lesson',
        s,
        fresh: fresh,
        cancel: _cancel,
        onText: (x) {
          if (mounted) setState(() => note = x);
        },
      );
      if (mounted) setState(() => note = t);
    } catch (e) {
      if (mounted && !(_cancel?.isCancelled ?? false)) {
        setState(() => noteErr = errText(e));
      }
    } finally {
      if (mounted) setState(() => noteBusy = false);
    }
  }

  Future<void> _genQuiz({bool fresh = false}) async {
    final s = src;
    if (s == null || quizBusy) return;
    if (!AiConfig.current.ready) {
      setState(() => quizErr = AiConfig.notReadyWhy);
      return;
    }
    setState(() {
      quizBusy = true;
      quizErr = null;
      picks.clear();
      seed = newQuizSeed();
      if (fresh) quiz = const [];
    });
    try {
      final t = await Study.make('quiz', s, fresh: fresh, cancel: _cancel);
      if (mounted) setState(() => quiz = parseQuiz(t));
    } catch (e) {
      if (mounted && !(_cancel?.isCancelled ?? false)) {
        setState(() => quizErr = errText(e));
      }
    } finally {
      if (mounted) setState(() => quizBusy = false);
    }
  }

  void _jump(int sec) {
    final s = src;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) =>
            PlayerPage.online(widget.v, start: sec, cid: s?.cid ?? widget.cid),
      ),
    );
  }

  Future<void> _pick(int i, int k) async {
    final s = src;
    if (s == null) return;
    setState(() => picks[i] = k);
    await WrongBook.answered(
      s.v.bvid,
      s.cid,
      s.v.title,
      quiz[i],
      k == quiz[i].answer,
    );
    if (picks.length == quiz.length) {
      final right = [
        for (final e in picks.entries)
          if (quiz[e.key].answer == e.value) 1,
      ].length;
      await Lessons.score(s.v.bvid, s.cid, right, quiz.length);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final s = src;
    Widget body;
    if (err != null) {
      body = msgView(err!, retry: _load);
    } else if (s == null) {
      body = busyView(status);
    } else if (!s.ok) {
      final can = Study.asrModel.isNotEmpty && AiConfig.current.ready;
      body = msgView(
        can
            ? '这个视频没有字幕。可以用语音转文字读一遍（要花一点钱）'
            : '这个视频没有字幕，出不了小结。在 AI 设置里填「语音转文字模型」后可以试试',
        action: can ? '语音转文字' : null,
        onAction: can ? () => _load(asr: true) : null,
      );
    } else {
      final done = picks.length;
      final right = [
        for (final e in picks.entries)
          if (e.key < quiz.length && quiz[e.key].answer == e.value) 1,
      ].length;
      body = ListView(
        padding: padSafe(context, const EdgeInsets.fromLTRB(14, 8, 14, 40)),
        children: [
          Row(
            children: [
              Icon(Icons.task_alt_rounded, color: cs.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text('课后小结', style: serifStyle(18, color: cs.onSurface)),
              ),
              if (noteBusy)
                TextButton(
                  onPressed: () => _cancel?.cancel(),
                  child: const Text('停'),
                )
              else
                TextButton(
                  onPressed: () => _genNote(fresh: true),
                  child: Text(note.isEmpty ? '生成' : '重新写'),
                ),
            ],
          ),
          Text(s.viaLabel, style: Theme.of(context).textTheme.bodySmall),
          if (noteErr != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(noteErr!, style: TextStyle(color: cs.error)),
            ),
          if (note.isNotEmpty)
            Card(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
                child: MdView(note, onTime: _jump),
              ),
            ),
          if (noteBusy) const LinearProgressIndicator(),
          if (note.isNotEmpty && !noteBusy)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                icon: const Icon(Icons.save_alt, size: 18),
                label: const Text('存成文件'),
                onPressed: () async {
                  final p = await StudyFiles.saveMd(
                    '${s.v.title} · 课后小结',
                    note,
                  );
                  if (context.mounted) {
                    toast(context, p == null ? '没有存储权限，没存上' : '存到了 $p');
                  }
                },
              ),
            ),
          const SizedBox(height: 14),
          Row(
            children: [
              Icon(Icons.quiz_outlined, color: cs.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  quiz.isEmpty
                      ? '小测'
                      : done == quiz.length
                      ? '小测：对了 $right / ${quiz.length} 题'
                      : '小测：已做 $done / ${quiz.length} 题',
                  style: serifStyle(18, color: cs.onSurface),
                ),
              ),
              if (!quizBusy)
                TextButton(
                  onPressed: () => _genQuiz(fresh: quiz.isNotEmpty),
                  child: Text(quiz.isEmpty ? '出题' : '换一套'),
                ),
            ],
          ),
          if (quizErr != null)
            Text(quizErr!, style: TextStyle(color: cs.error)),
          if (quizBusy)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: LinearProgressIndicator(),
            ),
          for (var i = 0; i < quiz.length; i++)
            Card(
              margin: const EdgeInsets.symmetric(vertical: 6),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: QuizCard(
                  no: i + 1,
                  q: quiz[i],
                  seed: seed,
                  picked: picks[i],
                  onPick: (k) => _pick(i, k),
                  jump: _jump,
                ),
              ),
            ),
          if (quiz.isNotEmpty && done == quiz.length && right < quiz.length)
            Text(
              '做错的题放进错题本了，明天推给你复习。',
              style: TextStyle(color: cs.onSurfaceVariant),
            ),
          const SizedBox(height: 8),
          // v1.7：这节课做成几分钟的复习音频，放进歌单
          OutlinedButton.icon(
            icon: const Icon(Icons.headphones_rounded),
            label: const Text('做成复习音频，放进歌单'),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => ReviewAudioPage(
                  only:
                      Lessons.find(s.v.bvid, s.cid) ??
                      LessonRec(
                        bvid: s.v.bvid,
                        cid: s.cid,
                        aid: s.v.aid,
                        title: s.v.title,
                        up: s.v.upName,
                        cover: s.v.cover,
                        at: DateTime.now().millisecondsSinceEpoch,
                      ),
                ),
              ),
            ),
          ),
          OutlinedButton.icon(
            icon: const Icon(Icons.school_outlined),
            label: const Text('想学得更细：章节、问答、导图'),
            onPressed: () => openStudy(context, s.v, cid: s.cid),
          ),
        ],
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.v.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      body: body,
    );
  }
}

// =========================== 网课笔记列表 ===========================

class LessonsPage extends StatefulWidget {
  const LessonsPage({super.key});
  @override
  State<LessonsPage> createState() => _LessonsPageState();
}

class _LessonsPageState extends State<LessonsPage> {
  List<LessonRec> l = Lessons.all();
  bool exporting = false;

  void _refresh() => setState(() => l = Lessons.all());

  /// 把出过小结的课都拼成一个 Markdown 存起来（只用缓存，不花钱）
  Future<void> _export() async {
    setState(() => exporting = true);
    final b = StringBuffer('# 网课笔记\n\n');
    var n = 0;
    for (final (day, rs) in Lessons.byDay(l)) {
      b.writeln('## $day\n');
      for (final r in rs) {
        final note = await Study.cached(
          'lesson',
          StudySrc(r.video, r.cid, const []),
        );
        b.writeln('### ${r.title}');
        if (r.up.isNotEmpty) b.writeln('UP：${r.up}');
        b.writeln('https://www.bilibili.com/video/${r.bvid}');
        if (r.total > 0) b.writeln('小测：${r.right} / ${r.total}');
        b.writeln();
        if (note != null) {
          n++;
          b.writeln(note.replaceAll(RegExp(r'^#', multiLine: true), '###'));
        } else {
          b.writeln('（还没出小结）');
        }
        b.writeln();
      }
    }
    final p = await StudyFiles.saveMd('网课笔记', b.toString());
    if (!mounted) return;
    setState(() => exporting = false);
    toast(context, p == null ? '没有存储权限，没存上' : '$n 节课的小结存到了 $p');
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final days = Lessons.byDay(l);
    return Scaffold(
      appBar: AppBar(
        title: const Text('网课笔记'),
        actions: [
          PopupMenuButton<String>(
            tooltip: '什么时候问',
            icon: const Icon(Icons.tune_rounded),
            onSelected: (_) async {
              await Store.I.setFlag(
                'lessonAskAlways',
                !Store.I.flag('lessonAskAlways'),
              );
              if (mounted) setState(() {});
            },
            itemBuilder: (_) => [
              CheckedPopupMenuItem(
                value: 'always',
                checked: Store.I.flag('lessonAskAlways'),
                child: const Text('不开专注模式，看完网课也问'),
              ),
            ],
          ),
          if (l.isNotEmpty)
            exporting
                ? const Padding(
                    padding: EdgeInsets.all(14),
                    child: SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                : IconButton(
                    tooltip: '全部导出成 Markdown',
                    icon: const Icon(Icons.save_alt_rounded),
                    onPressed: _export,
                  ),
        ],
      ),
      body: l.isEmpty
          ? const QuietNote(
              '还没有网课笔记。\n开着专注模式看完一节课（看到 90% 以上），会问你要不要出课后小结和小测；\n'
              '也可以在视频的「更多」菜单里点「课后小结」。',
              icon: Icons.sticky_note_2_outlined,
              sticker: 'read',
            )
          : ListView(
              padding: padSafe(
                context,
                const EdgeInsets.fromLTRB(16, 0, 16, 32),
              ),
              children: [
                for (final (day, rs) in days) ...[
                  MzSection(
                    '$day · ${rs.length} 节',
                    padding: const EdgeInsets.fromLTRB(4, 14, 0, 10),
                  ),
                  SoftCard(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Column(
                      children: [
                        for (final (i, r) in rs.indexed) ...[
                          if (i > 0) const RowLine(),
                          InkWell(
                            onTap: () async {
                              await Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) =>
                                      LessonPage(r.video, cid: r.cid),
                                ),
                              );
                              _refresh();
                            },
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(16, 9, 4, 9),
                              child: Row(
                                children: [
                                  if (r.total > 0) ...[
                                    Ring(
                                      value: r.right / r.total,
                                      size: 38,
                                      stroke: 4,
                                      color: context.mz.down.base,
                                      child: Text(
                                        '${r.right}',
                                        textScaler: TextScaler.noScaling,
                                        style: Ty.num(13, color: cs.onSurface),
                                      ),
                                    ),
                                    const SizedBox(width: 14),
                                  ],
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          r.title,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: Ty.row(context),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          [
                                            if (r.up.isNotEmpty) r.up,
                                            if (r.total > 0)
                                              '小测 ${r.right}/${r.total}',
                                          ].join(' · '),
                                          style: Ty.sub(context),
                                        ),
                                      ],
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: '从列表里删掉',
                                    icon: const Icon(
                                      Icons.close_rounded,
                                      size: 20,
                                    ),
                                    onPressed: () async {
                                      await Lessons.remove(r.bvid, r.cid);
                                      _refresh();
                                    },
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ],
            ),
    );
  }
}
