import 'package:flutter/material.dart';

import '../api.dart';
import '../batch.dart';
import '../ui.dart';
import '../widgets.dart';
import 'at_page.dart';
import 'episodes_page.dart';
import 'toy_page.dart';

/// 「发现」页：推荐 / 热门 / 搜索，都能多选后点赞、投币、下载、@ 关注的人
class DiscoverTab extends StatefulWidget {
  final int myMid;
  final VoidCallback onGoTasks;
  const DiscoverTab({super.key, required this.myMid, required this.onGoTasks});

  /// 底栏右边的搜索钮 +1 → 切到搜索并弹出键盘
  static final wantSearch = ValueNotifier<int>(0);

  /// 概览页底部输入框发来的关键词 → 直接搜
  static final searchText = ValueNotifier<String>('');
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
  final _focus = FocusNode();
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
    DiscoverTab.wantSearch.addListener(_onWantSearch);
    DiscoverTab.searchText.addListener(_onSearchText);
  }

  void _onSearchText() {
    final v = DiscoverTab.searchText.value.trim();
    if (v.isEmpty || !mounted) return;
    _kw.text = v;
    _submit(v);
  }

  void _onWantSearch() {
    _switch(_Src.search);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  @override
  void dispose() {
    DiscoverTab.wantSearch.removeListener(_onWantSearch);
    DiscoverTab.searchText.removeListener(_onSearchText);
    _scroll.dispose();
    _kw.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _submit(String v) {
    _keyword = v.trim();
    if (_src != _Src.search) setState(() => _src = _Src.search);
    _more(reset: true);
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
    final top = MediaQuery.paddingOf(context).top;
    final bottom = MediaQuery.paddingOf(context).bottom; // 磨砂底栏（含多选操作栏）占的高度
    Widget tab(_Src s, String t, IconData i) {
      final on = _src == s;
      return Padding(
        padding: const EdgeInsets.only(right: 8),
        child: Material(
          color: on ? cs.onSurface : glassFill(context, 0.9),
          shape: StadiumBorder(side: BorderSide(color: on ? cs.onSurface : glassEdge(context))),
          child: InkWell(
            customBorder: const StadiumBorder(),
            onTap: () => _switch(s),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(i, size: 16, color: on ? cs.surface : cs.onSurfaceVariant),
                  const SizedBox(width: 4),
                  Text(
                    t,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: on ? FontWeight.w700 : FontWeight.w500,
                      color: on ? cs.surface : cs.onSurface,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: Colors.transparent,
      extendBody: true,
      body: Backdrop(
        color: context.tint.graphite,
        height: 260,
        child: Column(
          children: [
            SizedBox(height: top + 8),
            // 圆角搜索框（PiliPlus 首页那种）
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
              child: TextField(
                controller: _kw,
                focusNode: _focus,
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  hintText: '搜视频，比如：抽象 / 鬼畜 / 搞笑',
                  prefixIcon: const Icon(Icons.search_rounded),
                  suffixIcon: IconButton(
                    icon: const Icon(Icons.arrow_forward_rounded),
                    onPressed: () => _submit(_kw.text),
                  ),
                ),
                onSubmitted: _submit,
              ),
            ),
            SizedBox(
              height: 40,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                children: [
                  tab(_Src.rcmd, '推荐', Icons.auto_awesome),
                  tab(_Src.hot, '热门', Icons.local_fire_department),
                  tab(_Src.search, _keyword.isEmpty ? '搜索' : '搜「$_keyword」', Icons.search),
                  // v1.5.0：B站 Toy 小游戏 / 测试，单独一页
                  ActionChip(
                    avatar: Icon(Icons.videogame_asset_outlined, size: 16, color: cs.primary),
                    label: const Text('Toy 小游戏'),
                    shape: StadiumBorder(side: BorderSide(color: glassEdge(context))),
                    onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const ToyHubPage()),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            onDark(
              context,
              HintBar(
                selecting
                    ? '已选 ${_sel.length} 个（可跨标签页选）'
                    : '已加载 ${_items.length} 个 · 点一下选中，长按挑合集 / 分P',
                actions: [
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
                ],
              ),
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
                          : Text(_src == _Src.search ? '输入关键词搜一搜' : '没有内容，点右边刷新'),
                    )
                  : RefreshIndicator(
                      onRefresh: () => _more(reset: true),
                      child: CustomScrollView(
                        controller: _scroll,
                        slivers: [
                          SliverPadding(
                            padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
                            sliver: SliverGrid.builder(
                              gridDelegate: videoGridDelegate(context),
                              itemCount: _items.length,
                              itemBuilder: (_, i) {
                                final v = _items[i];
                                final on = _sel.containsKey(v.aid);
                                return VideoCard(
                                  v,
                                  showUp: true,
                                  selected: on,
                                  onTap: () =>
                                      setState(() => on ? _sel.remove(v.aid) : _sel[v.aid] = v),
                                  onLongPress: () => openEpisodes(context, v, widget.myMid),
                                );
                              },
                            ),
                          ),
                          SliverToBoxAdapter(
                            child: listFooter(context, loading: _loading, end: _end[_src]!),
                          ),
                          SliverToBoxAdapter(child: SizedBox(height: bottom + 16)),
                        ],
                      ),
                    ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: selecting
          ? SelectionBar(onAct: _act, onDownload: _download, onAt: _at, count: _sel.length)
          : null,
    );
  }
}
