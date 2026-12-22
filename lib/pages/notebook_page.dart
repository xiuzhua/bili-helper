// v1.4-C3：笔记本 —— 多个视频一起学：跨视频问答带出处、学习指南、记忆卡片、学习计划、按遗忘曲线复习
import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../ai_study.dart';
import '../api.dart';
import '../gaokao.dart';
import '../lesson.dart';
import '../md_view.dart';
import '../notebook.dart';
import '../study_focus.dart';
import '../widgets.dart';
import '../words.dart';
import 'ai_learn_pages.dart';
import 'assist_page.dart';
import 'focus_page.dart';
import 'gaokao_page.dart';
import 'lesson_page.dart';
import 'player_page.dart';
import 'study_page.dart';
import 'words_page.dart';
import '../adapt.dart';

/// 从一组视频新建笔记本（收藏夹、合集、勾选的视频都走这里）
Future<void> makeNotebook(
  BuildContext context,
  List<VideoItem> vs, {
  String name = '',
}) async {
  if (vs.isEmpty) return;
  final c = TextEditingController(text: name);
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      scrollable: true,
      title: const Text('做成学习笔记本'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            vs.length > Notebooks.maxSrcs
                ? '一共 ${vs.length} 个视频，笔记本最多放 ${Notebooks.maxSrcs} 个，只放前 ${Notebooks.maxSrcs} 个。'
                : '放进 ${vs.length} 个视频。之后可以一起提问、出学习指南、排学习计划。',
          ),
          TextField(
            controller: c,
            autofocus: name.isEmpty,
            decoration: const InputDecoration(labelText: '笔记本名字'),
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
          child: const Text('做好了'),
        ),
      ],
    ),
  );
  if (ok != true || !context.mounted) return;
  final nb = await Notebooks.create(
    c.text.trim().isEmpty
        ? '笔记本 ${DateTime.now().month}-${DateTime.now().day}'
        : c.text.trim(),
    vs,
  );
  if (!context.mounted) return;
  Navigator.push(context, MaterialPageRoute(builder: (_) => NotebookPage(nb)));
}

// ----------------------------- 学习首页：笔记本列表 + 今天复习 -----------------------------

class NotebooksPage extends StatefulWidget {
  const NotebooksPage({super.key});
  @override
  State<NotebooksPage> createState() => _NotebooksPageState();
}

class _NotebooksPageState extends State<NotebooksPage> {
  List<Notebook> nbs = Notebooks.all();

  void _refresh() => setState(() => nbs = Notebooks.all());

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final due = Review.due(nbs);
    final wrong = WrongBook.all().length;
    return Scaffold(
      appBar: AppBar(
        title: const Text('学习'),
        actions: [
          TextButton.icon(
            icon: const Icon(Icons.travel_explore_rounded),
            label: const Text('深度调研'),
            onPressed: () async {
              await Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const ResearchPage()),
              );
              if (mounted) setState(() {});
            },
          ),
        ],
      ),
      body: ListView(
        padding: padSafe(context, const EdgeInsets.fromLTRB(12, 8, 12, 32)),
        children: [
          // v1.5：专注、打卡、单词卡、网课笔记
          const StudyHubCard(),
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: Icon(
                    Icons.event_repeat,
                    color: due.isEmpty ? null : cs.primary,
                  ),
                  title: Text(
                    due.isEmpty ? '今天没有要复习的' : '今天要复习 ${due.length} 个视频',
                  ),
                  subtitle: const Text('学完一个视频后，第 1、2、4、7、15 天提醒你复习'),
                ),
                for (final (nb, s) in due.take(8))
                  ListTile(
                    dense: true,
                    title: Text(
                      s.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      '${nb.name} · 第 ${(nb.reviewed[s.bvid] ?? 0) + 1} 轮',
                    ),
                    onTap: () => openStudy(context, s.video, cid: s.cid),
                    trailing: TextButton(
                      onPressed: () async {
                        await Review.done(nb, s);
                        _refresh();
                      },
                      child: const Text('复习完了'),
                    ),
                  ),
                ListTile(
                  leading: const Icon(Icons.menu_book_outlined),
                  title: Text('错题本（$wrong）'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () async {
                    await Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const WrongBookPage()),
                    );
                    _refresh();
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.all(8),
            child: Text('笔记本', style: Theme.of(context).textTheme.titleMedium),
          ),
          if (nbs.isEmpty)
            Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                '还没有笔记本。在「我的」→ 收藏夹 / 合集旁边点「学」，或在视频列表里勾几个视频点「学习」，就能把它们做成一个笔记本一起学。',
                style: TextStyle(color: cs.onSurfaceVariant),
              ),
            ),
          for (final nb in nbs)
            Card(
              child: ListTile(
                title: Text(nb.name),
                subtitle: Text(
                  '${nb.srcs.length} 个视频${nb.totalSec > 0 ? ' · 共 ${(nb.totalSec / 60).round()} 分钟' : ''} · 学完 ${nb.learned.length} 个',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () async {
                  await Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => NotebookPage(nb)),
                  );
                  _refresh();
                },
                onLongPress: () async {
                  final y = await showDialog<bool>(
                    context: context,
                    builder: (ctx) => AlertDialog(
                      scrollable: true,
                      title: Text('删掉「${nb.name}」？'),
                      content: const Text('只删笔记本和学习进度，视频和下载的文件都不动。'),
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
                  if (y == true) {
                    await Notebooks.remove(nb.id);
                    _refresh();
                  }
                },
              ),
            ),
          // v1.5：拍题、错题诊断、讲题、复习音频、收藏夹整理
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 16, 8, 8),
            child: Text(
              'AI 帮你学',
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          const AiLearnCard(),
        ],
      ),
    );
  }
}

// ----------------------------- 一个笔记本 -----------------------------

class NotebookPage extends StatefulWidget {
  final Notebook nb;

  /// 打开时在哪个标签（0 视频、1 问答、2 指南、3 卡片、4 计划）
  final int tab;
  const NotebookPage(this.nb, {super.key, this.tab = 0});
  @override
  State<NotebookPage> createState() => _NotebookPageState();
}

class _NotebookPageState extends State<NotebookPage> {
  NbData? data;
  String status = '准备中…';
  String? err;
  CancelToken? _cancel;

  Notebook get nb => widget.nb;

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

  Future<void> _load() async {
    final c = _cancel = CancelToken();
    setState(() => err = null);
    try {
      final d = await Nb.load(
        nb,
        cancel: c,
        onStatus: (s) {
          if (mounted) setState(() => status = s);
        },
      );
      if (mounted) setState(() => data = d);
    } catch (e) {
      if (mounted && !c.isCancelled) setState(() => err = errText(e));
    }
  }

  void cite(int v, int sec) {
    if (v < 1 || v > nb.srcs.length) return;
    final s = nb.srcs[v - 1];
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PlayerPage.online(s.video, start: sec, cid: s.cid),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final d = data;
    return DefaultTabController(
      initialIndex: widget.tab,
      length: 5,
      child: Scaffold(
        appBar: AppBar(
          title: Text(nb.name),
          actions: [
            IconButton(
              tooltip: '改名字',
              icon: const Icon(Icons.edit_outlined),
              onPressed: () async {
                final c = TextEditingController(text: nb.name);
                final t = await showDialog<String>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    scrollable: true,
                    title: const Text('笔记本名字'),
                    content: TextField(controller: c, autofocus: true),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(ctx),
                        child: const Text('取消'),
                      ),
                      FilledButton(
                        onPressed: () => Navigator.pop(ctx, c.text.trim()),
                        child: const Text('好'),
                      ),
                    ],
                  ),
                );
                if (t != null && t.isNotEmpty) {
                  nb.name = t;
                  await Notebooks.save(nb);
                  if (context.mounted) setState(() {});
                }
              },
            ),
          ],
          bottom: const TabBar(
            isScrollable: true,
            tabs: [
              Tab(text: '视频'),
              Tab(text: '问答'),
              Tab(text: '指南'),
              Tab(text: '卡片'),
              Tab(text: '计划'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            _SrcList(nb, data: d, onChanged: () => setState(() {})),
            d == null ? _wait() : _NbAsk(d, cite),
            d == null ? _wait() : _NbDocs(d, cite),
            d == null ? _wait() : _Cards(d, cite),
            _PlanTab(nb, onChanged: () => setState(() {})),
          ],
        ),
      ),
    );
  }

  Widget _wait() =>
      err != null ? msgView(err!, retry: _load) : busyView(status);
}

class _SrcList extends StatelessWidget {
  final Notebook nb;
  final NbData? data;
  final VoidCallback onChanged;
  const _SrcList(this.nb, {this.data, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final d = data;
    return ListView(
      padding: padSafe(context, const EdgeInsets.only(bottom: 32)),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
          child: Text(
            d == null
                ? '在读字幕…'
                : '${nb.srcs.length} 个视频，${d.readable} 个有字幕能读。勾上「学完了」就开始按遗忘曲线提醒复习。',
            style: TextStyle(color: cs.onSurfaceVariant),
          ),
        ),
        for (var i = 0; i < nb.srcs.length; i++)
          () {
            final s = nb.srcs[i];
            final learned = nb.learned[s.bvid];
            final next = learned == null
                ? null
                : Review.nextDue(learned, nb.reviewed[s.bvid] ?? 0);
            final noSub = d != null && d.lines[i].isEmpty;
            return CheckboxListTile(
              value: learned != null,
              onChanged: (v) async {
                await Review.setLearned(nb, s, v ?? false);
                onChanged();
              },
              controlAffinity: ListTileControlAffinity.leading,
              title: Text(
                'V${i + 1} ${s.title}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                [
                  if (s.sec > 0) mmss(s.sec),
                  if (noSub) '没字幕',
                  if (learned != null)
                    next == null ? '复习完了' : '下次复习 ${next.month}月${next.day}日',
                ].join(' · '),
              ),
              secondary: IconButton(
                tooltip: '学这个视频',
                icon: const Icon(Icons.school_outlined),
                onPressed: () => openStudy(context, s.video, cid: s.cid),
              ),
            );
          }(),
      ],
    );
  }
}

class _NbAsk extends StatefulWidget {
  final NbData d;
  final void Function(int, int) cite;
  const _NbAsk(this.d, this.cite);
  @override
  State<_NbAsk> createState() => _NbAskState();
}

class _NbAskState extends State<_NbAsk> with AutomaticKeepAliveClientMixin {
  final _in = TextEditingController();
  final _sc = ScrollController();
  List<(String, String)> qa = [];
  String? live, q;
  CancelToken? _cancel;

  static const quick = [
    '这几个视频一起讲了什么？',
    '哪些地方几个视频说得不一样？',
    '最容易考的知识点有哪些？',
    '按什么顺序看最好？',
  ];

  @override
  bool get wantKeepAlive => true;

  /// 以前的问答（读完才让问，免得新问的一条盖掉旧记录）
  late final Future<void> _hist = Nb.qaHistory(widget.d.nb).then((h) {
    if (mounted) setState(() => qa = [...h, ...qa]);
  });

  @override
  void initState() {
    super.initState();
    _hist.ignore();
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
    try {
      await _hist;
    } catch (_) {}
    if (!mounted || text.isEmpty || live != null) return;
    _in.clear();
    final c = _cancel = CancelToken();
    setState(() {
      q = text;
      live = '';
    });
    try {
      final a = await Nb.ask(
        widget.d,
        text,
        qa,
        cancel: c,
        onText: (x) {
          if (mounted) setState(() => live = x);
          _down();
        },
      );
      qa = [...qa, (text, a)];
      unawaited(Nb.saveQa(widget.d.nb, qa));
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

  Widget _bubble(String s, bool me) {
    final cs = Theme.of(context).colorScheme;
    return Align(
      alignment: me ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width * 0.88,
        ),
        decoration: BoxDecoration(
          color: me ? cs.primaryContainer : cs.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(14),
        ),
        child: me ? Text(s) : MdView(s, onCite: widget.cite, fontSize: 14.5),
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
                  child: Text('把这几个视频当成一本书来问。每句回答都标了出自哪个视频哪一分钟，点一下就跳过去。'),
                ),
              for (final (a, b) in qa) ...[_bubble(a, true), _bubble(b, false)],
              if (q != null) _bubble(q!, true),
              if (live != null) _bubble(live!.isEmpty ? '在翻资料…' : live!, false),
              if (qa.isNotEmpty && live == null)
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: () {
                      setState(() => qa = []);
                      Nb.saveQa(widget.d.nb, const []);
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
                    onSubmitted: _ask,
                    textInputAction: TextInputAction.send,
                    decoration: const InputDecoration(
                      hintText: '问这几个视频…',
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

/// 学习指南 / 常见问题 / 比较
class _NbDocs extends StatefulWidget {
  final NbData d;
  final void Function(int, int) cite;
  const _NbDocs(this.d, this.cite);
  @override
  State<_NbDocs> createState() => _NbDocsState();
}

class _NbDocsState extends State<_NbDocs> with AutomaticKeepAliveClientMixin {
  String kind = 'guide';
  final texts = <String, String>{};
  bool busy = false;
  String? err;
  CancelToken? _cancel;

  static const names = {
    'guide': '学习指南',
    'faq': '常见问题',
    'compare': '比较这几个视频',
    'report': '调研报告',
  };

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    if (widget.d.nb.name.startsWith('调研：')) kind = 'report';
    for (final k in names.keys) {
      Nb.cached(k, widget.d.nb).then((t) {
        if (t != null && mounted) setState(() => texts[k] = t);
      });
    }
  }

  @override
  void dispose() {
    _cancel?.cancel();
    super.dispose();
  }

  Future<void> _gen({bool fresh = false}) async {
    if (busy) return;
    final k = kind;
    final c = _cancel = CancelToken();
    setState(() {
      busy = true;
      err = null;
      if (fresh) texts.remove(k);
    });
    try {
      final t = await Nb.make(
        k,
        widget.d,
        fresh: fresh,
        cancel: c,
        onText: (x) {
          if (mounted) setState(() => texts[k] = x);
        },
      );
      if (mounted) setState(() => texts[k] = t);
    } catch (e) {
      if (mounted && !c.isCancelled) setState(() => err = errText(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final t = texts[kind] ?? '';
    return ListView(
      padding: padSafe(context, const EdgeInsets.fromLTRB(12, 8, 12, 32)),
      children: [
        SegmentedButton<String>(
          segments: [
            for (final e in names.entries)
              ButtonSegment(value: e.key, label: Text(e.value)),
          ],
          selected: {kind},
          onSelectionChanged: busy
              ? null
              : (s) => setState(() => kind = s.first),
        ),
        const SizedBox(height: 8),
        if (t.isEmpty && !busy)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                Text(err ?? '把这几个视频串起来整理成一份「${names[kind]}」，出处都能点'),
                const SizedBox(height: 10),
                FilledButton(
                  onPressed: _gen,
                  child: Text(err == null ? '生成' : '再试一次'),
                ),
              ],
            ),
          )
        else ...[
          Wrap(
            spacing: 8,
            children: [
              TextButton.icon(
                onPressed: busy
                    ? () => _cancel?.cancel()
                    : () => _gen(fresh: true),
                icon: Icon(
                  busy ? Icons.stop_circle_outlined : Icons.refresh,
                  size: 18,
                ),
                label: Text(busy ? '停' : '重新生成'),
              ),
              TextButton.icon(
                onPressed: t.isEmpty
                    ? null
                    : () {
                        Clipboard.setData(ClipboardData(text: t));
                        toast(context, '复制好了');
                      },
                icon: const Icon(Icons.copy, size: 18),
                label: const Text('复制'),
              ),
              TextButton.icon(
                onPressed: t.isEmpty || busy
                    ? null
                    : () async {
                        final p = await StudyFiles.saveMd(
                          '${widget.d.nb.name} · ${names[kind]}',
                          _withSources(t),
                        );
                        if (context.mounted)
                          toast(context, p == null ? '没有存储权限，没存上' : '存到了 $p');
                      },
                icon: const Icon(Icons.save_alt, size: 18),
                label: const Text('存成文件'),
              ),
            ],
          ),
          if (err != null)
            Text(
              err!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          MdView(t, onCite: widget.cite),
          if (busy) const LinearProgressIndicator(),
        ],
      ],
    );
  }

  /// 存文件时在后面附上 V 编号对应的视频
  String _withSources(String t) {
    final b = StringBuffer(t)..writeln('\n\n---\n## 视频');
    final s = widget.d.nb.srcs;
    for (var i = 0; i < s.length; i++) {
      b.writeln(
        '- V${i + 1}：${s[i].title}  https://www.bilibili.com/video/${s[i].bvid}',
      );
    }
    return b.toString();
  }
}

/// 记忆卡片：点一下翻面
class _Cards extends StatefulWidget {
  final NbData d;
  final void Function(int, int) cite;
  const _Cards(this.d, this.cite);
  @override
  State<_Cards> createState() => _CardsState();
}

class _CardsState extends State<_Cards> with AutomaticKeepAliveClientMixin {
  String text = '';
  bool busy = false;
  String? err;
  int i = 0;
  bool back = false;
  final known = <int>{};
  CancelToken? _cancel;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    Nb.cached('cards', widget.d.nb).then((t) {
      if (t != null && mounted) setState(() => text = t);
    });
  }

  @override
  void dispose() {
    _cancel?.cancel();
    super.dispose();
  }

  Future<void> _gen({bool fresh = false}) async {
    final c = _cancel = CancelToken();
    setState(() {
      busy = true;
      err = null;
    });
    try {
      final t = await Nb.make('cards', widget.d, fresh: fresh, cancel: c);
      if (mounted) {
        setState(() {
          text = t;
          i = 0;
          back = false;
          known.clear();
        });
      }
    } catch (e) {
      if (mounted && !c.isCancelled) setState(() => err = errText(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final cs = Theme.of(context).colorScheme;
    if (busy) return busyView('在做卡片…');
    final cards = parseCards(text);
    if (cards.isEmpty) {
      return msgView(
        err ?? '把最值得背的 20 个知识点做成卡片，正面问题、背面答案，点一下翻面',
        action: err == null ? '生成' : '再试一次',
        onAction: _gen,
      );
    }
    final left = [
      for (var k = 0; k < cards.length; k++)
        if (!known.contains(k)) k,
    ];
    if (left.isEmpty) {
      return msgView(
        '${cards.length} 张都记住了喵',
        action: '再来一遍',
        onAction: () => setState(known.clear),
      );
    }
    final k = left[i % left.length];
    final c = cards[k];
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(child: Text('还剩 ${left.length} / ${cards.length} 张')),
              TextButton(
                onPressed: () => _gen(fresh: true),
                child: const Text('换一套'),
              ),
            ],
          ),
          Expanded(
            child: GestureDetector(
              onTap: () => setState(() => back = !back),
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 220),
                child: Card(
                  key: ValueKey('$k$back'),
                  color: back ? cs.secondaryContainer : cs.surfaceContainerHigh,
                  child: CenterScroll(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            back ? '答案' : '问题',
                            style: TextStyle(color: cs.onSurfaceVariant),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            back ? c.a : c.q,
                            textAlign: TextAlign.center,
                            style: const TextStyle(fontSize: 20),
                          ),
                          if (back && c.v != null && c.at != null)
                            TextButton(
                              onPressed: () => widget.cite(c.v!, c.at!),
                              child: Text('▶ V${c.v} ${mmss(c.at!)}'),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => setState(() {
                    i++;
                    back = false;
                  }),
                  child: const Text('还没记住'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton(
                  onPressed: () => setState(() {
                    known.add(k);
                    back = false;
                  }),
                  child: const Text('记住了'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 学习计划：每天几分钟 → 哪天学哪几个、哪天复习哪几个（本地算，不花 AI）
class _PlanTab extends StatefulWidget {
  final Notebook nb;
  final VoidCallback onChanged;
  const _PlanTab(this.nb, {required this.onChanged});
  @override
  State<_PlanTab> createState() => _PlanTabState();
}

class _PlanTabState extends State<_PlanTab> {
  Notebook get nb => widget.nb;
  static const mins = [20, 30, 45, 60, 90, 120];

  DateTime get start {
    final p = nb.planStart.split('-').map(int.tryParse).toList();
    if (p.length == 3 && !p.contains(null))
      return DateTime(p[0]!, p[1]!, p[2]!);
    final n = DateTime.now();
    return DateTime(n.year, n.month, n.day);
  }

  Future<void> _set(int m, DateTime s) async {
    nb
      ..planMin = m
      ..planStart = '${s.year}-${s.month}-${s.day}';
    await Notebooks.save(nb);
    setState(() {});
    widget.onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final today = DateTime.now();
    final t0 = DateTime(today.year, today.month, today.day);
    final plan = nb.planMin == 0
        ? const <PlanItem>[]
        : makePlan(nb.srcs, start, nb.planMin, skip: nb.learned.keys.toSet());
    const wk = ['一', '二', '三', '四', '五', '六', '日'];
    return ListView(
      padding: padSafe(context, const EdgeInsets.fromLTRB(12, 8, 12, 32)),
      children: [
        Text('每天能学多久？', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          children: [
            for (final m in mins)
              ChoiceChip(
                label: Text('$m 分钟'),
                selected: nb.planMin == m,
                onSelected: (_) => _set(m, nb.planMin == 0 ? t0 : start),
              ),
          ],
        ),
        if (nb.planMin > 0) ...[
          Row(
            children: [
              Expanded(
                child: Text('从 ${start.month}月${start.day}日 开始；已经学完的不再排'),
              ),
              TextButton(
                onPressed: () async {
                  final d = await showDatePicker(
                    context: context,
                    initialDate: start,
                    firstDate: t0.subtract(const Duration(days: 60)),
                    lastDate: t0.add(const Duration(days: 365)),
                  );
                  if (d != null) await _set(nb.planMin, d);
                },
                child: const Text('改开始日'),
              ),
            ],
          ),
          Text(
            '看视频的时间按 1.5 倍算（记笔记、做题、暂停想一想）。复习按第 1、2、4、7、15 天排。',
            style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
          ),
          if (plan.isEmpty)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text('都学完了喵，只剩按提醒复习'),
            ),
          for (final p in plan)
            Card(
              color: p.day == t0 ? cs.primaryContainer : null,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${p.day.month}月${p.day.day}日 周${wk[p.day.weekday - 1]}${p.day == t0 ? '（今天）' : ''}',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    if (p.learn.isNotEmpty) ...[
                      Text(
                        '新学${p.learnSec > 0 ? '（约 ${(p.learnSec / 60).round()} 分钟视频）' : ''}：',
                      ),
                      for (final s in p.learn)
                        InkWell(
                          onTap: () => openStudy(context, s.video, cid: s.cid),
                          child: Padding(
                            padding: const EdgeInsets.only(left: 8, top: 2),
                            child: Text(
                              '· V${nb.srcs.indexOf(s) + 1} ${s.title}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                    ],
                    if (p.review.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          '复习：${p.review.map((s) => 'V${nb.srcs.indexOf(s) + 1}').join('、')}',
                          style: TextStyle(color: cs.onSurfaceVariant),
                        ),
                      ),
                  ],
                ),
              ),
            ),
        ] else
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              '选一个时间，我按视频长短帮你排好哪天学哪几个、哪天复习。笔记本一共 ${nb.srcs.length} 个视频${nb.totalSec > 0 ? '，约 ${(nb.totalSec / 60).round()} 分钟' : ''}。',
              style: TextStyle(color: cs.onSurfaceVariant),
            ),
          ),
      ],
    );
  }
}

/// 列表里勾了视频点「学习」：一个就直接学，几个做成笔记本
void studyPicked(BuildContext context, List<VideoItem> vs, {String name = ''}) {
  if (vs.isEmpty) return;
  if (vs.length == 1) {
    openStudy(
      context,
      vs.first,
      cid: vs.first.cids.length == 1 ? vs.first.cids.first : 0,
    );
  } else {
    makeNotebook(context, vs, name: name);
  }
}

/// v1.5：「学习」页最上面那张：专注模式、高考打卡、每日单词卡、网课笔记
class StudyHubCard extends StatefulWidget {
  const StudyHubCard({super.key});
  @override
  State<StudyHubCard> createState() => _StudyHubCardState();
}

class _StudyHubCardState extends State<StudyHubCard> {
  Future<void> _go(Widget page) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => page));
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final now = DateTime.now();
    final exam = Gaokao.next(now: now);
    final blocks = Gaokao.blocks;
    final done = Gaokao.doneOn(now);
    final wb = WordBook.I;
    final today = wb.todayNew();
    final graded = wb.gradedToday;
    final f = StudyFocus.I;
    Widget cell(IconData i, String t, String sub, VoidCallback onTap) =>
        Expanded(
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
              child: Column(
                children: [
                  Icon(i, color: cs.primary),
                  const SizedBox(height: 4),
                  Text(t, maxLines: 1, overflow: TextOverflow.ellipsis),
                  Text(
                    sub,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ),
        );
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Row(
          children: [
            cell(
              Icons.center_focus_strong_rounded,
              f.on ? '专注中' : '专注模式',
              f.on ? '今天 ${f.todayMin} 分钟' : '只留网课',
              () async {
                if (f.on) {
                  await stopFocus(context);
                } else {
                  await showFocusStart(context);
                }
                if (mounted) setState(() {});
              },
            ),
            cell(
              Icons.event_available_rounded,
              exam == null ? '高考打卡' : '${Gaokao.daysLeft(exam, now: now)} 天',
              '打卡 ${blocks.where((b) => done.contains(b.id)).length}/${blocks.length}',
              () => _go(const GaokaoPage()),
            ),
            cell(
              Icons.style_rounded,
              '单词卡',
              '${today.where((c) => graded.contains(c.key)).length}/${today.length}',
              () => _go(const WordsPage()),
            ),
            cell(
              Icons.task_alt_rounded,
              '网课笔记',
              '${Lessons.all().length} 节',
              () => _go(const LessonsPage()),
            ),
          ],
        ),
      ),
    );
  }
}
