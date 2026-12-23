// v1.4-C2：用一个视频学习 —— 章节、问答、笔记、导图、测验（错题本）、评论弹幕、转文章
import 'dart:async';
import 'dart:io';
import 'dart:math' show Random;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../catfood.dart';
import '../ui.dart';
import '../ai.dart';
import '../ai_learn.dart';
import '../ai_study.dart';
import '../api.dart';
import '../md_view.dart';
import '../tex_view.dart';
import '../widgets.dart';
import 'ai_learn_pages.dart';
import 'player_page.dart';
import 'study_kit.dart';
import 'wrong_review_page.dart';
import '../adapt.dart';

void openStudy(BuildContext context, VideoItem v, {int cid = 0}) =>
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => StudyPage(v, cid: cid)),
    );

class StudyPage extends StatefulWidget {
  final VideoItem v;
  final int cid;
  const StudyPage(this.v, {super.key, this.cid = 0});
  @override
  State<StudyPage> createState() => _StudyPageState();
}

class _StudyPageState extends State<StudyPage> {
  StudySrc? src;
  String status = '在读字幕…';
  String? err;
  CancelToken? _cancel;

  static const tabs = ['章节', '问答', '笔记', '板书', '导图', '测验', '评论弹幕', '文章'];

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
      if (mounted) setState(() => src = s);
    } catch (e) {
      if (mounted && !c.isCancelled) setState(() => err = errText(e));
    }
  }

  void jump(int sec) {
    final s = src;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) =>
            PlayerPage.online(widget.v, start: sec, cid: s?.cid ?? widget.cid),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = src;
    return DefaultTabController(
      length: tabs.length,
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            widget.v.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          actions: [
            // v1.5：一步步讲题（带上这个视频的字幕当参考）
            if (s != null && s.ok)
              IconButton(
                tooltip: '一步步讲题',
                icon: const Icon(Icons.psychology_alt_outlined),
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) =>
                        TutorPage(context: s.prompt(maxChars: 12000)),
                  ),
                ),
              ),
            IconButton(
              tooltip: '错题本',
              icon: const Icon(Icons.menu_book_outlined),
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const WrongBookPage()),
              ),
            ),
          ],
          bottom: s == null || !s.ok
              ? null
              : TabBar(
                  isScrollable: true,
                  tabs: [for (final t in tabs) Tab(text: t)],
                ),
        ),
        body: err != null
            ? msgView(err!, retry: _load)
            : s == null
            ? busyView(status)
            : !s.ok
            ? _noSub(s)
            : TabBarView(
                children: [
                  _ChaptersTab(s, jump),
                  _AskTab(s, jump),
                  _GenTab(
                    s,
                    'notes',
                    jump,
                    emptyHint: '把视频整理成考试能用的笔记：知识点、公式、例子、易错点、自测题',
                  ),
                  BoardView(s, jump: jump), // v1.5：读板书 / PPT
                  _MindTab(s, jump),
                  _QuizTab(s, jump),
                  _TalkTab(s),
                  _GenTab(
                    s,
                    'article',
                    jump,
                    emptyHint: '把视频改写成一篇好读的文章，适合不方便看视频的时候',
                  ),
                ],
              ),
      ),
    );
  }

  Widget _noSub(StudySrc s) {
    final can = Study.asrModel.isNotEmpty;
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        msgView(
          can
              ? '这个视频没有字幕。可以先把音轨转成文字（用你 AI 服务的语音转文字，按时长计费），之后的功能都能用。'
              : '这个视频没有字幕。在「AI 设置」里填上语音转文字模型（如 whisper-1）后，就能先把声音转成文字再学。',
          action: can ? '转文字' : null,
          onAction: can ? () => _load(asr: true) : null,
        ),
        // v1.5：没字幕也能读画面里的板书 / PPT
        TextButton.icon(
          icon: const Icon(Icons.photo_library_outlined),
          label: const Text('先读画面里的板书 / PPT'),
          onPressed: () => Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => Scaffold(
                appBar: AppBar(title: const Text('读板书和 PPT')),
                body: BoardView(s, jump: jump),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

String errText(Object e) {
  if (e is StateError) return e.message;
  if (e is ApiError) return e.message;
  if (e is DioException) return '网络出错：${e.message ?? e.type.name}';
  return '$e';
}

Widget busyView(String s) => Center(
  child: Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      const CatLoading(),
      const SizedBox(height: 14),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Text(s, textAlign: TextAlign.center),
      ),
    ],
  ),
);

Widget msgView(
  String s, {
  VoidCallback? retry,
  String? action,
  VoidCallback? onAction,
}) => QuietNote(
  s,
  icon: retry != null ? Icons.cloud_off_outlined : Icons.auto_stories_outlined,
  sticker: retry != null ? 'oops' : 'read',
  action: onAction != null ? (action ?? '好') : '再试一次',
  onAction: onAction ?? retry,
  tonal: onAction == null,
);

/// 生成类页面的共同部分：打开先读缓存，没有就给一个「生成」按钮
mixin _Gen<T extends StatefulWidget> on State<T> {
  StudySrc get gsrc;
  String get kind;
  String text = '';
  bool busy = false;
  String? gerr;
  CancelToken? cancel;

  @override
  void initState() {
    super.initState();
    Study.cached(kind, gsrc).then((t) {
      if (t != null && mounted && text.isEmpty) setState(() => text = t);
    });
  }

  @override
  void dispose() {
    cancel?.cancel();
    super.dispose();
  }

  Future<void> gen({bool fresh = false}) async {
    if (busy) return;
    if (!AiConfig.current.ready) {
      setState(() => gerr = AiConfig.notReadyWhy);
      return;
    }
    final c = cancel = CancelToken();
    setState(() {
      busy = true;
      gerr = null;
      if (fresh) text = '';
    });
    try {
      final t = await Study.make(
        kind,
        gsrc,
        fresh: fresh,
        cancel: c,
        onText: (x) {
          if (mounted) setState(() => text = x);
        },
      );
      if (mounted) setState(() => text = t);
    } catch (e) {
      if (mounted && !c.isCancelled) setState(() => gerr = errText(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget startView(String hint) => msgView(
    gerr ?? hint,
    action: gerr == null ? '生成' : '再试一次',
    onAction: gen,
  );

  Widget tools(
    BuildContext context, {
    String? saveAs,
    String Function()? copyText,
  }) => Wrap(
    spacing: 8,
    children: [
      if (busy)
        TextButton.icon(
          onPressed: () => cancel?.cancel(),
          icon: const Icon(Icons.stop_circle_outlined, size: 18),
          label: const Text('停'),
        )
      else
        TextButton.icon(
          onPressed: () => gen(fresh: true),
          icon: const Icon(Icons.refresh, size: 18),
          label: const Text('重新生成'),
        ),
      TextButton.icon(
        onPressed: text.isEmpty
            ? null
            : () {
                Clipboard.setData(
                  ClipboardData(text: copyText?.call() ?? text),
                );
                toast(context, '复制好了');
              },
        icon: const Icon(Icons.copy, size: 18),
        label: const Text('复制'),
      ),
      if (saveAs != null)
        TextButton.icon(
          onPressed: text.isEmpty || busy
              ? null
              : () async {
                  final p = await StudyFiles.saveMd(
                    '${gsrc.v.title} · $saveAs',
                    copyText?.call() ?? text,
                  );
                  if (context.mounted)
                    toast(context, p == null ? '没有存储权限，没存上' : '存到了 $p');
                },
          icon: const Icon(Icons.save_alt, size: 18),
          label: const Text('存成文件'),
        ),
    ],
  );
}

// ----------------------------- 笔记 / 文章 -----------------------------

class _GenTab extends StatefulWidget {
  final StudySrc src;
  final String kind;
  final void Function(int) jump;
  final String emptyHint;
  const _GenTab(this.src, this.kind, this.jump, {required this.emptyHint});
  @override
  State<_GenTab> createState() => _GenTabState();
}

class _GenTabState extends State<_GenTab>
    with _Gen, AutomaticKeepAliveClientMixin {
  @override
  StudySrc get gsrc => widget.src;
  @override
  String get kind => widget.kind;
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (text.isEmpty && !busy) return startView(widget.emptyHint);
    return ListView(
      padding: padSafe(context, const EdgeInsets.fromLTRB(16, 8, 16, 32)),
      children: [
        Text(gsrc.viaLabel, style: Theme.of(context).textTheme.bodySmall),
        tools(context, saveAs: kind == 'notes' ? '学习笔记' : '文章'),
        if (gerr != null)
          Text(
            gerr!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        MdView(text, onTime: widget.jump),
        if (busy)
          const Padding(
            padding: EdgeInsets.all(12),
            child: LinearProgressIndicator(),
          ),
      ],
    );
  }
}

// ----------------------------- 章节 -----------------------------

class _ChaptersTab extends StatefulWidget {
  final StudySrc src;
  final void Function(int) jump;
  const _ChaptersTab(this.src, this.jump);
  @override
  State<_ChaptersTab> createState() => _ChaptersTabState();
}

class _ChaptersTabState extends State<_ChaptersTab>
    with _Gen, AutomaticKeepAliveClientMixin {
  @override
  StudySrc get gsrc => widget.src;
  @override
  String get kind => 'chapters';
  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    // 打开就自动分（用小活模型，便宜），没配 AI 时只显示 UP 的章节
    Future.delayed(const Duration(milliseconds: 400), () {
      if (mounted && text.isEmpty && !busy && AiConfig.current.ready) gen();
    });
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final cs = Theme.of(context).colorScheme;
    final ai = parseChapters(text);
    final up = gsrc.upChapters;
    if (ai.isEmpty && up.isEmpty && !busy) {
      return startView('按内容把视频分成几段，每段一句话，点一下跳过去');
    }
    final rows = ai.isNotEmpty
        ? ai
        : [for (final c in up) StudyChapter(c.from.round(), c.title, '')];
    return ListView(
      padding: padSafe(context, const EdgeInsets.only(bottom: 32)),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Text(
            ai.isEmpty ? 'UP 分的章节' : '${gsrc.viaLabel}，AI 分的章节',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: tools(context),
        ),
        if (gerr != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(gerr!, style: TextStyle(color: cs.error)),
          ),
        if (busy && ai.isEmpty) const LinearProgressIndicator(),
        for (final c in rows)
          ListTile(
            leading: Text(
              mmss(c.at),
              style: TextStyle(
                color: cs.primary,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            title: Text(c.title),
            subtitle: c.gist.isEmpty ? null : Text(c.gist),
            onTap: () => widget.jump(c.at),
          ),
      ],
    );
  }
}

// ----------------------------- 导图 -----------------------------

class _MindTab extends StatefulWidget {
  final StudySrc src;
  final void Function(int) jump;
  const _MindTab(this.src, this.jump);
  @override
  State<_MindTab> createState() => _MindTabState();
}

class _MindTabState extends State<_MindTab>
    with _Gen, AutomaticKeepAliveClientMixin {
  @override
  StudySrc get gsrc => widget.src;
  @override
  String get kind => 'mindmap';
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (text.isEmpty && !busy)
      return startView('把整个视频画成一棵知识树，点开看细节，复制后能导入 XMind、幕布');
    final root = parseMindmap(text);
    return ListView(
      padding: padSafe(context, const EdgeInsets.fromLTRB(8, 8, 8, 32)),
      children: [
        tools(
          context,
          saveAs: '思维导图',
          copyText: () => mindToMarkdown(parseMindmap(text)),
        ),
        if (gerr != null)
          Text(
            gerr!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        if (busy) const LinearProgressIndicator(),
        Padding(
          padding: const EdgeInsets.all(8),
          child: Text(
            root.label,
            style: Theme.of(context).textTheme.titleLarge,
          ),
        ),
        for (final k in root.kids) _MindTile(k, 0, widget.jump),
      ],
    );
  }
}

class _MindTile extends StatelessWidget {
  final MindNode n;
  final int depth;
  final void Function(int) jump;
  const _MindTile(this.n, this.depth, this.jump);

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final at = n.at;
    final title = Row(
      children: [
        Expanded(
          child: Text(
            n.label,
            style: depth == 0
                ? const TextStyle(fontWeight: FontWeight.w600)
                : null,
          ),
        ),
        if (at != null)
          InkWell(
            onTap: () => jump(at),
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: Text(
                '▶ ${mmss(at)}',
                style: TextStyle(fontSize: 12, color: cs.primary),
              ),
            ),
          ),
      ],
    );
    final pad = EdgeInsets.only(left: 8.0 + depth * 18, right: 8);
    if (n.kids.isEmpty) {
      return ListTile(dense: true, contentPadding: pad, title: title);
    }
    return ExpansionTile(
      tilePadding: pad,
      dense: true,
      initiallyExpanded: depth < 1,
      shape: const Border(),
      title: title,
      children: [for (final k in n.kids) _MindTile(k, depth + 1, jump)],
    );
  }
}

// ----------------------------- 问答 -----------------------------

class _AskTab extends StatefulWidget {
  final StudySrc src;
  final void Function(int) jump;
  const _AskTab(this.src, this.jump);
  @override
  State<_AskTab> createState() => _AskTabState();
}

class _AskTabState extends State<_AskTab> with AutomaticKeepAliveClientMixin {
  final _in = TextEditingController();
  final _sc = ScrollController();
  List<(String, String)> qa = [];
  String? live;
  String? q;
  CancelToken? _cancel;

  static const quick = [
    '这个视频讲了什么？',
    '最重要的三个点是什么？',
    '有哪些容易考的地方？',
    '用更简单的话再讲一遍',
    '出一道题考考我',
  ];

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    Study.qaHistory(widget.src).then((h) {
      if (mounted && qa.isEmpty) setState(() => qa = h);
    });
  }

  @override
  void dispose() {
    _cancel?.cancel();
    _in.dispose();
    _sc.dispose();
    super.dispose();
  }

  void _down() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (_sc.hasClients) _sc.jumpTo(_sc.position.maxScrollExtent);
  });

  Future<void> _ask(String text) async {
    text = text.trim();
    if (text.isEmpty || live != null) return;
    if (!AiConfig.current.ready) {
      toast(context, AiConfig.notReadyWhy);
      return;
    }
    _in.clear();
    final c = _cancel = CancelToken();
    setState(() {
      q = text;
      live = '';
    });
    _down();
    try {
      final a = await Study.ask(
        widget.src,
        text,
        qa,
        cancel: c,
        onText: (x) {
          if (mounted) setState(() => live = x);
          _down();
        },
      );
      qa = [...qa, (text, a)];
      unawaited(Study.saveQa(widget.src, qa));
    } catch (e) {
      if (!c.isCancelled) qa = [...qa, (text, '没答上来：${errText(e)}')];
    }
    if (mounted) {
      setState(() {
        live = null;
        q = null;
      });
      _down();
    }
  }

  Widget _bubble(String s, {required bool me}) {
    final cs = Theme.of(context).colorScheme;
    return Align(
      alignment: me ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: EdgeInsets.only(top: me ? 14 : 6, bottom: 4),
        padding: me
            ? const EdgeInsets.symmetric(horizontal: 14, vertical: 10)
            : EdgeInsets.zero,
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width * (me ? 0.82 : 1),
        ),
        decoration: me
            ? BoxDecoration(
                color: cs.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(18),
              )
            : null,
        child: me
            ? Text(s, style: const TextStyle(fontSize: 15.5, height: 1.5))
            : MdView(s, onTime: widget.jump),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return Column(
      children: [
        Expanded(
          child: ListView(
            controller: _sc,
            padding: const EdgeInsets.all(12),
            children: [
              if (qa.isEmpty && live == null)
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(
                    '对着这个视频随便问，回答里的时间点点一下就跳过去。只按视频内容答，没讲到的会直说。',
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ),
              for (final (a, b) in qa) ...[
                _bubble(a, me: true),
                _bubble(b, me: false),
              ],
              if (q != null) _bubble(q!, me: true),
              if (live != null)
                _bubble(live!.isEmpty ? '想一想…' : live!, me: false),
              if (qa.isNotEmpty && live == null)
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: () {
                      setState(() => qa = []);
                      Study.saveQa(widget.src, const []);
                    },
                    child: const Text('清空问答'),
                  ),
                ),
            ],
          ),
        ),
        SizedBox(
          height: tallFor(context, 44),
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            children: [
              for (final t in quick)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: ActionChip(label: Text(t), onPressed: () => _ask(t)),
                ),
            ],
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 8, 8),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _in,
                    minLines: 1,
                    maxLines: 4,
                    textInputAction: TextInputAction.send,
                    onSubmitted: _ask,
                    decoration: const InputDecoration(
                      hintText: '问这个视频…',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                live != null
                    ? IconButton(
                        onPressed: () => _cancel?.cancel(),
                        icon: const Icon(Icons.stop_circle_outlined),
                      )
                    : IconButton(
                        onPressed: () => _ask(_in.text),
                        icon: const Icon(Icons.send),
                      ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

// ----------------------------- 测验 -----------------------------

class _QuizTab extends StatefulWidget {
  final StudySrc src;
  final void Function(int) jump;
  const _QuizTab(this.src, this.jump);
  @override
  State<_QuizTab> createState() => _QuizTabState();
}

class _QuizTabState extends State<_QuizTab>
    with _Gen, AutomaticKeepAliveClientMixin {
  @override
  StudySrc get gsrc => widget.src;
  @override
  String get kind => 'quiz';
  @override
  bool get wantKeepAlive => true;

  /// 题号 → 选了哪个
  final picks = <int, int>{};

  /// 选项打乱用，重做 / 换一套就换
  int seed = newQuizSeed();

  @override
  Future<void> gen({bool fresh = false}) async {
    picks.clear();
    seed = newQuizSeed();
    // 题目是 JSON，边写边显示没意义，等写完
    if (busy) return;
    if (!AiConfig.current.ready) {
      setState(() => gerr = AiConfig.notReadyWhy);
      return;
    }
    final c = cancel = CancelToken();
    setState(() {
      busy = true;
      gerr = null;
      if (fresh) text = '';
    });
    try {
      final t = await Study.make(kind, gsrc, fresh: fresh, cancel: c);
      if (mounted) setState(() => text = t);
    } catch (e) {
      if (mounted && !c.isCancelled) setState(() => gerr = errText(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final cs = Theme.of(context).colorScheme;
    if (busy) return busyView('在出题…');
    final qs = parseQuiz(text);
    if (qs.isEmpty) return startView('根据视频出 6 道单选题，做错的自动进错题本，之后可以再练');
    final done = picks.length;
    final right = [
      for (final e in picks.entries)
        if (qs[e.key].answer == e.value) 1,
    ].length;
    return ListView(
      padding: padSafe(context, const EdgeInsets.fromLTRB(12, 8, 12, 32)),
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                done == qs.length
                    ? '做完了：对了 $right / ${qs.length} 题'
                    : '已做 $done / ${qs.length} 题',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            TextButton(
              onPressed: () => setState(() {
                picks.clear();
                seed = newQuizSeed();
              }),
              child: const Text('重做'),
            ),
            TextButton(
              onPressed: () => gen(fresh: true),
              child: const Text('换一套'),
            ),
          ],
        ),
        for (var i = 0; i < qs.length; i++)
          SoftCard(
            margin: const EdgeInsets.symmetric(vertical: 6),
            child: Padding(
              padding: EdgeInsets.zero,
              child: QuizCard(
                no: i + 1,
                q: qs[i],
                seed: seed,
                picked: picks[i],
                onPick: (k) {
                  setState(() => picks[i] = k);
                  WrongBook.answered(
                    gsrc.v.bvid,
                    gsrc.cid,
                    gsrc.v.title,
                    qs[i],
                    k == qs[i].answer,
                  );
                },
                jump: widget.jump,
              ),
            ),
          ),
        if (done == qs.length && right < qs.length)
          Text(
            '做错的题已经放进错题本（右上角的书本），明天推给你复习。',
            style: TextStyle(color: cs.onSurfaceVariant),
          ),
      ],
    );
  }
}

/// 每次打开 / 重做换一个，选项顺序就跟着换
int newQuizSeed() => Random().nextInt(1 << 30);

/// 选项或解析里点名了「A 项」「以上都对」的，换了顺序字母就对不上了
final _orderedOpt = RegExp(
  r'以上|都对|都不对|都正确|都错|[A-D]\s*(?:和|与|、|,|，)\s*[A-D](?![A-Za-z])',
);
final _namedOpt = RegExp(
  r'(?:选项?|答案[是为]?|故)\s*[：:]?\s*[A-D](?![A-Za-z])|(?<![A-Za-z])[A-D]\s*(?:选?项|正确|错误|错|对|不|、|：|:)',
);

/// 选项显示的顺序（里面是原来的序号）。同一个 [seed] 每次算出来都一样，滑走再滑回来不会变
List<int> quizOrder(QuizQ q, int seed) {
  final l = [for (var i = 0; i < q.options.length; i++) i];
  if (q.options.any(_orderedOpt.hasMatch) || _namedOpt.hasMatch(q.explain)) {
    return l;
  }
  return l..shuffle(Random(seed ^ q.q.hashCode));
}

/// 选项按钮的样子：没选时细边，选完对的绿、错的红
ButtonStyle optionStyle(BuildContext context, Color? mark) =>
    OutlinedButton.styleFrom(
      alignment: Alignment.centerLeft,
      minimumSize: const Size.fromHeight(52),
      padding: const EdgeInsets.fromLTRB(12, 10, 14, 10),
      backgroundColor: mark == null ? null : washOf(context, mark, 0.1),
      side: BorderSide(
        color: mark?.withValues(alpha: 0.55) ?? glassEdge(context),
        width: mark == null ? 1 : 1.4,
      ),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
    );

/// 选项前面的 A B C D；选完换成勾和叉（不只靠颜色分对错）
class OptionBadge extends StatelessWidget {
  final String letter;
  final Color? color;
  final IconData? icon;
  const OptionBadge(this.letter, {super.key, this.color, this.icon});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final c = color;
    return Container(
      width: 28,
      height: 28,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: c ?? cs.onSurface.withValues(alpha: 0.06),
      ),
      child: icon != null
          ? Icon(icon, size: 18, color: ticketFill(context))
          : Text(
              letter,
              textScaler: TextScaler.noScaling,
              style: TextStyle(
                fontSize: 13.5,
                height: 1.1,
                fontWeight: FontWeight.w600,
                color: cs.onSurfaceVariant,
              ),
            ),
    );
  }
}

/// 一道题。[picked] / [onPick] 用的都是选项原来的序号，和显示的顺序无关；
/// 没有选项的大题：自己先做，看完思路再说会不会（会 = 传 q.answer）
class QuizCard extends StatelessWidget {
  /// 题号，0 = 不显示
  final int no;
  final QuizQ q;
  final int? picked;
  final void Function(int) onPick;
  final void Function(int)? jump;
  final String? from;

  /// 一屏一道时题目字大一点
  final bool big;

  /// 选项按这个打乱，见 [newQuizSeed]
  final int seed;
  const QuizCard({
    super.key,
    required this.no,
    required this.q,
    required this.picked,
    required this.onPick,
    required this.seed,
    this.jump,
    this.from,
    this.big = false,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final p = picked;
    final order = quizOrder(q, seed);
    final ok = p == q.answer;
    final good = goodColor(context);
    final bad = badColor(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (from != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(
              from!,
              style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant),
            ),
          ),
        // 长题目用正常粗细、松一点的行距，比整段加粗好读
        TexText(
          no > 0 ? '$no. ${q.q}' : q.q,
          style: TextStyle(
            fontSize: big ? 17.5 : 16,
            height: 1.7,
            color: cs.onSurface,
          ),
        ),
        SizedBox(height: big ? 18 : 12),
        if (q.isOpen)
          _OpenAnswer(
            key: ValueKey('open_${seed}_${q.q}'),
            q: q,
            picked: p,
            onPick: onPick,
          ),
        for (final (i, k) in order.indexed)
          Builder(
            builder: (context) {
              final hit = p != null && k == q.answer;
              final miss = p == k && k != q.answer;
              final mark = hit
                  ? good
                  : miss
                  ? bad
                  : null;
              return Padding(
                padding: const EdgeInsets.only(bottom: 9),
                child: OutlinedButton(
                  key: ValueKey('opt_${no}_$k'),
                  style: optionStyle(context, mark),
                  onPressed: p == null ? () => onPick(k) : null,
                  child: Row(
                    children: [
                      OptionBadge(
                        'ABCD'[i % 4],
                        color: mark,
                        icon: hit
                            ? Icons.check_rounded
                            : miss
                            ? Icons.close_rounded
                            : null,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: TexText(
                          q.options[k],
                          style: TextStyle(
                            fontSize: big ? 16 : 15,
                            height: 1.5,
                            fontWeight: FontWeight.w400,
                            color: p != null && mark == null
                                ? cs.onSurfaceVariant
                                : cs.onSurface,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        if (p != null && !q.isOpen) ...[
          const SizedBox(height: 4),
          _Explain(
            color: ok ? good : bad,
            head: ok
                ? '对了 ✓'
                : '错了，正确答案是 ${'ABCD'[order.indexOf(q.answer) % 4]}',
            text: q.explain,
          ),
        ],
        if (p != null && q.at != null && jump != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: TextButton.icon(
              onPressed: () => jump!(q.at!),
              icon: const Icon(Icons.play_arrow_rounded, size: 20),
              label: Text('回到视频 ${mmss(q.at!)} 再看一遍'),
            ),
          ),
      ],
    );
  }
}

/// 解析：左边一道色条，第一行说对错
class _Explain extends StatelessWidget {
  final Color color;
  final String head;
  final String text;
  const _Explain({required this.color, required this.head, required this.text});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 11, 14, 12),
      decoration: BoxDecoration(
        color: washOf(context, color, 0.07),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            head,
            style: TextStyle(
              fontSize: 14.5,
              color: color,
              fontWeight: FontWeight.w600,
            ),
          ),
          if (text.isNotEmpty) ...[
            const SizedBox(height: 5),
            TexText(
              text,
              style: TextStyle(fontSize: 15, height: 1.7, color: cs.onSurface),
            ),
          ],
        ],
      ),
    );
  }
}

/// 大题：先自己做，再看思路，自己说会不会
class _OpenAnswer extends StatefulWidget {
  final QuizQ q;
  final int? picked;
  final void Function(int) onPick;
  const _OpenAnswer({
    super.key,
    required this.q,
    required this.picked,
    required this.onPick,
  });
  @override
  State<_OpenAnswer> createState() => _OpenAnswerState();
}

class _OpenAnswerState extends State<_OpenAnswer> {
  bool _show = false;

  @override
  Widget build(BuildContext context) {
    final p = widget.picked;
    if (!_show && p == null) {
      return OutlinedButton(
        style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(50)),
        onPressed: () => setState(() => _show = true),
        child: const Text('先自己做一遍，做完看思路'),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        MdView(
          widget.q.explain.isEmpty ? '这题没有存思路，可以点「一步步讲」。' : widget.q.explain,
          fontSize: 15,
        ),
        const SizedBox(height: 12),
        if (p == null)
          Wrap(
            spacing: 8,
            children: [
              FilledButton.tonal(
                onPressed: () => widget.onPick(widget.q.answer),
                child: const Text('我做对了'),
              ),
              OutlinedButton(
                onPressed: () => widget.onPick(0),
                child: const Text('还不会'),
              ),
            ],
          )
        else
          Text(
            p == widget.q.answer ? '做对了 ✓' : '没关系，明天再来一遍',
            style: TextStyle(
              color: p == widget.q.answer
                  ? goodColor(context)
                  : badColor(context),
              fontWeight: FontWeight.w600,
            ),
          ),
      ],
    );
  }
}

// ----------------------------- 评论弹幕 -----------------------------

class _TalkTab extends StatefulWidget {
  final StudySrc src;
  const _TalkTab(this.src);
  @override
  State<_TalkTab> createState() => _TalkTabState();
}

class _TalkTabState extends State<_TalkTab> with AutomaticKeepAliveClientMixin {
  String text = '';
  String status = '';
  bool busy = false;
  String? err;
  CancelToken? _cancel;

  @override
  bool get wantKeepAlive => true;

  @override
  void dispose() {
    _cancel?.cancel();
    super.dispose();
  }

  Future<void> _go({bool fresh = false}) async {
    if (!AiConfig.current.ready) {
      setState(() => err = AiConfig.notReadyWhy);
      return;
    }
    final c = _cancel = CancelToken();
    setState(() {
      busy = true;
      err = null;
      text = '';
    });
    try {
      final t = await Study.talk(
        widget.src,
        fresh: fresh,
        cancel: c,
        onStatus: (s) {
          if (mounted) setState(() => status = s);
        },
        onText: (x) {
          if (mounted) setState(() => text = x);
        },
      );
      if (mounted) setState(() => text = t);
    } catch (e) {
      if (mounted && !c.isCancelled) setState(() => err = errText(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (busy && text.isEmpty) return busyView(status);
    if (text.isEmpty) {
      return msgView(
        err ?? '看看评论区和弹幕在说什么：有用的补充、有人指出的错误、大家吵的点、弹幕最多的时刻',
        action: err == null ? '读一读' : '再试一次',
        onAction: _go,
      );
    }
    return ListView(
      padding: padSafe(context, const EdgeInsets.fromLTRB(16, 8, 16, 32)),
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: busy ? null : () => _go(fresh: true),
            icon: const Icon(Icons.refresh, size: 18),
            label: const Text('重新读'),
          ),
        ),
        MdView(text),
        if (busy) const LinearProgressIndicator(),
      ],
    );
  }
}

// ----------------------------- 错题本 -----------------------------

class WrongBookPage extends StatefulWidget {
  /// v1.7：一打开只看今天该复习的
  final bool today;
  const WrongBookPage({super.key, this.today = false});
  @override
  State<WrongBookPage> createState() => _WrongBookPageState();
}

/// 「今天」「明天」「12月23日」
String dueText(DateTime d, {DateTime? now}) {
  final t = now ?? DateTime.now();
  final n = DateTime(
    d.year,
    d.month,
    d.day,
  ).difference(DateTime(t.year, t.month, t.day)).inDays;
  if (n <= 0) return '今天';
  if (n == 1) return '明天';
  if (n == 2) return '后天';
  return '${d.month}月${d.day}日';
}

/// 错题本的三个标签
enum _WrongTab { today, all, done }

class _WrongBookPageState extends State<WrongBookPage> {
  late _WrongTab tab = widget.today && WrongBook.due().isNotEmpty
      ? _WrongTab.today
      : _WrongTab.all;
  late List<WrongQ> all = _load();
  final picks = <String, int>{};
  int seed = newQuizSeed();

  List<WrongQ> _load() => switch (tab) {
    _WrongTab.today => WrongBook.due(),
    _WrongTab.all => WrongBook.all(),
    _WrongTab.done => WrongBook.archived(),
  };

  void _refresh([_WrongTab? t]) => setState(() {
    tab = t ?? tab;
    picks.clear();
    seed = newQuizSeed();
    all = _load();
  });

  /// 从眼前这一页拿走一道，别的题（包括刚做完、还在看解析的）不动
  void _take(WrongQ w) => setState(() {
    picks.remove(w.key);
    all = [
      for (final x in all)
        if (x.key != w.key) x,
    ];
  });

  Future<void> _archive(WrongQ w) async {
    await WrongBook.archive(w.key);
    if (!mounted) return;
    _take(w);
    toast(context, '收进「已学会」了，想练可以找回来');
  }

  Future<void> _restore(WrongQ w) async {
    await WrongBook.restore(w.key);
    if (!mounted) return;
    _take(w);
    toast(context, '放回错题本了，明天复习');
  }

  Future<void> _remove(WrongQ w) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('彻底删掉这道题？'),
        content: const Text('删了就找不回来了。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('删掉'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await WrongBook.remove(w.key);
    if (_hasImg(w)) {
      try {
        File(w.img).deleteSync();
      } catch (_) {}
    }
    if (mounted) _take(w);
  }

  String _from(WrongQ w) {
    final d = DateTime.fromMillisecondsSinceEpoch(w.done);
    return [
      if (w.title.isNotEmpty) w.title,
      '错过 ${w.wrong} 次',
      if (w.archived)
        '${d.month}月${d.day}日学会'
      else ...[
        if (w.right > 0) '已连对 ${w.right} 次',
        '${dueText(w.dueDay)}复习',
      ],
    ].join(' · ');
  }

  Widget _tab(_WrongTab t, String label) => Padding(
    padding: const EdgeInsets.only(right: 8),
    child: ChoiceChip(
      showCheckmark: false,
      label: Text(label),
      selected: tab == t,
      onSelected: (_) => _refresh(t),
    ),
  );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(switch (tab) {
          _WrongTab.today => '今天复习（${all.length}）',
          _WrongTab.all => '错题本（${all.length}）',
          _WrongTab.done => '已学会（${all.length}）',
        }),
        actions: [
          // v1.5：按考点诊断
          if (all.isNotEmpty && tab != _WrongTab.done)
            IconButton(
              tooltip: '考点诊断',
              icon: const Icon(Icons.insights_rounded),
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const DiagnosisPage()),
              ),
            ),
          if (picks.isNotEmpty)
            TextButton(onPressed: _refresh, child: const Text('刷新')),
        ],
        // v1.7：今天该复习的 / 全部；v1.7.3：已学会
        bottom: PreferredSize(
          preferredSize: Size.fromHeight(tallFor(context, 50)),
          child: Align(
            alignment: Alignment.centerLeft,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(16, 0, 8, 8),
              child: Row(
                children: [
                  _tab(_WrongTab.today, '今天该复习 ${WrongBook.due().length}'),
                  _tab(_WrongTab.all, '全部'),
                  _tab(_WrongTab.done, '已学会'),
                ],
              ),
            ),
          ),
        ),
      ),
      body: all.isEmpty
          ? msgView(switch (tab) {
              _WrongTab.today =>
                '今天该复习的错题都做完啦。做错的题第二天会再出现，做对了隔得越来越久，在不同的日子连着做对 3 次就算学会。',
              _WrongTab.all =>
                '还没有错题。看网课时的小题、视频「学习」里的测验，做错的都会自动放进来；拍题也能存进来。第二天推给你复习。',
              _WrongTab.done => '还没有学会的题。在不同的日子连着做对 3 次，就会收到这里，随时能找回来。',
            })
          : ListView.builder(
              padding: padSafe(
                context,
                const EdgeInsets.fromLTRB(16, 4, 16, 32),
              ),
              itemCount: all.length + 1,
              itemBuilder: (_, i) => i == 0 ? _top() : _card(i - 1, all[i - 1]),
            ),
    );
  }

  /// 今天有到期的：给一个「一道一道来」的入口，一屏只看一道
  Widget _top() {
    if (tab != _WrongTab.today || picks.isNotEmpty) {
      return const SizedBox(height: 4);
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 12, top: 4),
      child: FilledButton.icon(
        style: FilledButton.styleFrom(
          minimumSize: const Size.fromHeight(50),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(15),
          ),
        ),
        icon: const Icon(Icons.view_carousel_outlined),
        label: const Text('一道一道来'),
        onPressed: () async {
          await Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => WrongReviewPage(items: all)),
          );
          if (mounted) _refresh();
        },
      ),
    );
  }

  bool _hasImg(WrongQ w) => w.img.isNotEmpty && File(w.img).existsSync();

  Widget _card(int i, WrongQ w) => SoftCard(
    key: ValueKey('wrong_${w.key}'),
    padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
    child: Padding(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // v1.7.3：拍题存进来的照片（换了手机就没有了，题目文字还在）
          if (_hasImg(w))
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: InkWell(
                onTap: () => showDialog<void>(
                  context: context,
                  builder: (_) => Dialog(
                    child: InteractiveViewer(
                      maxScale: 5,
                      child: Image.file(File(w.img)),
                    ),
                  ),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Image.file(
                    File(w.img),
                    height: 140,
                    fit: BoxFit.contain,
                    errorBuilder: (_, _, _) => const SizedBox.shrink(),
                  ),
                ),
              ),
            ),
          QuizCard(
            no: i + 1,
            q: w.q,
            seed: seed,
            picked: picks[w.key],
            from: _from(w),
            onPick: (k) {
              setState(() => picks[w.key] = k);
              WrongBook.answered(w.bvid, w.cid, w.title, w.q, k == w.q.answer);
            },
            // 拍题存的没有视频可以跳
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
          const SizedBox(height: 4),
          Wrap(
            alignment: WrapAlignment.end,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              // v1.7.3：错因，再点同一个就是取消
              PopupMenuButton<String>(
                tooltip: '标一下为什么错',
                onSelected: (x) async {
                  await WrongBook.setWhy(w.key, x);
                  if (mounted) setState(() => w.why = w.why == x ? '' : x);
                },
                itemBuilder: (_) => [
                  for (final x in WrongBook.whys)
                    CheckedPopupMenuItem(
                      value: x,
                      checked: w.why == x,
                      child: Text(x),
                    ),
                ],
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  child: Text(
                    w.why.isEmpty ? '标错因' : '错因：${w.why}',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.primary,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ),
              // v1.5：一步步讲这道题
              TextButton(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => TutorPage(
                      seed: Tutor.fromWrong(w),
                      img: _hasImg(w) ? w.img : null,
                    ),
                  ),
                ),
                child: const Text('一步步讲'),
              ),
              if (w.archived) ...[
                TextButton(
                  onPressed: () => _remove(w),
                  child: const Text('删掉'),
                ),
                TextButton(
                  onPressed: () => _restore(w),
                  child: const Text('找回来再练'),
                ),
              ] else
                TextButton(
                  onPressed: () => _archive(w),
                  child: const Text('学会了，收起来'),
                ),
            ],
          ),
        ],
      ),
    ),
  );
}
