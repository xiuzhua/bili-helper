// v1.5：AI 学习的 8 个改进的界面（逻辑在 ai_learn.dart）
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import '../ui.dart';
import '../ai.dart';
import '../ai_img.dart';
import '../ai_learn.dart';
import '../ai_study.dart';
import '../api.dart';
import '../lesson.dart';
import '../md_view.dart';
import '../music.dart';
import '../native.dart';
import '../store.dart';
import '../study_focus.dart';
import '../tex.dart';
import '../tex_view.dart';
import '../widgets.dart';
import '../words.dart';
import 'music_page.dart';
import 'player_page.dart';
import 'study_page.dart';
import '../adapt.dart';
import 'study_kit.dart';

void _push(BuildContext c, Widget w) =>
    Navigator.push(c, MaterialPageRoute(builder: (_) => w));

Widget _note(BuildContext c, String s) => Padding(
  padding: const EdgeInsets.only(top: 4),
  child: Text(
    s,
    style: TextStyle(
      fontSize: 12.5,
      color: Theme.of(c).colorScheme.onSurfaceVariant,
    ),
  ),
);

// ============================ 入口：AI 学习工具 ============================

/// 学习页、专注主页上的一组入口
class AiLearnCard extends StatelessWidget {
  final int myMid;
  const AiLearnCard({super.key, this.myMid = 0});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final c = context.tint;
    final items = <(IconData, Color, String, String, Widget)>[
      (
        Icons.photo_camera_outlined,
        c.peach,
        '拍题找视频',
        '拍一道不会的题：AI 讲思路，再找讲这个考点的视频',
        const SnapPage(),
      ),
      (
        Icons.psychology_alt_outlined,
        c.mint,
        '一步步讲题',
        '不直接给答案，一步步带你自己做出来',
        const TutorPage(),
      ),
      (
        Icons.insights_rounded,
        c.lemon,
        '错题考点诊断',
        '错题按高考考点统计，看看最弱的是哪几块',
        const DiagnosisPage(),
      ),
      (
        Icons.record_voice_over_outlined,
        c.lavender,
        '复习音频',
        '把今天的网课笔记读成几分钟的音频，睡前听',
        const ReviewAudioPage(),
      ),
      (
        Icons.auto_fix_high_rounded,
        c.sky,
        '收藏夹整理',
        'AI 按科目分好，把网课挑进「我的网课」',
        FavSortPage(myMid: myMid),
      ),
    ];
    return SoftCard(
      margin: EdgeInsets.zero,
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        children: [
          for (final (i, tint, t, s, page) in items)
            InkWell(
              onTap: () => _push(context, page),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
                child: Row(
                  children: [
                    IconPad(i, tint: tint),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(t, style: const TextStyle(fontSize: 15)),
                          const SizedBox(height: 1),
                          Text(
                            s,
                            style: TextStyle(
                              fontSize: 12.5,
                              height: 1.45,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        ],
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

// ============================ 1. 边看边问 ============================

/// 播放页里的「边看边问」。[frames] 截图用的地址（在线是视频地址，本机是文件路径）
Future<void> showLiveAsk(
  BuildContext context, {
  required String title,
  required double at,
  required Future<List<String>> Function() frames,
  Future<List<SubLine>> Function()? lines,
  void Function(int sec)? jump,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (ctx) {
    final m = MediaQuery.of(ctx);
    final kb = m.viewInsets.bottom;
    // 键盘弹出来后剩多少用多少（留出状态栏和拖动条）；横屏剩得太少就能滚，先露出输入框
    final room = math.max(
      0.0,
      math.min(m.size.height * 0.75, m.size.height - kb - 80),
    );
    return Padding(
      padding: EdgeInsets.only(bottom: kb),
      child: SizedBox(
        height: room,
        child: SingleChildScrollView(
          reverse: true,
          child: SizedBox(
            height: math.max(room, 320.0),
            child: _LiveAsk(
              title: title,
              at: at,
              frames: frames,
              lines: lines,
              jump: jump,
            ),
          ),
        ),
      ),
    );
  },
);

class _LiveAsk extends StatefulWidget {
  final String title;
  final double at;
  final Future<List<String>> Function() frames;
  final Future<List<SubLine>> Function()? lines;
  final void Function(int sec)? jump;
  const _LiveAsk({
    required this.title,
    required this.at,
    required this.frames,
    this.lines,
    this.jump,
  });
  @override
  State<_LiveAsk> createState() => _LiveAskState();
}

class _LiveAskState extends State<_LiveAsk> {
  final _in = TextEditingController();
  final _qa = <(String, String)>[];
  bool _withImg = true;
  String? _img;
  bool _grabbing = false;
  bool _busy = false;
  String _now = '';
  String _err = '';
  List<SubLine>? _lines;
  CancelToken? _cancel;

  @override
  void initState() {
    super.initState();
    _grab();
    widget.lines
        ?.call()
        .then((l) => _lines = l)
        .catchError((_) => _lines = const <SubLine>[]);
  }

  @override
  void dispose() {
    _cancel?.cancel();
    _in.dispose();
    super.dispose();
  }

  Future<void> _grab() async {
    setState(() => _grabbing = true);
    try {
      _img = await FrameGrab.at(await widget.frames(), widget.at);
    } catch (_) {}
    if (mounted) setState(() => _grabbing = false);
  }

  Future<void> _send([String? preset]) async {
    final q = (preset ?? _in.text).trim();
    if (q.isEmpty || _busy) return;
    _in.clear();
    final c = _cancel = CancelToken();
    setState(() {
      _busy = true;
      _now = '';
      _err = '';
    });
    try {
      final a = await LiveAsk.ask(
        title: widget.title,
        at: widget.at,
        question: q,
        lines: _lines ?? const [],
        img: _withImg ? _img : null,
        history: _qa,
        cancel: c,
        onText: (t) {
          if (mounted) setState(() => _now = t);
        },
      );
      _qa.add((q, a));
    } catch (e) {
      _err = errText(e);
      if (_withImg && _img != null && '$e'.contains('4')) {
        _err += '\n这个模型可能看不了图片，可以关掉「带上当前画面」再问，或者换个能看图的模型';
      }
    }
    if (mounted) {
      setState(() {
        _busy = false;
        _now = '';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ready = AiConfig.current.ready;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '边看边问 · 停在 ${clockText(widget.at)}',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              if (_img != null)
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: Image.file(File(_img!), height: 44),
                )
              else if (_grabbing)
                const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
            ],
          ),
        ),
        SwitchListTile(
          dense: true,
          title: const Text('带上当前画面'),
          subtitle: Text(
            _img == null && !_grabbing
                ? '这次没截到画面，只带字幕'
                : '黑板、PPT 上的字也能问；模型要能看图',
          ),
          value: _withImg && _img != null,
          onChanged: _img == null ? null : (b) => setState(() => _withImg = b),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            children: [
              if (!ready) _note(context, AiConfig.notReadyWhy),
              if (_qa.isEmpty && !_busy && ready)
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    for (final s in [
                      '这里讲的是什么？',
                      '把黑板上的公式读一下并解释',
                      '这一步为什么这么做？',
                      '出一道这里的小题考考我',
                    ])
                      ActionChip(label: Text(s), onPressed: () => _send(s)),
                  ],
                ),
              for (final (q, a) in _qa) ...[
                Align(
                  alignment: Alignment.centerRight,
                  child: Container(
                    margin: const EdgeInsets.symmetric(vertical: 6),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: cs.primaryContainer,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(q),
                  ),
                ),
                MdView(a, onTime: widget.jump, fontSize: 14.5),
              ],
              if (_busy)
                _now.isEmpty
                    ? const LinearProgressIndicator()
                    : MdView(_now, fontSize: 14.5),
              if (_err.isNotEmpty)
                Text(_err, style: TextStyle(color: cs.error)),
            ],
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _in,
                    enabled: ready,
                    textInputAction: TextInputAction.send,
                    onSubmitted: (_) => _send(),
                    decoration: const InputDecoration(
                      hintText: '问这里的内容…',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filled(
                  onPressed: _busy || !ready ? null : _send,
                  icon: const Icon(Icons.send_rounded),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

String clockText(double s) {
  final t = s.round();
  String two(int x) => '$x'.padLeft(2, '0');
  return t >= 3600
      ? '${t ~/ 3600}:${two(t % 3600 ~/ 60)}:${two(t % 60)}'
      : '${two(t ~/ 60)}:${two(t % 60)}';
}

// ============================ 2. 读板书和 PPT ============================

class BoardView extends StatefulWidget {
  final StudySrc src;
  final void Function(int sec)? jump;
  const BoardView(this.src, {super.key, this.jump});
  @override
  State<BoardView> createState() => _BoardViewState();
}

class _BoardViewState extends State<BoardView>
    with AutomaticKeepAliveClientMixin {
  List<BoardShot> _shots = const [];
  bool _loading = true;
  bool _busy = false;
  String _status = '';
  String _err = '';
  int _n = 8;
  CancelToken? _cancel;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    BoardReader.cached(widget.src.id).then((l) {
      if (mounted) {
        setState(() {
          _shots = l;
          _loading = false;
        });
      }
    });
  }

  @override
  void dispose() {
    _cancel?.cancel();
    super.dispose();
  }

  Future<void> _run() async {
    final c = _cancel = CancelToken();
    setState(() {
      _busy = true;
      _err = '';
    });
    try {
      final l = await BoardReader.read(
        widget.src,
        n: _n,
        cancel: c,
        onStatus: (s) {
          if (mounted) setState(() => _status = s);
        },
      );
      if (mounted) setState(() => _shots = l);
    } catch (e) {
      if (mounted && !c.isCancelled) setState(() => _err = errText(e));
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (_loading) return busyView('读缓存…');
    final t = Theme.of(context).textTheme;
    return ListView(
      padding: padSafe(context, const EdgeInsets.fromLTRB(16, 12, 16, 32)),
      children: [
        Text('读板书和 PPT', style: t.titleMedium),
        _note(
          context,
          '按章节（没有章节就均匀）截几张清楚的画面，让 AI 把黑板、PPT 上写的读出来。'
          '读完以后写笔记、课后小结会自动带上这些内容。模型要能看图，每张图大约几百到一千多 token。',
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            const Text('截几张：'),
            for (final k in [4, 8, 12])
              ChoiceChip(
                label: Text('$k'),
                selected: _n == k,
                onSelected: _busy ? null : (_) => setState(() => _n = k),
              ),
            FilledButton.tonal(
              onPressed: _busy || !AiConfig.current.ready ? null : _run,
              child: Text(_shots.isEmpty ? '开始读' : '重新读'),
            ),
          ],
        ),
        if (!AiConfig.current.ready) _note(context, AiConfig.notReadyWhy),
        if (_busy) ...[
          const SizedBox(height: 10),
          const LinearProgressIndicator(),
          _note(context, _status),
        ],
        if (_err.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              _err,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        if (_shots.isNotEmpty && !_busy)
          _note(context, '读好了。要让笔记、小结用上它们，去「笔记」或课后小结点「重新生成」。'),
        for (final b in _shots)
          Card(
            margin: const EdgeInsets.only(top: 12),
            clipBehavior: Clip.antiAlias,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (b.path.isNotEmpty && File(b.path).existsSync())
                  InkWell(
                    onTap: widget.jump == null
                        ? null
                        : () => widget.jump!(b.at),
                    child: Image.file(
                      File(b.path),
                      width: double.infinity,
                      fit: BoxFit.cover,
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '[${clockText(b.at.toDouble())}]',
                        style: t.labelMedium,
                      ),
                      const SizedBox(height: 4),
                      SelectableText(b.text.isEmpty ? '（没读出来）' : b.text),
                    ],
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

// ============================ 3. 错题考点诊断 ============================

class DiagnosisPage extends StatefulWidget {
  const DiagnosisPage({super.key});
  @override
  State<DiagnosisPage> createState() => _DiagnosisPageState();
}

class _DiagnosisPageState extends State<DiagnosisPage> {
  late final List<WrongQ> _all = WrongBook.all();
  Map<String, TopicTag> _tags = Diagnosis.tags;
  bool _busy = false;
  String _status = '';
  String _err = '';

  Future<void> _tag() async {
    setState(() {
      _busy = true;
      _err = '';
    });
    try {
      _tags = await Diagnosis.tagAll(
        _all,
        onStatus: (s) {
          if (mounted) setState(() => _status = s);
        },
      );
    } catch (e) {
      _err = errText(e);
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final stats = Diagnosis.stats(_all, _tags);
    final untagged = _all.where((q) => !_tags.containsKey(q.key)).length;
    final t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('错题考点诊断')),
      body: _all.isEmpty
          ? msgView('错题本还是空的。在视频的「学习」或课后小结里做小测，做错的会进错题本，攒几道再来看。')
          : ListView(
              padding: padSafe(
                context,
                const EdgeInsets.fromLTRB(16, 12, 16, 32),
              ),
              children: [
                Text('一共 ${_all.length} 道错题', style: t.titleMedium),
                if (untagged > 0) ...[
                  _note(
                    context,
                    '还有 $untagged 道没标考点。AI 会给每道题标上科目和考点（用便宜的那个模型）。',
                  ),
                  const SizedBox(height: 8),
                  FilledButton.icon(
                    onPressed: _busy || !AiConfig.current.ready ? null : _tag,
                    icon: const Icon(Icons.auto_awesome_outlined),
                    label: const Text('标考点'),
                  ),
                  if (!AiConfig.current.ready)
                    _note(context, AiConfig.notReadyWhy),
                ],
                if (_busy) ...[
                  const SizedBox(height: 8),
                  const LinearProgressIndicator(),
                  _note(context, _status),
                ],
                if (_err.isNotEmpty)
                  Text(
                    _err,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                const SizedBox(height: 12),
                for (final (i, s) in stats.indexed)
                  Card(
                    color: i < 3 && s.topic != '未分类'
                        ? Theme.of(
                            context,
                          ).colorScheme.errorContainer.withValues(alpha: 0.35)
                        : null,
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${s.subject} · ${s.topic}',
                            style: t.titleSmall,
                          ),
                          _note(
                            context,
                            '${s.qs.length} 道题，一共错了 ${s.qs.fold(0, (a, q) => a + q.wrong)} 次'
                            '${i < 3 && s.topic != '未分类' ? ' · 最弱的几块之一' : ''}',
                          ),
                          if (s.topic != '未分类')
                            Wrap(
                              spacing: 8,
                              children: [
                                TextButton.icon(
                                  icon: const Icon(
                                    Icons.search_rounded,
                                    size: 18,
                                  ),
                                  label: const Text('找讲解视频'),
                                  onPressed: () => _push(
                                    context,
                                    VideoSearchPage(
                                      keyword: Diagnosis.searchWord(s),
                                    ),
                                  ),
                                ),
                                TextButton.icon(
                                  icon: const Icon(
                                    Icons.psychology_alt_outlined,
                                    size: 18,
                                  ),
                                  label: const Text('一步步讲'),
                                  onPressed: () => _push(
                                    context,
                                    TutorPage(
                                      seed: Tutor.fromWrong(s.qs.first),
                                    ),
                                  ),
                                ),
                              ],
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

/// 用一个词搜 B站 视频，点开就是在线预览（长按菜单里能学习 / 下载）
class VideoSearchPage extends StatefulWidget {
  final String keyword;
  const VideoSearchPage({super.key, required this.keyword});
  @override
  State<VideoSearchPage> createState() => _VideoSearchPageState();
}

class _VideoSearchPageState extends State<VideoSearchPage> {
  List<VideoItem>? _l;
  String _err = '';

  @override
  void initState() {
    super.initState();
    BiliApi.I
        .search(widget.keyword, 1)
        .then((l) {
          if (mounted) setState(() => _l = l);
        })
        .catchError((Object e) {
          if (mounted) setState(() => _err = errText(e));
        });
  }

  @override
  Widget build(BuildContext context) {
    final l = _l;
    return Scaffold(
      appBar: AppBar(title: Text(widget.keyword)),
      body: _err.isNotEmpty
          ? msgView(_err)
          : l == null
          ? busyView('在搜…')
          : l.isEmpty
          ? msgView('没搜到')
          : ListView(
              children: [
                for (final v in l)
                  VideoTile(
                    v,
                    selected: false,
                    showUp: true,
                    onTap: () => _push(context, PlayerPage.online(v)),
                    onLongPress: () => openStudy(context, v),
                  ),
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: _note(context, '点一下在线看，长按用这个视频学习（章节、笔记、小测）。'),
                ),
              ],
            ),
    );
  }
}

// ============================ 4. 一步步讲题 ============================

class TutorPage extends StatefulWidget {
  /// 第一句话（比如错题的题目）
  final String seed;

  /// 题目照片
  final String? img;

  /// 参考资料（比如视频字幕）
  final String context;
  const TutorPage({super.key, this.seed = '', this.img, this.context = ''});
  @override
  State<TutorPage> createState() => _TutorPageState();
}

class _TutorPageState extends State<TutorPage> {
  final _in = TextEditingController();
  final _sc = ScrollController();
  final _msgs = <AiMsg>[];
  bool _busy = false;
  String _now = '';
  String _err = '';
  CancelToken? _cancel;

  @override
  void initState() {
    super.initState();
    if (widget.seed.isNotEmpty || widget.img != null) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _send(
          widget.seed.isEmpty ? '这道题我不会，带我一步步做' : widget.seed,
          img: widget.img,
        ),
      );
    }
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

  Future<void> _send(String text, {String? img}) async {
    final q = text.trim();
    if (q.isEmpty || _busy) return;
    _in.clear();
    final c = _cancel = CancelToken();
    setState(() {
      _msgs.add(AiMsg('user', q, imgs: img == null ? const [] : [img]));
      _busy = true;
      _now = '';
      _err = '';
    });
    _down();
    try {
      final a = await Tutor.reply(
        _msgs,
        context: widget.context,
        cancel: c,
        onText: (t) {
          if (mounted) setState(() => _now = t);
          _down();
        },
      );
      _msgs.add(AiMsg('assistant', a));
    } catch (e) {
      _err = errText(e);
      _msgs.removeLast();
    }
    if (mounted) {
      setState(() {
        _busy = false;
        _now = '';
      });
    }
    _down();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ready = AiConfig.current.ready;
    return Scaffold(
      appBar: AppBar(title: const Text('一步步讲题')),
      body: Column(
        children: [
          Expanded(
            child: ListView(
              controller: _sc,
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              children: [
                if (_msgs.isEmpty)
                  _note(
                    context,
                    ready
                        ? '把题目打进来（或者从「拍题找视频」「错题本」点「一步步讲」进来）。我不会直接给答案，'
                              '会一步步问你，卡住了就说「不会」，实在想看答案就说「直接告诉我答案」。'
                        : AiConfig.notReadyWhy,
                  ),
                for (final m in _msgs)
                  m.role == 'user'
                      ? Align(
                          alignment: Alignment.centerRight,
                          child: Container(
                            margin: const EdgeInsets.symmetric(vertical: 6),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            constraints: const BoxConstraints(maxWidth: 520),
                            decoration: BoxDecoration(
                              color: cs.primaryContainer,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                for (final p in m.imgs)
                                  if (File(p).existsSync())
                                    Padding(
                                      padding: const EdgeInsets.only(bottom: 6),
                                      child: Image.file(File(p), height: 140),
                                    ),
                                TexText(m.text),
                              ],
                            ),
                          ),
                        )
                      : Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: MdView(m.text, fontSize: 14.5),
                        ),
                if (_busy)
                  _now.isEmpty
                      ? const LinearProgressIndicator()
                      : MdView(_now, fontSize: 14.5),
                if (_err.isNotEmpty)
                  Text(_err, style: TextStyle(color: cs.error)),
              ],
            ),
          ),
          if (_msgs.isNotEmpty && !_busy)
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                children: [
                  for (final s in [
                    '不会，给个提示',
                    '我算出来了，帮我看看',
                    '直接告诉我答案',
                    '再出一道同类题',
                  ])
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ActionChip(
                        label: Text(s),
                        onPressed: () => _send(s),
                      ),
                    ),
                ],
              ),
            ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 8),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _in,
                      enabled: ready,
                      minLines: 1,
                      maxLines: 4,
                      decoration: const InputDecoration(
                        hintText: '写下你的想法或答案…',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    onPressed: _busy || !ready ? null : () => _send(_in.text),
                    icon: const Icon(Icons.send_rounded),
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

// ============================ 5. 英文字幕点词 ============================

/// 播放页下面的字幕：跟着进度走，英文的词可以点
class SubtitlePanel extends StatelessWidget {
  final List<SubLine> lines;
  final double pos;
  final String source;
  final void Function(double sec) seek;
  const SubtitlePanel({
    super.key,
    required this.lines,
    required this.pos,
    required this.seek,
    this.source = '',
  });

  int get _cur {
    for (var i = lines.length - 1; i >= 0; i--) {
      if (lines[i].from <= pos + 0.2) return i;
    }
    return 0;
  }

  @override
  Widget build(BuildContext context) {
    if (lines.isEmpty) return const SizedBox.shrink();
    final cur = _cur;
    final cs = Theme.of(context).colorScheme;
    final en = WordTap.isEnglish(lines);
    final from = (cur - 1).clamp(0, lines.length - 1);
    final to = (cur + 3).clamp(0, lines.length);
    return Card(
      margin: const EdgeInsets.fromLTRB(12, 4, 12, 4),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              en ? '字幕 · 点英文单词查意思、听读音、加单词卡' : '字幕$source',
              style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
            ),
            for (var i = from; i < to; i++)
              InkWell(
                onTap: () => seek(lines[i].from),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: _line(context, lines[i], i == cur, en),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _line(BuildContext context, SubLine l, bool cur, bool en) {
    final cs = Theme.of(context).colorScheme;
    final style = TextStyle(
      fontSize: cur ? 16 : 14,
      fontWeight: cur ? FontWeight.w600 : FontWeight.normal,
      color: cur ? cs.onSurface : cs.onSurfaceVariant,
      height: 1.5,
    );
    if (!en) return Text(l.text, style: style);
    return Wrap(
      children: [
        for (final (t, word) in WordTap.tokens(l.text))
          word
              ? GestureDetector(
                  onTap: () => showWordSheet(context, t, l.text),
                  child: Text(
                    t,
                    style: style.copyWith(
                      decoration: TextDecoration.underline,
                      decorationStyle: TextDecorationStyle.dotted,
                      decorationColor: cs.primary,
                    ),
                  ),
                )
              : Text(t, style: style),
      ],
    );
  }
}

Future<void> showWordSheet(
  BuildContext context,
  String word,
  String sentence, {
  String src = '',
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (_) => _WordSheet(word: word, sentence: sentence, src: src),
);

class _WordSheet extends StatefulWidget {
  final String word;
  final String sentence;
  final String src;
  const _WordSheet({required this.word, required this.sentence, this.src = ''});
  @override
  State<_WordSheet> createState() => _WordSheetState();
}

class _WordSheetState extends State<_WordSheet> {
  late final WordCard? _local = WordTap.local(widget.word);
  (String, String, String)? _ai;
  bool _busy = false;
  String _err = '';
  bool _added = false;

  @override
  void initState() {
    super.initState();
    if (_local == null && AiConfig.current.ready) _ask();
  }

  Future<void> _ask() async {
    setState(() {
      _busy = true;
      _err = '';
    });
    try {
      _ai = await WordTap.lookup(widget.word, widget.sentence);
    } catch (e) {
      _err = errText(e);
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _add() async {
    final ai = _ai;
    final w = ai?.$1 ?? _local?.w ?? widget.word.toLowerCase();
    final m = ai != null ? ai.$3 : (_local?.m ?? '');
    if (m.isEmpty) return;
    final n = await WordBook.I.add([
      WordCard(
        w,
        m,
        ex: widget.sentence,
        src: widget.src.isEmpty ? 'video' : widget.src,
      ),
    ]);
    if (mounted) {
      setState(() => _added = true);
      toast(context, n > 0 ? '加进单词卡了，会排进复习' : '单词卡里已经有这个词了');
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final ai = _ai;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: SheetScroll(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      ai?.$1 ?? _local?.w ?? widget.word,
                      style: t.headlineSmall,
                    ),
                  ),
                  IconButton(
                    tooltip: '听读音',
                    icon: const Icon(Icons.volume_up_rounded),
                    onPressed: () async {
                      final err = await WordVoice.say(ai?.$1 ?? widget.word);
                      if (err != null && context.mounted) toast(context, err);
                    },
                  ),
                ],
              ),
              if (ai != null && ai.$2.isNotEmpty)
                Text(ai.$2, style: t.bodyMedium),
              const SizedBox(height: 6),
              if (_local != null) Text(_local.m, style: t.bodyLarge),
              if (ai != null) ...[
                if (_local != null) _note(context, '在这句里：'),
                Text(ai.$3, style: t.bodyLarge),
              ],
              if (_busy)
                const Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: LinearProgressIndicator(),
                ),
              if (_err.isNotEmpty)
                Text(
                  _err,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              if (_local == null && !AiConfig.current.ready)
                _note(context, '自带词表里没有这个词。设好 AI 以后能查任何词在这句里的意思。'),
              const SizedBox(height: 8),
              Text('“${widget.sentence}”', style: t.bodySmall),
              const SizedBox(height: 12),
              Row(
                children: [
                  if (_local != null && ai == null && AiConfig.current.ready)
                    TextButton(
                      onPressed: _busy ? null : _ask,
                      child: const Text('看这句里的意思'),
                    ),
                  const Spacer(),
                  FilledButton.icon(
                    onPressed: _added || (ai == null && _local == null)
                        ? null
                        : _add,
                    icon: const Icon(Icons.style_outlined),
                    label: Text(_added ? '已加进单词卡' : '加进单词卡'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ============================ 6. 拍题找视频 ============================

class SnapPage extends StatefulWidget {
  const SnapPage({super.key});
  @override
  State<SnapPage> createState() => _SnapPageState();
}

class _SnapPageState extends State<SnapPage> {
  String? _img;
  SnapResult? _r;
  List<VideoItem> _vids = const [];
  bool _busy = false;
  String _status = '';
  String _err = '';
  bool _saved = false;

  /// 认出来的是题目才能存
  bool get _canSave {
    final r = _r;
    return r != null && r.question.isNotEmpty && !r.topic.contains('不是题目');
  }

  /// v1.7.3：存进错题本，顺便选一下为什么错；考点 AI 已经认出来了，一起记下
  Future<void> _save() async {
    final r = _r!;
    final why = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const ListTile(title: Text('这题为什么错？')),
              for (final x in WrongBook.whys)
                ListTile(title: Text(x), onTap: () => Navigator.pop(ctx, x)),
              ListTile(
                title: const Text('先不标，直接存'),
                onTap: () => Navigator.pop(ctx, ''),
              ),
            ],
          ),
        ),
      ),
    );
    if (why == null) return;
    final fresh = await WrongBook.add(
      QuizQ.open(r.question, r.idea),
      title: '拍题 · ${r.topic}',
      why: why,
      img: _img ?? '',
    );
    await Diagnosis.put('|${r.question}', r.subject, r.topic);
    if (!mounted) return;
    setState(() => _saved = true);
    toast(context, fresh ? '存进错题本了，明天推给你复习' : '本子里已经有这题，又记了一次');
  }

  Future<void> _pick() async {
    final files = await FilePicker.pickFiles(
      type: FileType.image,
      dialogTitle: '选一张题目照片',
    );
    if (files.isEmpty) return;
    try {
      final out = await compute(
        AiImages.shrink,
        await files.first.xFile.readAsBytes(),
      );
      if (out == null) throw StateError('这张图打不开');
      final d = Directory(
        '${(await getApplicationSupportDirectory()).path}/ai_img',
      );
      await d.create(recursive: true);
      final p = '${d.path}/snap_${DateTime.now().microsecondsSinceEpoch}.jpg';
      await File(p).writeAsBytes(out);
      setState(() {
        _img = p;
        _r = null;
        _saved = false;
        _vids = const [];
      });
      await _solve();
    } catch (e) {
      setState(() => _err = errText(e));
    }
  }

  Future<void> _solve() async {
    final img = _img;
    if (img == null) return;
    setState(() {
      _busy = true;
      _err = '';
      _status = 'AI 在看题…';
    });
    try {
      final r = await Snap.solve(img);
      setState(() {
        _r = r;
        _status = '在找讲解视频…';
      });
      try {
        _vids = (await BiliApi.I.search(r.keywords.first, 1)).take(8).toList();
      } catch (_) {}
    } catch (e) {
      _err = errText(e);
      if ('$e'.contains('40')) _err += '\n可能是这个模型看不了图片，换个能看图的模型再试';
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final r = _r;
    final t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('拍题找视频')),
      body: ListView(
        padding: padSafe(context, const EdgeInsets.fromLTRB(16, 12, 16, 32)),
        children: [
          _note(
            context,
            '选一张题目照片（可以先用相机拍好，题目拍清楚、拍正）。AI 认出考点、讲思路，再去 B站 找讲这个考点的视频。模型要能看图。',
          ),
          const SizedBox(height: 10),
          FilledButton.icon(
            onPressed: _busy || !AiConfig.current.ready ? null : _pick,
            icon: const Icon(Icons.add_photo_alternate_outlined),
            label: Text(_img == null ? '选题目照片' : '换一张'),
          ),
          if (!AiConfig.current.ready) _note(context, AiConfig.notReadyWhy),
          if (_img != null) ...[
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Image.file(File(_img!), height: 200, fit: BoxFit.contain),
            ),
          ],
          if (_busy) ...[
            const SizedBox(height: 12),
            const LinearProgressIndicator(),
            _note(context, _status),
          ],
          if (_err.isNotEmpty)
            Text(
              _err,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          if (r != null) ...[
            const SizedBox(height: 16),
            Text(
              '${r.subject.isEmpty ? '' : '${r.subject} · '}${r.topic}',
              style: t.titleMedium,
            ),
            if (r.question.isNotEmpty) ...[
              const SizedBox(height: 6),
              // 有公式的排出来看，没有的可以长按选字
              hasTex(r.question)
                  ? TexText(r.question, style: t.bodySmall)
                  : SelectableText(r.question, style: t.bodySmall),
            ],
            const SizedBox(height: 8),
            MdView(r.idea, fontSize: 14.5),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                FilledButton.tonalIcon(
                  icon: const Icon(Icons.psychology_alt_outlined),
                  label: const Text('一步步讲'),
                  onPressed: () => _push(
                    context,
                    TutorPage(img: _img, seed: '这道题我不会，带我一步步做（题目在图里）'),
                  ),
                ),
                if (_canSave)
                  FilledButton.tonalIcon(
                    key: const ValueKey('snapSave'),
                    icon: Icon(
                      _saved
                          ? Icons.check_rounded
                          : Icons.bookmark_add_outlined,
                    ),
                    label: Text(_saved ? '已在错题本' : '存进错题本'),
                    onPressed: _saved ? null : _save,
                  ),
                for (final k in r.keywords)
                  ActionChip(
                    avatar: const Icon(Icons.search_rounded, size: 16),
                    label: Text(k),
                    onPressed: () =>
                        _push(context, VideoSearchPage(keyword: k)),
                  ),
              ],
            ),
            if (_vids.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text('讲这个考点的视频', style: t.titleSmall),
              for (final v in _vids)
                VideoTile(
                  v,
                  selected: false,
                  showUp: true,
                  onTap: () => _push(context, PlayerPage.online(v)),
                  onLongPress: () => openStudy(context, v),
                ),
            ],
          ],
        ],
      ),
    );
  }
}

// ============================ 7. 复习音频 ============================

class ReviewAudioPage extends StatefulWidget {
  /// v1.7：从某一节课点进来，只勾这一节
  final LessonRec? only;
  const ReviewAudioPage({super.key, this.only});
  @override
  State<ReviewAudioPage> createState() => _ReviewAudioPageState();
}

class _ReviewAudioPageState extends State<ReviewAudioPage> {
  late final List<(String, List<LessonRec>)> _days = Lessons.byDay(
    Lessons.all(),
  );
  final _pick = <String>{};
  bool _busy = false;
  String _status = '';
  String _err = '';
  String? _out;
  String _outList = '';
  CancelToken? _cancel;

  /// 放进哪个歌单（空 = 「睡前复习」，没有就新建）
  String _pl = Store.I.str('reviewPlaylist', '');
  bool _mix = Store.I.flag('reviewMix', false);
  (bool, bool)? _sys;

  @override
  void initState() {
    super.initState();
    final o = widget.only;
    if (o != null) {
      _pick.add('${o.bvid}_${o.cid}');
    } else if (_days.isNotEmpty) {
      for (final r in _days.first.$2) {
        _pick.add('${r.bvid}_${r.cid}');
      }
    }
    Native.ttsStatus().then((v) {
      if (mounted) setState(() => _sys = v);
    });
  }

  @override
  void dispose() {
    _cancel?.cancel();
    super.dispose();
  }

  List<LessonRec> get _recs {
    final all = [
      for (final (_, l) in _days) ...l,
      if (widget.only case final o?) o,
    ];
    final seen = <String>{};
    return [
      for (final r in all)
        if (_pick.contains('${r.bvid}_${r.cid}') &&
            seen.add('${r.bvid}_${r.cid}'))
          r,
    ];
  }

  Future<void> _make() async {
    final recs = _recs;
    if (recs.isEmpty) return;
    final c = _cancel = CancelToken();
    setState(() {
      _busy = true;
      _err = '';
      _out = null;
    });
    try {
      final p = await ReviewAudio.make(
        recs,
        cancel: c,
        onStatus: (s) {
          if (mounted) setState(() => _status = s);
        },
      );
      final song = Song(
        path: p,
        title: p.split(RegExp(r'[/\\]')).last.replaceAll('.mp3', ''),
        artist: Music.reviewArtist,
        ts: DateTime.now().millisecondsSinceEpoch,
      );
      final pls = Music.I.playlists;
      final pl =
          pls.where((x) => x.id == _pl).firstOrNull ??
          pls.where((x) => x.name == '睡前复习').firstOrNull ??
          await Music.I.createPlaylist('睡前复习', desc: '复习音频');
      await Music.I.addReview(pl.id, song, mix: _mix);
      if (mounted) {
        setState(() {
          _out = p;
          _outList = pl.name;
        });
      }
    } catch (e) {
      if (mounted && !c.isCancelled) setState(() => _err = errText(e));
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final sysTts = ReviewAudio.useSystem;
    final sysOk = _sys?.$1 ?? false;
    final ready =
        AiConfig.current.ready && (sysTts ? sysOk : Tts.model.isNotEmpty);
    final pls = Music.I.playlists;
    final only = widget.only;
    return Scaffold(
      appBar: AppBar(title: const Text('复习音频')),
      body: ListView(
        padding: padSafe(context, const EdgeInsets.fromLTRB(16, 12, 16, 32)),
        children: [
          _note(
            context,
            '把勾上的网课（用它们的课后小结，还有做错过的题）写成 3～6 分钟的口播复习稿，读成 MP3 放进歌单，'
            '走路、吃饭、睡前都能听。没出过小结的课会先自动出一份。',
          ),
          if (!AiConfig.current.ready) _note(context, AiConfig.notReadyWhy),
          // ---- 用谁来读 ----
          Text('用谁来读', style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 4),
          Wrap(
            spacing: 8,
            children: [
              for (final (k, t) in const [
                ('auto', '自动'),
                ('system', '手机自带朗读'),
                ('ai', 'AI 语音'),
              ])
                ChoiceChip(
                  label: Text(t),
                  selected: ReviewAudio.engine == k,
                  onSelected: _busy
                      ? null
                      : (_) async {
                          await ReviewAudio.setEngine(k);
                          setState(() {});
                        },
                ),
            ],
          ),
          _note(
            context,
            sysTts
                ? (_sys == null
                      ? '在看手机有没有朗读引擎…'
                      : !sysOk
                      ? '这台手机没找到能用的朗读引擎。可以在系统设置「文字转语音」里装一个，或者换成 AI 语音。'
                      : _sys!.$2
                      ? '用手机自带的朗读：不花钱，声音没 AI 的自然。'
                      : '手机自带的朗读引擎好像不带中文，读出来可能不对。可以在系统设置「文字转语音」里换引擎。')
                : Tts.model.isEmpty
                ? '还没设语音合成模型：在 AI 设置里填「语音合成模型」（比如 tts-1）。你的 AI 服务要支持 /audio/speech。'
                : '用你 AI 服务的语音合成（${Tts.model}），声音更自然，会花一点额度。',
          ),
          if (sysTts && sysOk)
            Row(
              children: [
                const Text('语速'),
                Expanded(
                  child: Slider(
                    value: ReviewAudio.sysRate,
                    min: 0.6,
                    max: 1.6,
                    divisions: 10,
                    label: '${ReviewAudio.sysRate.toStringAsFixed(1)} 倍',
                    onChanged: _busy
                        ? null
                        : (v) async {
                            await Store.I.setInteger(
                              'reviewTtsRate',
                              (v * 100).round(),
                            );
                            setState(() {});
                          },
                  ),
                ),
                Text('${ReviewAudio.sysRate.toStringAsFixed(1)} 倍'),
              ],
            ),
          const SizedBox(height: 8),
          // ---- 放进哪个歌单 ----
          Text('放进歌单', style: Theme.of(context).textTheme.titleSmall),
          DropdownButton<String>(
            isExpanded: true,
            value: pls.any((p) => p.id == _pl) ? _pl : '',
            items: [
              const DropdownMenuItem(value: '', child: Text('睡前复习（没有就新建）')),
              for (final p in pls)
                if (p.name != '睡前复习' || p.id == _pl)
                  DropdownMenuItem(value: p.id, child: Text(p.name)),
            ],
            onChanged: _busy
                ? null
                : (v) async {
                    setState(() => _pl = v ?? '');
                    await Store.I.setStr('reviewPlaylist', _pl);
                  },
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _mix,
            title: const Text('穿插在歌中间'),
            subtitle: const Text('每 3 首歌放一段复习（歌单会改成「自己排的顺序」）；关掉就加在最后'),
            onChanged: _busy
                ? null
                : (v) async {
                    setState(() => _mix = v);
                    await Store.I.setFlag('reviewMix', v);
                  },
          ),
          const Divider(),
          if (only != null &&
              !_days.any((d) => d.$2.any((r) => r.bvid == only.bvid)))
            CheckboxListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              value: _pick.contains('${only.bvid}_${only.cid}'),
              title: Text(
                only.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              onChanged: null,
            ),
          if (_days.isEmpty && only == null)
            _note(context, '还没有网课笔记。看完一节网课做个课后小结再来。'),
          for (final (day, l) in _days.take(7)) ...[
            Padding(
              padding: const EdgeInsets.only(top: 10, bottom: 2),
              child: Text(day, style: Theme.of(context).textTheme.titleSmall),
            ),
            for (final r in l)
              CheckboxListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                value: _pick.contains('${r.bvid}_${r.cid}'),
                title: Text(
                  r.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                onChanged: _busy
                    ? null
                    : (b) => setState(
                        () => b == true
                            ? _pick.add('${r.bvid}_${r.cid}')
                            : _pick.remove('${r.bvid}_${r.cid}'),
                      ),
              ),
          ],
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _busy || !ready || _pick.isEmpty ? null : _make,
            icon: const Icon(Icons.record_voice_over_outlined),
            label: Text('做复习音频（${_pick.length} 节课）'),
          ),
          if (_busy) ...[
            const SizedBox(height: 10),
            const LinearProgressIndicator(),
            _note(context, _status),
            TextButton(
              onPressed: () => _cancel?.cancel(),
              child: const Text('不做了'),
            ),
          ],
          if (_err.isNotEmpty) Text(_err, style: TextStyle(color: cs.error)),
          if (_out != null) ...[
            const SizedBox(height: 12),
            Text(
              '做好了，放进了「$_outList」歌单${_mix ? '，穿插在歌中间' : ''}',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              children: [
                FilledButton.tonal(
                  onPressed: () => openMusic(context),
                  child: const Text('去听歌区'),
                ),
                OutlinedButton(
                  onPressed: () => Native.open(_out!),
                  child: const Text('用别的 App 打开'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

// ============================ 8. 收藏夹整理 ============================

class FavSortPage extends StatefulWidget {
  final int myMid;
  const FavSortPage({super.key, required this.myMid});
  @override
  State<FavSortPage> createState() => _FavSortPageState();
}

class _FavSortPageState extends State<FavSortPage> {
  List<FavFolder>? _folders;
  FavFolder? _folder;
  Map<String, List<SortedVid>> _groups = const {};
  final _pick = <String>{};
  bool _busy = false;
  String _status = '';
  String _err = '';
  CancelToken? _cancel;

  late int _mid = widget.myMid;

  @override
  void initState() {
    super.initState();
    _loadFolders();
  }

  Future<void> _loadFolders() async {
    try {
      if (_mid <= 0) {
        final n = await BiliApi.I.nav();
        _mid = n.isLogin ? n.mid : 0;
      }
      if (_mid <= 0) {
        if (mounted) setState(() => _err = '先登录 B站 才能读收藏夹');
        return;
      }
      final l = await BiliApi.I.favFolders(_mid);
      if (mounted) setState(() => _folders = l);
    } catch (e) {
      if (mounted) setState(() => _err = errText(e));
    }
  }

  @override
  void dispose() {
    _cancel?.cancel();
    super.dispose();
  }

  Future<void> _sort(FavFolder f) async {
    final c = _cancel = CancelToken();
    setState(() {
      _folder = f;
      _busy = true;
      _err = '';
      _groups = const {};
      _pick.clear();
    });
    try {
      final vs = <VideoItem>[];
      for (var pn = 1; pn <= 15 && !c.isCancelled; pn++) {
        setState(() => _status = '读收藏夹… ${vs.length} 个');
        final (l, more) = await BiliApi.I.favMedias(f.id, pn);
        vs.addAll(l);
        if (!more) break;
        await Future.delayed(const Duration(milliseconds: 400));
      }
      final sorted = await FavSort.sort(
        vs,
        cancel: c,
        onStatus: (s) {
          if (mounted) setState(() => _status = s);
        },
      );
      _groups = FavSort.group(sorted);
      for (final s in sorted) {
        if (s.course) _pick.add(s.v.bvid);
      }
    } catch (e) {
      if (!c.isCancelled) _err = errText(e);
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _save() async {
    final add = <String, List<VideoItem>>{
      for (final e in _groups.entries)
        e.key: [
          for (final s in e.value)
            if (_pick.contains(s.v.bvid)) s.v,
        ],
    }..removeWhere((_, l) => l.isEmpty);
    final n = await StudyFocus.I.addCourseVids(add);
    if (mounted) toast(context, n > 0 ? '放进「我的网课」了：$n 个视频' : '这些都已经在「我的网课」里了');
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final fs = _folders;
    return Scaffold(
      appBar: AppBar(title: const Text('收藏夹整理')),
      body: ListView(
        padding: padSafe(context, const EdgeInsets.fromLTRB(16, 12, 16, 32)),
        children: [
          _note(
            context,
            'AI 读收藏夹里的视频标题，按科目分好，挑出网课。勾上的放进专注主页的「我的网课」（只存在本机，不改你 B站 的收藏夹）。',
          ),
          if (!AiConfig.current.ready) _note(context, AiConfig.notReadyWhy),
          const SizedBox(height: 8),
          if (fs == null && _err.isEmpty) const LinearProgressIndicator(),
          if (fs != null)
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final f in fs)
                  ChoiceChip(
                    label: Text('${f.title}（${f.count}）'),
                    selected: _folder?.id == f.id,
                    onSelected: _busy || !AiConfig.current.ready
                        ? null
                        : (_) => _sort(f),
                  ),
              ],
            ),
          if (_busy) ...[
            const SizedBox(height: 10),
            const LinearProgressIndicator(),
            _note(context, _status),
          ],
          if (_err.isNotEmpty)
            Text(
              _err,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          for (final e in _groups.entries) ...[
            Padding(
              padding: const EdgeInsets.only(top: 14, bottom: 2),
              child: Text('${e.key}（${e.value.length}）', style: t.titleSmall),
            ),
            for (final s in e.value)
              CheckboxListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                value: _pick.contains(s.v.bvid),
                title: Text(
                  s.v.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text('${s.v.upName}${s.course ? ' · 网课' : ''}'),
                onChanged: (b) => setState(
                  () =>
                      b == true ? _pick.add(s.v.bvid) : _pick.remove(s.v.bvid),
                ),
              ),
          ],
          if (_groups.isNotEmpty) ...[
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: _pick.isEmpty ? null : _save,
              icon: const Icon(Icons.playlist_add_check_rounded),
              label: Text('放进「我的网课」（${_pick.length}）'),
            ),
          ],
        ],
      ),
    );
  }
}

/// 「我的网课」里整理出来的视频（按科目）
class CourseVidsPage extends StatelessWidget {
  const CourseVidsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('整理出的网课')),
      body: ListenableBuilder(
        listenable: StudyFocus.I,
        builder: (context, _) {
          final m = StudyFocus.I.courseVids;
          if (m.isEmpty) return msgView('还没有。用「收藏夹整理」挑一些网课进来。');
          return ListView(
            children: [
              for (final e in m.entries) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
                  child: Text(
                    '${e.key}（${e.value.length}）',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                for (final v in e.value)
                  Dismissible(
                    key: ValueKey(v.bvid),
                    direction: DismissDirection.endToStart,
                    onDismissed: (_) => StudyFocus.I.removeCourseVid(v.bvid),
                    background: Container(
                      alignment: Alignment.centerRight,
                      padding: const EdgeInsets.only(right: 20),
                      child: const Icon(Icons.delete_outline),
                    ),
                    child: VideoTile(
                      v,
                      selected: false,
                      showUp: true,
                      onTap: () => _push(context, PlayerPage.online(v)),
                      onLongPress: () => openStudy(context, v),
                    ),
                  ),
              ],
              Padding(
                padding: const EdgeInsets.all(16),
                child: _note(context, '点一下在线看，长按用这个视频学习，往左滑从这里拿掉。'),
              ),
            ],
          );
        },
      ),
    );
  }
}
