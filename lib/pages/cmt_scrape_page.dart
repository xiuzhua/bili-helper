// v1.5：抓取 B站 评论（只读，导出网页 / Excel / CSV，可以让 AI 总结）
import 'package:flutter/material.dart';

import '../ai.dart';
import '../api.dart';
import '../batch.dart';
import '../cmt_export.dart';
import '../native.dart';
import '../widgets.dart';
import '../adapt.dart';
import '../ui.dart';

Future<void> openCmtScrape(BuildContext context, VideoItem v) => Navigator.push(
  context,
  MaterialPageRoute(builder: (_) => CmtScrapePage(video: v)),
);

class CmtScrapePage extends StatefulWidget {
  final VideoItem video;
  const CmtScrapePage({super.key, required this.video});

  @override
  State<CmtScrapePage> createState() => _CmtScrapePageState();
}

class _CmtScrapePageState extends State<CmtScrapePage> {
  late ScrapeOpt _o = ScrapeOpt.saved;
  final _custom = TextEditingController();
  final _perFloor = TextEditingController();
  CmtScraper? _run;
  String _status = '';
  ScrapeResult? _res;
  String _err = '';

  static const _tops = [100, 500, 1000, 0];

  @override
  void initState() {
    super.initState();
    if (!_tops.contains(_o.maxTop)) _custom.text = '${_o.maxTop}';
    _perFloor.text = _o.subs > 0 ? '${_o.subs}' : '20';
  }

  @override
  void dispose() {
    _run?.abort();
    _custom.dispose();
    _perFloor.dispose();
    super.dispose();
  }

  bool get _isCustom => !_tops.contains(_o.maxTop);

  void _set(ScrapeOpt o) => setState(() => _o = o);

  Future<void> _start() async {
    var o = _o;
    if (_isCustom) {
      final n = int.tryParse(_custom.text.trim()) ?? 0;
      if (n <= 0) {
        toast(context, '自定义条数要填一个大于 0 的数');
        return;
      }
      o = o.copy(maxTop: n);
    }
    if (o.subs > 0) {
      final n = int.tryParse(_perFloor.text.trim()) ?? 0;
      o = o.copy(subs: n > 0 ? n : 20);
    }
    if (o.ai && !AiConfig.current.ready) o = o.copy(ai: false);
    await o.save();
    final r = CmtScraper();
    setState(() {
      _run = r;
      _res = null;
      _err = '';
      _status = '开始翻评论…';
    });
    try {
      final res = await r.run(
        widget.video,
        o,
        onStatus: (s) {
          if (mounted) setState(() => _status = s);
        },
      );
      if (mounted) setState(() => _res = res);
    } catch (e) {
      if (mounted) setState(() => _err = friendly(e));
    } finally {
      if (mounted) setState(() => _run = null);
    }
  }

  Widget _chips<T>(List<(T, String)> items, T cur, void Function(T) pick) =>
      Wrap(
        spacing: 8,
        runSpacing: 4,
        children: [
          for (final (v, label) in items)
            ChoiceChip(
              label: Text(label),
              selected: v == cur,
              onSelected: _run != null ? null : (_) => pick(v),
            ),
        ],
      );

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    final busy = _run != null;
    final res = _res;
    Widget head(String s) => Padding(
      padding: const EdgeInsets.only(top: 18, bottom: 6),
      child: Text(s, style: t.titleSmall),
    );
    return Scaffold(
      appBar: HueBar((z) => z.home, title: const Text('抓取 B站 评论')),
      body: ListView(
        padding: padWide(context, const EdgeInsets.fromLTRB(16, 8, 16, 32)),
        children: [
          Text(widget.video.title, maxLines: 2, style: t.titleMedium),
          head('主评论'),
          _chips<int>(
            [
              (100, '100 条'),
              (500, '500 条'),
              (1000, '1000 条'),
              (0, '全部'),
              (-1, '自定义'),
            ],
            _isCustom ? -1 : _o.maxTop,
            (v) {
              if (v == -1 && _custom.text.isEmpty) _custom.text = '200';
              _set(_o.copy(maxTop: v == -1 ? 200 : v));
            },
          ),
          if (_isCustom)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: TextField(
                controller: _custom,
                enabled: !busy,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: '抓多少条主评论',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            ),
          head('楼中楼'),
          _chips<int>(
            [(0, '全部'), (1, '每层最多'), (-1, '不要')],
            _o.subs > 0 ? 1 : _o.subs,
            (v) => _set(_o.copy(subs: v)),
          ),
          if (_o.subs > 0)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: TextField(
                controller: _perFloor,
                enabled: !busy,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: '每层最多几条回复',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            ),
          const SizedBox(height: 8),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('保存评论里的图片'),
            subtitle: const Text('动图不保存'),
            value: _o.pics,
            onChanged: busy ? null : (b) => _set(_o.copy(pics: b)),
          ),
          if (_o.pics)
            _chips<bool>(
              [(false, '压缩（长边最多 1600）'), (true, '原图')],
              _o.picOriginal,
              (v) => _set(_o.copy(picOriginal: v)),
            ),
          if (_o.pics && _o.picOriginal)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                '原图比较大，网页里引用旁边「图片」文件夹里的文件，移动时连文件夹一起拿走',
                style: t.bodySmall?.copyWith(color: muted),
              ),
            ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('保存头像'),
            value: _o.faces,
            onChanged: busy ? null : (b) => _set(_o.copy(faces: b)),
          ),
          head('导出'),
          Wrap(
            spacing: 8,
            children: [
              for (final (k, label) in [
                ('html', '网页'),
                ('xlsx', 'Excel'),
                ('csv', 'CSV'),
              ])
                FilterChip(
                  label: Text(label),
                  selected: switch (k) {
                    'html' => _o.html,
                    'xlsx' => _o.xlsx,
                    _ => _o.csv,
                  },
                  onSelected: busy
                      ? null
                      : (b) {
                          final n = switch (k) {
                            'html' => _o.copy(html: b),
                            'xlsx' => _o.copy(xlsx: b),
                            _ => _o.copy(csv: b),
                          };
                          if (n.anyFormat) _set(n);
                        },
                ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '网页：一个文件就能看，楼中楼能展开收起，能搜索、看对话、点开大图。'
            'Excel：一条评论一行，楼中楼收在下面能折叠。CSV：给别的软件用。',
            style: t.bodySmall?.copyWith(color: muted),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('AI 总结评论'),
            subtitle: Text(
              AiConfig.current.ready
                  ? '主要观点、热门话题、大家在问什么，放在网页最上面，另存一份 Markdown'
                  : AiConfig.notReadyWhy,
            ),
            value: _o.ai && AiConfig.current.ready,
            onChanged: busy || !AiConfig.current.ready
                ? null
                : (b) => _set(_o.copy(ai: b)),
          ),
          const SizedBox(height: 4),
          Text(
            '每翻一页停半秒左右，免得被 B站 限制。只读评论，不会回复、点赞或 @ 人。',
            style: t.bodySmall?.copyWith(color: muted),
          ),
          const SizedBox(height: 16),
          if (busy) ...[
            const LinearProgressIndicator(),
            const SizedBox(height: 8),
            Text(_status),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: () {
                _run?.stop();
                setState(() => _status = '$_status · 停下中，抓到的照样导出');
              },
              icon: const Icon(Icons.stop_rounded),
              label: const Text('停止'),
            ),
          ] else
            FilledButton.icon(
              onPressed: _start,
              icon: const Icon(Icons.download_rounded),
              label: Text(res == null ? '开始抓取' : '再抓一次'),
            ),
          if (_err.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                _err,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          if (res != null) ...[
            const SizedBox(height: 16),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '抓了 ${res.tops} 条主评论、${res.replies} 条回复'
                      '${res.pics > 0 ? '、${res.pics} 张图' : ''}',
                      style: t.titleSmall,
                    ),
                    const SizedBox(height: 4),
                    FutureBuilder<String>(
                      future: Batch.prettyDir(res.dir),
                      builder: (_, s) => Text(
                        '存到 ${s.data ?? res.dir}',
                        style: t.bodySmall?.copyWith(color: muted),
                      ),
                    ),
                    if (res.note.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(res.note, style: t.bodySmall),
                      ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      children: [
                        if (res.html != null)
                          FilledButton.tonal(
                            onPressed: () => Native.open(res.html!),
                            child: const Text('打开网页'),
                          ),
                        OutlinedButton(
                          onPressed: () => Native.share(res.files),
                          child: const Text('分享文件'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            if (res.summary.isNotEmpty) ...[
              head('AI 总结'),
              SelectableText(res.summary),
            ],
          ],
        ],
      ),
    );
  }
}
