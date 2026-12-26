// v1.5：只下载视频的其中一段（思路参考 link-downloader 的「只下载其中一段」，代码自己写的）
import 'package:flutter/material.dart';

import '../ai.dart';
import '../ai_study.dart';
import '../api.dart';
import '../batch.dart';
import '../clip.dart';
import '../dl_meta.dart';
import '../net_guard.dart';
import '../store.dart';
import '../widgets.dart';
import '../adapt.dart';
import '../ui.dart';

/// 打开「只下载其中一段」。[from] / [to] 是预先填好的时间（比如从播放页进来时的当前位置）
Future<void> openClip(
  BuildContext context,
  VideoItem v, {
  double from = 0,
  double to = 0,
}) {
  return Navigator.push(
    context,
    MaterialPageRoute(
      builder: (_) => ClipPage(video: v, from: from, to: to),
    ),
  );
}

class ClipPage extends StatefulWidget {
  final VideoItem video;
  final double from;
  final double to;
  const ClipPage({super.key, required this.video, this.from = 0, this.to = 0});

  @override
  State<ClipPage> createState() => _ClipPageState();
}

class _ClipPageState extends State<ClipPage> {
  final _a = TextEditingController();
  final _b = TextEditingController();
  double _dur = 0;
  int _qn = 80;
  List<Chapter> _chapters = const [];
  List<ClipIdea> _ideas = const [];
  bool _loading = true;
  bool _aiBusy = false;
  String _aiNote = '';
  String _err = '';

  @override
  void initState() {
    super.initState();
    final q = Store.I.dlQn;
    _qn = dlQnChoices.contains(q) ? q : 80;
    if (widget.to > widget.from) {
      _a.text = clockOf(widget.from);
      _b.text = clockOf(widget.to);
    }
    _a.addListener(_redraw);
    _b.addListener(_redraw);
    _load();
  }

  void _redraw() => setState(() {});

  @override
  void dispose() {
    _a.dispose();
    _b.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final v = widget.video;
    try {
      final m = await BiliApi.I.videoMeta(bvid: v.bvid, aid: v.aid);
      var cid = v.cids.isNotEmpty ? v.cids.first : 0;
      if (cid == 0 && m.partSec.isNotEmpty) cid = m.partSec.keys.first;
      _dur = (m.partSec[cid] ?? m.durationSec).toDouble();
      if (cid > 0) {
        try {
          _chapters = await BiliApi.I.viewPoints(v.bvid, cid, duration: _dur);
        } catch (_) {}
      }
      if (_a.text.isEmpty && _dur > 0) {
        _a.text = clockOf(0);
        _b.text = clockOf(_dur < 60 ? _dur : 60);
      }
    } catch (e) {
      _err = '没拿到视频时长：${friendly(e)}';
    }
    if (mounted) setState(() => _loading = false);
  }

  (double, double)? get _range {
    final a = parseClock(_a.text), b = parseClock(_b.text);
    if (a == null || b == null || b <= a) return null;
    if (_dur > 0 && a >= _dur) return null;
    return (a, _dur > 0 && b > _dur ? _dur : b);
  }

  void _fill(double a, double b) {
    _a.text = clockOf(a);
    _b.text = clockOf(b);
  }

  Future<void> _askAi() async {
    setState(() {
      _aiBusy = true;
      _aiNote = '在读字幕…';
    });
    try {
      final src = await Study.load(
        widget.video,
        onStatus: (s) => mounted ? setState(() => _aiNote = s) : null,
      );
      if (!mounted) return;
      setState(() => _aiNote = 'AI 在挑…');
      final text = await Study.make('clips', src);
      final ideas = parseClipIdeas(
        text,
        duration: _dur > 0 ? _dur : src.duration,
      );
      setState(() {
        _ideas = ideas;
        _aiNote = ideas.isEmpty ? 'AI 没挑出能用的片段，可以再试一次' : '';
      });
    } catch (e) {
      setState(() => _aiNote = e is StateError ? e.message : friendly(e));
    } finally {
      if (mounted) setState(() => _aiBusy = false);
    }
  }

  Future<void> _go() async {
    final r = _range;
    if (r == null) return;
    final go = await NetGuard.I.beforeAdd();
    final n = Batch.I.add(
      [widget.video],
      JobKind.video,
      qn: _qn,
      clipFrom: r.$1,
      clipTo: r.$2,
    );
    if (!go) {
      NetGuard.I.heldIds = {
        ...NetGuard.I.heldIds,
        ...Batch.I.pauseForNet('用的是流量，等 Wi-Fi'),
      };
    }
    if (!mounted) return;
    toast(
      context,
      n == 0
          ? '这一段已经在下载列表里了'
          : go
          ? '开始下 ${clockOf(r.$1)} ～ ${clockOf(r.$2)} 喵'
          : '加进去了，连上 Wi-Fi 再下',
    );
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final r = _range;
    final t = Theme.of(context).textTheme;
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return Scaffold(
      appBar: HueBar((z) => z.down, title: const Text('只下载其中一段')),
      body: _loading
          ? const Center(child: MzLoading())
          : ListView(
              padding: padWide(context, const EdgeInsets.all(16)),
              children: [
                Text(widget.video.title, maxLines: 2, style: t.titleMedium),
                const SizedBox(height: 4),
                Text(
                  _dur > 0 ? '视频总长 ${clockOf(_dur)}' : _err,
                  style: t.bodySmall?.copyWith(color: muted),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _a,
                        keyboardType: TextInputType.datetime,
                        decoration: const InputDecoration(
                          labelText: '开始',
                          hintText: '分:秒',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 12),
                      child: Text('～'),
                    ),
                    Expanded(
                      child: TextField(
                        controller: _b,
                        keyboardType: TextInputType.datetime,
                        decoration: const InputDecoration(
                          labelText: '结束',
                          hintText: '分:秒',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  r == null
                      ? '时间写成「12:30」或「1:02:03」，结束要比开始晚'
                      : '将下载 ${clockOf(r.$1)} ～ ${clockOf(r.$2)}，共 ${clockOf(r.$2 - r.$1)}',
                  style: t.bodyMedium,
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<int>(
                  initialValue: _qn,
                  decoration: const InputDecoration(
                    labelText: '清晰度',
                    border: OutlineInputBorder(),
                  ),
                  items: [
                    for (final q in dlQnChoices)
                      DropdownMenuItem(value: q, child: Text(qnLabel(q))),
                  ],
                  onChanged: (q) => setState(() => _qn = q ?? _qn),
                ),
                const SizedBox(height: 8),
                Text(
                  '只下这一段，不用下完整个视频。画质不变，开头会从最近的一个关键帧开始，可能比填的时间早几秒。',
                  style: t.bodySmall?.copyWith(color: muted),
                ),
                if (_chapters.isNotEmpty) ...[
                  const SizedBox(height: 20),
                  Text('UP 分的章节', style: t.titleSmall),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final c in _chapters)
                        ActionChip(
                          label: Text('${clockOf(c.from)} ${c.title}'),
                          onPressed: () => _fill(c.from, c.to),
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: 20),
                Row(
                  children: [
                    Expanded(child: Text('让 AI 挑片段', style: t.titleSmall)),
                    FilledButton.tonalIcon(
                      onPressed: _aiBusy || !AiConfig.current.ready
                          ? null
                          : _askAi,
                      icon: _aiBusy
                          ? const SizedBox.square(
                              dimension: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.auto_awesome_outlined),
                      label: Text(_ideas.isEmpty ? '读字幕挑' : '再挑一次'),
                    ),
                  ],
                ),
                Text(
                  AiConfig.current.ready
                      ? (_aiNote.isNotEmpty
                            ? _aiNote
                            : 'AI 读字幕，挑出讲清一个知识点、一道例题或一首完整的歌的几段')
                      : AiConfig.notReadyWhy,
                  style: t.bodySmall?.copyWith(color: muted),
                ),
                for (final c in _ideas)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.content_cut_rounded),
                    title: Text(
                      '${clockOf(c.from)} ～ ${clockOf(c.to)}  ${c.title}',
                    ),
                    subtitle: c.why.isEmpty ? null : Text(c.why),
                    onTap: () => _fill(c.from, c.to),
                  ),
                const SizedBox(height: 24),
                FilledButton.icon(
                  onPressed: r == null ? null : _go,
                  icon: const Icon(Icons.download_rounded),
                  label: const Text('下载这一段'),
                ),
              ],
            ),
    );
  }
}
