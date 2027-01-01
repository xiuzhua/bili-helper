// v1.4-C4：聪明助手的界面。AI 工具箱、深度调研、搜我下过的、关注更新摘要。
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';

import 'talk_page.dart';
import '../api.dart';
import '../ai.dart';
import '../ai_assist.dart';
import '../md_view.dart';
import '../media.dart';
import '../music.dart';
import '../native.dart';
import '../store.dart';
import '../talk_host.dart';
import '../widgets.dart';
import 'ai_usage_page.dart';
import 'audio_page.dart';
import 'music_page.dart';
import 'notebook_page.dart';
import 'player_page.dart';
import 'study_page.dart' show errText, msgView;
import '../adapt.dart';
import '../ui.dart';

void _push(BuildContext context, Widget page) =>
    Navigator.push(context, MaterialPageRoute(builder: (_) => page));

void openAssist(BuildContext context) => _push(context, const AssistHubPage());

/// AI 工具箱：所有 AI 功能的入口
class AssistHubPage extends StatelessWidget {
  const AssistHubPage({super.key});

  @override
  Widget build(BuildContext context) {
    final ready = AiConfig.current.ready;
    final z = context.mz;
    Widget tile(IconData i, Hue h, String t, String sub, Widget page) => MzRow(
      icon: i,
      hue: h,
      title: t,
      sub: sub,
      onTap: () => _push(context, page),
    );
    return Scaffold(
      appBar: HueBar((z) => z.ai, title: const Text('AI 工具箱')),
      bottomNavigationBar: const MiniPlayer(),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: [
          if (!ready)
            MzCard(
              hue: z.data,
              margin: const EdgeInsets.only(bottom: 12),
              child: Text(
                '还没设好 AI：${AiConfig.notReadyWhy}。不用 AI 的功能照样能用。',
                style: TextStyle(height: 1.6, color: z.data.ink),
              ),
            ),
          MzGroup(
            children: [
              tile(
                Icons.travel_explore_rounded,
                z.ai,
                '深度调研',
                '一个题目 → 搜 B站 → 读字幕 → 带出处的调研报告',
                const ResearchPage(),
              ),
              if (TalkCtl.can)
                tile(
                  Icons.picture_in_picture_alt_rounded,
                  z.music,
                  '陪刷悬浮窗',
                  '刷 B站 时浮在旁边，打字、说话都能聊，点一下看一眼屏幕',
                  const TalkPage(),
                ),
              tile(
                Icons.manage_search_rounded,
                z.find,
                '搜我下过的',
                '按意思找，比如「放松的歌」「讲导数的」',
                const LocalSearchPage(),
              ),
              tile(
                Icons.newspaper_rounded,
                z.data,
                '关注更新摘要',
                '关注的人新发的视频，每个三句话说清楚',
                const DigestPage(),
              ),
              tile(
                Icons.school_outlined,
                z.study,
                '学习笔记本',
                '多个视频一起问、学习计划、复习提醒',
                const NotebooksPage(),
              ),
              tile(
                Icons.library_music_outlined,
                z.music,
                '听歌区',
                '歌单、自动合集、AI 按心情挑歌',
                const MusicHomePage(),
              ),
              tile(
                Icons.data_usage_rounded,
                z.down,
                'AI 用量和缓存',
                '每天用了多少、清缓存',
                const AiUsagePage(),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// =========================== 深度调研 ===========================

class ResearchPage extends StatefulWidget {
  final String topic;
  const ResearchPage({super.key, this.topic = ''});
  @override
  State<ResearchPage> createState() => _ResearchPageState();
}

class _ResearchPageState extends State<ResearchPage> {
  late final _q = TextEditingController(text: widget.topic);
  int _n = 6;
  bool _busy = false;
  final _steps = <String>[];
  String _text = '', _err = '';
  ResearchResult? _done;
  CancelToken? _cancel;

  @override
  void dispose() {
    _cancel?.cancel();
    _q.dispose();
    super.dispose();
  }

  Future<void> _go() async {
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _steps.clear();
      _text = '';
      _err = '';
      _done = null;
    });
    _cancel = CancelToken();
    try {
      final r = await Research.run(
        _q.text,
        n: _n,
        cancel: _cancel,
        onStep: (s) {
          if (mounted) setState(() => _steps.add(s));
        },
        onText: (t) {
          if (mounted) setState(() => _text = t);
        },
      );
      if (mounted) {
        setState(() {
          _done = r;
          _text = r.report;
        });
      }
    } catch (e) {
      if (mounted && !(_cancel?.isCancelled ?? false))
        setState(() => _err = errText(e));
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final done = _done;
    return Scaffold(
      appBar: HueBar((z) => z.ai, title: const Text('深度调研')),
      body: ListView(
        padding: padWide(context, const EdgeInsets.fromLTRB(16, 8, 16, 32)),
        children: [
          TextField(
            controller: _q,
            enabled: !_busy,
            minLines: 1,
            maxLines: 3,
            decoration: const InputDecoration(
              labelText: '想弄清楚什么',
              hintText: '比如：洛必达法则什么时候能用、高考作文怎么拿高分',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              // 窄屏、字号大时自己换行，不把「开始」挤出去
              Expanded(
                child: Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    const Text('读几个视频：'),
                    for (final n in const [4, 6, 8])
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ChoiceChip(
                          label: Text('$n'),
                          selected: _n == n,
                          onSelected: _busy
                              ? null
                              : (_) => setState(() => _n = n),
                        ),
                      ),
                  ],
                ),
              ),
              _busy
                  ? TextButton(
                      onPressed: () => _cancel?.cancel(),
                      child: const Text('停'),
                    )
                  : FilledButton(onPressed: _go, child: const Text('开始')),
            ],
          ),
          Text(
            '会搜 B站、挑有字幕的视频做成一个笔记本，报告里每个说法都标出处，点一下就跳到那一分钟。',
            style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
          ),
          if (_steps.isNotEmpty) ...[
            const SizedBox(height: 12),
            for (var i = 0; i < _steps.length; i++)
              if (i >= _steps.length - 4)
                Text(
                  '${i == _steps.length - 1 && _busy ? '… ' : '✓ '}${_steps[i]}',
                  style: TextStyle(color: cs.onSurfaceVariant),
                ),
          ],
          if (_err.isNotEmpty) msgView(_err, retry: _go),
          if (done != null) ...[
            const SizedBox(height: 12),
            FilledButton.tonalIcon(
              icon: const Icon(Icons.menu_book_rounded),
              label: Text('打开笔记本（${done.nb.srcs.length} 个视频）'),
              onPressed: () => _push(context, NotebookPage(done.nb, tab: 2)),
            ),
            if (done.skipped > 0)
              Text(
                '有 ${done.skipped} 个搜到的视频没字幕，没用上。',
                style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
              ),
          ],
          if (_text.isNotEmpty) ...[
            const SizedBox(height: 12),
            MdView(
              _text,
              onCite: done == null
                  ? null
                  : (v, sec) {
                      if (v < 1 || v > done.nb.srcs.length) return;
                      final src = done.nb.srcs[v - 1];
                      _push(
                        context,
                        PlayerPage.online(src.video, start: sec, cid: src.cid),
                      );
                    },
            ),
          ],
        ],
      ),
    );
  }
}

// =========================== 搜我下过的 ===========================

class LocalSearchPage extends StatefulWidget {
  final String query;
  const LocalSearchPage({super.key, this.query = ''});
  @override
  State<LocalSearchPage> createState() => _LocalSearchPageState();
}

class _LocalSearchPageState extends State<LocalSearchPage> {
  late final _q = TextEditingController(text: widget.query);
  bool _ai = AiConfig.current.ready;
  bool _busy = false;
  List<LocalHit> _hits = const [];
  List<String> _more = const [];
  bool _searched = false;

  @override
  void initState() {
    super.initState();
    if (widget.query.isNotEmpty)
      WidgetsBinding.instance.addPostFrameCallback((_) => _go());
  }

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  Future<void> _go() async {
    if (_q.text.trim().isEmpty) return;
    setState(() => _busy = true);
    final (h, m) = await LocalSearch.search(_q.text, ai: _ai);
    if (!mounted) return;
    setState(() {
      _hits = h;
      _more = m;
      _busy = false;
      _searched = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: HueBar((z) => z.ai, title: const Text('搜我下过的')),
      bottomNavigationBar: const MiniPlayer(),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          TextField(
            controller: _q,
            autofocus: widget.query.isEmpty,
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => _go(),
            decoration: InputDecoration(
              hintText: '比如：放松的歌、讲导数的、上周下的那个英语听力',
              border: const OutlineInputBorder(),
              prefixIcon: const Icon(Icons.search_rounded),
              suffixIcon: _busy
                  ? const Padding(
                      padding: EdgeInsets.all(12),
                      child: SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  : IconButton(
                      icon: const Icon(Icons.arrow_forward_rounded),
                      onPressed: _go,
                    ),
            ),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('让 AI 想相关的词'),
            subtitle: Text(
              AiConfig.current.ready ? '按意思找，不只是按字' : '没设好 AI，只按字找',
            ),
            value: _ai && AiConfig.current.ready,
            onChanged: AiConfig.current.ready
                ? (v) => setState(() => _ai = v)
                : null,
          ),
          if (_more.isNotEmpty)
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                Text('还找了：', style: TextStyle(color: cs.onSurfaceVariant)),
                for (final w in _more)
                  Chip(label: Text(w), visualDensity: VisualDensity.compact),
              ],
            ),
          if (_searched && _hits.isEmpty)
            Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                Store.I.dlHistory.isEmpty
                    ? '已下载里还没有记录。重装过的话先到已下载里「从下载目录找回记录」。'
                    : '没找到，换个说法试试。',
                textAlign: TextAlign.center,
              ),
            ),
          for (final h in _hits) _hitTile(context, h),
        ],
      ),
    );
  }

  Widget _hitTile(BuildContext context, LocalHit h) {
    final r = h.rec;
    final p = h.path;
    final gone = p.isEmpty || !File(p).existsSync();
    final audio = isAudioPath(p);
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: songCover(r.cover, size: 48),
      title: Text(r.title, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        [
          r.kindLabel,
          if (r.upName.isNotEmpty) r.upName,
          if (h.why.isNotEmpty) '搜到：${h.why.join('、')}',
          if (gone) '文件不在了',
        ].join(' · '),
        maxLines: 2,
      ),
      trailing: audio && !gone
          ? IconButton(
              tooltip: '加到歌单',
              icon: const Icon(Icons.playlist_add_rounded),
              onPressed: () => addToPlaylistSheet(context, [
                for (final s in _songsOf([h])) s,
              ]),
            )
          : null,
      onTap: gone
          ? null
          : () {
              if (audio) {
                // 搜到的歌连着放
                final songs = _songsOf(
                  _hits.where((x) => isAudioPath(x.path)).toList(),
                );
                final i = songs.indexWhere((s) => s.path == p);
                playSongs(context, songs, start: i < 0 ? 0 : i).then((_) {
                  if (context.mounted && AudioHub.I.active)
                    openAudioPage(context);
                });
              } else {
                openFile(context, p);
              }
            },
    );
  }

  List<Song> _songsOf(List<LocalHit> hs) => [
    for (final h in hs)
      if (File(h.path).existsSync())
        Song(
          path: h.path,
          title: h.rec.title,
          artist: h.rec.upName,
          cover: h.rec.cover,
          ts: h.rec.ts,
        ),
  ];
}

// =========================== 关注更新摘要 ===========================

class DigestPage extends StatefulWidget {
  const DigestPage({super.key});
  @override
  State<DigestPage> createState() => _DigestPageState();
}

class _DigestPageState extends State<DigestPage> {
  String _md = UpDigest.last;
  int _ts = UpDigest.lastTs;
  bool _busy = false;
  String _step = '', _err = '';
  CancelToken? _cancel;

  @override
  void dispose() {
    _cancel?.cancel();
    super.dispose();
  }

  Future<void> _go() async {
    setState(() {
      _busy = true;
      _err = '';
    });
    _cancel = CancelToken();
    try {
      final (md, _) = await UpDigest.run(
        cancel: _cancel,
        onStep: (s) {
          if (mounted) setState(() => _step = s);
        },
      );
      if (mounted) {
        setState(() {
          _md = md;
          _ts = UpDigest.lastTs;
        });
      }
    } catch (e) {
      if (mounted && !(_cancel?.isCancelled ?? false))
        setState(() => _err = errText(e));
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _pickTime() async {
    final m = UpDigest.at;
    final t = await showTimePicker(
      context: context,
      initialTime: m >= 0
          ? TimeOfDay(hour: m ~/ 60, minute: m % 60)
          : const TimeOfDay(hour: 18, minute: 0),
    );
    if (t == null) return;
    await UpDigest.setAt(t.hour * 60 + t.minute);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final at = UpDigest.at;
    final when = _ts == 0 ? '' : DateTime.fromMillisecondsSinceEpoch(_ts);
    return Scaffold(
      appBar: HueBar((z) => z.ai, title: const Text('关注更新摘要')),
      body: ListView(
        padding: padWide(context, const EdgeInsets.fromLTRB(16, 4, 16, 32)),
        children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('每天自动做一次'),
            subtitle: Text(
              at < 0
                  ? '关着。打开后到点会做好并发通知（App 要开着；错过了下次打开补上）'
                  : '每天 ${(at ~/ 60).toString().padLeft(2, '0')}:${(at % 60).toString().padLeft(2, '0')}，点这里改时间',
            ),
            value: at >= 0,
            onChanged: (v) async {
              if (v) {
                await _pickTime();
              } else {
                await UpDigest.setAt(-1);
                if (mounted) setState(() {});
              }
            },
          ),
          if (at >= 0)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(onPressed: _pickTime, child: const Text('改时间')),
            ),
          Row(
            children: [
              Expanded(
                child: Text(
                  _busy
                      ? _step
                      : (when is DateTime
                            ? '上次：${when.month}-${when.day} ${when.hour}:${when.minute.toString().padLeft(2, '0')}'
                            : '还没做过'),
                  style: TextStyle(color: cs.onSurfaceVariant),
                ),
              ),
              _busy
                  ? TextButton(
                      onPressed: () => _cancel?.cancel(),
                      child: const Text('停'),
                    )
                  : FilledButton.icon(
                      icon: const Icon(Icons.refresh_rounded),
                      label: const Text('现在做'),
                      onPressed: _go,
                    ),
            ],
          ),
          Text(
            '只看上次之后新发的，第一次看最近两天，一次最多 12 个。用的是「小活用的模型」。',
            style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
          ),
          if (_err.isNotEmpty) msgView(_err, retry: _go),
          if (_busy)
            const Padding(
              padding: EdgeInsets.only(top: 12),
              child: LinearProgressIndicator(),
            ),
          if (_md.isNotEmpty) ...[const SizedBox(height: 12), MdView(_md)],
        ],
      ),
    );
  }
}

/// 设置里用：「关注更新摘要」到点没，到了就做（App 开着时每分钟看一眼）
Future<bool> digestIfDue({DateTime? now}) async {
  final t = now ?? DateTime.now();
  if (!UpDigest.due(t) || !AiConfig.current.ready) return false;
  await Store.I.setStr('digestDay', UpDigest.dayKey(t));
  try {
    final (_, items) = await UpDigest.run(now: t);
    if (items.isNotEmpty) {
      await notifyDigest(items.length);
    }
    return true;
  } catch (e) {
    await Store.I.addLog('关注更新摘要没做成：${friendly(e)}');
    return false;
  }
}

/// 做好后发通知（测试时换掉）
Future<void> Function(int n) notifyDigest = (n) =>
    Native.notifyResult('关注更新摘要好了', '$n 个新视频，打开喵载看看');
