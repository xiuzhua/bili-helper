import 'package:flutter/material.dart';

import '../api.dart';
import '../batch.dart';
import '../widgets.dart';

/// 某个 UP 的全部投稿：可多选，批量点赞 / 投币 / 下载
class VideosPage extends StatefulWidget {
  final UpInfo up;
  const VideosPage({super.key, required this.up});
  @override
  State<VideosPage> createState() => _VideosPageState();
}

class _VideosPageState extends State<VideosPage> {
  late final VideoPager _pager = VideoPager(widget.up.mid);
  final Set<int> _sel = {};
  final _scroll = ScrollController();
  bool _loading = false;
  bool _loadingAll = false;
  String _err = '';

  List<VideoItem> get _items => _pager.items;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (_scroll.position.pixels > _scroll.position.maxScrollExtent - 400) _more();
    });
    _more();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _more() async {
    if (_loading || !_pager.hasMore) return;
    setState(() {
      _loading = true;
      _err = '';
    });
    try {
      await _pager.next();
    } on ApiError catch (e) {
      _err = e.isRiskControl ? '被 B站风控了（${e.code}），过一会儿再下拉试试' : '加载失败：$e';
    } catch (e) {
      _err = '网络错误：$e';
    }
    if (mounted) setState(() => _loading = false);
  }

  /// 翻到底，再全选
  Future<void> _selectAll() async {
    if (_pager.hasMore) {
      setState(() => _loadingAll = true);
      try {
        while (_pager.hasMore && mounted && _loadingAll) {
          await _more();
          if (_err.isNotEmpty) break;
          await Future.delayed(const Duration(milliseconds: 1200));
        }
      } finally {
        if (mounted) setState(() => _loadingAll = false);
      }
    }
    setState(() => _sel.addAll(_items.map((v) => v.aid)));
  }

  Future<void> _act(JobKind kind) async {
    final vs = _items.where((v) => _sel.contains(v.aid)).toList();
    if (vs.isEmpty) return;
    if (!await confirmBatch(context, vs.length, kind)) return;
    final n = Batch.I.add(vs, kind);
    if (!mounted) return;
    setState(_sel.clear);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text('已加入任务队列 $n 个，去「任务」页看进度'),
      duration: const Duration(seconds: 2),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final total = _pager.total;
    final selecting = _sel.isNotEmpty;
    return Scaffold(
      appBar: AppBar(
        title: selecting
            ? Text('已选 ${_sel.length} 个')
            : Row(children: [
                Avatar(widget.up.face, r: 14),
                const SizedBox(width: 8),
                Flexible(child: Text(widget.up.name, overflow: TextOverflow.ellipsis)),
              ]),
        leading: selecting
            ? IconButton(icon: const Icon(Icons.close), onPressed: () => setState(_sel.clear))
            : null,
        actions: [
          if (_loadingAll)
            TextButton(
                onPressed: () => setState(() => _loadingAll = false), child: const Text('停止'))
          else
            TextButton.icon(
              icon: const Icon(Icons.select_all),
              label: const Text('全选'),
              onPressed: _items.isEmpty ? null : _selectAll,
            ),
        ],
      ),
      body: Column(children: [
        Container(
          width: double.infinity,
          color: cs.surfaceContainerLow,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          child: Text(
            [
              total != null ? '共 $total 个投稿' : '已加载 ${_items.length} 个',
              if (total != null) '已加载 ${_items.length}',
              if (_pager.usingFallback) '（空间接口被拦，改用动态列表，可能缺少很老的视频）',
              if (_loadingAll) '· 正在加载全部…',
            ].join('　'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
        if (_err.isNotEmpty)
          Padding(
            padding: const EdgeInsets.all(8),
            child: Text(_err, style: TextStyle(color: cs.error)),
          ),
        Expanded(
          child: _items.isEmpty && _loading
              ? const Center(child: CircularProgressIndicator())
              : _items.isEmpty
                  ? const Center(child: Text('这个 UP 还没有视频'))
                  : ListView.builder(
                      controller: _scroll,
                      itemCount: _items.length + 1,
                      itemBuilder: (_, i) {
                        if (i == _items.length) {
                          return Padding(
                            padding: const EdgeInsets.all(16),
                            child: Center(
                              child: _loading
                                  ? const CircularProgressIndicator()
                                  : Text(_pager.hasMore ? '上滑加载更多' : '到底啦',
                                      style: Theme.of(context).textTheme.bodySmall),
                            ),
                          );
                        }
                        final v = _items[i];
                        final on = _sel.contains(v.aid);
                        return InkWell(
                          onTap: () => setState(() => on ? _sel.remove(v.aid) : _sel.add(v.aid)),
                          child: Container(
                            color: on ? cs.primaryContainer.withValues(alpha: 0.5) : null,
                            padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
                            child: Row(children: [
                              Cover(v, w: 120),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(v.title,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(fontSize: 14)),
                                    const SizedBox(height: 6),
                                    Text(
                                      [
                                        if (v.play.isNotEmpty) '${playText(v.play)} 播放',
                                        agoText(v.pubTs),
                                      ].join(' · '),
                                      style: Theme.of(context).textTheme.bodySmall,
                                    ),
                                  ],
                                ),
                              ),
                              Checkbox(
                                value: on,
                                onChanged: (_) =>
                                    setState(() => on ? _sel.remove(v.aid) : _sel.add(v.aid)),
                              ),
                            ]),
                          ),
                        );
                      },
                    ),
        ),
      ]),
      bottomNavigationBar: selecting
          ? SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 6, 12, 8),
                child: Row(children: [
                  Expanded(
                    child: FilledButton.tonalIcon(
                      icon: const Icon(Icons.thumb_up_alt_outlined),
                      label: const Text('点赞'),
                      onPressed: () => _act(JobKind.like),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton.tonalIcon(
                      icon: const Icon(Icons.monetization_on_outlined),
                      label: const Text('投币'),
                      onPressed: () => _act(JobKind.coin),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton.icon(
                      icon: const Icon(Icons.download),
                      label: const Text('下载'),
                      onPressed: () => _act(JobKind.download),
                    ),
                  ),
                ]),
              ),
            )
          : null,
    );
  }
}
