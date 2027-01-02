import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'net_err.dart';
import '../ai_study.dart' show WrongBook;
import '../api.dart';
import '../gaokao.dart';
import '../learn_along.dart' show LiveQuiz;
import '../study_plan.dart';
import '../batch.dart';
import '../catfood.dart';
import '../plat.dart';
import '../logsafe.dart';
import '../media.dart';
import '../music.dart';
import '../runner.dart';
import '../store.dart';
import '../ui.dart';
import '../widgets.dart';
import 'at_lists_page.dart';
import 'audio_page.dart' show openAudioPage;
import 'downloads_page.dart';
import 'focus_page.dart';
import 'home_watch.dart';
import 'study_plan_page.dart';
import 'login_warn.dart';
import 'me_page.dart';
import 'music_page.dart';
import 'notebook_page.dart';
import '../adapt.dart';

extension _OrElse on String {
  String ifEmpty(String other) => isEmpty ? other : this;
}

String wanText(int n) {
  if (n >= 100000000) return '${(n / 100000000).toStringAsFixed(1)}亿';
  if (n >= 10000) return '${(n / 10000).toStringAsFixed(1)}万';
  return '$n';
}

/// 主页：一整块毛色页头（问候 + 倒计时）+ 压在下沿的搜索条 + 一排在线看的视频
/// + 一叠横票（第一张是「现在」：正在听 / 正在下 / 刚下好的）+ 三块大入口 + 一排小入口 + 巡检、数据、日志
class HomeDashboard extends StatefulWidget {
  final NavInfo nav;
  final NavStat? stat;
  final DailyReward? reward;
  final String status;
  final Future<void> Function() onRefresh;
  final VoidCallback onRun;
  final VoidCallback onSettings;

  /// 切标签页：1 UP 主、2 发现、3 任务、4 听歌、5 学习
  final ValueChanged<int> onTab;
  final VoidCallback? onLogs;

  /// 点搜索条；空的就去「发现」页
  final VoidCallback? onSearch;

  /// 搜索条右边的粘贴
  final VoidCallback? onPaste;

  /// 顶栏中间（普通 / AI 模式切换）和右边多出来的按钮（登录）
  final Widget? middle;
  final List<Widget> extra;
  const HomeDashboard({
    super.key,
    required this.nav,
    this.stat,
    required this.reward,
    required this.status,
    required this.onRefresh,
    required this.onRun,
    required this.onSettings,
    required this.onTab,
    this.onLogs,
    this.onSearch,
    this.onPaste,
    this.middle,
    this.extra = const [],
  });

  @override
  State<HomeDashboard> createState() => _HomeDashboardState();
}

class _HomeDashboardState extends State<HomeDashboard> {
  final _scroll = ScrollController();
  int _card = 0;
  int _line = -1; // 橘猫说到第几句
  bool _allLogs = false;

  NavInfo get nav => widget.nav;
  int get _mid => nav.isLogin ? nav.mid : 0;

  /// 下拉：更新登录和数据；在线看上次没加载出来的话也再试一次（好好的就不换，留着慢慢看）
  Future<void> _pull() {
    if (HomeWatch.I.failed && !HomeWatch.hidden) {
      unawaited(HomeWatch.I.load(_mid));
    }
    return widget.onRefresh();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _openMe() => Navigator.push(
    context,
    MaterialPageRoute(
      builder: (_) => MePage(nav: nav, stat: widget.stat),
    ),
  );

  /// 在主页外壳里就切标签页，单独打开（AI 模式的「概览」）时开新页面
  void _music() =>
      MzShell.of(context) == null ? openMusic(context) : widget.onTab(4);
  void _study() => MzShell.of(context) == null
      ? Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const NotebooksPage()),
        )
      : widget.onTab(5);

  static const _says = [
    '哼，才不是在等你呢',
    '想听歌就点「听歌」，别光盯着我看',
    '今天的单词背了没有？',
    '戳什么戳……再戳一下也不是不行',
    '复制好链接再来，粘贴我来帮你',
    '下载这种小事，交给本喵',
  ];

  void _poke() {
    final says = CatFood.pokes ?? _says;
    _line = (_line + 1) % says.length;
    toast(context, says[_line]);
  }

  @override
  Widget build(BuildContext context) {
    final shell = MzShell.of(context) != null;
    final wide = MediaQuery.sizeOf(context).width >= 720;
    final tone = headTone(context, context.mz.home);
    final head = MzHead(
      hue: context.mz.home,
      reach: wide ? 0.3 : 0.5,
      over: widget.onSearch == null
          ? null
          : Align(
              alignment: Alignment.centerLeft,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 620),
                child: _searchPill(context),
              ),
            ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MzTopBar(
            fg: tone.on,
            middle: widget.middle ?? (shell ? const SizedBox() : null),
            actions: [
              ...widget.extra,
              GlassButton(
                icon: Icons.tune_rounded,
                tooltip: '设置',
                fg: tone.on,
                onTap: widget.onSettings,
              ),
              _face(context),
            ],
          ),
          _hello(context, tone.on),
        ],
      ),
    );
    // 在线看放在票上面：小屏幕第一眼也看得到整排封面，放票下面就被底栏挡住了。
    // 宽屏也让它横着占满一整行，一次能多摆几张；票和下面的才分左右两栏
    final top = [
      const OfflineBar(margin: EdgeInsets.fromLTRB(16, 12, 16, 0)),
      const LoginWarnBanner(margin: EdgeInsets.fromLTRB(16, 12, 16, 0)),
      HomeWatchRow(mid: _mid, onMore: () => widget.onTab(2)),
    ];
    Widget side(List<Widget> l) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: Sp.page),
      child: _stack(l),
    );
    return RefreshIndicator(
      onRefresh: _pull,
      edgeOffset: MediaQuery.paddingOf(context).top,
      child: ListView(
        controller: _scroll,
        padding: EdgeInsets.only(
          bottom: MediaQuery.paddingOf(context).bottom + 20,
        ),
        children: [
          head,
          ...top,
          if (wide)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // 左右两栏，旁边那张票别伸到隔壁去
                      ClipRect(child: _fan(context)),
                      side([
                        const SizedBox(height: 18),
                        _shortcuts(context),
                        const SizedBox(height: 26),
                        _numbers(context),
                      ]),
                    ],
                  ),
                ),
                Expanded(
                  child: side([
                    const SizedBox(height: 20),
                    _bento(context),
                    const SizedBox(height: 16),
                    ..._patrol(context, 18),
                    _logCard(context),
                  ]),
                ),
              ],
            )
          else ...[
            _fan(context),
            side([
              const SizedBox(height: 14),
              _bento(context),
              const SizedBox(height: 12),
              _shortcuts(context),
              const SizedBox(height: 16),
              ..._patrol(context, 24),
              _numbers(context),
              const SizedBox(height: 18),
              _logCard(context),
            ]),
          ],
        ],
      ),
    );
  }

  /// 问候 + 右边一个大大的倒计时
  Widget _hello(BuildContext context, Color on) {
    final now = DateTime.now();
    const wk = ['一', '二', '三', '四', '五', '六', '日'];
    final exam = Gaokao.next();
    final left = exam == null ? -1 : Gaokao.daysLeft(exam);
    // 手机横过来高度很宝贵：问候和名字挤成一行，数字也收一收
    final flat = MediaQuery.sizeOf(context).height < 480;
    final name = nav.uname.ifEmpty('朋友');
    return Padding(
      padding: flat
          ? const EdgeInsets.fromLTRB(20, 0, 18, 10)
          : const EdgeInsets.fromLTRB(20, 14, 18, 22),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: capText(
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      flat ? '${greeting(now)}，$name' : '${greeting(now)}，',
                      maxLines: 1,
                      style: Ty.hero(context, color: on),
                    ),
                  ),
                  if (!flat)
                    Text(
                      name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Ty.hero(context, color: on),
                    ),
                  const SizedBox(height: 6),
                  Text(
                    '${now.month}月${now.day}日 周${wk[now.weekday - 1]}',
                    style: TextStyle(
                      fontSize: 13.5,
                      color: on.withValues(alpha: 0.8),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (left >= 0) ...[
            const SizedBox(width: 12),
            capText(
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      RollingNum(
                        left,
                        size: flat || MediaQuery.sizeOf(context).width < 340
                            ? 50
                            : 64,
                        color: on,
                      ),
                      const SizedBox(width: 3),
                      Text('天', style: Ty.title(context, 20, color: on)),
                    ],
                  ),
                  Text(
                    '距${exam!.name}',
                    style: TextStyle(
                      fontSize: 13.5,
                      color: on.withValues(alpha: 0.8),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// 右上角头像：戴猫耳
  Widget _face(BuildContext context) => Tooltip(
    message: nav.isLogin ? '我的' : '登录后看我的主页',
    child: MzPress(
      scale: 0.9,
      onTap: _openMe,
      child: Padding(
        padding: const EdgeInsets.only(top: 5),
        child: SizedBox.square(
          dimension: 38,
          child: DecoratedBox(
            decoration: ShapeDecoration(
              shape: const EarsBorder(radius: 14, ear: 6),
              color: context.mz.onFur,
            ),
            child: Padding(
              padding: const EdgeInsets.all(2),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Hero(
                  tag: 'me-face',
                  child: squareFace(context, nav.face),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  Widget _searchPill(BuildContext context) {
    final z = context.mz;
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: MzPress(
        scale: 0.98,
        onTap: widget.onSearch,
        child: Container(
          constraints: const BoxConstraints(minHeight: 54),
          padding: const EdgeInsets.fromLTRB(20, 5, 9, 5),
          decoration: ShapeDecoration(
            color: z.dark ? cs.surfaceContainerHighest : z.card,
            shape: const SlantBorder(radius: 15),
            shadows: z.floating,
          ),
          child: Row(
            children: [
              Icon(Icons.search_rounded, size: 23, color: cs.onSurface),
              const SizedBox(width: 10),
              Expanded(
                child: fitText(
                  Text(
                    '搜视频，或粘贴 B站 链接',
                    style: TextStyle(fontSize: 15, color: cs.onSurfaceVariant),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              if (widget.onPaste != null)
                Tooltip(
                  message: '粘贴并打开',
                  child: MzPress(
                    scale: 0.9,
                    onTap: widget.onPaste,
                    child: Container(
                      width: 48,
                      height: 42,
                      decoration: ShapeDecoration(
                        color: cs.onSurface,
                        shape: const SlantBorder(radius: 12),
                      ),
                      child: Icon(
                        Icons.content_paste_go_rounded,
                        size: 20,
                        color: z.dark ? cs.surface : z.fur,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  // ======================= 票卡 =======================

  Widget _fan(BuildContext context) {
    final cards = [
      _nowCard(context),
      _studyCard(context),
      _queueCard(context),
      _accountCard(context),
      _todayCard(context),
      // 送了多少赞和币、巡检计划：iPhone 版没有这些
      if (!Plat.ios) _totalCard(context),
      if (!Plat.ios) _patrolPlanCard(context),
    ];
    return LayoutBuilder(
      builder: (context, c) {
        final w = (c.maxWidth - 44).clamp(200.0, 440.0);
        final peek = c.maxWidth < 340 ? 84.0 : 104.0;
        return AnimatedBuilder(
          animation: _scroll,
          // 往上推时票往后退：变小、变淡、慢半拍（视差）
          builder: (context, child) {
            if (calm(context)) return child!;
            final off = _scroll.hasClients ? _scroll.offset : 0.0;
            // 上面多一排视频，票就低一截，晚一点再开始变
            final t = ((off - 160 - homeWatchTall(context)) / 300).clamp(
              0.0,
              1.0,
            );
            return Opacity(
              opacity: 1 - 0.55 * t,
              child: Transform.translate(
                offset: Offset(0, t * 40),
                child: Transform.scale(scale: 1 - 0.05 * t, child: child),
              ),
            );
          },
          child: Column(
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  // 趴在票上沿探头的橘猫
                  Positioned(
                    top: 4,
                    right: (c.maxWidth - w) / 2 + 96,
                    child: MzPeek(width: peek, onTap: _poke),
                  ),
                  Padding(
                    padding: EdgeInsets.only(top: 4 + peek * 0.58),
                    child: FanCarousel(
                      flat: true,
                      cardWidth: w,
                      cardHeight: tallFor(context, 164),
                      onPage: (i) => setState(() => _card = i),
                      cards: cards,
                    ),
                  ),
                  Positioned(
                    left: (c.maxWidth - w) / 2 + 4,
                    top: 32,
                    child: PageDots(count: cards.length, index: _card),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  /// 彩色票：左边一整块颜色 + 大数字，右边存根放小数字
  Widget _colorTicket(
    BuildContext context, {
    required Hue hue,
    required IconData icon,
    required String name,
    required Widget big,
    required String sub,
    double? bar,
    required List<Widget> cells,
    VoidCallback? onTap,
  }) {
    final z = context.mz;
    const stub = 86.0;
    final on = hue.on;
    return Ticket(
      cut: -stub,
      radius: 22,
      color: hue.vivid,
      stripe: hue.stripe,
      stubColor: z.card,
      onTap: onTap,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 14, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(icon, size: 19, color: on),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Ty.title(context, 16, color: on),
                        ),
                      ),
                    ],
                  ),
                  const Spacer(),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: DefaultTextStyle.merge(
                      style: TextStyle(color: on),
                      child: big,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    sub,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.35,
                      color: on.withValues(alpha: 0.86),
                    ),
                  ),
                  if (bar != null) ...[
                    const SizedBox(height: 9),
                    MzBar(
                      bar,
                      height: 8,
                      track: on.withValues(alpha: 0.2),
                      color: on,
                    ),
                  ],
                ],
              ),
            ),
          ),
          SizedBox(
            width: stub,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
              child: Column(children: cells),
            ),
          ),
        ],
      ),
    );
  }

  Widget _whiteNum(num v, Hue hue, {String? suffix, int decimals = 0}) =>
      RollingNum(
        v,
        suffix: suffix,
        decimals: decimals,
        size: 42,
        color: hue.on,
      );

  /// 存根区的一格小统计
  Widget _cell(String v, String t) {
    final cs = Theme.of(context).colorScheme;
    return Expanded(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(v, style: Ty.num(19, color: cs.onSurface)),
          ),
          Text(
            t,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
          ),
        ],
      ),
    );
  }

  /// 第 1 张「现在」：正在听 → 正在下 → 刚下好 → 还空着，有哪个放哪个
  Widget _nowCard(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([AudioHub.I.changed, Batch.I]),
    builder: (context, _) {
      final hub = AudioHub.I;
      final cur = hub.active ? hub.current : null;
      if (cur != null) {
        return _poster(
          context,
          cover: cur.cover,
          tag: hub.player.playing ? '正在听' : '听到一半',
          live: hub.player.playing,
          title: cur.title,
          sub: cur.artist.ifEmpty('点开看歌词和播放列表'),
          icon: Icons.graphic_eq_rounded,
          onTap: () => openAudioPage(context),
        );
      }
      final run = Batch.I.jobs
          .where((j) => j.state == JobState.running && j.kind.isDownload)
          .firstOrNull;
      if (run != null) {
        return _poster(
          context,
          cover: run.v.cover,
          tag: '正在下载 ${(run.progress * 100).round()}%',
          bar: run.progress,
          title: run.v.title,
          sub: run.msg.ifEmpty(run.kind.label),
          icon: Icons.download_rounded,
          onTap: () => widget.onTab(3),
        );
      }
      final last = Store.I.dlHistory
          .where((r) => r.kind == 'video' || r.kind == 'mp3')
          .fold<DlRecord?>(null, (a, r) => a == null || r.ts > a.ts ? r : a);
      if (last != null && last.paths.isNotEmpty) {
        final song = last.kind == 'mp3';
        return _poster(
          context,
          cover: last.cover,
          tag: song ? '最近下的歌' : '最近下的视频',
          title: last.title,
          sub: [
            if (last.upName.isNotEmpty) last.upName,
            if (last.label.isNotEmpty) last.label,
          ].join(' · ').ifEmpty(last.kindLabel),
          icon: Icons.play_arrow_rounded,
          onTap: () => openFile(context, last.paths.first),
        );
      }
      return _poster(
        context,
        cover: '',
        tag: '从这里开始',
        title: Plat.words('挑一个想看的，下到手机里'),
        sub: '粘贴链接，或者去发现页逛逛',
        subLines: 3,
        icon: Icons.arrow_forward_rounded,
        onTap: () => widget.onTab(2),
      );
    },
  );

  Widget _poster(
    BuildContext context, {
    required String cover,
    required String tag,
    required String title,
    required String sub,
    required IconData icon,
    bool live = false,
    double? bar,
    int subLines = 1,
    VoidCallback? onTap,
  }) {
    final z = context.mz;
    final cs = Theme.of(context).colorScheme;
    const stub = 74.0;
    final url = httpsImg(cover, '480w_300h_1c');
    final blank = ColoredBox(
      color: z.find.vivid,
      child: Icon(
        Icons.pets_rounded,
        size: 60,
        color: z.find.on.withValues(alpha: 0.3),
      ),
    );
    return Ticket(
      cut: -stub,
      radius: 22,
      color: z.card,
      stubColor: z.card,
      onTap: onTap,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            flex: 45,
            child: SlantEdge(
              color: z.card,
              child: url.isEmpty
                  ? blank
                  : Image.network(
                      url,
                      fit: BoxFit.cover,
                      cacheWidth: 480,
                      gaplessPlayback: true,
                      errorBuilder: (_, _, _) => blank,
                    ),
            ),
          ),
          Expanded(
            flex: 55,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(4, 14, 8, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      if (live) ...[
                        MzEq(size: 13, color: cs.primary),
                        const SizedBox(width: 5),
                      ],
                      Expanded(
                        child: fitText(
                          Text(
                            tag,
                            style: Ty.title(context, 14.5, color: cs.primary),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 5),
                  Expanded(
                    child: Text(
                      title,
                      maxLines: bar == null ? 3 : 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15,
                        height: 1.32,
                        fontWeight: FontWeight.w700,
                        color: cs.onSurface,
                      ),
                    ),
                  ),
                  if (bar != null) ...[
                    LongCat(bar, height: 34),
                    const SizedBox(height: 5),
                  ],
                  Text(
                    sub,
                    maxLines: subLines,
                    overflow: TextOverflow.ellipsis,
                    style: Ty.sub(context).copyWith(fontSize: 12),
                  ),
                ],
              ),
            ),
          ),
          SizedBox(
            width: stub,
            child: Center(
              child: Container(
                width: 48,
                height: 48,
                decoration: ShapeDecoration(
                  shape: const SlantBorder(radius: 14),
                  color: z.fur,
                ),
                child: Icon(icon, size: 27, color: z.onFur),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 第 2 张：本周学习（学习计划进度、今天要复习的错题、边看边测）
  Widget _studyCard(BuildContext context) {
    final p = StudyPlan.current();
    final (d, t) = p == null ? (0, 0) : StudyPlan.progress(p);
    final due = WrongBook.due().length;
    final (qr, qn) = LiveQuiz.today();
    final subs = p == null
        ? const <String, (int, int)>{}
        : StudyPlan.bySubject(p);
    final exam = Gaokao.next();
    return _colorTicket(
      context,
      hue: context.mz.study,
      icon: Icons.auto_stories_rounded,
      name: '本周学习',
      big: p == null
          ? Text('还没排', style: Ty.title(context, 38, color: Colors.white))
          : _whiteNum(d, context.mz.study, suffix: ' / $t 节'),
      sub: p == null
          ? '录月考成绩，按弱项排网课'
          : subs.isEmpty
          ? '没挑到网课，点进去看看'
          : subs.entries
                .map((e) => '${e.key} ${e.value.$1}/${e.value.$2}')
                .join(' · '),
      bar: p == null
          ? null
          : t == 0
          ? 0
          : d / t,
      cells: [
        _cell('$due', '今天错题'),
        _cell(qn == 0 ? '-' : '$qr/$qn', '边看边测'),
        _cell(
          exam == null ? '-' : '${Gaokao.daysLeft(exam)}',
          '距${exam?.name ?? '高考'}',
        ),
      ],
      onTap: () => openStudyPlan(context),
    );
  }

  /// 下载 / 批量任务队列（实时）
  Widget _queueCard(BuildContext context) => ListenableBuilder(
    listenable: Batch.I,
    builder: (context, _) {
      final b = Batch.I;
      return _colorTicket(
        context,
        hue: context.mz.down,
        icon: Icons.download_rounded,
        name: '任务队列',
        big: _whiteNum(b.pending, context.mz.down, suffix: ' 个待办'),
        sub: b.pending == 0 ? '队列是空的，去挑几个视频吧' : '点开看进度',
        cells: [
          _cell('${b.count(JobState.running)}', '进行中'),
          _cell('${b.count(JobState.done)}', '已完成'),
          _cell('${b.count(JobState.failed)}', '失败'),
        ],
        onTap: () => widget.onTab(3),
      );
    },
  );

  /// 账号：等级、会员、硬币，点进我的主页
  Widget _accountCard(BuildContext context) {
    final s = widget.stat;
    return _colorTicket(
      context,
      hue: context.mz.music,
      icon: Icons.favorite_rounded,
      name: [
        'LV${nav.level}',
        if (nav.isVip) nav.vipLabel.ifEmpty('大会员'),
      ].join(' · '),
      big: _whiteNum(
        nav.money,
        context.mz.music,
        decimals: nav.money % 1 == 0 ? 0 : 1,
        suffix: ' 硬币',
      ),
      sub: '历史 / 收藏 / 投稿都在里面\nUID ${nav.mid}',
      cells: [
        _cell(s == null ? '-' : wanText(s.follower), '粉丝'),
        _cell(s == null ? '-' : wanText(s.following), '关注'),
        _cell(s == null ? '-' : wanText(s.dynamics), '动态'),
      ],
      onTap: _openMe,
    );
  }

  /// 今日经验（登录 / 观看 / 分享 / 投币）
  Widget _todayCard(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final r = widget.reward;
    final done = r == null
        ? 0
        : [r.login, r.watch, r.share].where((b) => b).length * 5 + r.coinsExp;
    Widget chip(String t, bool ok) => Expanded(
      child: Row(
        children: [
          const SizedBox(width: 4),
          Icon(
            ok ? Icons.check_circle_rounded : Icons.radio_button_unchecked,
            size: 17,
            color: ok ? context.mz.down.base : cs.outline,
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Text(
              t,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11.5),
            ),
          ),
        ],
      ),
    );
    return _colorTicket(
      context,
      hue: context.mz.find,
      icon: Icons.bolt_rounded,
      name: '今日经验',
      big: _whiteNum(done, context.mz.find, suffix: ' / 65'),
      sub: r == null
          ? '还没拿到数据，下拉刷新'
          : done >= 65
          ? '今天的经验拿满啦'
          : '还差 ${65 - done} 经验',
      bar: done / 65,
      cells: [
        chip('登录', r?.login ?? false),
        chip('观看', r?.watch ?? false),
        chip('分享', r?.share ?? false),
        chip('投币 ${r?.coinsExp ?? 0}', (r?.coinsExp ?? 0) >= 50),
      ],
      onTap: widget.onRefresh,
    );
  }

  /// 累计战绩
  Widget _totalCard(BuildContext context) {
    final st = Store.I;
    return _colorTicket(
      context,
      hue: context.mz.data,
      icon: Icons.emoji_events_rounded,
      name: '累计战绩',
      big: _whiteNum(st.totalLikes, context.mz.data),
      sub: '个赞送出去了',
      cells: [
        _cell(wanText(st.totalCoins), '投币'),
        _cell(wanText(st.totalDownloads), '下载'),
        _cell(wanText(st.totalRuns), '巡检'),
      ],
    );
  }

  String get _lastRun {
    final ms = Store.I.lastRunMs;
    return ms == 0
        ? ''
        : DateTime.fromMillisecondsSinceEpoch(ms).toString().substring(5, 16);
  }

  /// 巡检计划
  Widget _patrolPlanCard(BuildContext context) {
    final st = Store.I;
    return _colorTicket(
      context,
      hue: context.mz.ai,
      icon: Icons.radar_rounded,
      name: '巡检计划',
      big: _whiteNum(st.selectedUps.length, context.mz.ai, suffix: ' 位 UP'),
      sub: '上次 ${_lastRun.ifEmpty('还没跑过')}',
      cells: [
        _cell('${st.perUp}', '每位视频'),
        _cell(st.autoLike ? '开' : '关', '点赞'),
        _cell(st.autoCoin ? '×${st.coinPerVideo >= 2 ? 2 : 1}' : '关', '投币'),
      ],
      onTap: () => widget.onTab(1),
    );
  }

  // ======================= 下面 =======================

  /// 一块一块错开着冒出来
  Widget _stack(List<Widget> l) {
    var k = 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final w in l)
          w is SizedBox ? w : StaggerIn(index: k++, dy: 0.08, child: w),
      ],
    );
  }

  /// 三块大的：听歌（带唱片）、学习、专注
  Widget _bento(BuildContext context) {
    final z = context.mz;
    final due = WrongBook.due().length;
    Widget block(
      Hue h,
      IconData icon,
      String t,
      String sub,
      VoidCallback tap,
    ) => MzBlock(
      hue: h,
      radius: 18,
      reach: 0.4,
      count: 3,
      onTap: tap,
      padding: const EdgeInsets.fromLTRB(13, 12, 10, 11),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 25, color: h.on),
          const Spacer(),
          fitText(Text(t, style: Ty.title(context, 20, color: h.on))),
          fitText(
            Text(
              sub,
              style: TextStyle(
                fontSize: 11.5,
                height: 1.35,
                color: h.on.withValues(alpha: 0.85),
              ),
            ),
          ),
        ],
      ),
    );
    return SizedBox(
      height: tallFor(context, 118),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(flex: 46, child: _musicTile(context)),
          const SizedBox(width: 9),
          Expanded(
            flex: 32,
            child: block(
              z.study,
              Icons.school_rounded,
              '学习',
              due > 0 ? '$due 道错题' : '笔记、单词',
              _study,
            ),
          ),
          const SizedBox(width: 9),
          Expanded(
            flex: 32,
            child: block(
              z.ai,
              Icons.center_focus_strong_rounded,
              '专注',
              '只留网课',
              () => showFocusStart(context),
            ),
          ),
        ],
      ),
    );
  }

  Widget _musicTile(BuildContext context) => ValueListenableBuilder<int>(
    valueListenable: AudioHub.I.changed,
    builder: (context, _, _) {
      final h = context.mz.music;
      final cur = AudioHub.I.active ? AudioHub.I.current : null;
      final n = Music.I.liked.length;
      final sub = TextStyle(
        fontSize: 11.5,
        height: 1.35,
        color: h.on.withValues(alpha: 0.85),
      );
      return MzBlock(
        hue: h,
        radius: 18,
        reach: 0,
        onTap: _music,
        padding: EdgeInsets.zero,
        child: Stack(
          children: [
            // 从右上角露出半张的唱片：停在最下面那行字上头，字就能用满整行
            Positioned(
              right: -28,
              top: -8,
              child: _Vinyl(cover: cur?.cover ?? '', size: 96),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 11),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (cur != null)
                    MzEq(on: AudioHub.I.player.playing, size: 22, color: h.on)
                  else
                    Icon(Icons.headphones_rounded, size: 25, color: h.on),
                  const Spacer(),
                  Text('听歌', style: Ty.title(context, 20, color: h.on)),
                  // 歌名长短没准，放不下还是截断；自己写的短字不截
                  if (cur != null)
                    Text(
                      cur.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: sub,
                    )
                  else
                    fitText(Text(n > 0 ? '$n 首喜欢的' : '把视频当歌听', style: sub)),
                ],
              ),
            ),
          ],
        ),
      );
    },
  );

  Widget _shortcuts(BuildContext context) {
    final z = context.mz;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (i, t, h, f) in [
          (
            Icons.folder_special_rounded,
            '已下载',
            z.down,
            () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const DownloadsPage()),
            ),
          ),
          (Icons.people_alt_rounded, 'UP 视频', z.music, () => widget.onTab(1)),
          (
            Icons.local_fire_department_rounded,
            '热门',
            z.find,
            () => widget.onTab(2),
          ),
          if (!Plat.ios)
            (
              Icons.alternate_email_rounded,
              '@ 名单',
              z.ai,
              () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => AtListsPage(myMid: nav.mid)),
              ),
            ),
          (Icons.person_rounded, '我的主页', z.data, _openMe),
        ])
          Expanded(
            child: IconTile(icon: i, label: t, hue: h, onTap: f),
          ),
      ],
    );
  }

  /// 巡检那张卡，后面空 [gap]。iPhone 版不带巡检，只在有话要说时（比如没问到登录状态）留一条
  List<Widget> _patrol(BuildContext context, double gap) => [
    if (!Plat.ios) ...[
      _patrolCard(context),
      SizedBox(height: gap),
    ] else if (widget.status.isNotEmpty) ...[
      MzCard(
        child: Text(
          widget.status,
          key: const ValueKey('homeStatus'),
          style: Ty.sub(context),
        ),
      ),
      SizedBox(height: gap),
    ],
  ];

  /// 自动巡检
  Widget _patrolCard(BuildContext context) {
    final z = context.mz;
    final st = Store.I;
    final ups = st.selectedUps;
    final modes = [
      if (st.autoLike) '点赞',
      if (st.autoCoin) '投币 ×${st.coinPerVideo >= 2 ? 2 : 1}',
      if (st.dailyTask) '每日任务',
    ];
    final canRun = !Plat.desktop && !Runner.running && ups.isNotEmpty;
    final when = [
      if (st.autoGapMin > 0) '打开时 ${st.autoGapMin} 分钟',
      if (st.pollMin > 0) '定时 ${st.pollMin} 分钟',
    ].join(' · ').ifEmpty('自动已关');
    return MzCard(
      radius: 24,
      padding: const EdgeInsets.fromLTRB(16, 14, 14, 14),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    MzIcon(Icons.radar_rounded, hue: z.ai, size: 38),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('自动巡检', style: Ty.section(context)),
                          Text(
                            '${ups.length} 位 UP · 上次 ${_lastRun.ifEmpty('还没巡检过')}',
                            style: Ty.sub(context),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  ups.isEmpty
                      ? '还没选 UP，去「UP 主」页挑几个'
                      : '每位最新 ${st.perUp} 个 · ${modes.isEmpty ? '什么都没开' : modes.join(' / ')} · $when',
                  style: Ty.sub(context),
                ),
                if (widget.status.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: AnimatedSwitcher(
                      duration: Mo.base,
                      child: Text(
                        widget.status,
                        key: ValueKey(widget.status),
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: Ty.sub(context, color: z.ai.ink),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Tooltip(
            message: '现在巡检一次',
            child: MzPress(
              scale: 0.9,
              onTap: canRun ? widget.onRun : null,
              child: Container(
                width: 54,
                height: 50,
                decoration: ShapeDecoration(
                  shape: const SlantBorder(radius: 14),
                  color: canRun || Runner.running ? z.fur : z.sunk,
                ),
                child: Center(
                  child: Runner.running
                      ? const SizedBox(
                          width: 22,
                          height: 22,
                          child: MzLoading(size: 22, color: kNight),
                        )
                      : Icon(
                          Icons.play_arrow_rounded,
                          size: 30,
                          color: canRun
                              ? z.onFur
                              : Theme.of(context).colorScheme.outline,
                        ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 累计数字 + 经验刻度尺
  Widget _numbers(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final st = Store.I;
    final full = nav.level >= 6;
    final frac = full || nav.nextExp <= 0
        ? 0.0
        : (nav.curExp / nav.nextExp).clamp(0.0, 0.99);
    Widget n(String t, int v) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          FittedBox(fit: BoxFit.scaleDown, child: RollingNum(v, size: 34)),
          fitText(Text(t, style: Ty.sub(context))),
        ],
      ),
    );
    Widget slash() => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: CustomPaint(
        size: const Size(9, 44),
        painter: SlashPainter(cs.outlineVariant),
      ),
    );
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Row(
            children: [
              if (Plat.ios) ...[
                n('喜欢的歌', Music.I.liked.length),
                slash(),
                n('歌单', Music.I.playlists.length),
                slash(),
              ] else ...[
                n('累计点赞', st.totalLikes),
                slash(),
                n('累计投币', st.totalCoins),
                slash(),
              ],
              n('累计下载', st.totalDownloads),
            ],
          ),
        ),
        if (nav.isLogin) ...[
          const SizedBox(height: 40),
          ExpRuler(value: nav.level + frac),
          Text(
            full
                ? '经验 ${groupDigits('${nav.curExp}')} · 已满级'
                : '经验 ${groupDigits('${nav.curExp}')} / ${groupDigits('${nav.nextExp}')}',
            style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant),
          ),
        ],
      ],
    );
  }

  Widget _logCard(BuildContext context) {
    final st = Store.I;
    final cs = Theme.of(context).colorScheme;
    final logs = st.logs.take(_allLogs ? 80 : 3).toList();
    return Padding(
      padding: const EdgeInsets.only(left: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text('日志', style: Ty.section(context))),
              if (st.logs.isNotEmpty) ...[
                IconButton(
                  tooltip: '复制日志',
                  icon: const Icon(Icons.copy_all_outlined, size: 20),
                  onPressed: () async {
                    // 写入时已打码；这里再过一遍，老版本留下的日志也安全
                    await Clipboard.setData(
                      ClipboardData(text: st.logs.map(redact).join('\n')),
                    );
                    if (context.mounted)
                      toast(context, '已复制（Cookie / 令牌已打码，可以放心发给别人）');
                  },
                ),
                IconButton(
                  tooltip: '清空日志',
                  icon: const Icon(Icons.delete_sweep_outlined, size: 20),
                  onPressed: () async {
                    await st.clearLogs();
                    widget.onLogs?.call();
                    if (mounted) setState(() {});
                  },
                ),
              ] else
                const SizedBox(height: 44),
            ],
          ),
          if (st.logs.isEmpty) Text('暂无日志', style: Ty.sub(context)),
          for (final l in logs)
            Padding(
              padding: const EdgeInsets.fromLTRB(0, 3, 10, 3),
              child: Text(
                l,
                style: TextStyle(
                  fontSize: 12,
                  height: 1.4,
                  color: cs.onSurfaceVariant,
                ),
              ),
            ),
          if (st.logs.length > 3)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: InkWell(
                borderRadius: BorderRadius.circular(Rd.s),
                onTap: () => setState(() => _allLogs = !_allLogs),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Text(
                    _allLogs ? '收起' : '看全部 ${st.logs.length} 条',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: cs.primary,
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

/// 一张唱片：黑胶纹路 + 中间一块封面
class _Vinyl extends StatelessWidget {
  final String cover;
  final double size;
  const _Vinyl({required this.cover, required this.size});

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: const BoxDecoration(
      shape: BoxShape.circle,
      gradient: RadialGradient(
        colors: [
          Color(0xFF3A2430),
          Color(0xFF241720),
          Color(0xFF38242F),
          Color(0xFF1E131B),
          Color(0xFF33212B),
          Color(0xFF1A1017),
        ],
        stops: [0.36, 0.5, 0.52, 0.72, 0.74, 1],
      ),
    ),
    alignment: Alignment.center,
    child: ClipOval(
      child: SizedBox.square(
        dimension: size * 0.42,
        child: cover.isEmpty
            ? DecoratedBox(
                decoration: BoxDecoration(color: context.mz.fur),
                child: const Icon(
                  Icons.music_note_rounded,
                  size: 22,
                  color: Colors.white,
                ),
              )
            : squareFace(context, cover),
      ),
    ),
  );
}

/// 方形头像（加载失败给个占位）
Widget squareFace(BuildContext context, String face) {
  final url = httpsImg(face, '180w_180h');
  final bg = Theme.of(context).colorScheme.surfaceContainerHighest;
  if (url.isEmpty)
    return Container(color: bg, child: const Icon(Icons.person, size: 32));
  return Image.network(
    url,
    fit: BoxFit.cover,
    errorBuilder: (_, _, _) =>
        Container(color: bg, child: const Icon(Icons.person)),
  );
}
