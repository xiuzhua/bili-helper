// 错题一道一道复习：一屏只放一道，做完看解析、顺手标错因，最后给个小结。
// 记分还是走 WrongBook.answered，和错题本里做题完全一样。
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../ai_learn.dart';
import '../ai_study.dart';
import '../api.dart';
import 'ai_learn_pages.dart';
import 'player_page.dart';
import 'study_kit.dart';
import 'study_page.dart';

class WrongReviewPage extends StatefulWidget {
  /// 不给就是今天到期的
  final List<WrongQ>? items;
  const WrongReviewPage({super.key, this.items});
  @override
  State<WrongReviewPage> createState() => _WrongReviewPageState();
}

class _WrongReviewPageState extends State<WrongReviewPage> {
  late final List<WrongQ> _l = [...(widget.items ?? WrongBook.due())];
  late final List<bool?> _marks = List.filled(_l.length, null, growable: true);
  final int _seed = newQuizSeed();
  final _sc = ScrollController();
  int _i = 0;
  int? _picked;

  @override
  void dispose() {
    _sc.dispose();
    super.dispose();
  }

  void _pick(int k) {
    if (_picked != null) return;
    final w = _l[_i];
    final ok = k == w.q.answer;
    HapticFeedback.selectionClick();
    setState(() {
      _picked = k;
      _marks[_i] = ok;
    });
    WrongBook.answered(w.bvid, w.cid, w.title, w.q, ok);
  }

  void _next() {
    if (_sc.hasClients) _sc.jumpTo(0);
    setState(() {
      _i++;
      _picked = null;
    });
  }

  Future<void> _teach(WrongQ w) => Navigator.push(
    context,
    MaterialPageRoute(
      builder: (_) => TutorPage(
        seed: Tutor.fromWrong(w),
        img: w.img.isNotEmpty && File(w.img).existsSync() ? w.img : null,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final end = _i >= _l.length;
    return Scaffold(
      appBar: AppBar(
        title: Text(end ? '复习错题' : '复习错题 · ${_i + 1} / ${_l.length}'),
      ),
      body: _l.isEmpty
          ? const QuietNote(
              '今天该复习的错题都做完啦。做错的题第二天会再出现，做对了隔得越来越久。',
              icon: Icons.done_all_rounded,
              sticker: 'ok',
            )
          : end
          ? _done(context)
          : _one(context, _l[_i]),
    );
  }

  Widget _done(BuildContext context) {
    final right = _marks.where((m) => m == true).length;
    final wrong = _marks.where((m) => m == false).length;
    final did = right + wrong;
    return FinishView(
      title: did == 0 ? '先看到这' : '这一轮做完了',
      sub: wrong == 0 ? '做对的题会隔更久再来找你。' : '没做对的 $wrong 道明天再来一遍，慢慢就熟了。',
      right: right,
      total: did,
      stats: [
        ('$right', '做对'),
        ('$wrong', '还不熟'),
        if (_l.length > did) ('${_l.length - did}', '跳过'),
      ],
      buttons: [
        FilledButton(
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
          onPressed: () => Navigator.pop(context),
          child: const Text('好'),
        ),
      ],
    );
  }

  Widget _one(BuildContext context, WrongQ w) {
    final cs = Theme.of(context).colorScheme;
    final p = _picked;
    final wrong = p != null && p != w.q.answer;
    return SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
            child: StepBar(marks: _marks, at: _i),
          ),
          Expanded(
            child: AnimatedSwitcher(
              duration: calm(context, 240),
              switchInCurve: Curves.easeOutCubic,
              transitionBuilder: (ch, a) => FadeTransition(
                opacity: a,
                child: SlideTransition(
                  position: Tween(
                    begin: const Offset(0.04, 0),
                    end: Offset.zero,
                  ).animate(a),
                  child: ch,
                ),
              ),
              // 旧题直接撤掉，免得两道题叠在一起
              layoutBuilder: (cur, _) => cur ?? const SizedBox.shrink(),
              child: Align(
                key: ValueKey('review_$_i'),
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 680),
                  child: ListView(
                    controller: _sc,
                    padding: const EdgeInsets.fromLTRB(20, 10, 20, 24),
                    children: [
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          if (w.title.isNotEmpty) SoftTag(w.title),
                          SoftTag('错过 ${w.wrong} 次'),
                          if (w.why.isNotEmpty) SoftTag('上次：${w.why}'),
                        ],
                      ),
                      const SizedBox(height: 14),
                      if (w.img.isNotEmpty && File(w.img).existsSync())
                        Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: Image.file(
                              File(w.img),
                              height: 180,
                              fit: BoxFit.contain,
                              errorBuilder: (_, _, _) =>
                                  const SizedBox.shrink(),
                            ),
                          ),
                        ),
                      QuizCard(
                        no: 0,
                        big: true,
                        q: w.q,
                        seed: _seed,
                        picked: p,
                        onPick: _pick,
                        jump: w.bvid.isEmpty
                            ? null
                            : (sec) => Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => PlayerPage.online(
                                    wrongVideo(w),
                                    start: sec,
                                    cid: w.cid,
                                  ),
                                ),
                              ),
                      ),
                      if (wrong) ...[
                        const SizedBox(height: 18),
                        Text(
                          '这次是哪里没对？点一下记下来（可以不选）',
                          style: TextStyle(
                            fontSize: 13,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          children: [
                            for (final x in WrongBook.whys)
                              ChoiceChip(
                                label: Text(x),
                                showCheckmark: false,
                                selected: w.why == x,
                                onSelected: (_) async {
                                  await WrongBook.setWhy(w.key, x);
                                  if (mounted) {
                                    setState(() => w.why = w.why == x ? '' : x);
                                  }
                                },
                              ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 14),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size.fromHeight(50),
                      ),
                      onPressed: () => _teach(w),
                      child: const Text('一步步讲', maxLines: 1),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: p == null
                        ? TextButton(
                            style: TextButton.styleFrom(
                              minimumSize: const Size.fromHeight(50),
                              foregroundColor: cs.onSurfaceVariant,
                            ),
                            onPressed: _next,
                            child: const Text('先跳过', maxLines: 1),
                          )
                        : FilledButton(
                            style: FilledButton.styleFrom(
                              minimumSize: const Size.fromHeight(50),
                            ),
                            onPressed: _next,
                            child: Text(
                              _i + 1 < _l.length ? '下一道' : '看结果',
                              maxLines: 1,
                            ),
                          ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 错题出自哪个视频
VideoItem wrongVideo(WrongQ w) => VideoItem(
  aid: 0,
  bvid: w.bvid,
  title: w.title,
  upMid: 0,
  upName: '',
  pubTs: 0,
  cids: [if (w.cid > 0) w.cid],
);
