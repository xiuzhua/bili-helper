// 主页上的「在线看」：搜索条下面横着一排推荐视频，点一下直接在线播，不用先去发现页、也不用先下载。
//  - 固定一批，翻到头就没了，不会越刷越多；想看别的自己点「换一批」
//  - 拿到的留在内存里：切标签、看完视频回来、往下滚了再滚上来，都不再问 B站
//  - 专注时不出现、也不去问；右上角小菜单能收起来，设置 → 外观 里再打开
import 'dart:async';

import 'package:flutter/material.dart';

import '../adapt.dart';
import '../api.dart';
import '../desk_keys.dart';
import '../discover_filter.dart';
import '../online.dart';
import '../store.dart';
import '../study_focus.dart';
import '../ui.dart';
import '../widgets.dart';
import 'player_page.dart';
import 'video_menu.dart';

/// 这一排的内容和开关。全 App 一份：主页和 AI 模式的「概览」看到的是同一批
class HomeWatch extends ChangeNotifier {
  HomeWatch._();
  static final HomeWatch I = HomeWatch._();

  /// 存「主页要不要放」的键，默认放
  static const key = 'homeWatch';

  /// 一批最多摆几个。多要来的几个留着补位：被筛掉、点了不感兴趣就顶上
  static const most = 12;

  static bool get shown => Store.I.flag(key, true);
  static void show(bool v) {
    Store.I.setFlag(key, v);
    I.notifyListeners();
  }

  /// 现在不该出现：自己关掉了，或者专注时藏推荐
  static bool get hidden => !shown || StudyFocus.I.feedHidden;

  List<VideoItem> _got = const [];
  int _rcmd = 0, _hot = 0; // 推荐、热门各要到第几批
  int? _mid; // 这一批是给谁推荐的
  DateTime? _at; // 上次去要的时间
  int _seq = 0; // 要到一半换了账号，旧的回话就不要了

  bool loading = false;

  /// 一个都没拿到。重试时先不改，拿到了才算好：免得这一排一会儿高一会儿矮
  bool failed = false;

  /// 拿到过，但可能全被筛掉了
  bool get got => _got.isNotEmpty;

  /// 真正摆出来的：筛选、屏蔽词、不感兴趣都和发现页一样
  List<VideoItem> get vids {
    final st = Store.I;
    final no = st.notInterested;
    return DiscoverFilter(
      dur: st.dfDur,
      minPlay: st.dfMinPlay,
      block: st.dfBlock,
      days: st.integer('dfDays'),
    ).apply([
      for (final v in _got)
        if (!no.contains(v.bvid)) v,
    ]).take(most).toList();
  }

  /// 该不该自己去要一批：还没要过、换了账号、上一批是半天前的。
  /// 刚失败过的等五分钟，别追着问
  bool due(int mid) {
    if (mid != _mid) return true;
    if (loading) return false;
    final at = _at;
    return at == null ||
        DateTime.now().difference(at) >
            (got ? const Duration(hours: 12) : const Duration(minutes: 5));
  }

  void ensure(int mid) {
    if (!due(mid)) return;
    if (Online.I.ok.value) {
      load(mid);
    } else if (!got && !failed) {
      // 明知没网就不去撞，网通了那一排会自己来要
      failed = true;
      notifyListeners();
    }
  }

  /// 去要一批新的。没要到时原来那批留着，返回 false
  Future<bool> load(int mid) async {
    if (loading && mid == _mid) return false;
    final my = ++_seq;
    if (mid != _mid) {
      _got = const [];
      failed = false;
    }
    _mid = mid;
    _at = DateTime.now();
    loading = true;
    notifyListeners();
    var l = const <VideoItem>[];
    try {
      l = await _fetch();
    } catch (_) {
      // 没网、被风控：下面当没拿到，主页别的东西不受影响
    }
    if (my != _seq) return false;
    loading = false;
    if (l.isNotEmpty) _got = l;
    failed = !got;
    notifyListeners();
    return l.isNotEmpty;
  }

  /// 推荐要不到（没登录、被风控）就拿热门顶上；没网就不白跑第二趟
  Future<List<VideoItem>> _fetch() async {
    try {
      final l = await BiliApi.I.recommend(++_rcmd);
      if (l.isNotEmpty) return l;
    } catch (e) {
      if (isOffline(e)) rethrow;
    }
    _hot = _hot % 5 + 1;
    return BiliApi.I.popular(_hot);
  }

  @visibleForTesting
  void reset() {
    _seq++;
    _got = const [];
    _rcmd = _hot = 0;
    _mid = null;
    _at = null;
    loading = failed = false;
  }
}

/// 一张卡多宽、里面的字给多高。加载前后都按这个留地方，不会跳
({double w, double list}) _sizeOf(BuildContext c) {
  final m = MediaQuery.sizeOf(c);
  final w = m.width < 720
      ? (m.width * 0.43).clamp(136.0, 200.0)
      : m.height < 480
      ? 150.0 // 手机横过来高度宝贵
      : 200.0;
  final s = MediaQuery.textScalerOf(c).clamp(maxScaleFactor: _maxText);
  final words = s.scale(13) * 1.32 * 2 + s.scale(11.5) * 1.35;
  return (w: w, list: w * 10 / 16 + words + 16);
}

const _maxText = 1.5;
const _headTall = 44.0;

/// 这一排现在大概占多高。主页那叠票往上推时变淡，要知道自己是从多低的地方开始的
double homeWatchTall(BuildContext c) {
  if (HomeWatch.hidden) return 0;
  if (HomeWatch.I.failed) return Online.I.ok.value ? 52 : 0;
  return 12 + _headTall + _sizeOf(c).list;
}

class HomeWatchRow extends StatefulWidget {
  /// 谁在用；没登录是 0
  final int mid;

  /// 「更多」：去发现页
  final VoidCallback onMore;
  const HomeWatchRow({super.key, required this.mid, required this.onMore});

  @override
  State<HomeWatchRow> createState() => _HomeWatchRowState();
}

class _HomeWatchRowState extends State<HomeWatchRow> with BackOnline {
  final _scroll = ScrollController();
  final _src = Listenable.merge([HomeWatch.I, StudyFocus.I, Online.I.ok]);
  Timer? _wait;

  @override
  bool get stuck => HomeWatch.I.failed && !HomeWatch.hidden;
  @override
  void again() => HomeWatch.I.load(widget.mid);

  @override
  void initState() {
    super.initState();
    _src.addListener(_changed);
    _soon();
  }

  @override
  void didUpdateWidget(HomeWatchRow old) {
    super.didUpdateWidget(old);
    _soon(); // 换了账号；开了大半天没关的，顺便换一批
  }

  @override
  void dispose() {
    _wait?.cancel();
    _src.removeListener(_changed);
    _scroll.dispose();
    super.dispose();
  }

  void _changed() {
    if (!mounted) return;
    setState(() {});
    _soon(); // 专注结束、设置里又打开了
  }

  /// 缓一下再去要：让主页先画出来、登录先问，不跟开机抢
  void _soon() {
    if (_wait != null || HomeWatch.hidden || !HomeWatch.I.due(widget.mid)) {
      return;
    }
    _wait = Timer(const Duration(milliseconds: 400), () {
      _wait = null;
      if (mounted && !HomeWatch.hidden) HomeWatch.I.ensure(widget.mid);
    });
  }

  Future<void> _swap() async {
    final ok = await HomeWatch.I.load(widget.mid);
    if (!mounted) return;
    if (!ok) {
      toast(context, '没加载出来，过一会儿再试');
    } else if (_scroll.hasClients) {
      _scroll.jumpTo(0);
    }
  }

  void _hide() {
    HomeWatch.show(false);
    toast(context, '收起来了。想再放出来：设置 → 外观');
  }

  void _play(VideoItem v) => Navigator.push(
    context,
    MaterialPageRoute(builder: (_) => PlayerPage.online(v)),
  );

  Future<void> _menu(VideoItem v) async {
    await videoMenu(context, v, widget.mid);
    if (mounted) setState(() {}); // 点了不感兴趣、屏蔽 UP 的马上拿掉
  }

  @override
  Widget build(BuildContext context) {
    if (HomeWatch.hidden) return const SizedBox.shrink();
    final w = HomeWatch.I;
    if (w.failed) {
      // 没网时主页顶上已经有一条提醒了，这里不再说一遍
      if (!Online.I.ok.value) return const SizedBox.shrink();
      return _line(w.loading ? '正在加载…' : '在线视频没加载出来，点一下重试');
    }
    final l = w.vids;
    if (w.got && l.isEmpty) {
      return _line(w.loading ? '正在加载…' : '这批都被你的筛选挡住了，点一下换一批');
    }
    final size = _sizeOf(context);
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(height: _headTall, child: capText(_head(context))),
          SizedBox(
            height: size.list,
            child: l.isEmpty
                ? _skel(size.w)
                : capText(_list(l, size.w), max: _maxText),
          ),
        ],
      ),
    );
  }

  /// 没东西可摆时只占一行
  Widget _line(String t) => Padding(
    padding: const EdgeInsets.fromLTRB(Sp.page, 12, Sp.page, 0),
    child: InkWell(
      borderRadius: BorderRadius.circular(Rd.m),
      onTap: HomeWatch.I.loading ? null : _swap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
        child: Row(
          children: [
            Icon(
              Icons.refresh_rounded,
              size: 18,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
            const SizedBox(width: 8),
            Expanded(child: fitText(Text(t, style: Ty.sub(context)))),
          ],
        ),
      ),
    ),
  );

  Widget _head(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(left: Sp.page, right: 6),
      child: Row(
        children: [
          Expanded(
            child: fitText(
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('在线看', style: Ty.section(context)),
                  const SizedBox(width: 8),
                  Text('点一下就播', style: Ty.sub(context)),
                ],
              ),
            ),
          ),
          TextButton(
            style: TextButton.styleFrom(
              padding: const EdgeInsets.only(left: 8, right: 2),
              minimumSize: const Size(0, 40),
              foregroundColor: cs.primary,
            ),
            onPressed: widget.onMore,
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('更多', style: TextStyle(fontSize: 13)),
                Icon(Icons.chevron_right_rounded, size: 18),
              ],
            ),
          ),
          IconButton(
            tooltip: '换一批',
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.refresh_rounded, size: 20),
            onPressed: HomeWatch.I.loading ? null : _swap,
          ),
          PopupMenuButton<String>(
            tooltip: '这一栏的选项',
            padding: EdgeInsets.zero,
            icon: const Icon(Icons.more_vert_rounded, size: 20),
            onSelected: (_) => _hide(),
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'hide', child: Text('主页不显示')),
            ],
          ),
        ],
      ),
    );
  }

  Widget _list(List<VideoItem> l, double w) => HDrag(
    child: ListView.separated(
      key: const PageStorageKey('homeWatch'), // 滚出去再回来还停在原处
      controller: _scroll,
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: Sp.page),
      itemCount: l.length,
      separatorBuilder: (_, _) => const SizedBox(width: 10),
      itemBuilder: (_, i) => SizedBox(
        width: w,
        child: _WatchCard(
          l[i],
          key: ValueKey(l[i].aid),
          onTap: () => _play(l[i]),
          onMenu: () => _menu(l[i]),
        ),
      ),
    ),
  );

  Widget _skel(double w) => MzShimmer(
    child: ListView.separated(
      physics: const NeverScrollableScrollPhysics(),
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: Sp.page),
      itemCount: 7,
      separatorBuilder: (_, _) => const SizedBox(width: 10),
      itemBuilder: (_, _) => SizedBox(
        width: w,
        child: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AspectRatio(aspectRatio: 16 / 10, child: MzSkel(radius: 14)),
            SizedBox(height: 10),
            MzSkel(height: 12),
            SizedBox(height: 7),
            FractionallySizedBox(widthFactor: 0.6, child: MzSkel(height: 12)),
          ],
        ),
      ),
    ),
  );
}

/// 一张：封面（左上角一个播放标，看得出点了就播）+ 两行标题 + UP
class _WatchCard extends StatelessWidget {
  final VideoItem v;
  final VoidCallback onTap, onMenu;
  const _WatchCard(
    this.v, {
    super.key,
    required this.onTap,
    required this.onMenu,
  });

  @override
  Widget build(BuildContext context) => MzPress(
    child: Material(
      type: MaterialType.transparency,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        onSecondaryTap: onMenu,
        onLongPress: onMenu,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Stack(
              children: [
                Cover(v, w: null, radius: 14),
                // 和发现页的卡一个样子
                Positioned(
                  top: 8,
                  left: 8,
                  child: Container(
                    width: 25,
                    height: 25,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: Colors.black.withValues(alpha: 0.42),
                    ),
                    child: const Icon(
                      Icons.play_arrow_rounded,
                      size: 18,
                      color: Colors.white,
                    ),
                  ),
                ),
              ],
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(3, 7, 3, 0),
                child: Text(
                  v.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    height: 1.32,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(3, 0, 3, 2),
              child: Text(
                v.upName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  height: 1.35,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
