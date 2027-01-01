// v1.3.0：打开视频前先看 AI 总结。先用 B站 官方的；没有时可以让自己配置的 AI 读字幕总结。
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:path_provider/path_provider.dart';
import 'package:flutter/material.dart';

import '../ai.dart';
import '../ai_text.dart';
import '../adapt.dart';
import '../api.dart';
import '../media.dart';
import '../store.dart';
import '../widgets.dart';
import 'player_page.dart';
import 'study_page.dart';
import '../ui.dart';

Future<void> showAiSummary(BuildContext context, VideoItem v) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.6,
        maxChildSize: 0.92,
        builder: (ctx, sc) => _SummaryView(video: v, scroll: sc),
      ),
    );

class _SummaryView extends StatefulWidget {
  final VideoItem video;
  final ScrollController scroll;
  const _SummaryView({required this.video, required this.scroll});
  @override
  State<_SummaryView> createState() => _SummaryViewState();
}

class _SummaryViewState extends State<_SummaryView> {
  AiSummary? _s;
  String _err = '';
  bool _loading = true;
  int _cid = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<int> _cidOf() async {
    final v = widget.video;
    if (v.cids.isNotEmpty) return v.cids.first;
    final pages = await BiliApi.I.videoPages(v.aid);
    if (pages.isEmpty) throw ApiError(-1, '没拿到分P信息');
    return pages.first.$1;
  }

  String _live = ''; // 你的 AI 正在写的字
  CancelToken? _cancel;

  @override
  void dispose() {
    _cancel?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final v = widget.video;
    setState(() {
      _loading = true;
      _err = '';
    });
    try {
      if (_cid == 0) _cid = await _cidOf();
      _s = await BiliApi.I.aiConclusion(v.bvid, _cid, v.upMid);
    } catch (e) {
      _err = '拿不到 B站的总结：${friendly(e)}';
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _mine() async {
    setState(() {
      _loading = true;
      _err = '';
      _live = '';
    });
    _cancel?.cancel();
    final cancel = _cancel = CancelToken();
    try {
      final v = widget.video;
      if (_cid == 0) _cid = await _cidOf();
      final t = pickSubTrack(await BiliApi.I.subtitles(v.bvid, _cid));
      final lines = t == null
          ? const <SubLine>[]
          : await BiliApi.I.subtitleBody(t.url);
      final stream = Store.I.flag('aiStream', true);
      _s = await summarizeWithMyAi(
        v.title,
        lines,
        cancel: cancel,
        cacheId: '${v.bvid}_$_cid',
        onText: !stream
            ? null
            : (soFar) {
                if (!mounted) return;
                setState(() {
                  _loading = false;
                  _live = soFar;
                });
              },
      );
    } catch (e) {
      if (cancel.isCancelled) return;
      _err = '你的 AI 没总结成：${friendly(e)}';
    }
    if (mounted) {
      setState(() {
        _loading = false;
        _live = '';
      });
    }
  }

  void _jump(int sec) {
    // 先拿到 Navigator 再关面板，关了以后 context 就不能用了
    final nav = Navigator.of(context);
    final v = widget.video.withCids([_cid]);
    nav.pop();
    nav.push(
      MaterialPageRoute(builder: (_) => PlayerPage.online(v, start: sec)),
    );
  }

  /// v1.3：把总结写成 txt，用系统分享发出去
  Future<void> _share(dynamic s) async {
    final b = StringBuffer('${widget.video.title}\n${widget.video.bvid}\n\n');
    if ('${s.summary}'.isNotEmpty) b.writeln(s.summary);
    for (final o in s.outline) {
      b.writeln('\n${clock(Duration(seconds: o.at))}  ${o.title}');
      for (final p in o.points) {
        b.writeln('  ${clock(Duration(seconds: p.at))}  ${p.text}');
      }
    }
    try {
      final dir = await getTemporaryDirectory();
      final f = File('${dir.path}/AI总结_${widget.video.bvid}.txt');
      await f.writeAsString(b.toString());
      if (mounted) await shareFiles(context, [f.path]);
    } catch (e) {
      if (mounted) toast(context, '分享没成功：${friendly(e)}');
    }
  }

  Widget _retry(bool mineOk, ColorScheme cs) => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      OutlinedButton.icon(
        icon: const Icon(Icons.refresh_rounded),
        label: const Text('再试一次'),
        onPressed: _load,
      ),
      if (mineOk)
        FilledButton.icon(
          icon: const Icon(Icons.auto_awesome_outlined),
          label: const Text('用我的 AI 读字幕总结'),
          onPressed: _mine,
        ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final s = _s;
    final mineOk = AiConfig.current.ready;
    return ListView(
      controller: widget.scroll,
      padding: padHome(context, const EdgeInsets.fromLTRB(20, 0, 20, 24)),
      children: [
        Text(widget.video.title, style: Ty.card(context)),
        const SizedBox(height: 4),
        Text(
          s?.mine == true ? '由你配置的 AI 读字幕生成，可能有错' : 'B站 AI 总结',
          style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
        ),
        const SizedBox(height: 12),
        if (_loading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: MzShimmer(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  MzSkel(height: 13),
                  SizedBox(height: 11),
                  MzSkel(height: 13),
                  SizedBox(height: 11),
                  MzSkel(height: 13, width: 190),
                ],
              ),
            ),
          )
        else if (_live.isNotEmpty)
          SelectableText(
            _live,
            style: const TextStyle(fontSize: 15.5, height: 1.7),
          )
        else if (_err.isNotEmpty) ...[
          Text(_err),
          const SizedBox(height: 12),
          _retry(mineOk, cs),
        ] else if (s != null && !s.ok) ...[
          Text(s.why),
          const SizedBox(height: 12),
          if (mineOk)
            _retry(true, cs)
          else
            Text(
              '在设置 → AI 助手里配好模型后，可以让你自己的 AI 读字幕来总结。',
              style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12.5),
            ),
        ] else if (s != null) ...[
          if (s.summary.isNotEmpty)
            SelectableText(
              s.summary,
              style: const TextStyle(fontSize: 15.5, height: 1.7),
            ),
          for (final o in s.outline) ...[
            const SizedBox(height: 14),
            InkWell(
              onTap: () => _jump(o.at),
              child: Text(
                o.points.isEmpty
                    ? '${clock(Duration(seconds: o.at))}  ${o.title}'
                    : o.title,
                style: Ty.section(context).copyWith(fontSize: 15.5),
              ),
            ),
            for (final p in o.points)
              InkWell(
                onTap: () => _jump(p.at),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: cs.primaryContainer,
                          borderRadius: BorderRadius.circular(Rd.s),
                        ),
                        child: Text(
                          clock(Duration(seconds: p.at)),
                          style: TextStyle(
                            fontSize: 12.5,
                            color: cs.onPrimaryContainer,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          p.text,
                          style: const TextStyle(height: 1.55),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: Text(
                  '点时间可以从那里开始在线预览',
                  style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
                ),
              ),
              TextButton.icon(
                onPressed: () {
                  final nav = Navigator.of(context);
                  final v = widget.video;
                  nav.pop();
                  nav.push(
                    MaterialPageRoute(builder: (_) => StudyPage(v, cid: _cid)),
                  );
                },
                icon: const Icon(Icons.school_outlined, size: 18),
                label: const Text('学习'),
              ),
              TextButton.icon(
                onPressed: () => _share(s),
                icon: const Icon(Icons.share, size: 18),
                label: const Text('分享'),
              ),
            ],
          ),
        ],
      ],
    );
  }
}
