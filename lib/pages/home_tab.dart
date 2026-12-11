import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../api.dart';
import '../logsafe.dart';
import '../runner.dart';
import '../store.dart';
import '../ui.dart';
import '../widgets.dart';
import 'at_lists_page.dart';
import 'downloads_page.dart';

extension _OrElse on String {
  String ifEmpty(String other) => isEmpty ? other : this;
}

/// 「概览」页：照海报第一张排——扇形票卡 + 经验刻度尺 + 底部大白板
class HomeDashboard extends StatelessWidget {
  final NavInfo nav;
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
    required this.reward,
    required this.status,
    required this.onRefresh,
    required this.onRun,
    required this.onSettings,
    required this.onTab,
    this.onLogs,
  });

  void onLogsCleared() => onLogs?.call();

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    const wk = ['一', '二', '三', '四', '五', '六', '日'];
    return Backdrop(
      color: Pal.terracotta,
      height: 430,
      child: RefreshIndicator(
        onRefresh: onRefresh,
        child: ListView(
          padding: EdgeInsets.fromLTRB(
            0,
            MediaQuery.paddingOf(context).top + 4,
            0,
            MediaQuery.paddingOf(context).bottom + 16,
          ),
          children: [
            BigHeader(
              title: nav.uname,
              sub: '周${wk[now.weekday - 1]} · ${now.month}月${now.day}日',
              actions: [
                GlassButton(
                  icon: Icons.download_done_rounded,
                  tooltip: '已下载',
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const DownloadsPage()),
                  ),
                ),
                GlassButton(icon: Icons.tune_rounded, tooltip: '设置', onTap: onSettings),
              ],
            ),
            const SizedBox(height: 14),
            Center(child: FanStack(front: _profileTicket(context))),
            _ruler(context),
            const SizedBox(height: 10),
            Padding(padding: const EdgeInsets.symmetric(horizontal: 14), child: _sheet(context)),
          ],
        ),
      ),
    );
  }

  /// 正中间那张票：头像 + 名字 + 硬币余额
  Widget _profileTicket(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Ticket(
      axis: Axis.horizontal,
      cut: 140,
      radius: 24,
      child: Column(
        children: [
          const SizedBox(height: 18),
          Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: ticketFill(context),
              borderRadius: BorderRadius.circular(20),
              boxShadow: softShadow(context),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(17),
              child: SizedBox(width: 60, height: 60, child: _squareFace(context, nav.face)),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                'LV${nav.level}',
                style: const TextStyle(
                  color: Pal.terracotta,
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                ),
              ),
              if (nav.isVip) ...[
                const SizedBox(width: 6),
                Pill(nav.vipLabel.isEmpty ? '大会员' : nav.vipLabel, color: Pal.plum),
              ],
            ],
          ),
          const SizedBox(height: 2),
          Text('UID ${nav.mid}', style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
          const Spacer(),
          BigNum(nav.money, decimals: nav.money % 1 == 0 ? 0 : 1, suffix: ' 币', size: 30),
          Text(
            '今日自动投 ${Store.I.coinsUsedToday}/${Store.I.coinPerDay}',
            style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
          ),
          const SizedBox(height: 14),
        ],
      ),
    );
  }

  Widget _squareFace(BuildContext context, String face) {
    final url = httpsImg(face, '180w_180h');
    final bg = Theme.of(context).colorScheme.surfaceContainerHighest;
    if (url.isEmpty) return Container(color: bg, child: const Icon(Icons.person, size: 32));
    return Image.network(
      url,
      fit: BoxFit.cover,
      errorBuilder: (_, _, _) => Container(color: bg, child: const Icon(Icons.person)),
    );
  }

  /// 经验刻度尺
  Widget _ruler(BuildContext context) {
    final full = nav.level >= 6;
    final frac = full || nav.nextExp <= 0 ? 0.0 : (nav.curExp / nav.nextExp).clamp(0.0, 0.99);
    return Column(
      children: [
        ExpRuler(value: nav.level + frac),
        Text(
          full ? '经验 ${nav.curExp} · 已满级' : '经验 ${nav.curExp} / ${nav.nextExp}',
          style: TextStyle(fontSize: 11, color: Theme.of(context).colorScheme.onSurfaceVariant),
        ),
      ],
    );
  }

  /// 底部大白板：统计 + 每日任务 + 巡检 + 快捷入口 + 日志
  Widget _sheet(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final st = Store.I;
    final r = reward;
    return GlassCard(
      radius: 30,
      color: isDark(context) ? const Color(0xFF1E1E21) : Pal.cream,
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
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('累计投币', style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
                    BigNum(st.totalCoins, size: 34),
                  ],
                ),
              ),
              Text(
                '巡检 ${st.totalRuns} 次',
                style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _likeDlBar(context),
          if (r != null) ...[const SizedBox(height: 14), _dailyCard(context, r)],
          const SizedBox(height: 12),
          _patrolCard(context),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: IconTile(
                  icon: Icons.people_alt_outlined,
                  label: 'UP 视频',
                  onTap: () => onTab(1),
                ),
              ),
              Expanded(
                child: IconTile(
                  icon: Icons.local_fire_department_outlined,
                  label: '推荐热门',
                  color: Pal.needle,
                  onTap: () => onTab(2),
                ),
              ),
              Expanded(
                child: IconTile(
                  icon: Icons.alternate_email,
                  label: '@ 名单',
                  color: Pal.indigo,
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => AtListsPage(myMid: nav.mid)),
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
          const SizedBox(height: 10),
          _logCard(context),
        ],
      ),
    );
  }

  /// 「已扣 / 待扣」那条：左边点赞（淡紫块），右边下载（斜纹）
  Widget _likeDlBar(BuildContext context) {
    final st = Store.I;
    final cs = Theme.of(context).colorScheme;
    final dark = isDark(context);
    return SizedBox(
      height: 64,
      child: Row(
        children: [
          Expanded(
            flex: 2,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                color: dark ? const Color(0xFF2C2E4A) : Pal.lavender,
                borderRadius: const BorderRadius.horizontal(
                  left: Radius.circular(16),
                  right: Radius.circular(6),
                ),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('累计点赞', style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
                  BigNum(st.totalLikes, size: 20),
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
                    Text('累计下载', style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
                    BigNum(st.totalDownloads, size: 20),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 每日经验任务（四格小票）
  Widget _dailyCard(BuildContext context, DailyReward r) {
    final cs = Theme.of(context).colorScheme;
    final dark = isDark(context);
    Widget cell(String t, String v, bool ok, Color tint) => Expanded(
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 3),
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          color: ok
              ? (dark ? Color.lerp(tint, Colors.black, 0.6) : tint)
              : cs.onSurface.withValues(alpha: 0.04),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: glassEdge(context)),
        ),
        child: Column(
          children: [
            Icon(
              ok ? Icons.check_circle_rounded : Icons.radio_button_unchecked,
              size: 18,
              color: ok ? const Color(0xFF2E8B57) : cs.outline,
            ),
            const SizedBox(height: 4),
            Text(t, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
            Text(v, style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
          ],
        ),
      ),
    );
    final done = [r.login, r.watch, r.share].where((b) => b).length * 5 + r.coinsExp;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Text('今日经验', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
            const Spacer(),
            Text('$done / 65', style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            cell('登录', '+5', r.login, Pal.mint),
            cell('观看', '+5', r.watch, Pal.sky),
            cell('分享', '+5', r.share, Pal.lemon),
            cell('投币', '${r.coinsExp}/50', r.coinsExp >= 50, Pal.peach),
          ],
        ),
      ],
    );
  }

  /// 巡检卡：深靛蓝（海报里的 Plasma 卡）
  Widget _patrolCard(BuildContext context) {
    final st = Store.I;
    final ups = st.selectedUps;
    final last = st.lastRunMs == 0
        ? '还没巡检过'
        : DateTime.fromMillisecondsSinceEpoch(st.lastRunMs).toString().substring(5, 16);
    final modes = [
      if (st.autoLike) '点赞',
      if (st.autoCoin) '投币 ×${st.coinPerVideo >= 2 ? 2 : 1}',
      if (st.dailyTask) '每日任务',
    ];
    const w70 = Color(0xB3FFFFFF);
    final canRun = !Runner.running && ups.isNotEmpty;
    return GlassCard(
      radius: 22,
      side: BorderSide.none,
      gradient: const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Pal.indigoLight, Pal.indigo],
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
                      child: const Icon(Icons.radar, size: 15, color: Colors.white),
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
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    BigNum(ups.length, size: 30, color: Colors.white),
                    const Padding(
                      padding: EdgeInsets.only(bottom: 4, left: 4),
                      child: Text('位 UP', style: TextStyle(color: w70, fontSize: 13)),
                    ),
                  ],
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
                if (status.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      status,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontSize: 12),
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
              onTap: canRun ? onRun : null,
              child: SizedBox(
                width: 56,
                height: 56,
                child: Center(
                  child: Runner.running
                      ? const SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white),
                        )
                      : const Icon(Icons.play_arrow_rounded, size: 32, color: Pal.indigo),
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
              const Text('日志', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
              const Spacer(),
              if (st.logs.isNotEmpty) ...[
                TextButton.icon(
                  icon: const Icon(Icons.copy_all_outlined, size: 18),
                  label: const Text('复制'),
                  onPressed: () async {
                    // 写入时已打码；这里再过一遍，老版本留下的日志也安全
                    await Clipboard.setData(ClipboardData(text: st.logs.map(redact).join('\n')));
                    if (context.mounted) toast(context, '已复制（Cookie / 令牌已打码，可以放心发给别人）');
                  },
                ),
                TextButton.icon(
                  icon: const Icon(Icons.delete_sweep_outlined, size: 18),
                  label: const Text('清空'),
                  onPressed: () async {
                    await st.clearLogs();
                    onLogsCleared();
                  },
                ),
              ],
            ],
          ),
          if (st.logs.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text('暂无日志', style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
            ),
          ...st.logs
              .take(80)
              .map(
                (l) => Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Text(l, style: const TextStyle(fontSize: 12, height: 1.35)),
                ),
              ),
        ],
      ),
    );
  }
}
