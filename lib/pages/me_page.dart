import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../online.dart';
import 'net_err.dart';
import '../api.dart';
import '../batch.dart';
import '../dl_rules.dart';
import '../ui.dart';
import '../widgets.dart';
import 'at_page.dart';
import 'courses_page.dart';
import 'pgc_page.dart';
import 'video_menu.dart';
import 'home_tab.dart' show squareFace, wanText;
import '../catfood.dart';
import 'notebook_page.dart';
import '../adapt.dart';
import '../desk_keys.dart';
import '../plat.dart';

// ======================= 分页抽象 =======================

/// 一个「能一页页往下翻」的视频来源：历史 / 投币 / 点赞 / 收藏夹 / 合集 / 投稿 都套这一层
abstract class Feed {
  final List<VideoItem> items = [];
  bool hasMore = true;
  int? total;
  String note = '';

  /// 取下一页，顺便更新 hasMore / total
  Future<List<VideoItem>> fetch();

  /// 下拉刷新：从头再来
  void reset() {
    items.clear();
    hasMore = true;
    total = null;
    note = '';
  }

  Future<void> next() async {
    // 有的页面整页都被过滤掉（比如历史里全是直播 / 专栏），那就再往后翻两页
    for (var tries = 0; hasMore && tries < 3; tries++) {
      if (tries > 0) await Future.delayed(const Duration(milliseconds: 600));
      final got = await fetch();
      final seen = items.map((e) => e.aid).toSet();
      final fresh = got.where((v) => seen.add(v.aid)).toList();
      items.addAll(fresh);
      if (fresh.isNotEmpty) return;
    }
  }

  /// 一直翻到底（每页之间歇 1~2 秒，免得被风控）
  Future<void> all({bool Function()? cancelled, VoidCallback? onStep}) async {
    final rnd = Random();
    while (hasMore && cancelled?.call() != true) {
      await next();
      onStep?.call();
      if (hasMore)
        await Future.delayed(Duration(milliseconds: 900 + rnd.nextInt(900)));
    }
  }
}

/// 按页码翻：load(pn) 返回 (这一页, 还有没有, 总数)
class PageFeed extends Feed {
  final Future<(List<VideoItem>, bool, int?)> Function(int pn) load;
  int _pn = 1;
  PageFeed(this.load);

  @override
  void reset() {
    super.reset();
    _pn = 1;
  }

  @override
  Future<List<VideoItem>> fetch() async {
    final (list, more, tot) = await load(_pn);
    _pn++;
    if (tot != null) total = tot;
    hasMore = more && list.isNotEmpty;
    return list;
  }
}

/// 观看历史：按游标翻
class HistoryFeed extends Feed {
  int _max = 0, _at = 0;

  @override
  void reset() {
    super.reset();
    _max = 0;
    _at = 0;
  }

  @override
  Future<List<VideoItem>> fetch() async {
    final (list, m, a) = await BiliApi.I.historyPage(_max, _at);
    hasMore = m > 0 && (m != _max || a != _at);
    _max = m;
    _at = a;
    return list;
  }
}

/// 自己的投稿：直接复用 UP 页的分页器（被风控时自动改走动态）
class PosterFeed extends Feed {
  final int mid;
  VideoPager pager;
  PosterFeed(this.mid) : pager = VideoPager(mid);

  @override
  void reset() {
    super.reset();
    pager = VideoPager(mid);
  }

  @override
  Future<List<VideoItem>> fetch() async {
    final l = await pager.next();
    hasMore = pager.hasMore;
    total = pager.total;
    note = pager.usingFallback ? '空间接口被拦，改用动态列表，可能缺少很老的视频' : '';
    return l;
  }
}

// 最近投币 / 点赞：B站只给最近一批（不分页），一次拿完
Feed coinFeed(int mid) => PageFeed((pn) async {
  final l = await BiliApi.I.coinArc(mid);
  return (l, false, l.length);
});

/// 稍后再看：B站 一次给全部，不分页
Feed toViewFeed() => PageFeed((pn) async {
  final (l, n) = await BiliApi.I.toView();
  return (l, false, n);
});

Feed likeFeed(int mid) => PageFeed((pn) async {
  final l = await BiliApi.I.likeArc(mid);
  return (l, false, l.length);
});

Feed folderFeed(FavFolder f) => f.isSeason
    ? PageFeed((pn) async {
        final (l, c) = await BiliApi.I.seasonMedias(f.id, pn);
        return (l, pn * 20 < c, c);
      })
    : PageFeed((pn) async {
        final (l, more) = await BiliApi.I.favMedias(f.id, pn);
        return (l, more, f.count);
      });

String _errText(Object e) {
  if (e is ApiError) {
    if (e.isRiskControl) return '被 B站风控了（${e.code}），过一会儿再下拉试试';
    return '加载失败：$e';
  }
  return friendly(e);
}

// ======================= 我的主页 =======================

class MePage extends StatefulWidget {
  final NavInfo nav;
  final NavStat? stat;
  const MePage({super.key, required this.nav, this.stat});

  @override
  State<MePage> createState() => _MePageState();
}

class _MePageState extends State<MePage> with BackOnline {
  @override
  bool get stuck => _stat == null;
  @override
  void again() => _loadStat();

  late NavStat? _stat = widget.stat;
  late final int mid = widget.nav.mid;
  late final Feed _history = HistoryFeed();
  late final Feed _toView = toViewFeed();
  late final Feed _coins = coinFeed(mid);
  late final Feed _likes = likeFeed(mid);
  late final Feed _posts = PosterFeed(mid);

  static const _tabs = [
    '历史',
    '稍后再看',
    '投币',
    '点赞',
    '收藏夹',
    '订阅合集',
    '我的投稿',
    '已购课程',
    '追番',
  ];

  @override
  void initState() {
    super.initState();
    if (_stat == null) _loadStat();
  }

  void _loadStat() => BiliApi.I.navStat().then((s) {
    if (mounted) setState(() => _stat = s);
  }, onError: (_) {});

  @override
  Widget build(BuildContext context) {
    final nav = widget.nav;
    final s = _stat;
    final top = MediaQuery.paddingOf(context).top;
    // 四格等宽，数字太长就缩小（衬线体比原来的粗黑体宽）
    final tone = headTone(context, context.mz.home);
    Widget stat(String v, String t) => Expanded(
      child: Padding(
        padding: const EdgeInsets.only(right: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(v, style: Ty.num(26, color: tone.on)),
            ),
            Text(
              t,
              style: TextStyle(
                color: tone.on.withValues(alpha: 0.8),
                fontSize: 12,
              ),
            ),
          ],
        ),
      ),
    );
    return DefaultTabController(
      length: _tabs.length,
      child: Scaffold(
        body: AnnotatedRegion<SystemUiOverlayStyle>(
          value: headBars(context, tone.on),
          child: Backdrop(
            color: context.tint.plum,
            height: 260,
            child: Column(
              children: [
                ColoredBox(
                  color: tone.bg,
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: RepaintBoundary(
                          child: ClipRect(
                            child: CustomPaint(
                              painter: TabbyPainter(
                                tone.stripe,
                                reach: 0.5,
                                count: 5,
                                width: 26,
                              ),
                            ),
                          ),
                        ),
                      ),
                      Padding(
                        padding: EdgeInsets.fromLTRB(8, top + 6, 20, 16),
                        child: Column(
                          children: [
                            Row(
                              children: [
                                IconButton(
                                  tooltip: '返回',
                                  icon: Icon(
                                    Icons.arrow_back_rounded,
                                    color: tone.on,
                                  ),
                                  onPressed: () => Navigator.maybePop(context),
                                ),
                                const SizedBox(width: 6),
                                Padding(
                                  padding: const EdgeInsets.only(top: 10),
                                  child: DecoratedBox(
                                    decoration: ShapeDecoration(
                                      shape: const EarsBorder(
                                        radius: 21,
                                        ear: 10,
                                      ),
                                      color: context.mz.onFur,
                                    ),
                                    child: Padding(
                                      padding: const EdgeInsets.all(3),
                                      child: Hero(
                                        tag: 'me-face',
                                        child: ClipRRect(
                                          borderRadius: BorderRadius.circular(
                                            18,
                                          ),
                                          child: SizedBox.square(
                                            dimension: 58,
                                            child: squareFace(
                                              context,
                                              nav.face,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 14),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        nav.uname,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: Ty.title(
                                          context,
                                          32,
                                          color: tone.on,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      fitText(
                                        Text(
                                          'LV${nav.level} · UID ${nav.mid}',
                                          style: TextStyle(
                                            color: tone.on.withValues(
                                              alpha: 0.8,
                                            ),
                                            fontSize: 13,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 14),
                            Padding(
                              padding: const EdgeInsets.only(left: 12),
                              child: MediaQuery.withClampedTextScaling(
                                maxScaleFactor: 1.2,
                                child: Row(
                                  children: [
                                    stat(
                                      s == null ? '-' : wanText(s.follower),
                                      '粉丝',
                                    ),
                                    stat(
                                      s == null ? '-' : wanText(s.following),
                                      '关注',
                                    ),
                                    stat(
                                      s == null ? '-' : wanText(s.dynamics),
                                      '动态',
                                    ),
                                    stat(
                                      nav.money % 1 == 0
                                          ? nav.money.toStringAsFixed(0)
                                          : nav.money.toStringAsFixed(1),
                                      '硬币',
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 4),
                TabBar(
                  isScrollable: true,
                  tabAlignment: TabAlignment.start,
                  dividerColor: Colors.transparent,
                  labelColor: Theme.of(context).colorScheme.surface,
                  unselectedLabelColor: Theme.of(
                    context,
                  ).colorScheme.onSurfaceVariant,
                  labelStyle: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                  unselectedLabelStyle: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                  indicatorSize: TabBarIndicatorSize.tab,
                  splashBorderRadius: BorderRadius.circular(999),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 6,
                  ),
                  labelPadding: const EdgeInsets.symmetric(horizontal: 14),
                  indicator: ShapeDecoration(
                    color: Theme.of(context).colorScheme.onSurface,
                    shape: const SlantBorder(radius: 11),
                  ),
                  tabs: [
                    for (final t in _tabs)
                      Tab(text: t, height: tallFor(context, 36)),
                  ],
                ),
                Expanded(
                  child: TabBarView(
                    children: [
                      FeedView(
                        tab: 0,
                        feed: _history,
                        myMid: mid,
                        showUp: true,
                        empty: '还没有观看记录（或者历史记录被关掉了）',
                      ),
                      FeedView(
                        tab: 1,
                        feed: _toView,
                        myMid: mid,
                        showUp: true,
                        empty: '稍后再看是空的',
                      ),
                      FeedView(
                        tab: 2,
                        feed: _coins,
                        myMid: mid,
                        showUp: true,
                        empty: '最近没有投过币',
                      ),
                      FeedView(
                        tab: 3,
                        feed: _likes,
                        myMid: mid,
                        showUp: true,
                        empty: '最近没有点过赞',
                      ),
                      FolderTab(mid: mid, collected: false),
                      FolderTab(mid: mid, collected: true),
                      FeedView(
                        tab: 6,
                        feed: _posts,
                        myMid: mid,
                        empty: '还没有投稿',
                      ),
                      const CoursesTab(),
                      PgcFollowTab(mid: mid),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ======================= 视频列表（多选 + 一键下载） =======================

/// v1.3：列表里每个 UP 主有几个视频，多的在前
List<(String, int)> upCounts(List<VideoItem> items) {
  final m = <String, int>{};
  for (final v in items) {
    if (v.upName.isEmpty) continue;
    m[v.upName] = (m[v.upName] ?? 0) + 1;
  }
  final out = [for (final e in m.entries) (e.key, e.value)];
  out.sort(
    (a, b) => b.$2 != a.$2 ? b.$2.compareTo(a.$2) : a.$1.compareTo(b.$1),
  );
  return out;
}

class FeedView extends StatefulWidget {
  final Feed feed;
  final int myMid;
  final bool showUp;
  final String empty;

  /// v1.4.0：从收藏夹 / 合集下载时放进同名子文件夹；[numbered] = 按列表顺序编号（合集用）
  final String group;
  final bool numbered;

  /// 放在好几个标签里时是第几个（按返回时要知道眼前是不是它）
  final int? tab;
  const FeedView({
    super.key,
    this.tab,
    required this.feed,
    required this.myMid,
    this.showUp = false,
    this.empty = '这里空空的',
    this.group = '',
    this.numbered = false,
  });

  @override
  State<FeedView> createState() => _FeedViewState();
}

class _FeedViewState extends State<FeedView>
    with AutomaticKeepAliveClientMixin, BackOnline {
  @override
  bool get stuck => _err.isNotEmpty;
  @override
  void again() => _more();

  final Set<int> _sel = {};
  final _scroll = ScrollController();
  bool _loading = false;
  bool _loadingAll = false;
  String _err = '';

  Feed get _feed => widget.feed;
  List<VideoItem> get _items => _feed.items;

  /// v1.3：按 UP 主分组看（null = 全部）
  String? _up;
  List<VideoItem> get _shown =>
      _up == null ? _items : _items.where((v) => v.upName == _up).toList();
  List<VideoItem> get _picked => tagGroup(
    _items.where((v) => _sel.contains(v.aid)).toList(),
    widget.group,
    order: widget.numbered ? _items : null,
  );

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (_scroll.position.pixels > _scroll.position.maxScrollExtent - 400)
        _more();
    });
    if (_items.isEmpty) afterRouteIn(context, _more);
  }

  @override
  void dispose() {
    _loadingAll = false;
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _more() async {
    if (_loading || !_feed.hasMore) return;
    setState(() {
      _loading = true;
      _err = '';
    });
    try {
      await _feed.next();
    } catch (e) {
      _err = _errText(e);
    }
    if (mounted) setState(() => _loading = false);
  }

  /// 翻到底再全选；已经全选了就取消
  Future<void> _selectAll() async {
    if (_sel.length == _items.length && !_feed.hasMore) {
      setState(_sel.clear);
      return;
    }
    if (_feed.hasMore) {
      setState(() => _loadingAll = true);
      try {
        while (_feed.hasMore && mounted && _loadingAll) {
          await _more();
          if (_err.isNotEmpty) break;
          await Future.delayed(const Duration(milliseconds: 1100));
        }
      } finally {
        if (mounted) setState(() => _loadingAll = false);
      }
    }
    if (mounted) setState(() => _sel.addAll(_shown.map((v) => v.aid)));
  }

  void _done(String s) {
    setState(_sel.clear);
    toast(context, s);
  }

  Future<void> _act(JobKind kind) async {
    final vs = _picked;
    if (vs.isEmpty) return;
    if (!await confirmBatch(context, vs.length, [kind])) return;
    final n = Batch.I.add(vs, kind);
    if (mounted) _done('已加入 $n 个任务，去「任务」页看进度');
  }

  Future<void> _download() async {
    final n = await downloadFlow(context, _picked);
    if (n == null || !mounted) return;
    _done('已加入 $n 个下载任务，去「任务」页看进度');
  }

  Future<void> _at() async {
    final vs = _picked;
    if (vs.isEmpty) return;
    final n = await atFlow(context, vs, widget.myMid);
    if (n == null || !mounted) return;
    _done('已排队 $n 条评论，会慢慢发，去「任务」页看进度');
  }

  Future<void> _reload() async {
    if (_loading || _loadingAll) return;
    _sel.clear();
    _feed.reset();
    await _more();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final cs = Theme.of(context).colorScheme;
    final selecting = _sel.isNotEmpty;
    final total = _feed.total;
    final hint = [
      if (selecting)
        '已选 ${_sel.length}'
      else if (total != null)
        '共 $total 个'
      else
        '已加载 ${_items.length} 个',
      if (!selecting && total != null) '已加载 ${_items.length}',
      if (_feed.note.isNotEmpty) _feed.note,
      if (_loadingAll) '· 正在加载全部…',
      if (!_loadingAll && _items.isNotEmpty)
        selecting ? '· 点卡片接着选，清空后点开就看' : Plat.words('· 点开就看，勾小框选中，长按更多'),
    ].join(' ');
    final Widget body;
    if (_items.isEmpty && (_loading || _loadingAll)) {
      body = const Center(child: CatLoading());
    } else if (_items.isEmpty) {
      body = RefreshIndicator(
        onRefresh: _reload,
        child: ListView(
          children: [
            SizedBox(height: _err.isNotEmpty ? 40 : 120),
            Center(
              child: _err.isNotEmpty
                  ? NetErr(_err, onAgain: _more)
                  : CatText(
                      sticker: 'box',
                      widget.empty,
                      textAlign: TextAlign.center,
                      style: TextStyle(color: cs.onSurfaceVariant),
                    ),
            ),
          ],
        ),
      );
    } else {
      body = RefreshIndicator(
        onRefresh: _reload,
        child: CustomScrollView(
          controller: _scroll,
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            if (widget.showUp && upCounts(_items).length > 1)
              SliverToBoxAdapter(
                child: SizedBox(
                  height: tallFor(context, 48),
                  child: HDrag(
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.fromLTRB(12, 6, 12, 2),
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: ChoiceChip(
                            label: const Text('全部 UP'),
                            selected: _up == null,
                            onSelected: (_) => setState(() => _up = null),
                          ),
                        ),
                        for (final (name, n) in upCounts(_items).take(30))
                          Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: ChoiceChip(
                              label: Text('$name $n'),
                              selected: _up == name,
                              onSelected: (_) => setState(
                                () => _up = _up == name ? null : name,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
              sliver: SliverGrid.builder(
                gridDelegate: videoGridDelegate(context),
                itemCount: _shown.length,
                itemBuilder: (_, i) {
                  final v = _shown[i];
                  final on = _sel.contains(v.aid);
                  return StaggerIn(
                    index: CardGridDelegate.popOrder(
                      i,
                      CardGridDelegate.colsFor(
                        MediaQuery.sizeOf(context).width - 24,
                      ),
                    ),
                    child: VideoCard(
                      v,
                      showUp: widget.showUp,
                      selected: on,
                      picking: selecting,
                      onTap: () => watchVideo(context, v),
                      onPick: () => setState(
                        () => on ? _sel.remove(v.aid) : _sel.add(v.aid),
                      ),
                      onLongPress: () => videoMenu(context, v, widget.myMid),
                    ),
                  );
                },
              ),
            ),
            if (_err.isNotEmpty)
              SliverToBoxAdapter(
                child: NetErr(_err, slim: true, onAgain: _more),
              ),
            SliverToBoxAdapter(
              child: listFooter(
                context,
                loading: _loading,
                end: !_feed.hasMore,
              ),
            ),
            SliverToBoxAdapter(
              child: SizedBox(
                height: MediaQuery.paddingOf(context).bottom + 96,
              ),
            ),
          ],
        ),
      );
    }
    return PickBack(
      picking: selecting,
      tab: widget.tab,
      onClear: () => setState(_sel.clear),
      child: Stack(
        children: [
          Column(
            children: [
              HintBar(
                hint,
                actions: [
                  if (selecting)
                    IconButton(
                      tooltip: '取消选择',
                      icon: const Icon(Icons.close_rounded),
                      onPressed: () => setState(_sel.clear),
                    ),
                  if (_loadingAll)
                    TextButton(
                      onPressed: () => setState(() => _loadingAll = false),
                      child: const Text('停止'),
                    )
                  else
                    TextButton.icon(
                      icon: const Icon(Icons.select_all, size: 18),
                      label: Text(
                        _items.isNotEmpty &&
                                _sel.length == _items.length &&
                                !_feed.hasMore
                            ? '全不选'
                            : '全选',
                      ),
                      onPressed: _items.isEmpty ? null : _selectAll,
                    ),
                ],
              ),
              Expanded(child: body),
            ],
          ),
          // 选中后，操作栏从底下弹上来
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: IgnorePointer(
              ignoring: !selecting,
              child: AnimatedSlide(
                offset: selecting ? Offset.zero : const Offset(0, 1.5),
                duration: const Duration(milliseconds: 380),
                curve: selecting ? Curves.easeOutBack : Curves.easeInCubic,
                child: AnimatedOpacity(
                  opacity: selecting ? 1 : 0,
                  duration: const Duration(milliseconds: 220),
                  child: SelectionBar(
                    onAct: _act,
                    onDownload: _download,
                    onAt: _at,
                    onStudy: () => studyPicked(context, _picked),
                    count: _sel.length,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ======================= 收藏夹 / 订阅合集 =======================

class FolderTab extends StatefulWidget {
  final int mid;
  final bool collected; // false = 自己建的收藏夹；true = 订阅的合集 / 收藏夹
  const FolderTab({super.key, required this.mid, required this.collected});

  @override
  State<FolderTab> createState() => _FolderTabState();
}

class _FolderTabState extends State<FolderTab>
    with AutomaticKeepAliveClientMixin, BackOnline {
  @override
  bool get stuck => _err.isNotEmpty;
  @override
  void again() => _load();

  final List<FavFolder> _list = [];
  bool _loading = false;
  bool _more = true;
  int _pn = 1;
  String _err = '';

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool reset = false}) async {
    if (_loading) return;
    if (reset) {
      _list.clear();
      _pn = 1;
      _more = true;
    }
    if (!_more) return;
    setState(() {
      _loading = true;
      _err = '';
    });
    try {
      if (widget.collected) {
        final (l, more) = await BiliApi.I.collectedFolders(widget.mid, _pn);
        _pn++;
        _list.addAll(l);
        _more = more && l.isNotEmpty;
      } else {
        _list.addAll(await BiliApi.I.favFolders(widget.mid));
        _more = false;
      }
    } catch (e) {
      _err = _errText(e);
    }
    if (mounted) setState(() => _loading = false);
  }

  void _open(FavFolder f) => Navigator.push(
    context,
    MaterialPageRoute(
      builder: (_) => FolderPage(folder: f, myMid: widget.mid),
    ),
  );

  /// 一键下载整个收藏夹 / 合集：先翻完全部，再走下载选择
  Future<void> _downloadAll(FavFolder f) async {
    final vs = await loadAllWithDialog(context, folderFeed(f), f.title);
    if (vs == null || vs.isEmpty || !mounted) {
      if (vs != null && vs.isEmpty && mounted) toast(context, '这里面没有可下载的视频');
      return;
    }
    final n = await downloadFlow(
      context,
      tagGroup(vs, f.title, order: f.isSeason ? vs : null),
      extra: '来源：${f.isSeason ? '合集' : '收藏夹'}「${f.title}」',
    );
    if (n != null && mounted) toast(context, '已加入 $n 个下载任务，去「任务」页看进度');
  }

  /// v1.4-C3：整个收藏夹 / 合集做成学习笔记本
  Future<void> _studyAll(FavFolder f) async {
    final vs = await loadAllWithDialog(context, folderFeed(f), f.title);
    if (vs == null || !mounted) return;
    if (vs.isEmpty) {
      toast(context, '这里面没有视频');
      return;
    }
    await makeNotebook(context, vs, name: f.title);
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final cs = Theme.of(context).colorScheme;
    if (_list.isEmpty && _loading) return const Center(child: MzLoading());
    return RefreshIndicator(
      onRefresh: () => _load(reset: true),
      child: NotificationListener<ScrollNotification>(
        onNotification: (n) {
          if (n.metrics.pixels > n.metrics.maxScrollExtent - 300) _load();
          return false;
        },
        child: ListView.builder(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.fromLTRB(
            14,
            8,
            14,
            MediaQuery.paddingOf(context).bottom + 24,
          ),
          itemCount: _list.length + 1,
          itemBuilder: (context, i) {
            if (i == _list.length) {
              if (_err.isNotEmpty) {
                return Padding(
                  padding: EdgeInsets.only(top: _list.isEmpty ? 40 : 0),
                  child: NetErr(_err, slim: _list.isNotEmpty, onAgain: _load),
                );
              }
              if (_list.isEmpty && !_loading) {
                return Padding(
                  padding: const EdgeInsets.only(top: 120),
                  child: Center(
                    child: Text(
                      widget.collected ? '还没有订阅合集 / 收藏夹' : '还没有收藏夹',
                      style: TextStyle(color: cs.onSurfaceVariant),
                    ),
                  ),
                );
              }
              return listFooter(context, loading: _loading, end: !_more);
            }
            final f = _list[i];
            return StaggerIn(index: i, child: _tile(context, f));
          },
        ),
      ),
    );
  }

  Widget _tile(BuildContext context, FavFolder f) {
    final cs = Theme.of(context).colorScheme;
    final url = httpsImg(f.cover, '320w_200h_1c');
    final bg = cs.surfaceContainerHighest;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Ticket(
        cut: -64,
        onTap: () => _open(f),
        child: SizedBox(
          height: tallFor(context, 84),
          child: Row(
            children: [
              Padding(
                padding: const EdgeInsets.all(10),
                child: Hero(
                  tag: 'fav-${f.isSeason ? 's' : 'f'}${f.id}',
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: SizedBox(
                      width: 102,
                      height: 64,
                      child: url.isEmpty
                          ? Container(
                              color: bg,
                              child: const Icon(Icons.folder_outlined),
                            )
                          : Image.network(
                              url,
                              fit: BoxFit.cover,
                              errorBuilder: (_, _, _) => Container(
                                color: bg,
                                child: const Icon(Icons.folder_outlined),
                              ),
                            ),
                    ),
                  ),
                ),
              ),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      f.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      [
                        f.isSeason ? '合集' : '收藏夹',
                        '${f.count} 个',
                        if (f.upName.isNotEmpty) f.upName,
                      ].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: '做成学习笔记本',
                icon: Icon(Icons.school_outlined, color: cs.primary),
                onPressed: () => _studyAll(f),
              ),
              SizedBox(
                width: 64,
                child: IconButton(
                  tooltip: '一键下载整个${f.isSeason ? '合集' : '收藏夹'}',
                  icon: Icon(
                    Icons.download_for_offline_outlined,
                    color: cs.primary,
                    size: 28,
                  ),
                  onPressed: () => _downloadAll(f),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 收藏夹 / 合集里面的视频
class FolderPage extends StatefulWidget {
  final FavFolder folder;
  final int myMid;
  const FolderPage({super.key, required this.folder, required this.myMid});

  @override
  State<FolderPage> createState() => _FolderPageState();
}

class _FolderPageState extends State<FolderPage> {
  late final Feed _feed = folderFeed(widget.folder);

  @override
  Widget build(BuildContext context) {
    final f = widget.folder;
    final url = httpsImg(f.cover, '320w_200h_1c');
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: Row(
          children: [
            Hero(
              tag: 'fav-${f.isSeason ? 's' : 'f'}${f.id}',
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: SizedBox(
                  width: 48,
                  height: 30,
                  child: url.isEmpty
                      ? const Icon(Icons.folder_outlined)
                      : Image.network(
                          url,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) =>
                              const Icon(Icons.folder_outlined),
                        ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                f.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
      body: FeedView(
        feed: _feed,
        myMid: widget.myMid,
        showUp: true,
        empty: '这里面没有视频',
        group: f.title,
        numbered: f.isSeason,
      ),
    );
  }
}

/// 弹个进度框把整个列表翻完；取消返回 null
Future<List<VideoItem>?> loadAllWithDialog(
  BuildContext context,
  Feed feed,
  String title,
) async {
  var cancelled = false;
  final n = ValueNotifier<int>(0);
  Object? err;
  final done = feed
      .all(
        cancelled: () => cancelled,
        onStep: () => n.value = feed.items.length,
      )
      .catchError((Object e) {
        err = e;
      });
  final nav = Navigator.of(context);
  var open = true;
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => AlertDialog(
      scrollable: true,
      title: Text('正在拉取「$title」', maxLines: 2, overflow: TextOverflow.ellipsis),
      content: ValueListenableBuilder<int>(
        valueListenable: n,
        builder: (_, v, _) => Row(
          children: [
            const SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(strokeWidth: 2.5),
            ),
            const SizedBox(width: 16),
            Expanded(child: Text('已拿到 $v 个视频…\n每页之间会歇一下，防风控')),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () {
            cancelled = true;
            open = false;
            Navigator.pop(ctx);
          },
          child: const Text('取消'),
        ),
      ],
    ),
  );
  await done;
  if (open) nav.pop();
  n.dispose();
  if (cancelled) return null;
  if (err != null) {
    if (context.mounted) toast(context, _errText(err!));
    if (feed.items.isEmpty) return null;
  }
  return feed.items;
}
