import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../ai_study.dart' show WrongBook;
import '../api.dart';
import '../gaokao.dart';
import '../learn_along.dart' show LiveQuiz;
import '../study_plan.dart';
import '../batch.dart';
import '../plat.dart';
import '../logsafe.dart';
import '../runner.dart';
import '../store.dart';
import '../ui.dart';
import '../widgets.dart';
import 'at_lists_page.dart';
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

/// 「概览」页：照参考视频排——可左右拖的扇形票卡（头部颜色跟着卡变）+ 经验刻度尺 + 底部大白板
class HomeDashboard extends StatefulWidget {
  final NavInfo nav;
  final NavStat? stat;
  final DailyReward? reward;
  final String status;
  final Future<void> Function() onRefresh;
  final VoidCallback onRun;
  final VoidCallback onSettings;
  final ValueChanged<int> onTab;
  final VoidCallback? onLogs;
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
  });

  @override
  State<HomeDashboard> createState() => _HomeDashboardState();
}

class _HomeDashboardState extends State<HomeDashboard> {
  List<Color> get _tints {
    final t = context.tint;
    return [
      t.terracotta,
      const Color(0xFF3A7CA5), // v1.7：本周学习
      t.indigo,
      t.plum,
      const Color(0xFF2E7D5B),
      t.slate,
    ];
  }

  static const _names = ['账号', '本周学习', '今日经验', '累计战绩', '任务队列', '巡检计划'];
  final _scroll = ScrollController();
  int _card = 0;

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

  Color _stub(Color c) =>
      isDark(context) ? Color.lerp(c, Colors.black, 0.62)! : c;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    const wk = ['一', '二', '三', '四', '五', '六', '日'];
    return Backdrop(
      color: _tints[_card],
      height: 430,
      child: RefreshIndicator(
        onRefresh: widget.onRefresh,
        child: ListView(
          controller: _scroll,
          padding: EdgeInsets.fromLTRB(
            0,
            MediaQuery.paddingOf(context).top + 4,
            0,
            MediaQuery.paddingOf(context).bottom + 16,
          ),
          children: [
            BigHeader(
              title: '${greeting(now)}，${nav.uname}',
              sub:
                  '周${wk[now.weekday - 1]} · ${now.month}月${now.day}日 · ${_names[_card]}',
              actions: [
                GlassButton(
                  icon: Icons.library_music_outlined,
                  tooltip: '听歌区',
                  onTap: () => openMusic(context),
                ),
                // v1.5：专注模式
                GlassButton(
                  icon: Icons.center_focus_strong_rounded,
                  tooltip: '专注模式（只留网课）',
                  onTap: () => showFocusStart(context),
                ),
                GlassButton(
                  icon: Icons.school_outlined,
                  tooltip: '学习',
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const NotebooksPage()),
                  ),
                ),
                GlassButton(
                  icon: Icons.person_outline_rounded,
                  tooltip: '我的主页',
                  onTap: _openMe,
                ),
                GlassButton(
                  icon: Icons.tune_rounded,
                  tooltip: '设置',
                  onTap: widget.onSettings,
                ),
              ],
            ),
            const LoginWarnBanner(margin: EdgeInsets.fromLTRB(14, 6, 14, 0)),
            const SizedBox(height: 10),
            // 往上推白板时，票卡区往后退：变小、变淡、慢半拍（视差）
            AnimatedBuilder(
              animation: _scroll,
              builder: (context, child) {
                final off = _scroll.hasClients
                    ? _scroll.offset.clamp(0.0, 400.0)
                    : 0.0;
                final t = off / 320;
                return Opacity(
                  opacity: (1 - 0.7 * t).clamp(0.0, 1.0),
                  child: Transform.translate(
                    offset: Offset(0, off * 0.35),
                    child: Transform.scale(
                      scale: 1 - 0.1 * t.clamp(0.0, 1.0),
                      child: child,
                    ),
                  ),
                );
              },
              child: Column(
                children: [
                  FanCarousel(
                    cardWidth: 224,
                    cardHeight: tallFor(context, 240),
                    onPage: (i) => setState(() => _card = i),
                    cards: [
                      _accountCard(context),
                      _studyCard(context),
                      _todayCard(context),
                      _totalCard(context),
                      _queueCard(context),
                      _patrolPlanCard(context),
                    ],
                  ),
                  PageDots(count: _names.length, index: _card),
                  const SizedBox(height: 6),
                  _ruler(context),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: _sheet(context),
            ),
          ],
        ),
      ),
    );
  }

  // ======================= 票卡 =======================

  Widget _cardTitle(IconData icon, String t, Color c) => Row(
    children: [
      Container(
        width: 24,
        height: 24,
        decoration: BoxDecoration(
          color: c.withValues(alpha: 0.14),
          shape: BoxShape.circle,
        ),
        child: Icon(icon, size: 15, color: c),
      ),
      const SizedBox(width: 8),
      Expanded(
        child: Text(
          t,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
        ),
      ),
    ],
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
            child: Text(
              v,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
            ),
          ),
          Text(
            t,
            maxLines: 1,
            style: TextStyle(fontSize: 10, color: cs.onSurfaceVariant),
          ),
        ],
      ),
    );
  }

  /// 第 1 张：头像 + 等级 + 粉丝 / 关注 / 动态 + 硬币，点进「我的主页」
  Widget _accountCard(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final s = widget.stat;
    return Ticket(
      axis: Axis.horizontal,
      cut: tallFor(context, 160),
      radius: 24,
      stubColor: _stub(context.tint.peach),
      onTap: _openMe,
      child: Column(
        children: [
          const SizedBox(height: 14),
          Hero(
            tag: 'me-face',
            child: Container(
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                color: ticketFill(context),
                borderRadius: BorderRadius.circular(18),
                boxShadow: softShadow(context),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(15),
                child: SizedBox(
                  width: 48,
                  height: 48,
                  child: squareFace(context, nav.face),
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          SizedBox(
            height: tallFor(context, 22),
            child: FittedBox(
              // 大字号时会员标签放不下就整行缩小
              fit: BoxFit.scaleDown,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'LV${nav.level}',
                    style: TextStyle(
                      color: context.tint.terracotta,
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  if (nav.isVip) ...[
                    const SizedBox(width: 6),
                    Pill(
                      nav.vipLabel.isEmpty ? '大会员' : nav.vipLabel,
                      color: context.tint.plum,
                    ),
                  ],
                ],
              ),
            ),
          ),
          Text(
            'UID ${nav.mid}',
            style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              children: [
                _cell(s == null ? '-' : wanText(s.follower), '粉丝'),
                _cell(s == null ? '-' : wanText(s.following), '关注'),
                _cell(s == null ? '-' : wanText(s.dynamics), '动态'),
              ],
            ),
          ),
          const Spacer(),
          RollingNum(
            nav.money,
            decimals: nav.money % 1 == 0 ? 0 : 1,
            suffix: ' 币',
            size: 26,
          ),
          Text(
            '我的主页 · 历史 / 收藏 / 投稿 ›',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
          ),
          const SizedBox(height: 12),
        ],
      ),
    );
  }

  /// v1.7 第 2 张：本周学习（学习计划进度、今天要复习的错题、边看边测）
  Widget _studyCard(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final p = StudyPlan.current();
    final (d, t) = p == null ? (0, 0) : StudyPlan.progress(p);
    final due = WrongBook.due().length;
    final (qr, qn) = LiveQuiz.today();
    final subs = p == null
        ? const <String, (int, int)>{}
        : StudyPlan.bySubject(p);
    final exam = Gaokao.next();
    return Ticket(
      axis: Axis.horizontal,
      cut: -tallFor(context, 64),
      radius: 24,
      stubColor: _stub(const Color(0xFF3A7CA5)),
      onTap: () => openStudyPlan(context),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _cardTitle(
              Icons.event_note_rounded,
              '本周学习',
              const Color(0xFF3A7CA5),
            ),
            const SizedBox(height: 14),
            if (p == null)
              Text('还没排', style: serifStyle(30, color: cs.onSurface))
            else
              RollingNum(d, suffix: ' / $t 节', size: 36),
            const SizedBox(height: 2),
            Text(
              p == null
                  ? '点这里录月考成绩，按弱项排网课'
                  : subs.isEmpty
                  ? '没挑到网课，点进去看看'
                  : subs.entries
                        .map((e) => '${e.key} ${e.value.$1}/${e.value.$2}')
                        .join(' · '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
            ),
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: LinearProgressIndicator(
                value: t == 0 ? 0 : d / t,
                minHeight: 6,
                color: const Color(0xFF3A7CA5),
                backgroundColor: cs.onSurface.withValues(alpha: 0.08),
              ),
            ),
            const Spacer(),
            SizedBox(
              height: tallFor(context, 64),
              child: Row(
                children: [
                  _cell('$due', '今天错题'),
                  _cell(qn == 0 ? '-' : '$qr/$qn', '边看边测'),
                  _cell(
                    exam == null ? '-' : '${Gaokao.daysLeft(exam)}',
                    '距${exam?.name ?? '高考'}',
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 第 3 张：今日经验（登录 / 观看 / 分享 / 投币）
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
            size: 18,
            color: ok ? const Color(0xFF2E8B57) : cs.outline,
          ),
          const SizedBox(height: 2),
          Text(
            t,
            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
    return Ticket(
      axis: Axis.horizontal,
      cut: -tallFor(context, 64),
      radius: 24,
      stubColor: _stub(context.tint.lavender),
      onTap: widget.onRefresh,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _cardTitle(Icons.bolt_rounded, '今日经验', context.tint.indigo),
            const SizedBox(height: 14),
            RollingNum(done, suffix: ' / 65', size: 36),
            const SizedBox(height: 2),
            Text(
              r == null
                  ? '还没拿到数据，下拉刷新'
                  : done >= 65
                  ? '今天的经验拿满啦'
                  : '还差 ${65 - done} 经验',
              style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
            ),
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: TweenAnimationBuilder<double>(
                tween: Tween(begin: 0, end: done / 65),
                duration: const Duration(milliseconds: 1100),
                curve: Curves.easeOutCubic,
                builder: (_, v, _) => LinearProgressIndicator(
                  value: v,
                  minHeight: 6,
                  color: context.tint.indigoLight,
                  backgroundColor: cs.onSurface.withValues(alpha: 0.08),
                ),
              ),
            ),
            const Spacer(),
            SizedBox(
              height: tallFor(context, 64),
              child: Row(
                children: [
                  chip('登录', r?.login ?? false),
                  chip('观看', r?.watch ?? false),
                  chip('分享', r?.share ?? false),
                  chip('投币 ${r?.coinsExp ?? 0}', (r?.coinsExp ?? 0) >= 50),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 第 3 张：累计战绩
  Widget _totalCard(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final st = Store.I;
    return Ticket(
      axis: Axis.horizontal,
      cut: -tallFor(context, 64),
      radius: 24,
      stubColor: _stub(context.tint.rose),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _cardTitle(Icons.emoji_events_outlined, '累计战绩', context.tint.plum),
            const SizedBox(height: 14),
            RollingNum(st.totalLikes, size: 36),
            Text(
              '个赞送出去了',
              style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
            ),
            const Spacer(),
            SizedBox(
              height: tallFor(context, 64),
              child: Row(
                children: [
                  _cell(wanText(st.totalCoins), '投币'),
                  _cell(wanText(st.totalDownloads), '下载'),
                  _cell(wanText(st.totalRuns), '巡检'),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 第 4 张：下载 / 批量任务队列（实时）
  Widget _queueCard(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: Batch.I,
      builder: (context, _) {
        final b = Batch.I;
        return Ticket(
          axis: Axis.horizontal,
          cut: -tallFor(context, 64),
          radius: 24,
          stubColor: _stub(context.tint.mint),
          onTap: () => widget.onTab(3),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _cardTitle(
                  Icons.download_rounded,
                  '任务队列',
                  const Color(0xFF2E7D5B),
                ),
                const SizedBox(height: 14),
                RollingNum(b.pending, suffix: ' 个待办', size: 36),
                Text(
                  b.pending == 0 ? '队列是空的，去挑几个视频吧' : '点开看进度 ›',
                  style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                ),
                const Spacer(),
                SizedBox(
                  height: tallFor(context, 64),
                  child: Row(
                    children: [
                      _cell('${b.count(JobState.running)}', '进行中'),
                      _cell('${b.count(JobState.done)}', '已完成'),
                      _cell('${b.count(JobState.failed)}', '失败'),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// 第 5 张：巡检计划
  Widget _patrolPlanCard(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final st = Store.I;
    final last = st.lastRunMs == 0
        ? '还没跑过'
        : DateTime.fromMillisecondsSinceEpoch(
            st.lastRunMs,
          ).toString().substring(5, 16);
    return Ticket(
      axis: Axis.horizontal,
      cut: -tallFor(context, 64),
      radius: 24,
      stubColor: _stub(context.tint.sky),
      onTap: () => widget.onTab(1),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _cardTitle(Icons.radar, '巡检计划', context.tint.slate),
            const SizedBox(height: 14),
            RollingNum(st.selectedUps.length, suffix: ' 位 UP', size: 36),
            Text(
              '上次 $last',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
            ),
            const Spacer(),
            SizedBox(
              height: tallFor(context, 64),
              child: Row(
                children: [
                  _cell('${st.perUp}', '每位视频'),
                  _cell(st.autoLike ? '开' : '关', '点赞'),
                  _cell(
                    st.autoCoin ? '×${st.coinPerVideo >= 2 ? 2 : 1}' : '关',
                    '投币',
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 经验刻度尺
  Widget _ruler(BuildContext context) {
    final full = nav.level >= 6;
    final frac = full || nav.nextExp <= 0
        ? 0.0
        : (nav.curExp / nav.nextExp).clamp(0.0, 0.99);
    return Column(
      children: [
        ExpRuler(value: nav.level + frac),
        Text(
          full ? '经验 ${nav.curExp} · 已满级' : '经验 ${nav.curExp} / ${nav.nextExp}',
          style: TextStyle(
            fontSize: 11,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }

  // ======================= 底部白板 =======================

  Widget _sheet(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final st = Store.I;
    var k = 0;
    Widget s(Widget w) => StaggerIn(index: k++, child: w);
    return GlassCard(
      radius: 30,
      color: context.tint.sheet,
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: cs.outlineVariant,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 12),
          s(
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '累计投币',
                        style: TextStyle(
                          fontSize: 12,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                      RollingNum(st.totalCoins, size: 34),
                    ],
                  ),
                ),
                Text(
                  '巡检 ${st.totalRuns} 次',
                  style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          s(_likeDlBar(context)),
          const SizedBox(height: 12),
          s(_patrolCard(context)),
          const SizedBox(height: 14),
          s(
            Row(
              children: [
                Expanded(
                  child: IconTile(
                    icon: Icons.person_outline_rounded,
                    label: '我的主页',
                    color: context.tint.plum,
                    onTap: _openMe,
                  ),
                ),
                Expanded(
                  child: IconTile(
                    icon: Icons.people_alt_outlined,
                    label: 'UP 视频',
                    onTap: () => widget.onTab(1),
                  ),
                ),
                Expanded(
                  child: IconTile(
                    icon: Icons.local_fire_department_outlined,
                    label: '热门',
                    color: context.tint.needle,
                    onTap: () => widget.onTab(2),
                  ),
                ),
                Expanded(
                  child: IconTile(
                    icon: Icons.alternate_email,
                    label: '@ 名单',
                    color: context.tint.indigo,
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => AtListsPage(myMid: nav.mid),
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: IconTile(
                    icon: Icons.folder_special_outlined,
                    label: '已下载',
                    color: const Color(0xFF2E8B57),
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const DownloadsPage()),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          s(_logCard(context)),
        ],
      ),
    );
  }

  /// 「已扣 / 待扣」那条：左边点赞（淡紫块），右边下载（斜纹）
  Widget _likeDlBar(BuildContext context) {
    final st = Store.I;
    final cs = Theme.of(context).colorScheme;
    return SizedBox(
      height: tallFor(context, 64),
      child: Row(
        children: [
          Expanded(
            flex: 2,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                color: context.tint.band,
                borderRadius: const BorderRadius.horizontal(
                  left: Radius.circular(16),
                  right: Radius.circular(6),
                ),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '累计点赞',
                    style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
                  ),
                  RollingNum(st.totalLikes, size: 20),
                ],
              ),
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            flex: 3,
            child: Hatch(
              radius: 16,
              child: Container(
                alignment: Alignment.centerRight,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                decoration: BoxDecoration(
                  color: cs.onSurface.withValues(alpha: 0.03),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      '累计下载',
                      style: TextStyle(
                        fontSize: 11,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                    RollingNum(st.totalDownloads, size: 20),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 巡检卡：深靛蓝（海报里的 Plasma 卡）
  Widget _patrolCard(BuildContext context) {
    final st = Store.I;
    final ups = st.selectedUps;
    final last = st.lastRunMs == 0
        ? '还没巡检过'
        : DateTime.fromMillisecondsSinceEpoch(
            st.lastRunMs,
          ).toString().substring(5, 16);
    final modes = [
      if (st.autoLike) '点赞',
      if (st.autoCoin) '投币 ×${st.coinPerVideo >= 2 ? 2 : 1}',
      if (st.dailyTask) '每日任务',
    ];
    const w70 = Color(0xB3FFFFFF);
    final canRun = !Plat.desktop && !Runner.running && ups.isNotEmpty;
    return GlassCard(
      radius: 22,
      side: BorderSide.none,
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [context.tint.indigoLight, context.tint.indigo],
      ),
      padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 22,
                      height: 22,
                      decoration: const BoxDecoration(
                        color: Colors.white24,
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.radar,
                        size: 15,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(width: 8),
                    const Text(
                      '自动巡检',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                FittedBox(
                  // 小屏 + 大字号放不下就整行缩小
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      BigNum(ups.length, size: 30, color: Colors.white),
                      const Padding(
                        padding: EdgeInsets.only(bottom: 4, left: 4),
                        child: Text(
                          '位 UP',
                          style: TextStyle(color: w70, fontSize: 13),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  ups.isEmpty
                      ? '还没选 UP，去「UP 主」页挑几个'
                      : '每位最新 ${st.perUp} 个 · ${modes.isEmpty ? '什么都没开' : modes.join(' / ')}',
                  style: const TextStyle(color: w70, fontSize: 12),
                ),
                Text(
                  '${[if (st.autoGapMin > 0) '打开时 ${st.autoGapMin} 分钟', if (st.pollMin > 0) '定时 ${st.pollMin} 分钟'].join(' · ').ifEmpty('自动已关')} · 上次 $last',
                  style: const TextStyle(color: w70, fontSize: 12),
                ),
                if (widget.status.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 250),
                      child: Text(
                        widget.status,
                        key: ValueKey(widget.status),
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Material(
            color: canRun ? Colors.white : Colors.white24,
            shape: const CircleBorder(),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: canRun ? widget.onRun : null,
              child: SizedBox(
                width: 56,
                height: 56,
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
                          size: 32,
                          color: context.tint.indigo,
                        ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _logCard(BuildContext context) {
    final st = Store.I;
    final cs = Theme.of(context).colorScheme;
    return GlassCard(
      radius: 20,
      color: ticketFill(context),
      padding: const EdgeInsets.fromLTRB(16, 6, 6, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text(
                '日志',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
              ),
              const Spacer(),
              if (st.logs.isNotEmpty) ...[
                TextButton.icon(
                  icon: const Icon(Icons.copy_all_outlined, size: 18),
                  label: const Text('复制'),
                  onPressed: () async {
                    // 写入时已打码；这里再过一遍，老版本留下的日志也安全
                    await Clipboard.setData(
                      ClipboardData(text: st.logs.map(redact).join('\n')),
                    );
                    if (context.mounted)
                      toast(context, '已复制（Cookie / 令牌已打码，可以放心发给别人）');
                  },
                ),
                TextButton.icon(
                  icon: const Icon(Icons.delete_sweep_outlined, size: 18),
                  label: const Text('清空'),
                  onPressed: () async {
                    await st.clearLogs();
                    widget.onLogs?.call();
                    if (mounted) setState(() {});
                  },
                ),
              ],
            ],
          ),
          if (st.logs.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(
                '暂无日志',
                style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
              ),
            ),
          ...st.logs
              .take(80)
              .map(
                (l) => Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Text(
                    l,
                    style: const TextStyle(fontSize: 12, height: 1.35),
                  ),
                ),
              ),
        ],
      ),
    );
  }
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
