import 'package:flutter/material.dart';

import '../online.dart';
import 'net_err.dart';
import '../api.dart';
import '../batch.dart';
import '../discover_filter.dart';
import '../store.dart';
import '../study_focus.dart';
import '../ui.dart';
import '../widgets.dart';
import 'at_page.dart';
import 'video_menu.dart';
import 'toy_page.dart';
import 'notebook_page.dart';
import '../adapt.dart';
import '../plat.dart';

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

class _DiscoverTabState extends State<DiscoverTab> with BackOnline {
  @override
  bool get stuck => _err.isNotEmpty;
  @override
  void again() => _more();

  _Src _src = _Src.rcmd;
  final Map<_Src, List<VideoItem>> _lists = {
    for (final s in _Src.values) s: [],
  };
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

  DiscoverFilter get _filter => DiscoverFilter(
    dur: Store.I.dfDur,
    minPlay: Store.I.dfMinPlay,
    block: Store.I.dfBlock,
    order: Store.I.dfOrder,
    days: Store.I.integer('dfDays', 0),
  );

  /// 筛选后真正显示的
  List<VideoItem> get _shown {
    final no = Store.I.notInterested; // v1.3：点过「不感兴趣」的不再显示
    return _filter.apply(
      no.isEmpty ? _items : _items.where((v) => !no.contains(v.bvid)).toList(),
    );
  }

  /// v1.5：专注模式藏起推荐和热门，只留搜索
  bool get _focusOn => StudyFocus.I.feedHidden;

  void _onFocus() {
    if (!mounted) return;
    if (_focusOn && _src != _Src.search) _src = _Src.search;
    setState(() {});
  }

  @override
  void initState() {
    super.initState();
    if (_focusOn) _src = _Src.search;
    StudyFocus.I.addListener(_onFocus);
    _scroll.addListener(() {
      if (_scroll.position.pixels > _scroll.position.maxScrollExtent - 400)
        _more();
    });
    DiscoverTab.wantSearch.addListener(_onWantSearch);
    DiscoverTab.searchText.addListener(_onSearchText);
  }

  /// 第一次真的翻到这一页才去要推荐：开机时它藏在后面先建好了，
  /// 那会儿主页的「在线看」已经要过一批，不用两边各问一次 B站
  bool _asked = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_asked || !TickerMode.valuesOf(context).enabled) return;
    _asked = true;
    _more();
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
    _syncDock(false);
    DiscoverTab.wantSearch.removeListener(_onWantSearch);
    DiscoverTab.searchText.removeListener(_onSearchText);
    StudyFocus.I.removeListener(_onFocus);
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
        _Src.search => await api.search(_keyword, pn, order: Store.I.dfOrder),
      };
      _page[src] = pn;
      final seen = _lists[src]!.map((v) => v.aid).toSet();
      final fresh = got.where((v) => seen.add(v.aid)).toList();
      _lists[src]!.addAll(fresh);
      if (got.isEmpty || (src != _Src.rcmd && pn >= 10)) _end[src] = true;
    } on ApiError catch (e) {
      _err = e.isRiskControl ? '被 B站风控了（${e.code}），过一会儿再试' : '加载失败：$e';
    } catch (e) {
      _err = friendly(e);
    }
    if (mounted) setState(() => _loading = false);
  }

  void _switch(_Src s) {
    if (s == _src) return;
    setState(() => _src = s);
    if (_items.isEmpty) _more();
  }

  Future<void> _menu(VideoItem v) async {
    await videoMenu(context, v, widget.myMid);
    if (mounted) setState(() {}); // 点了不感兴趣、屏蔽 UP 的马上拿掉
  }

  static OutlineInputBorder _pill(BuildContext c, bool on) =>
      OutlineInputBorder(
        borderRadius: BorderRadius.circular(Rd.pill),
        borderSide: BorderSide(
          color: on ? Theme.of(c).colorScheme.primary : glassEdge(c),
        ),
      );

  /// 选了视频：底栏让给操作栏
  bool _dockOff = false;
  void _syncDock(bool off) {
    if (_dockOff == off) return;
    _dockOff = off;
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => MzShell.hideDock.value += off ? 1 : -1,
    );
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

  Future<void> _openFilter() async {
    final oldOrder = Store.I.dfOrder;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: Plat.ios, // 别伸到刘海底下，不然抓不到上面那道横条、关不掉
      showDragHandle: true,
      builder: (_) => const DiscoverFilterSheet(),
    );
    if (!mounted) return;
    setState(() {});
    // 搜索排序变了 → 重新搜一次
    if (Store.I.dfOrder != oldOrder && _keyword.isNotEmpty) {
      _lists[_Src.search] = [];
      _page[_Src.search] = 0;
      _end[_Src.search] = false;
      if (_src == _Src.search) _more();
    }
  }

  @override
  Widget build(BuildContext context) {
    final shown = _shown;
    final cs = Theme.of(context).colorScheme;
    final selecting = _sel.isNotEmpty;
    // 切到别的标签页时（动画停着）把底栏还回去
    _syncDock(selecting && TickerMode.valuesOf(context).enabled);
    final on = headTone(context, context.mz.data).on;
    final bottom = MediaQuery.paddingOf(context).bottom; // 磨砂底栏（含多选操作栏）占的高度
    final srcs = _focusOn ? const [_Src.search] : _Src.values;

    void pick(VideoItem v) => setState(
      () => _sel.containsKey(v.aid) ? _sel.remove(v.aid) : _sel[v.aid] = v,
    );
    // 推荐、热门开头放一张大图
    final hero = _src != _Src.search && shown.length > 4;
    final rest = hero ? shown.sublist(1) : shown;

    return Scaffold(
      backgroundColor: Colors.transparent,
      extendBody: true,
      body: Stack(
        children: [
          Column(
            children: [
              MzHead(
                hue: context.mz.data,
                padding: const EdgeInsets.only(top: 6, bottom: 12),
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(8, 0, 16, 10),
                      child: Row(
                        children: [
                          if (MzShell.of(context) case final shell?)
                            GlassButton(
                              icon: Icons.menu_rounded,
                              tooltip: '菜单',
                              fg: on,
                              onTap: shell.openMenu,
                            )
                          else
                            const SizedBox(width: 8),
                          const SizedBox(width: 4),
                          Expanded(
                            child: TextField(
                              controller: _kw,
                              focusNode: _focus,
                              textInputAction: TextInputAction.search,
                              decoration: InputDecoration(
                                hintText: _focusOn
                                    ? '搜网课，比如：高中物理 动量守恒'
                                    : tightText(context)
                                    ? '搜视频'
                                    : '搜视频、UP、网课',
                                hintMaxLines: 1,
                                isDense: true,
                                contentPadding: const EdgeInsets.symmetric(
                                  vertical: 13,
                                ),
                                border: _pill(context, false),
                                enabledBorder: _pill(context, false),
                                focusedBorder: _pill(context, true),
                                prefixIcon: Icon(
                                  Icons.search_rounded,
                                  color: cs.primary,
                                ),
                                suffixIcon: IconButton(
                                  tooltip: '搜',
                                  icon: const Icon(Icons.arrow_forward_rounded),
                                  onPressed: () => _submit(_kw.text),
                                ),
                              ),
                              onSubmitted: _submit,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: _focusOn
                          ? Align(
                              alignment: Alignment.centerLeft,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 8,
                                ),
                                child: Text(
                                  '专注中：推荐、热门先藏起来了',
                                  style: Ty.sub(context, color: on),
                                ),
                              ),
                            )
                          : Row(
                              children: [
                                Expanded(
                                  child: MzSeg(
                                    labels: [
                                      '推荐',
                                      '热门',
                                      _keyword.isEmpty ? '搜索' : '「$_keyword」',
                                    ],
                                    index: srcs.indexOf(_src),
                                    onTap: (i) => _switch(srcs[i]),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                // v1.5.0：B站 Toy 小游戏 / 测试，单独一页
                                Tooltip(
                                  message: 'Toy 小游戏',
                                  child: MzPress(
                                    scale: 0.9,
                                    onTap: () => Navigator.push(
                                      context,
                                      MaterialPageRoute(
                                        builder: (_) => const ToyHubPage(),
                                      ),
                                    ),
                                    child: MzIcon(
                                      Icons.sports_esports_rounded,
                                      hue: context.mz.ai,
                                      solid: true,
                                      size: 42,
                                    ),
                                  ),
                                ),
                              ],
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
                      ? '已选 ${_sel.length} 个（可跨标签页）· 点卡片接着选'
                      : _filter.isOn
                      ? Plat.words(
                          '筛出 ${shown.length} / ${_items.length} 个 · 点开就看',
                        )
                      : Plat.words('点开就看，勾框选中，长按更多'),
                  actions: [
                    if (selecting)
                      TextButton(
                        onPressed: () => setState(_sel.clear),
                        child: const Text('清空'),
                      )
                    else
                      TextButton(
                        onPressed: shown.isEmpty
                            ? null
                            : () => setState(
                                () => _sel.addAll({
                                  for (final v in shown) v.aid: v,
                                }),
                              ),
                        child: const Text('全选已加载'),
                      ),
                    IconButton(
                      key: const ValueKey('dfButton'),
                      tooltip: '筛选',
                      icon: Badge(
                        isLabelVisible: _filter.isOn,
                        smallSize: 7,
                        child: const Icon(Icons.filter_list, size: 20),
                      ),
                      onPressed: _openFilter,
                    ),
                    IconButton(
                      tooltip: '换一批',
                      icon: const Icon(Icons.refresh, size: 20),
                      onPressed: _loading ? null : () => _more(reset: true),
                    ),
                  ],
                ),
              ),
              if (_err.isNotEmpty && shown.isNotEmpty)
                NetErr(_err, slim: true, onAgain: _more),
              Expanded(
                child: shown.isEmpty
                    ? _loading
                          ? MzGridSkel(delegate: videoGridDelegate(context))
                          : CenterScroll(
                              child: Padding(
                                padding: EdgeInsets.only(bottom: bottom),
                                child: _items.isNotEmpty
                                    ? MzEmpty(
                                        icon: Icons.filter_alt_outlined,
                                        sticker: 'search',
                                        title: '全被筛掉了',
                                        sub:
                                            '加载的 ${_items.length} 个都不符合，改改筛选或往下加载',
                                        action: '改筛选',
                                        onAction: _openFilter,
                                      )
                                    : _err.isNotEmpty
                                    ? NetErr(_err, onAgain: _more)
                                    : _src == _Src.search
                                    ? MzEmpty(
                                        icon: Icons.search_rounded,
                                        sticker: 'search',
                                        title: _focusOn
                                            ? '搜你要学的课吧'
                                            : '输入关键词搜一搜',
                                        sub: _focusOn
                                            ? '专注中，推荐和热门先藏起来了'
                                            : 'UP 名字、歌名、知识点都行',
                                      )
                                    : MzEmpty(
                                        icon: Icons.refresh_rounded,
                                        sticker: 'oops',
                                        title: '没有内容',
                                        sub: '换一批试试',
                                        action: '换一批',
                                        onAction: () => _more(reset: true),
                                      ),
                              ),
                            )
                    : RefreshIndicator(
                        onRefresh: () => _more(reset: true),
                        child: CustomScrollView(
                          controller: _scroll,
                          slivers: [
                            if (hero)
                              SliverToBoxAdapter(
                                child: Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    12,
                                    4,
                                    12,
                                    12,
                                  ),
                                  child: VideoHero(
                                    shown.first,
                                    selected: _sel.containsKey(shown.first.aid),
                                    picking: selecting,
                                    onTap: () =>
                                        watchVideo(context, shown.first),
                                    onPick: () => pick(shown.first),
                                    onLongPress: () => _menu(shown.first),
                                  ),
                                ),
                              ),
                            SliverPadding(
                              padding: const EdgeInsets.fromLTRB(12, 0, 12, 0),
                              sliver: SliverGrid.builder(
                                gridDelegate: videoGridDelegate(context),
                                itemCount: rest.length,
                                itemBuilder: (_, i) {
                                  final v = rest[i];
                                  final on = _sel.containsKey(v.aid);
                                  return VideoCard(
                                    v,
                                    showUp: true,
                                    selected: on,
                                    picking: selecting,
                                    onTap: () => watchVideo(context, v),
                                    onPick: () => pick(v),
                                    onLongPress: () => _menu(v),
                                  );
                                },
                              ),
                            ),
                            SliverToBoxAdapter(
                              child: listFooter(
                                context,
                                loading: _loading,
                                end: _end[_src]!,
                              ),
                            ),
                            SliverToBoxAdapter(
                              child: SizedBox(height: bottom + 16),
                            ),
                          ],
                        ),
                      ),
              ),
            ],
          ),
        ],
      ),
      bottomNavigationBar: selecting
          ? SelectionBar(
              onAct: _act,
              onDownload: _download,
              onAt: _at,
              onStudy: () => studyPicked(context, _picked),
              count: _sel.length,
            )
          : null,
    );
  }
}

/// 筛选面板：改了马上存，关掉面板就生效
class DiscoverFilterSheet extends StatefulWidget {
  const DiscoverFilterSheet({super.key});
  @override
  State<DiscoverFilterSheet> createState() => _DiscoverFilterSheetState();
}

class _DiscoverFilterSheetState extends State<DiscoverFilterSheet> {
  late final _block = TextEditingController(text: Store.I.dfBlock);

  @override
  void dispose() {
    Store.I.dfBlock = _block.text.trim();
    _block.dispose();
    super.dispose();
  }

  Widget _title(String t) => Padding(
    padding: const EdgeInsets.fromLTRB(0, 12, 0, 6),
    child: Text(t, style: Theme.of(context).textTheme.titleSmall),
  );

  @override
  Widget build(BuildContext context) {
    final st = Store.I;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        16,
        0,
        16,
        16 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('筛选', style: Theme.of(context).textTheme.titleMedium),
            const Text('只筛已经加载出来的视频；排序只对搜索有用'),
            _title('时长'),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (var i = 0; i < DiscoverFilter.durLabels.length; i++)
                  ChoiceChip(
                    label: Text(DiscoverFilter.durLabels[i]),
                    selected: st.dfDur == i,
                    onSelected: (_) => setState(() => st.dfDur = i),
                  ),
              ],
            ),
            _title('播放量'),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final e in DiscoverFilter.playLabels.entries)
                  ChoiceChip(
                    label: Text(e.value),
                    selected: st.dfMinPlay == e.key,
                    onSelected: (_) => setState(() => st.dfMinPlay = e.key),
                  ),
              ],
            ),
            _title('发布时间'),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final e in DiscoverFilter.dayLabels.entries)
                  ChoiceChip(
                    label: Text(e.value),
                    selected: st.integer('dfDays', 0) == e.key,
                    onSelected: (_) async {
                      await st.setInteger('dfDays', e.key);
                      setState(() {});
                    },
                  ),
              ],
            ),
            _title('搜索排序'),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final e in DiscoverFilter.orderLabels.entries)
                  ChoiceChip(
                    label: Text(e.value),
                    selected: st.dfOrder == e.key,
                    onSelected: (_) => setState(() => st.dfOrder = e.key),
                  ),
              ],
            ),
            _title('屏蔽词'),
            TextField(
              key: const ValueKey('dfBlock'),
              controller: _block,
              decoration: const InputDecoration(
                hintText: '标题或 UP 主含这些词就不显示，空格分开',
                border: OutlineInputBorder(),
                isDense: true,
              ),
              onChanged: (v) => st.dfBlock = v.trim(),
            ),
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () {
                  st.dfDur = 0;
                  st.dfMinPlay = 0;
                  st.dfOrder = '';
                  st.setInteger('dfDays', 0);
                  _block.clear();
                  st.dfBlock = '';
                  setState(() {});
                },
                child: const Text('全部清掉'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
