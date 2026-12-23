// v1.5：每日单词卡页。今天的新词、到期复习、四选一小测、错词本、加词（AI 出 / 视频里挑 / 粘贴导入）。
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../ai.dart';
import '../api.dart';
import '../gaokao.dart';
import '../spaced.dart';
import '../ui.dart';
import '../widgets.dart';
import '../ai_learn.dart';
import '../words.dart';
import 'study_kit.dart';
import 'study_page.dart' show OptionBadge, errText, optionStyle;
import '../adapt.dart';

Future<void> openWords(BuildContext context) => Navigator.push<void>(
  context,
  MaterialPageRoute(builder: (_) => const WordsPage()),
);

/// 视频菜单里的「挑生词做单词卡」
Future<void> wordsFromVideo(BuildContext context, VideoItem v) async {
  if (!AiConfig.current.ready) {
    toast(context, AiConfig.notReadyWhy);
    return;
  }
  toast(context, '在读字幕、挑生词…');
  try {
    final n = await WordBook.I.fromVideo(v);
    if (context.mounted) {
      toast(context, n == 0 ? '挑出来的词单词卡里都有了' : '挑了 $n 个生词，明天起先背它们');
    }
  } catch (e) {
    if (context.mounted) toast(context, errText(e));
  }
}

class WordsPage extends StatefulWidget {
  const WordsPage({super.key});
  @override
  State<WordsPage> createState() => _WordsPageState();
}

class _WordsPageState extends State<WordsPage> {
  bool _hideMeaning = false;
  bool _busy = false;

  WordBook get wb => WordBook.I;

  Future<void> _session(List<WordCard> cards, bool quiz, String title) async {
    if (cards.isEmpty) return;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => WordSessionPage(cards: cards, quiz: quiz, title: title),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _aiMore() async {
    if (!AiConfig.current.ready) {
      toast(context, AiConfig.notReadyWhy);
      return;
    }
    final c = TextEditingController();
    final topic = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: const Text('让 AI 再出 20 个词'),
        content: TextField(
          controller: c,
          decoration: const InputDecoration(
            hintText: '想背哪方面的（可以不填）：比如 环保、科技、完形填空常考',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, c.text),
            child: const Text('出词'),
          ),
        ],
      ),
    );
    c.dispose();
    if (topic == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final n = await wb.aiMore(topic: topic);
      if (mounted) toast(context, '加了 $n 个新词，明天起先背它们');
    } catch (e) {
      if (mounted) toast(context, errText(e));
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _import() async {
    final c = TextEditingController();
    final text = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: const Text('粘贴单词'),
        content: TextField(
          controller: c,
          maxLines: 8,
          decoration: const InputDecoration(
            hintText: '一行一个：单词|意思\n比如：\nabandon|v. 放弃\nboost|v. 促进',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, c.text),
            child: const Text('加进去'),
          ),
        ],
      ),
    );
    c.dispose();
    if (text == null) return;
    final cards = parseWordLines(text, src: 'import');
    final n = await wb.add(cards);
    if (mounted) {
      toast(
        context,
        cards.isEmpty
            ? '没认出来，格式是「单词|意思」一行一个'
            : '加了 $n 个（${cards.length - n} 个原来就有）',
      );
      setState(() {});
    }
  }

  Future<void> _setDaily() async {
    final v = await showModalBottomSheet<int>(
      isScrollControlled: true,
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: SheetScroll(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Padding(
                padding: EdgeInsets.only(bottom: 6),
                child: Text('每天背几个新词'),
              ),
              for (final n in const [10, 15, 20, 30, 50])
                ListTile(
                  title: Text('$n 个'),
                  trailing: wb.daily == n
                      ? const Icon(Icons.check_rounded)
                      : null,
                  onTap: () => Navigator.pop(ctx, n),
                ),
            ],
          ),
        ),
      ),
    );
    if (v == null) return;
    await wb.setDaily(v);
    if (mounted) {
      toast(context, '从明天起每天 $v 个');
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final today = wb.todayNew();
    final graded = wb.gradedToday;
    final doneN = today.where((c) => graded.contains(c.key)).length;
    final left = today.where((c) => !graded.contains(c.key)).toList();
    final review = wb.dueReview();
    final wrong = wb.wrongList();
    return Scaffold(
      appBar: AppBar(
        title: const Text('每日单词卡'),
        actions: [
          IconButton(
            tooltip: '错词本',
            icon: Badge(
              isLabelVisible: wrong.isNotEmpty,
              label: Text('${wrong.length}'),
              child: const Icon(Icons.bookmark_remove_outlined),
            ),
            onPressed: () async {
              await Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const WrongWordsPage()),
              );
              if (mounted) setState(() {});
            },
          ),
          PopupMenuButton<String>(
            onSelected: (v) => switch (v) {
              'ai' => _aiMore(),
              'import' => _import(),
              'daily' => _setDaily(),
              'shuffle' => wb.reshuffleToday().then((_) {
                if (mounted) setState(() {});
              }),
              _ => null,
            },
            itemBuilder: (_) => [
              const PopupMenuItem(value: 'ai', child: Text('让 AI 再出一批词')),
              const PopupMenuItem(value: 'import', child: Text('粘贴导入单词')),
              PopupMenuItem(value: 'daily', child: Text('每天 ${wb.daily} 个（改）')),
              const PopupMenuItem(value: 'shuffle', child: Text('换掉今天没背的词')),
            ],
          ),
        ],
      ),
      body: ListView(
        padding: padSafe(context, const EdgeInsets.fromLTRB(16, 4, 16, 40)),
        children: [
          SoftCard(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Ring(
                      value: today.isEmpty ? 0 : doneN / today.length,
                      size: 78,
                      stroke: 8,
                      color: wb.todayDone ? goodColor(context) : null,
                      child: Icon(
                        wb.todayDone
                            ? Icons.check_rounded
                            : Icons.style_outlined,
                        size: 28,
                        color: wb.todayDone ? goodColor(context) : cs.primary,
                      ),
                    ),
                    const SizedBox(width: 18),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            wb.todayDone
                                ? '今天的 ${today.length} 个背完啦 ✓'
                                : '今天的新词：$doneN / ${today.length}',
                            style: serifStyle(20, color: cs.onSurface),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '学过 ${wb.learned} 个 · 记牢 ${wb.mastered} 个 · 词库 ${wb.all.length} 个',
                            style: TextStyle(
                              color: cs.onSurfaceVariant,
                              fontSize: 13,
                              height: 1.5,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                FilledButton(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(50),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(15),
                    ),
                  ),
                  onPressed: today.isEmpty
                      ? null
                      : () => _session(
                          left.isEmpty ? today : left,
                          false,
                          '今天的新词',
                        ),
                  child: Text(
                    left.isEmpty ? '今天的新词再过一遍' : '翻卡背新词（还剩 ${left.length} 个）',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 15.5),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size.fromHeight(46),
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                        ),
                        onPressed: review.isEmpty
                            ? null
                            : () => _session(review, false, '复习'),
                        child: Text(
                          review.isEmpty ? '没有要复习的' : '复习 ${review.length} 个',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size.fromHeight(46),
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                        ),
                        onPressed: today.isEmpty && review.isEmpty
                            ? null
                            : () => _session([...today, ...review], true, '自测'),
                        child: const Text(
                          '四选一自测',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ],
                ),
                if (Gaokao.blocks.any((b) => b.link == 'words')) ...[
                  const SizedBox(height: 12),
                  Text(
                    '背完今天的会自动在高考打卡里勾上',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ],
                if (_busy) ...[
                  const SizedBox(height: 12),
                  const LinearProgressIndicator(),
                ],
              ],
            ),
          ),
          SectionHead(
            '今天的词',
            action: TextButton(
              onPressed: () => setState(() => _hideMeaning = !_hideMeaning),
              child: Text(_hideMeaning ? '显示意思' : '遮住意思'),
            ),
          ),
          if (today.isEmpty)
            SoftCard(
              child: Text(
                '词库里的词都背过了！右上角可以让 AI 再出一批，或者在英文视频的菜单里「挑生词做单词卡」。',
                style: TextStyle(height: 1.6, color: cs.onSurfaceVariant),
              ),
            )
          else
            SoftCard(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(
                children: [
                  for (final (i, c) in today.indexed) ...[
                    if (i > 0)
                      Divider(
                        height: 1,
                        indent: 50,
                        endIndent: 16,
                        color: glassEdge(context),
                      ),
                    _WordRow(
                      c,
                      done: graded.contains(c.key),
                      hide: _hideMeaning,
                    ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// 列表里的一个词；遮住意思时点一下只露这一个
class _WordRow extends StatefulWidget {
  final WordCard c;
  final bool done;
  final bool hide;
  const _WordRow(this.c, {required this.done, required this.hide});
  @override
  State<_WordRow> createState() => _WordRowState();
}

class _WordRowState extends State<_WordRow> {
  bool _peek = false;

  @override
  void didUpdateWidget(_WordRow old) {
    super.didUpdateWidget(old);
    if (old.hide != widget.hide) _peek = false;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final c = widget.c;
    final hide = widget.hide && !_peek;
    return InkWell(
      onTap: widget.hide ? () => setState(() => _peek = !_peek) : null,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 6, 6),
        child: Row(
          children: [
            Icon(
              widget.done
                  ? Icons.check_circle_rounded
                  : Icons.radio_button_unchecked_rounded,
              color: widget.done ? goodColor(context) : cs.outlineVariant,
              size: 20,
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    c.w,
                    style: TextStyle(
                      fontSize: 16.5,
                      height: 1.35,
                      fontWeight: FontWeight.w600,
                      color: cs.onSurface,
                    ),
                  ),
                  if (hide)
                    Text(
                      '点一下看意思',
                      style: TextStyle(fontSize: 13, color: cs.outline),
                    )
                  else
                    Text(
                      c.m,
                      style: TextStyle(
                        fontSize: 13.5,
                        height: 1.45,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
            ),
            IconButton(
              tooltip: '听读音',
              icon: const Icon(Icons.volume_up_outlined, size: 20),
              onPressed: () => WordVoice.say(c.w),
            ),
          ],
        ),
      ),
    );
  }
}

// =========================== 背 / 测 ===========================

class WordSessionPage extends StatefulWidget {
  final List<WordCard> cards;

  /// true = 四选一；false = 翻卡自己判
  final bool quiz;
  final String title;
  const WordSessionPage({
    super.key,
    required this.cards,
    required this.quiz,
    required this.title,
  });
  @override
  State<WordSessionPage> createState() => _WordSessionPageState();
}

class _WordSessionPageState extends State<WordSessionPage>
    with TickerProviderStateMixin {
  late List<WordCard> _queue = [...widget.cards]..shuffle(Random());
  late List<bool?> _marks = List.filled(_queue.length, null, growable: true);
  late int _total = widget.cards.length;
  int _i = 0;
  bool _show = false;
  List<String> _opts = const [];
  int? _picked;
  int _right = 0;
  int _wrong = 0;

  /// 答错的这一轮末尾再来一次（只多来一次）
  final Set<String> _again = {};
  bool _wasDone = false;
  bool _busy = false;
  final _watch = Stopwatch()..start();

  /// 0 = 正面，1 = 背面
  late final _flip = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 360),
  );

  /// 卡片飞出去 / 弹回来，单位是逻辑像素
  late final _fly = AnimationController.unbounded(vsync: this);

  @override
  void initState() {
    super.initState();
    _wasDone = WordBook.I.todayDone;
    _prep();
  }

  @override
  void dispose() {
    _flip.dispose();
    _fly.dispose();
    super.dispose();
  }

  WordCard? get _cur => _i < _queue.length ? _queue[_i] : null;

  bool get _still => MediaQuery.disableAnimationsOf(context);

  void _prep() {
    final c = _cur;
    _show = false;
    _picked = null;
    _flip.value = 0;
    _fly.value = 0;
    _opts = c == null || !widget.quiz ? const [] : WordBook.I.options(c);
    if (c == null) _watch.stop();
  }

  Future<void> _answer(bool ok) async {
    final c = _cur;
    if (c == null) return;
    _marks[_i] = ok;
    await WordBook.I.grade(c.w, ok);
    if (ok) {
      _right++;
    } else {
      _wrong++;
      if (_again.add(c.key)) {
        _queue.add(c);
        _marks.add(null);
      }
    }
  }

  void _next() => setState(() {
    _i++;
    _prep();
  });

  void _turn() {
    if (widget.quiz || _busy || _cur == null) return;
    HapticFeedback.selectionClick();
    final to = _show ? 0.0 : 1.0;
    // 看过意思以后还能翻回去再想想，评分按钮留着
    setState(() => _show = true);
    if (_still) {
      _flip.value = _flip.value > 0.5 ? 0 : 1;
    } else if (_flip.value > 0.5) {
      _flip.reverse();
    } else {
      _flip.animateTo(max(to, 1), curve: Curves.easeInOutCubic);
    }
  }

  Future<void> _grade(bool ok) async {
    if (_busy || _cur == null || !_show) return;
    _busy = true;
    HapticFeedback.lightImpact();
    final w = MediaQuery.sizeOf(context).width;
    if (!_still) {
      await _fly.animateTo(
        ok ? w * 1.15 : -w * 1.15,
        duration: const Duration(milliseconds: 230),
        curve: Curves.easeInCubic,
      );
    }
    await _answer(ok);
    _busy = false;
    if (mounted) _next();
  }

  void _dragEnd(DragEndDetails d) {
    final v = d.primaryVelocity ?? 0;
    final x = _fly.value;
    if (x.abs() > 96 || (v.abs() > 900 && x.abs() > 24)) {
      _grade(x > 0);
    } else {
      _fly.animateTo(
        0,
        duration: calm(context, 220),
        curve: Curves.easeOutCubic,
      );
    }
  }

  /// 忘了的再过一遍
  void _restart() => setState(() {
    final l = [
      for (final c in widget.cards)
        if (_again.contains(c.key)) c,
    ];
    _queue = [...l]..shuffle(Random());
    _marks = List.filled(_queue.length, null, growable: true);
    _total = l.length;
    _again.clear();
    _i = 0;
    _right = 0;
    _wrong = 0;
    _watch
      ..reset()
      ..start();
    _prep();
  });

  Future<void> _say(WordCard c) async {
    final err = await WordVoice.say(c.w);
    if (err != null && mounted) toast(context, err);
  }

  @override
  Widget build(BuildContext context) {
    final c = _cur;
    return CallbackShortcuts(
      // 电脑上：空格翻面，左右方向键评分
      bindings: {
        const SingleActivator(LogicalKeyboardKey.space): _turn,
        const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
            widget.quiz ? null : _grade(true),
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
            widget.quiz ? null : _grade(false),
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          appBar: AppBar(
            title: Text(
              c == null
                  ? widget.title
                  : '${widget.title} · ${_i + 1} / ${_queue.length}',
            ),
          ),
          body: c == null ? _done(context) : _study(context, c),
        ),
      ),
    );
  }

  Widget _done(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final justDone = !_wasDone && WordBook.I.todayDone;
    final lost = [
      for (final c in widget.cards)
        if (_again.contains(c.key)) c,
    ];
    final s = _watch.elapsed.inSeconds;
    return FinishView(
      title: lost.isEmpty ? '全都记得' : '这一轮过完了',
      sub: justDone
          ? '今天的新词都背过一遍了，高考打卡里也帮你勾上了 (ฅ´ω`ฅ)'
          : lost.isEmpty
          ? '记得牢的，会隔更久再来找你。'
          : '忘了的放进错词本了，明天会再拿出来。',
      right: _total - lost.length,
      total: _total,
      stats: [
        ('$_right', '记得'),
        ('$_wrong', '忘了'),
        (s < 60 ? '$s 秒' : '${s ~/ 60}:${'${s % 60}'.padLeft(2, '0')}', '用时'),
      ],
      more: [
        if (lost.isNotEmpty)
          SoftCard(
            margin: EdgeInsets.zero,
            padding: const EdgeInsets.fromLTRB(16, 6, 6, 6),
            child: Column(
              children: [
                for (final c in lost.take(12))
                  Row(
                    children: [
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 7),
                          child: Text.rich(
                            TextSpan(
                              text: c.w,
                              style: TextStyle(
                                fontSize: 15.5,
                                fontWeight: FontWeight.w600,
                                color: cs.onSurface,
                              ),
                              children: [
                                TextSpan(
                                  text: '   ${c.m}',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w400,
                                    color: cs.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: '听读音',
                        icon: const Icon(Icons.volume_up_outlined, size: 20),
                        onPressed: () => _say(c),
                      ),
                    ],
                  ),
              ],
            ),
          ),
      ],
      buttons: [
        if (lost.isNotEmpty)
          OutlinedButton(
            style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(50),
            ),
            onPressed: _restart,
            child: const Text('忘了的再过一遍', maxLines: 1),
          ),
        FilledButton(
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
          onPressed: () => Navigator.pop(context),
          child: const Text('好'),
        ),
      ],
    );
  }

  Widget _study(BuildContext context, WordCard c) {
    final bar = Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 10),
      child: StepBar(marks: _marks, at: _i),
    );
    return SafeArea(
      child: LayoutBuilder(
        builder: (context, box) {
          // 横过来的手机：左边卡片，右边按钮
          final flat = box.maxHeight < 420 && box.maxWidth > 560;
          final card = widget.quiz
              ? _QuizWord(
                  card: c,
                  picked: _picked != null,
                  onSay: () => _say(c),
                )
              : _deck(context, c);
          final act = widget.quiz
              ? _options(context, c)
              : _controls(context, c, tall: flat);
          return Column(
            children: [
              bar,
              Expanded(
                child: flat
                    ? Row(
                        children: [
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(20, 0, 10, 14),
                              child: card,
                            ),
                          ),
                          SizedBox(
                            width: box.maxWidth * 0.42,
                            child: Center(
                              child: SingleChildScrollView(
                                padding: const EdgeInsets.fromLTRB(
                                  10,
                                  0,
                                  20,
                                  14,
                                ),
                                child: act,
                              ),
                            ),
                          ),
                        ],
                      )
                    : Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 560),
                          child: widget.quiz
                              ? ListView(
                                  padding: const EdgeInsets.fromLTRB(
                                    20,
                                    8,
                                    20,
                                    20,
                                  ),
                                  children: [
                                    ConstrainedBox(
                                      constraints: BoxConstraints(
                                        minHeight: min(
                                          200,
                                          box.maxHeight * 0.28,
                                        ),
                                      ),
                                      child: card,
                                    ),
                                    const SizedBox(height: 14),
                                    act,
                                  ],
                                )
                              : Column(
                                  children: [
                                    Expanded(
                                      child: Center(
                                        child: ConstrainedBox(
                                          constraints: const BoxConstraints(
                                            maxHeight: 600,
                                          ),
                                          child: Padding(
                                            padding: const EdgeInsets.fromLTRB(
                                              20,
                                              6,
                                              20,
                                              18,
                                            ),
                                            child: card,
                                          ),
                                        ),
                                      ),
                                    ),
                                    Padding(
                                      padding: const EdgeInsets.fromLTRB(
                                        20,
                                        0,
                                        20,
                                        18,
                                      ),
                                      child: act,
                                    ),
                                  ],
                                ),
                        ),
                      ),
              ),
            ],
          );
        },
      ),
    );
  }

  /// 一叠卡：最上面这张能翻、能左右甩，后面露出下一张的边
  Widget _deck(BuildContext context, WordCard c) {
    final more = _queue.length - _i - 1;
    return Stack(
      fit: StackFit.expand,
      clipBehavior: Clip.none,
      children: [
        for (var k = min(more, 2); k > 0; k--)
          Positioned.fill(
            top: 9.0 * k,
            left: 11.0 * k,
            right: 11.0 * k,
            bottom: -7.0 * k,
            child: _Sheet(
              fill: Color.lerp(
                ticketFill(context),
                Theme.of(context).scaffoldBackgroundColor,
                0.35 * k,
              ),
            ),
          ),
        AnimatedBuilder(
          animation: Listenable.merge([_flip, _fly]),
          builder: (context, _) {
            final x = _fly.value;
            final back = _flip.value > 0.5;
            final w = MediaQuery.sizeOf(context).width;
            return Transform(
              alignment: Alignment.bottomCenter,
              transform: Matrix4.translationValues(x, x.abs() * 0.05, 0)
                ..rotateZ(x / w * 0.16),
              child: GestureDetector(
                key: const ValueKey('wordCard'),
                onTap: _turn,
                onHorizontalDragUpdate: !_show || _busy
                    ? null
                    : (d) => _fly.value += d.primaryDelta ?? 0,
                onHorizontalDragEnd: !_show || _busy ? null : _dragEnd,
                child: Transform(
                  alignment: Alignment.center,
                  transform: Matrix4.identity()
                    ..setEntry(3, 2, 0.0011)
                    ..rotateY(_flip.value * pi),
                  child: Transform(
                    alignment: Alignment.center,
                    transform: Matrix4.rotationY(back ? pi : 0),
                    child: _Sheet(
                      tint: x == 0
                          ? null
                          : (x > 0 ? goodColor(context) : badColor(context)),
                      power: (x.abs() / 96).clamp(0, 1),
                      child: back
                          ? _WordBack(c, onSay: () => _say(c))
                          : _WordFront(c, onSay: () => _say(c)),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ],
    );
  }

  Widget _controls(BuildContext context, WordCard c, {bool tall = false}) {
    final cs = Theme.of(context).colorScheme;
    if (!_show) {
      return SizedBox(
        width: double.infinity,
        child: FilledButton(
          style: FilledButton.styleFrom(
            minimumSize: const Size.fromHeight(60),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
            ),
          ),
          onPressed: _turn,
          child: const Text('看意思', style: TextStyle(fontSize: 16)),
        ),
      );
    }
    final no = BigChoice(
      label: '没记住',
      sub: '明天再来',
      icon: Icons.replay_rounded,
      color: badColor(context),
      onTap: () => _grade(false),
    );
    final yes = BigChoice(
      label: '记住了',
      sub: _nextSeen(c),
      icon: Icons.check_rounded,
      color: cs.primary,
      solid: true,
      onTap: () => _grade(true),
    );
    return tall
        ? Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [yes, const SizedBox(height: 12), no],
          )
        : Row(
            children: [
              Expanded(child: no),
              const SizedBox(width: 12),
              Expanded(child: yes),
            ],
          );
  }

  /// 点「记住了」下次什么时候再见（和评分用同一个算法，只是先算给你看）
  String _nextSeen(WordCard c) {
    final wb = WordBook.I;
    final p = wb.prog[c.key];
    final last = p?.lastDay;
    final now = wb.clock();
    if (last != null && !DateTime(now.year, now.month, now.day).isAfter(last)) {
      return '明天再确认一次';
    }
    final d = Spaced.next(
      stab: p?.stabOrOld ?? 0,
      diff: p?.diff ?? 0,
      last: last,
      now: now,
      ok: true,
    ).days;
    return d <= 1 ? '明天再见' : '$d 天后再见';
  }

  Widget _options(BuildContext context, WordCard c) {
    final cs = Theme.of(context).colorScheme;
    final good = goodColor(context);
    final bad = badColor(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var k = 0; k < _opts.length; k++)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Builder(
              builder: (context) {
                final hit = _picked != null && _opts[k] == c.m;
                final miss = _picked == k && _opts[k] != c.m;
                final mark = hit
                    ? good
                    : miss
                    ? bad
                    : null;
                return OutlinedButton(
                  style: optionStyle(context, mark),
                  onPressed: _picked != null
                      ? null
                      : () async {
                          HapticFeedback.selectionClick();
                          setState(() => _picked = k);
                          await _answer(_opts[k] == c.m);
                          if (mounted) setState(() {});
                        },
                  child: Row(
                    children: [
                      OptionBadge(
                        'ABCD'[k % 4],
                        color: mark,
                        icon: hit
                            ? Icons.check_rounded
                            : miss
                            ? Icons.close_rounded
                            : null,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          _opts[k],
                          style: TextStyle(
                            fontSize: 15,
                            height: 1.45,
                            fontWeight: FontWeight.w400,
                            color: _picked != null && mark == null
                                ? cs.onSurfaceVariant
                                : cs.onSurface,
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        if (_picked != null) ...[
          const SizedBox(height: 4),
          FilledButton(
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
            ),
            onPressed: _next,
            child: const Text('下一个'),
          ),
        ],
      ],
    );
  }
}

/// 卡片的纸面；甩动时边上带一点对 / 错的颜色
class _Sheet extends StatelessWidget {
  final Widget? child;
  final Color? fill;
  final Color? tint;
  final double power;
  const _Sheet({this.child, this.fill, this.tint, this.power = 0});

  @override
  Widget build(BuildContext context) {
    final base = fill ?? ticketFill(context);
    final t = tint;
    return Material(
      color: t == null
          ? base
          : Color.alphaBlend(t.withValues(alpha: 0.16 * power), base),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(28),
        side: BorderSide(
          color: t == null
              ? glassEdge(context)
              : Color.lerp(glassEdge(context), t, power)!,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: child ?? const SizedBox.expand(),
    );
  }
}

class _WordFront extends StatelessWidget {
  final WordCard c;
  final VoidCallback onSay;
  const _WordFront(this.c, {required this.onSay});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Stack(
      children: [
        Positioned.fill(
          child: CenterScroll(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 24, 24, 44),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _BigWord(c.w),
                  const SizedBox(height: 14),
                  IconButton.filledTonal(
                    tooltip: '听读音',
                    style: IconButton.styleFrom(
                      minimumSize: const Size(52, 52),
                    ),
                    icon: const Icon(Icons.volume_up_rounded),
                    onPressed: onSay,
                  ),
                ],
              ),
            ),
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 16,
          child: Text(
            '想一想，再点卡片翻过来',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant),
          ),
        ),
      ],
    );
  }
}

/// 单词太长就缩一点，不断行
class _BigWord extends StatelessWidget {
  final String w;
  final double size;
  const _BigWord(this.w, {this.size = 44});
  @override
  Widget build(BuildContext context) => FittedBox(
    fit: BoxFit.scaleDown,
    child: Text(
      w,
      maxLines: 1,
      style: serifStyle(
        size,
        color: Theme.of(context).colorScheme.onSurface,
        height: 1.2,
      ),
    ),
  );
}

class _WordBack extends StatelessWidget {
  final WordCard c;
  final VoidCallback onSay;
  const _WordBack(this.c, {required this.onSay});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return CenterScroll(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 22, 24, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const SizedBox(width: 44),
                Flexible(child: _BigWord(c.w, size: 30)),
                IconButton(
                  tooltip: '听读音',
                  icon: Icon(Icons.volume_up_rounded, color: cs.primary),
                  onPressed: onSay,
                ),
              ],
            ),
            const SizedBox(height: 14),
            for (final (pos, m) in splitMeaning(c.m))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    if (pos.isNotEmpty) ...[
                      Text(
                        pos,
                        style: serifStyle(
                          15,
                          color: cs.primary,
                        ).copyWith(fontStyle: FontStyle.italic),
                      ),
                      const SizedBox(width: 8),
                    ],
                    Flexible(
                      child: Text(
                        m,
                        style: TextStyle(
                          fontSize: 20,
                          height: 1.45,
                          color: cs.onSurface,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            if (c.ex.isNotEmpty) ...[const SizedBox(height: 16), _Example(c)],
          ],
        ),
      ),
    );
  }
}

/// 「n. 担心 v. 涉及」拆成一行一个词性，好认
List<(String, String)> splitMeaning(String m) {
  final re = RegExp(
    r'(?<![A-Za-z])(?:n|v|vt|vi|adj|adv|a|ad|prep|conj|pron|num|int|art|aux|det|phr|abbr)\.',
  );
  final ms = re.allMatches(m).toList();
  if (ms.isEmpty) return [('', m)];
  return [
    if (m.substring(0, ms.first.start).trim().isNotEmpty)
      ('', m.substring(0, ms.first.start).trim()),
    for (final (i, x) in ms.indexed)
      (
        x[0]!,
        m
            .substring(x.end, i + 1 < ms.length ? ms[i + 1].start : m.length)
            .trim(),
      ),
  ];
}

/// 例句，把这个词标出来
class _Example extends StatelessWidget {
  final WordCard c;
  const _Example(this.c);

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final stem = c.w.length > 5 ? c.w.substring(0, c.w.length - 1) : c.w;
    final m = RegExp(
      '${RegExp.escape(stem)}[a-z]*',
      caseSensitive: false,
    ).firstMatch(c.ex);
    final base = TextStyle(
      fontSize: 15,
      height: 1.6,
      color: cs.onSurfaceVariant,
    );
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 11),
      decoration: BoxDecoration(
        color: cs.onSurface.withValues(alpha: 0.045),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Text.rich(
        textAlign: TextAlign.center,
        m == null
            ? TextSpan(text: c.ex, style: base)
            : TextSpan(
                style: base,
                children: [
                  TextSpan(text: c.ex.substring(0, m.start)),
                  TextSpan(
                    text: m[0],
                    style: TextStyle(
                      color: cs.primary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  TextSpan(text: c.ex.substring(m.end)),
                ],
              ),
      ),
    );
  }
}

/// 四选一上面那张词卡；选完在下面显示例句
class _QuizWord extends StatelessWidget {
  final WordCard card;
  final bool picked;
  final VoidCallback onSay;
  const _QuizWord({
    required this.card,
    required this.picked,
    required this.onSay,
  });

  @override
  Widget build(BuildContext context) => SoftCard(
    margin: EdgeInsets.zero,
    radius: 24,
    padding: const EdgeInsets.fromLTRB(18, 22, 18, 18),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        _BigWord(card.w, size: 38),
        const SizedBox(height: 6),
        IconButton(
          tooltip: '听读音',
          icon: Icon(
            Icons.volume_up_rounded,
            color: Theme.of(context).colorScheme.primary,
          ),
          onPressed: onSay,
        ),
        if (picked && card.ex.isNotEmpty) ...[
          const SizedBox(height: 8),
          _Example(card),
        ],
      ],
    ),
  );
}

// =========================== 错词本 ===========================

class WrongWordsPage extends StatefulWidget {
  const WrongWordsPage({super.key});
  @override
  State<WrongWordsPage> createState() => _WrongWordsPageState();
}

class _WrongWordsPageState extends State<WrongWordsPage> {
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final l = WordBook.I.wrongList();
    return Scaffold(
      appBar: AppBar(title: Text('错词本 · ${l.length}')),
      floatingActionButton: l.isEmpty
          ? null
          : FloatingActionButton.extended(
              icon: const Icon(Icons.quiz_outlined),
              label: const Text('练一遍'),
              onPressed: () async {
                await Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => WordSessionPage(
                      cards: [for (final (c, _) in l) c],
                      quiz: true,
                      title: '错词本',
                    ),
                  ),
                );
                if (mounted) setState(() {});
              },
            ),
      body: l.isEmpty
          ? const QuietNote(
              '错词本是空的 (๑•̀ㅂ•́)و✧',
              icon: Icons.bookmark_added_outlined,
              sticker: 'ok',
            )
          : ListView(
              padding: padSafe(
                context,
                const EdgeInsets.fromLTRB(16, 4, 16, 96),
              ),
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 4, 4, 12),
                  child: Text(
                    '没记住、测错的词都在这里，有 ${WordBook.masterAfter} 天连着答对就自动拿走（同一天只算一次）。',
                    style: TextStyle(height: 1.6, color: cs.onSurfaceVariant),
                  ),
                ),
                SoftCard(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Column(
                    children: [
                      for (final (i, (c, p)) in l.indexed) ...[
                        if (i > 0)
                          Divider(
                            height: 1,
                            indent: 16,
                            endIndent: 16,
                            color: glassEdge(context),
                          ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 8, 6, 8),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      c.w,
                                      style: TextStyle(
                                        fontSize: 16.5,
                                        height: 1.35,
                                        fontWeight: FontWeight.w600,
                                        color: cs.onSurface,
                                      ),
                                    ),
                                    Text(
                                      c.m,
                                      style: TextStyle(
                                        fontSize: 13.5,
                                        height: 1.45,
                                        color: cs.onSurfaceVariant,
                                      ),
                                    ),
                                    const SizedBox(height: 6),
                                    Row(
                                      children: [
                                        // 连着答对几天，满了就拿走
                                        for (
                                          var k = 0;
                                          k < WordBook.masterAfter;
                                          k++
                                        )
                                          Container(
                                            width: 18,
                                            height: 4,
                                            margin: const EdgeInsets.only(
                                              right: 4,
                                            ),
                                            decoration: BoxDecoration(
                                              borderRadius:
                                                  BorderRadius.circular(2),
                                              color: k < p.rightRun
                                                  ? goodColor(context)
                                                  : cs.onSurface.withValues(
                                                      alpha: 0.12,
                                                    ),
                                            ),
                                          ),
                                        const SizedBox(width: 4),
                                        Flexible(
                                          child: Text(
                                            '错过 ${p.misses} 次',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 12,
                                              color: cs.onSurfaceVariant,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                              IconButton(
                                tooltip: '听读音',
                                icon: const Icon(
                                  Icons.volume_up_outlined,
                                  size: 20,
                                ),
                                onPressed: () => WordVoice.say(c.w),
                              ),
                              IconButton(
                                tooltip: '已经会了，拿走',
                                icon: const Icon(Icons.check_rounded),
                                onPressed: () async {
                                  await WordBook.I.unWrong(c.w);
                                  if (mounted) setState(() {});
                                },
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
    );
  }
}
