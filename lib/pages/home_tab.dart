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

/// 主页：柔光底 + 大字问候 + 搜索条 + 一把扇形票卡（第一张是「现在」：正在听 / 正在下 / 刚下好的）+ 常用入口 + 巡检、数据、日志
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
    final now = DateTime.now();
    const wk = ['一', '二', '三', '四', '五', '六', '日'];
    final exam = Gaokao.next();
    final left = exam == null ? -1 : Gaokao.daysLeft(exam);
    final shell = MzShell.of(context) != null;
    final wide = MediaQuery.sizeOf(context).width >= 720;
    final hello = Padding(
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${greeting(now)}，${nav.uname.ifEmpty('朋友')}',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: Ty.hero(context),
          ),
          const SizedBox(height: 4),
          Text(
            [
              '${now.month}月${now.day}日 周${wk[now.weekday - 1]}',
              if (left >= 0) '距${exam!.name}还有 $left 天',
            ].join(' · '),
            style: Ty.sub(context).copyWith(fontSize: 13.5),
          ),
        ],
      ),
    );
    final left0 = [
      hello,
      const OfflineBar(margin: EdgeInsets.fromLTRB(16, 12, 16, 0)),
      const LoginWarnBanner(margin: EdgeInsets.fromLTRB(16, 12, 16, 0)),
      if (widget.onSearch != null) _searchPill(context),
      const SizedBox(height: 6),
      _fan(context),
    ];
    final right = Padding(
      padding: const EdgeInsets.symmetric(horizontal: Sp.page),
      child: _sheet(context),
    );
    final paper = Theme.of(context).scaffoldBackgroundColor;
    return Stack(
      children: [
        const MzAura(height: 420),
        RefreshIndicator(
          onRefresh: widget.onRefresh,
          edgeOffset: MediaQuery.paddingOf(context).top,
          child: ListView(
            controller: _scroll,
            padding: EdgeInsets.fromLTRB(
              0,
              MediaQuery.paddingOf(context).top + 4,
              0,
              MediaQuery.paddingOf(context).bottom + 20,
            ),
            children: [
              MzTopBar(
                middle: widget.middle ?? (shell ? const SizedBox() : null),
                actions: [
                  ...widget.extra,
                  GlassButton(
                    icon: Icons.tune_rounded,
                    tooltip: '设置',
                    onTap: widget.onSettings,
                  ),
                  _face(context),
                ],
              ),
              if (wide)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      // 旁边那张票伸到右栏前淡出，不切一刀
                      child: ClipRect(
                        child: Stack(
                          children: [
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: left0,
                            ),
                            Positioned(
                              top: 200,
                              bottom: 0,
                              right: 0,
                              width: 64,
                              child: IgnorePointer(
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      colors: [
                                        paper.withValues(alpha: 0),
                                        paper,
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    Expanded(child: right),
                  ],
                )
              else ...[
                ...left0,
                right,
              ],
            ],
          ),
        ),
      ],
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
              gradient: context.mz.candyDeep,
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
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      child: MzPress(
        scale: 0.98,
        onTap: widget.onSearch,
        child: Container(
          constraints: const BoxConstraints(minHeight: 54),
          padding: const EdgeInsets.fromLTRB(18, 6, 7, 6),
          decoration: BoxDecoration(
            color: z.card,
            borderRadius: BorderRadius.circular(Rd.pill),
            border: Border.all(color: z.edge),
            boxShadow: z.raised,
          ),
          child: Row(
            children: [
              Icon(Icons.search_rounded, size: 22, color: cs.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  '搜视频，或粘贴 B站 链接',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 15, color: cs.onSurfaceVariant),
                ),
              ),
              if (widget.onPaste != null)
                Tooltip(
                  message: '粘贴并打开',
                  child: MzPress(
                    scale: 0.9,
                    onTap: widget.onPaste,
                    child: Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        color: z.find.soft,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        Icons.content_paste_go_rounded,
                        size: 20,
                        color: z.find.base,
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
      _totalCard(context),
      _patrolPlanCard(context),
    ];
    const peek = 132.0;
    return AnimatedBuilder(
      animation: _scroll,
      // 往上推时票卡往后退：变小、变淡、慢半拍（视差）
      builder: (context, child) {
        if (calm(context)) return child!;
        final off = _scroll.hasClients ? _scroll.offset.clamp(0.0, 460.0) : 0.0;
        final t = ((off - 120) / 340).clamp(0.0, 1.0);
        return Opacity(
          opacity: 1 - 0.55 * t,
          child: Transform.translate(
            offset: Offset(0, t * 60),
            child: Transform.scale(scale: 1 - 0.07 * t, child: child),
          ),
        );
      },
      child: Column(
        children: [
          Stack(
            clipBehavior: Clip.none,
            children: [
              // 躲在票后面探头的橘猫
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: Align(
                  alignment: const Alignment(0.12, 0),
                  child: MzPeek(width: peek, onTap: _poke),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(top: peek * 0.64),
                child: FanCarousel(
                  cardWidth: 236,
                  cardHeight: tallFor(context, 252),
                  onPage: (i) => setState(() => _card = i),
                  cards: cards,
                ),
              ),
            ],
          ),
          PageDots(count: cards.length, index: _card),
        ],
      ),
    );
  }

  /// 彩色票：上半渐变压白字，下半存根放三格小数字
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
    final stub = tallFor(context, 72);
    return Ticket(
      axis: Axis.horizontal,
      cut: -stub,
      radius: 26,
      gradient: hue.fill,
      stubColor: z.card,
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                Positioned(
                  right: -26,
                  bottom: -30,
                  child: Icon(
                    icon,
                    size: 150,
                    color: Colors.white.withValues(alpha: 0.13),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 16, 18, 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(icon, size: 17, color: Colors.white),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const Spacer(),
                      FittedBox(fit: BoxFit.scaleDown, child: big),
                      const SizedBox(height: 4),
                      Text(
                        sub,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12.5,
                          height: 1.35,
                          color: Color(0xE6FFFFFF),
                        ),
                      ),
                      if (bar != null) ...[
                        const SizedBox(height: 10),
                        MzBar(
                          bar,
                          track: Colors.white.withValues(alpha: 0.26),
                          gradient: const LinearGradient(
                            colors: [Color(0xCCFFFFFF), Colors.white],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
          SizedBox(
            height: stub,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Row(children: cells),
            ),
          ),
        ],
      ),
    );
  }

  Widget _whiteNum(num v, {String? suffix, int decimals = 0}) => RollingNum(
    v,
    suffix: suffix,
    decimals: decimals,
    size: 44,
    color: Colors.white,
  );

  /// 存根区的一格小统计
  Widget _cell(String v, String t) {
    final cs = Theme.of(context).colorScheme;
    return Expanded(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(v, style: Ty.num(17, color: cs.onSurface)),
          ),
          const SizedBox(height: 2),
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
    VoidCallback? onTap,
  }) {
    final z = context.mz;
    final cs = Theme.of(context).colorScheme;
    final stub = tallFor(context, 104);
    final url = httpsImg(cover, '480w_300h_1c');
    return Ticket(
      axis: Axis.horizontal,
      cut: -stub,
      radius: 26,
      color: z.card,
      stubColor: z.card,
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (url.isEmpty)
                  DecoratedBox(
                    decoration: BoxDecoration(gradient: z.candyDeep),
                    child: Icon(
                      Icons.pets_rounded,
                      size: 76,
                      color: Colors.white.withValues(alpha: 0.28),
                    ),
                  )
                else
                  Image.network(
                    url,
                    fit: BoxFit.cover,
                    cacheWidth: 720,
                    gaplessPlayback: true,
                    errorBuilder: (_, _, _) => DecoratedBox(
                      decoration: BoxDecoration(gradient: z.candyDeep),
                    ),
                  ),
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Color(0x59000000), Color(0x00000000)],
                      stops: [0, 0.55],
                    ),
                  ),
                ),
                Positioned(
                  left: 12,
                  top: 12,
                  right: 12,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0x8C000000),
                        borderRadius: BorderRadius.circular(Rd.pill),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (live) ...[
                            const MzEq(size: 12, color: Colors.white),
                            const SizedBox(width: 6),
                          ],
                          Flexible(
                            child: Text(
                              tag,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 11.5,
                                height: 1.25,
                                fontWeight: FontWeight.w700,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (bar != null) MzBar(bar, height: 4),
          SizedBox(
            height: bar == null ? stub : stub - 4,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 10, 14, 10),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 15,
                            height: 1.32,
                            fontWeight: FontWeight.w700,
                            color: cs.onSurface,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          sub,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Ty.sub(context),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  Container(
                    width: 46,
                    height: 46,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: z.candyDeep,
                    ),
                    child: Icon(icon, size: 24, color: Colors.white),
                  ),
                ],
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
          ? Text('还没排', style: serifStyle(36, color: Colors.white))
          : _whiteNum(d, suffix: ' / $t 节'),
      sub: p == null
          ? '点这里录月考成绩，按弱项排网课'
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
        big: _whiteNum(b.pending, suffix: ' 个待办'),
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
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            ok ? Icons.check_circle_rounded : Icons.radio_button_unchecked,
            size: 19,
            color: ok ? context.mz.down.base : cs.outline,
          ),
          const SizedBox(height: 3),
          Text(
            t,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
    return _colorTicket(
      context,
      hue: context.mz.find,
      icon: Icons.bolt_rounded,
      name: '今日经验',
      big: _whiteNum(done, suffix: ' / 65'),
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
      big: _whiteNum(st.totalLikes),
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
      big: _whiteNum(st.selectedUps.length, suffix: ' 位 UP'),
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

  Widget _sheet(BuildContext context) {
    var k = 0;
    Widget s(Widget w) => StaggerIn(index: k++, dy: 0.08, child: w);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 18),
        s(_bento(context)),
        const SizedBox(height: 14),
        s(_shortcuts(context)),
        const SizedBox(height: 18),
        s(_patrolCard(context)),
        const SizedBox(height: 12),
        s(_numbers(context)),
        const SizedBox(height: 12),
        s(_logCard(context)),
      ],
    );
  }

  /// 听歌（高）+ 学习、专注（矮）
  Widget _bento(BuildContext context) {
    final z = context.mz;
    final due = WrongBook.due().length;
    Widget small(
      Hue h,
      IconData icon,
      String t,
      String sub,
      VoidCallback tap,
    ) => Expanded(
      child: MzCard(
        hue: h,
        radius: 24,
        onTap: tap,
        padding: const EdgeInsets.fromLTRB(14, 10, 12, 10),
        child: Row(
          children: [
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    t,
                    maxLines: 1,
                    style: Ty.section(context, color: h.ink),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    sub,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.3,
                      color: h.ink.withValues(alpha: 0.78),
                    ),
                  ),
                ],
              ),
            ),
            Icon(icon, size: 30, color: h.base),
          ],
        ),
      ),
    );
    return SizedBox(
      height: tallFor(context, 170),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: _musicTile(context)),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                small(
                  z.study,
                  Icons.school_rounded,
                  '学习',
                  due > 0 ? '$due 道错题等你' : '笔记、错题、单词',
                  _study,
                ),
                const SizedBox(height: 10),
                small(
                  z.ai,
                  Icons.center_focus_strong_rounded,
                  '专注',
                  '只留网课',
                  () => showFocusStart(context),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _musicTile(BuildContext context) => ValueListenableBuilder<int>(
    valueListenable: AudioHub.I.changed,
    builder: (context, _, _) {
      final z = context.mz;
      final cur = AudioHub.I.active ? AudioHub.I.current : null;
      final n = Music.I.liked.length;
      return MzCard(
        gradient: z.music.fill,
        radius: 24,
        onTap: _music,
        padding: EdgeInsets.zero,
        child: Stack(
          children: [
            // 露出半张的唱片
            Positioned(
              right: -34,
              top: 14,
              child: _Vinyl(cover: cur?.cover ?? '', size: 118),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (cur != null)
                    MzEq(
                      on: AudioHub.I.player.playing,
                      size: 20,
                      color: Colors.white,
                    )
                  else
                    const Icon(
                      Icons.headphones_rounded,
                      size: 26,
                      color: Colors.white,
                    ),
                  const Spacer(),
                  Text('听歌', style: Ty.section(context, color: Colors.white)),
                  const SizedBox(height: 2),
                  Text(
                    cur?.title ?? (n > 0 ? '$n 首喜欢的' : '把视频当歌听'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12,
                      height: 1.3,
                      color: Color(0xE6FFFFFF),
                    ),
                  ),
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
            child: IconTile(icon: i, label: t, color: h.base, onTap: f),
          ),
      ],
    );
  }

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
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: canRun || Runner.running ? z.ai.fill : null,
                  color: canRun || Runner.running ? null : z.sunk,
                ),
                child: Center(
                  child: Runner.running
                      ? const SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.5,
                            color: Colors.white,
                          ),
                        )
                      : Icon(
                          Icons.play_arrow_rounded,
                          size: 30,
                          color: canRun
                              ? Colors.white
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
          FittedBox(fit: BoxFit.scaleDown, child: RollingNum(v, size: 26)),
          const SizedBox(height: 2),
          Text(t, maxLines: 1, style: Ty.sub(context)),
        ],
      ),
    );
    return MzCard(
      radius: 24,
      padding: const EdgeInsets.fromLTRB(0, 16, 0, 12),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: Row(
              children: [
                n('累计点赞', st.totalLikes),
                const SizedBox(width: 10),
                n('累计投币', st.totalCoins),
                const SizedBox(width: 10),
                n('累计下载', st.totalDownloads),
              ],
            ),
          ),
          if (nav.isLogin) ...[
            const SizedBox(height: 34),
            ExpRuler(value: nav.level + frac),
            Text(
              full
                  ? '经验 ${groupDigits('${nav.curExp}')} · 已满级'
                  : '经验 ${groupDigits('${nav.curExp}')} / ${groupDigits('${nav.nextExp}')}',
              style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant),
            ),
          ],
        ],
      ),
    );
  }

  Widget _logCard(BuildContext context) {
    final st = Store.I;
    final cs = Theme.of(context).colorScheme;
    final logs = st.logs.take(_allLogs ? 80 : 3).toList();
    return MzCard(
      radius: 24,
      padding: const EdgeInsets.fromLTRB(18, 8, 8, 14),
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
                decoration: BoxDecoration(gradient: context.mz.candy),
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
