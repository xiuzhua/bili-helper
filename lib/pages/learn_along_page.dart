// v1.7：跟着网课学——看课时停下来做的小题（底部弹出）。
import 'package:flutter/material.dart';

import '../ai_study.dart';
import '../learn_along.dart';
import 'study_page.dart' show QuizCard, errText, newQuizSeed;
import '../adapt.dart';

/// 停下来做题。[qs] 是正在出的题；做完 / 跳过后关掉，调用的地方接着放。
/// [jump] 回到视频某秒再看（会先关掉这个弹窗）
Future<void> showStopQuiz(
  BuildContext context, {
  required Future<List<QuizQ>> qs,
  required String bvid,
  required int cid,
  required String title,
  required String range,
  void Function(int sec)? jump,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: true,
  builder: (_) => DraggableScrollableSheet(
    expand: false,
    initialChildSize: 0.72,
    minChildSize: 0.4,
    maxChildSize: 0.95,
    builder: (context, sc) => StopQuiz(
      qs: qs,
      bvid: bvid,
      cid: cid,
      title: title,
      range: range,
      controller: sc,
      jump: jump == null
          ? null
          : (s) {
              Navigator.pop(context);
              jump(s);
            },
    ),
  ),
);

class StopQuiz extends StatefulWidget {
  final Future<List<QuizQ>> qs;
  final String bvid;
  final int cid;
  final String title;

  /// 「03:00～08:00」
  final String range;
  final ScrollController? controller;
  final void Function(int sec)? jump;
  const StopQuiz({
    super.key,
    required this.qs,
    required this.bvid,
    required this.cid,
    required this.title,
    required this.range,
    this.controller,
    this.jump,
  });

  @override
  State<StopQuiz> createState() => _StopQuizState();
}

class _StopQuizState extends State<StopQuiz> {
  final picks = <int, int>{};
  final seed = newQuizSeed();

  Future<void> _pick(List<QuizQ> l, int i, int k) async {
    if (picks.containsKey(i)) return;
    setState(() => picks[i] = k);
    final right = k == l[i].answer;
    await WrongBook.answered(
      widget.bvid,
      widget.cid,
      widget.title,
      l[i],
      right,
    );
    await LiveQuiz.count(right);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return FutureBuilder<List<QuizQ>>(
      future: widget.qs,
      builder: (context, snap) {
        final l = snap.data ?? const <QuizQ>[];
        final done = l.isNotEmpty && picks.length == l.length;
        final wrong = [
          for (final e in picks.entries)
            if (e.key < l.length && l[e.key].answer != e.value) 1,
        ].length;
        return ListView(
          controller: widget.controller,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          children: [
            Text(
              '刚看完 ${widget.range}，做两道小题 ✍️',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 4),
            Text(
              '做错的进错题本，明天推给你复习。不想做可以直接接着看。',
              style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
            ),
            const SizedBox(height: 12),
            if (snap.connectionState != ConnectionState.done) ...[
              const LinearProgressIndicator(),
              const SizedBox(height: 8),
              Text(
                'AI 在按刚才这段出题…',
                style: TextStyle(color: cs.onSurfaceVariant),
              ),
            ] else if (snap.hasError)
              Text(errText(snap.error!), style: TextStyle(color: cs.error))
            else
              for (var i = 0; i < l.length; i++)
                Card(
                  margin: const EdgeInsets.symmetric(vertical: 6),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: QuizCard(
                      no: i + 1,
                      q: l[i],
                      seed: seed,
                      picked: picks[i],
                      onPick: (k) => _pick(l, i, k),
                      jump: widget.jump,
                    ),
                  ),
                ),
            if (done)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  wrong == 0
                      ? '全对，这段学会啦 (๑•̀ㅂ•́)و✧'
                      : '错的 $wrong 道放进错题本了，明天复习。',
                  style: TextStyle(
                    color: wrong == 0 ? Colors.green : cs.onSurfaceVariant,
                  ),
                ),
              ),
            const SizedBox(height: 12),
            FilledButton.icon(
              icon: const Icon(Icons.play_arrow_rounded),
              label: Text(done || snap.hasError ? '接着看' : '先跳过，接着看'),
              onPressed: () => Navigator.pop(context),
            ),
          ],
        );
      },
    );
  }
}

/// 设置「边看边测」：什么时候出、几分钟一段
Future<void> showLiveQuizSettings(BuildContext context) =>
    showModalBottomSheet<void>(
      isScrollControlled: true,
      context: context,
      showDragHandle: true,
      builder: (context) => StatefulBuilder(
        builder: (context, set) {
          final every = LiveQuiz.everyMin;
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: SheetScroll(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('边看边测', style: Theme.of(context).textTheme.titleMedium),
                    const SizedBox(height: 4),
                    const Text('看网课时每过一段停一下，AI 按刚讲的内容出两道题。要用字幕和 AI。'),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      children: [
                        for (final (k, t) in const [
                          ('focus', '专注模式时出'),
                          ('always', '看视频都出'),
                          ('off', '不出'),
                        ])
                          ChoiceChip(
                            label: Text(t),
                            selected: LiveQuiz.mode == k,
                            onSelected: (_) async {
                              await LiveQuiz.setMode(k);
                              set(() {});
                            },
                          ),
                      ],
                    ),
                    Row(
                      children: [
                        const Text('每段多长'),
                        Expanded(
                          child: Slider(
                            value: every.toDouble(),
                            min: 2,
                            max: 15,
                            divisions: 13,
                            label: '$every 分钟',
                            onChanged: (v) async {
                              await LiveQuiz.setEveryMin(v.round());
                              set(() {});
                            },
                          ),
                        ),
                        Text('$every 分钟'),
                      ],
                    ),
                    const Text('UP 分了章节的视频按章节停。', style: TextStyle(fontSize: 12)),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
