// v1.3.0：打开视频前先看 AI 总结。先用 B站 官方的；没有时可以让自己配置的 AI 读字幕总结。
import 'package:flutter/material.dart';

import '../ai.dart';
import '../ai_text.dart';
import '../api.dart';
import '../media.dart';
import 'player_page.dart';

Future<void> showAiSummary(BuildContext context, VideoItem v) => showModalBottomSheet<void>(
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

  Future<void> _load() async {
    final v = widget.video;
    try {
      _cid = await _cidOf();
      _s = await BiliApi.I.aiConclusion(v.bvid, _cid, v.upMid);
    } on ApiError catch (e) {
      _err = e.isRiskControl ? '被 B站风控了（${e.code}），过一会儿再试' : '拿不到总结：${e.message}';
    } catch (e) {
      _err = '网络错误：$e';
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _mine() async {
    setState(() {
      _loading = true;
      _err = '';
    });
    try {
      final v = widget.video;
      final tracks = await BiliApi.I.subtitles(v.bvid, _cid);
      final lines = tracks.isEmpty
          ? const <SubLine>[]
          : await BiliApi.I.subtitleBody(tracks.first.url);
      _s = await summarizeWithMyAi(v.title, lines);
    } catch (e) {
      _err = '你的 AI 没总结成：$e';
    }
    if (mounted) setState(() => _loading = false);
  }

  void _jump(int sec) {
    Navigator.pop(context);
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PlayerPage.online(widget.video.withCids([_cid]), start: sec),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final s = _s;
    final mineOk = AiConfig.current.ready;
    return ListView(
      controller: widget.scroll,
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
      children: [
        Text(widget.video.title, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 4),
        Text(
          s?.mine == true ? '由你配置的 AI 读字幕生成，可能有错' : 'B站 AI 总结',
          style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
        ),
        const SizedBox(height: 12),
        if (_loading)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (_err.isNotEmpty)
          Text(_err)
        else if (s != null && !s.ok) ...[
          Text(s.why),
          const SizedBox(height: 12),
          if (mineOk)
            FilledButton.icon(
              icon: const Icon(Icons.auto_awesome_outlined),
              label: const Text('用我的 AI 读字幕总结'),
              onPressed: _mine,
            )
          else
            Text(
              '在设置 → AI 助手里配好模型后，可以让你自己的 AI 读字幕来总结。',
              style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12.5),
            ),
        ] else if (s != null) ...[
          if (s.summary.isNotEmpty) SelectableText(s.summary, style: const TextStyle(height: 1.6)),
          for (final o in s.outline) ...[
            const SizedBox(height: 14),
            InkWell(
              onTap: () => _jump(o.at),
              child: Text(
                o.points.isEmpty ? '${clock(Duration(seconds: o.at))}  ${o.title}' : o.title,
                style: Theme.of(context).textTheme.titleSmall,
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
                      Text(
                        clock(Duration(seconds: p.at)),
                        style: TextStyle(color: cs.primary, fontFeatures: const []),
                      ),
                      const SizedBox(width: 10),
                      Expanded(child: Text(p.text)),
                    ],
                  ),
                ),
              ),
          ],
          const SizedBox(height: 12),
          Text('点时间可以从那里开始在线预览', style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12)),
        ],
      ],
    );
  }
}
