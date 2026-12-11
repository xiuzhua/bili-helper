import 'package:flutter/material.dart';

import '../api.dart';
import '../batch.dart';
import '../widgets.dart';
import 'at_page.dart';
import 'episodes_page.dart';

/// 「发现」页：推荐 / 热门 / 搜索，都能多选后点赞、投币、下载、@ 关注的人
class DiscoverTab extends StatefulWidget {
  final int myMid;
  final VoidCallback onGoTasks;
  const DiscoverTab({super.key, required this.myMid, required this.onGoTasks});
  @override
  State<DiscoverTab> createState() => _DiscoverTabState();
}

enum _Src { rcmd, hot, search }

class _DiscoverTabState extends State<DiscoverTab> {
  _Src _src = _Src.rcmd;
  final Map<_Src, List<VideoItem>> _lists = {for (final s in _Src.values) s: []};
  final Map<_Src, int> _page = {for (final s in _Src.values) s: 0};
  final Map<_Src, bool> _end = {for (final s in _Src.values) s: false};
  final Map<int, VideoItem> _sel = {};
  final _scroll = ScrollController();
  final _kw = TextEditingController();
  String _keyword = '';
  bool _loading = false;
  String _err = '';

  List<VideoItem> get _items => _lists[_src]!;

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
    _kw.dispose();
    super.dispose();
  }

  Future<void> _more({bool reset = false}) async {
    final src = _src;
    if (reset) {
      _lists[src] = [];
      _page[src] = 0;
      _end[src] = false;
    }
    if (_loading || _end[src]! || (src == _Src.search && _keyword.isEmpty)) {
      if (reset) setState(() {});
      return;
    }
    setState(() {
      _loading = true;
      _err = '';
    });
    try {
      final pn = _page[src]! + 1;
      final api = BiliApi.I;
      final got = switch (src) {
        _Src.rcmd => await api.recommend(pn),
        _Src.hot => await api.popular(pn),
        _Src.search => await api.search(_keyword, pn),
      };
      _page[src] = pn;
      final seen = _lists[src]!.map((v) => v.aid).toSet();
      final fresh = got.where((v) => seen.add(v.aid)).toList();
      _lists[src]!.addAll(fresh);
      if (got.isEmpty || (src != _Src.rcmd && pn >= 10)) _end[src] = true;
    } on ApiError catch (e) {
      _err = e.isRiskControl ? '被 B站风控了（${e.code}），过一会儿再试' : '加载失败：$e';
    } catch (e) {
      _err = '网络错误：$e';
    }
    if (mounted) setState(() => _loading = false);
  }

  void _switch(_Src s) {
    if (s == _src) return;
    setState(() => _src = s);
    if (_items.isEmpty) _more();
  }

  List<VideoItem> get _picked => _sel.values.toList();

  Future<void> _act(JobKind kind) async {
    final vs = _picked;
    if (!await confirmBatch(context, vs.length, [kind])) return;
    final n = Batch.I.add(vs, kind);
    if (!mounted) return;
    setState(_sel.clear);
    toast(context, '已加入 $n 个任务', goTasks: widget.onGoTasks);
  }

  Future<void> _download() async {
    final n = await downloadFlow(context, _picked);
    if (n == null || !mounted) return;
    setState(_sel.clear);
    toast(context, '已加入 $n 个下载任务', goTasks: widget.onGoTasks);
  }

  Future<void> _at() async {
    final vs = _picked;
    final n = await atFlow(context, vs, widget.myMid);
    if (n == null || !mounted) return;
    setState(_sel.clear);
    toast(context, '已排队 $n 条评论，会慢慢发', goTasks: widget.onGoTasks);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final selecting = _sel.isNotEmpty;
    return Scaffold(
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
          child: SegmentedButton<_Src>(
            segments: const [
              ButtonSegment(value: _Src.rcmd, icon: Icon(Icons.auto_awesome), label: Text('推荐')),
              ButtonSegment(value: _Src.hot, icon: Icon(Icons.local_fire_department), label: Text('热门')),
              ButtonSegment(value: _Src.search, icon: Icon(Icons.search), label: Text('搜索')),
            ],
            selected: {_src},
            showSelectedIcon: false,
            onSelectionChanged: (s) => _switch(s.first),
          ),
        ),
        if (_src == _Src.search)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: TextField(
              controller: _kw,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: '搜视频，比如：抽象 / 鬼畜 / 搞笑',
                isDense: true,
                prefixIcon: const Icon(Icons.search),
                suffixIcon: IconButton(
                  icon: const Icon(Icons.arrow_forward),
                  onPressed: () {
                    _keyword = _kw.text.trim();
                    _more(reset: true);
                  },
                ),
              ),
              onSubmitted: (v) {
                _keyword = v.trim();
                _more(reset: true);
              },
            ),
          ),
        Container(
          width: double.infinity,
          color: cs.surfaceContainerLow,
          padding: const EdgeInsets.fromLTRB(20, 6, 8, 6),
          child: Row(children: [
            Expanded(
              child: Text(
                selecting ? '已选 ${_sel.length} 个（可跨标签页选）' : '已加载 ${_items.length} 个，点一下选中，长按挑合集 / 分P',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
            if (selecting)
              TextButton(onPressed: () => setState(_sel.clear), child: const Text('清空'))
            else
              TextButton(
                onPressed: _items.isEmpty
                    ? null
                    : () => setState(() => _sel.addAll({for (final v in _items) v.aid: v})),
                child: const Text('全选已加载'),
              ),
            IconButton(
              tooltip: '换一批',
              icon: const Icon(Icons.refresh, size: 20),
              onPressed: _loading ? null : () => _more(reset: true),
            ),
          ]),
        ),
        if (_err.isNotEmpty)
          Padding(
            padding: const EdgeInsets.all(8),
            child: Text(_err, style: TextStyle(color: cs.error)),
          ),
        Expanded(
          child: _items.isEmpty
              ? Center(
                  child: _loading
                      ? const CircularProgressIndicator()
                      : Text(_src == _Src.search ? '输入关键词搜一搜' : '没有内容，点右上角刷新'),
                )
              : RefreshIndicator(
                  onRefresh: () => _more(reset: true),
                  child: ListView.builder(
                    controller: _scroll,
                    itemCount: _items.length + 1,
                    itemBuilder: (_, i) {
                      if (i == _items.length) {
                        return Padding(
                          padding: const EdgeInsets.all(16),
                          child: Center(
                            child: _loading
                                ? const CircularProgressIndicator()
                                : Text(_end[_src]! ? '到底啦' : '上滑加载更多',
                                    style: Theme.of(context).textTheme.bodySmall),
                          ),
                        );
                      }
                      final v = _items[i];
                      final on = _sel.containsKey(v.aid);
                      return VideoTile(
                        v,
                        showUp: true,
                        selected: on,
                        onTap: () => setState(() => on ? _sel.remove(v.aid) : _sel[v.aid] = v),
                        onLongPress: () => openEpisodes(context, v, widget.myMid),
                      );
                    },
                  ),
                ),
        ),
      ]),
      bottomNavigationBar: selecting
          ? SelectionBar(onAct: _act, onDownload: _download, onAt: _at, count: _sel.length)
          : null,
    );
  }
}
