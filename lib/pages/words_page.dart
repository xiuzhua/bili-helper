// v1.5：每日单词卡页。今天的新词、到期复习、四选一小测、错词本、加词（AI 出 / 视频里挑 / 粘贴导入）。
import 'dart:math';

import 'package:flutter/material.dart';

import '../ai.dart';
import '../api.dart';
import '../gaokao.dart';
import '../ui.dart';
import '../widgets.dart';
import '../ai_learn.dart';
import '../words.dart';
import 'study_page.dart' show errText;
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
        padding: padSafe(context, const EdgeInsets.fromLTRB(14, 6, 14, 40)),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    wb.todayDone
                        ? '今天的 ${today.length} 个背完啦 ✓'
                        : '今天的新词：$doneN / ${today.length}',
                    style: serifStyle(20, color: cs.onSurface),
                  ),
                  const SizedBox(height: 6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: LinearProgressIndicator(
                      value: today.isEmpty ? 0 : doneN / today.length,
                      minHeight: 8,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    '学过 ${wb.learned} 个 · 记牢 ${wb.mastered} 个 · 词库 ${wb.all.length} 个'
                    '${Gaokao.blocks.any((b) => b.link == 'words') ? '\n背完今天的会自动在高考打卡里勾上' : ''}',
                    style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
                  ),
                  if (_busy) ...[
                    const SizedBox(height: 8),
                    const LinearProgressIndicator(),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          FilledButton.icon(
            icon: const Icon(Icons.style_rounded),
            label: Text(
              left.isEmpty ? '今天的新词再过一遍' : '翻卡背新词（还剩 ${left.length} 个）',
            ),
            onPressed: today.isEmpty
                ? null
                : () => _session(left.isEmpty ? today : left, false, '今天的新词'),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: FilledButton.tonalIcon(
                  icon: const Icon(Icons.quiz_outlined),
                  label: const Text('四选一自测'),
                  onPressed: today.isEmpty && review.isEmpty
                      ? null
                      : () => _session([...today, ...review], true, '自测'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: FilledButton.tonalIcon(
                  icon: const Icon(Icons.event_repeat_rounded),
                  label: Text(
                    review.isEmpty ? '没有要复习的' : '复习 ${review.length} 个',
                  ),
                  onPressed: review.isEmpty
                      ? null
                      : () => _session(review, false, '复习'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: Text(
                  '今天的词',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              TextButton.icon(
                icon: Icon(
                  _hideMeaning
                      ? Icons.visibility_rounded
                      : Icons.visibility_off_rounded,
                  size: 18,
                ),
                label: Text(_hideMeaning ? '显示意思' : '遮住意思'),
                onPressed: () => setState(() => _hideMeaning = !_hideMeaning),
              ),
            ],
          ),
          if (today.isEmpty)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                '词库里的词都背过了！右上角可以让 AI 再出一批，或者在英文视频的菜单里「挑生词做单词卡」。',
                style: TextStyle(color: cs.onSurfaceVariant),
              ),
            ),
          for (final c in today)
            ListTile(
              dense: true,
              contentPadding: const EdgeInsets.symmetric(horizontal: 6),
              leading: Icon(
                graded.contains(c.key)
                    ? Icons.check_circle_rounded
                    : Icons.radio_button_unchecked_rounded,
                color: graded.contains(c.key) ? Colors.green : cs.outline,
                size: 20,
              ),
              title: Text(
                c.w,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
              subtitle: _hideMeaning ? null : Text(c.m),
              trailing: IconButton(
                tooltip: '听读音',
                icon: const Icon(Icons.volume_up_outlined, size: 20),
                onPressed: () => WordVoice.say(c.w),
              ),
            ),
        ],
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

class _WordSessionPageState extends State<WordSessionPage> {
  late final List<WordCard> _queue = [...widget.cards]..shuffle(Random());
  int _i = 0;
  bool _show = false;
  List<String> _opts = const [];
  int? _picked;
  int _right = 0;
  int _wrong = 0;

  /// 答错的这一轮末尾再来一次（只多来一次）
  final Set<String> _again = {};
  bool _wasDone = false;

  @override
  void initState() {
    super.initState();
    _wasDone = WordBook.I.todayDone;
    _prep();
  }

  WordCard? get _cur => _i < _queue.length ? _queue[_i] : null;

  void _prep() {
    final c = _cur;
    _show = false;
    _picked = null;
    _opts = c == null || !widget.quiz ? const [] : WordBook.I.options(c);
  }

  Future<void> _answer(bool ok) async {
    final c = _cur;
    if (c == null) return;
    await WordBook.I.grade(c.w, ok);
    if (ok) {
      _right++;
    } else {
      _wrong++;
      if (_again.add(c.key)) _queue.add(c);
    }
  }

  void _next() => setState(() {
    _i++;
    _prep();
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final c = _cur;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          c == null
              ? widget.title
              : '${widget.title} · ${_i + 1} / ${_queue.length}',
        ),
      ),
      body: c == null ? _done(context) : _card(context, c, cs),
    );
  }

  Widget _done(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final justDone = !_wasDone && WordBook.I.todayDone;
    return CenterScroll(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.celebration_rounded, size: 56, color: cs.primary),
            const SizedBox(height: 12),
            Text(
              '这一轮完了：记得 $_right 次，忘了 $_wrong 次',
              style: serifStyle(18, color: cs.onSurface),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              justDone
                  ? '今天的新词都背过一遍了，高考打卡里也帮你勾上了 (ฅ´ω`ฅ)'
                  : '忘了的放进错词本了，明天会再拿出来。',
              textAlign: TextAlign.center,
              style: TextStyle(color: cs.onSurfaceVariant),
            ),
            const SizedBox(height: 20),
            FilledButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('好'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _card(BuildContext context, WordCard c, ColorScheme cs) {
    // v1.5：单词旁边能点着听读音
    final word = Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Flexible(
          child: Text(
            c.w,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 38, fontWeight: FontWeight.w700),
          ),
        ),
        IconButton(
          tooltip: '听读音',
          icon: const Icon(Icons.volume_up_rounded),
          onPressed: () async {
            final err = await WordVoice.say(c.w);
            if (err != null && context.mounted) toast(context, err);
          },
        ),
      ],
    );
    final meaning = Column(
      children: [
        Text(
          c.m,
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 18, color: cs.onSurface),
        ),
        if (c.ex.isNotEmpty) ...[
          const SizedBox(height: 10),
          Text(
            c.ex,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontStyle: FontStyle.italic,
              color: cs.onSurfaceVariant,
            ),
          ),
        ],
      ],
    );
    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
        children: [
          LinearProgressIndicator(value: _i / max(1, _queue.length)),
          const SizedBox(height: 36),
          word,
          const SizedBox(height: 24),
          if (!widget.quiz) ...[
            if (_show) meaning else const SizedBox(height: 40),
            const SizedBox(height: 40),
            if (!_show)
              FilledButton(
                onPressed: () => setState(() => _show = true),
                child: const Padding(
                  padding: EdgeInsets.symmetric(vertical: 10),
                  child: Text('看意思'),
                ),
              )
            else
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () async {
                        await _answer(false);
                        _next();
                      },
                      child: const Padding(
                        padding: EdgeInsets.symmetric(vertical: 10),
                        child: Text('没记住'),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton(
                      onPressed: () async {
                        await _answer(true);
                        _next();
                      },
                      child: const Padding(
                        padding: EdgeInsets.symmetric(vertical: 10),
                        child: Text('记住了'),
                      ),
                    ),
                  ),
                ],
              ),
          ] else ...[
            for (var k = 0; k < _opts.length; k++)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    alignment: Alignment.centerLeft,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    backgroundColor: _picked == null
                        ? null
                        : _opts[k] == c.m
                        ? Colors.green.withValues(alpha: 0.18)
                        : k == _picked
                        ? cs.errorContainer
                        : null,
                  ),
                  onPressed: _picked != null
                      ? null
                      : () async {
                          setState(() => _picked = k);
                          await _answer(_opts[k] == c.m);
                        },
                  child: Text(_opts[k], style: TextStyle(color: cs.onSurface)),
                ),
              ),
            if (_picked != null) ...[
              const SizedBox(height: 8),
              if (c.ex.isNotEmpty)
                Text(
                  c.ex,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontStyle: FontStyle.italic,
                    color: cs.onSurfaceVariant,
                  ),
                ),
              const SizedBox(height: 12),
              FilledButton(onPressed: _next, child: const Text('下一个')),
            ],
          ],
        ],
      ),
    );
  }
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
          ? Center(
              child: Text(
                '错词本是空的 (๑•̀ㅂ•́)و✧',
                style: TextStyle(color: cs.onSurfaceVariant),
              ),
            )
          : ListView(
              padding: padSafe(context, const EdgeInsets.fromLTRB(8, 4, 8, 96)),
              children: [
                Padding(
                  padding: const EdgeInsets.all(8),
                  child: Text(
                    '没记住、测错的词都在这里，有 ${WordBook.masterAfter} 天连着答对就自动拿走（同一天只算一次）。',
                    style: TextStyle(color: cs.onSurfaceVariant),
                  ),
                ),
                for (final (c, p) in l)
                  ListTile(
                    title: Text(
                      c.w,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    subtitle: Text(c.m),
                    leading: CircleAvatar(
                      radius: 14,
                      child: Text(
                        '${p.misses}',
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                    trailing: IconButton(
                      tooltip: '已经会了，拿走',
                      icon: const Icon(Icons.check_rounded),
                      onPressed: () async {
                        await WordBook.I.unWrong(c.w);
                        if (mounted) setState(() {});
                      },
                    ),
                  ),
              ],
            ),
    );
  }
}
