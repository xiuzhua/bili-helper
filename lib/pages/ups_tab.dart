import 'package:flutter/material.dart';

import '../api.dart';
import '../batch.dart';
import '../plat.dart';
import '../store.dart';
import '../ui.dart';
import '../widgets.dart';
import 'up_select_page.dart';
import 'videos_page.dart';
import '../adapt.dart';

/// 「UP 主」页：关注的 UP 列表，点进去看全部视频；也能一键批量处理全部视频
class UpsTab extends StatefulWidget {
  final int myMid;
  final VoidCallback onGoTasks;
  final VoidCallback? onSettings;
  const UpsTab({
    super.key,
    required this.myMid,
    required this.onGoTasks,
    this.onSettings,
  });
  @override
  State<UpsTab> createState() => _UpsTabState();
}

class _UpsTabState extends State<UpsTab> {
  Future<void> _pickUps() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => UpSelectPage(myMid: widget.myMid)),
    );
    if (mounted) setState(() {});
  }

  /// 收集这些 UP 的全部视频 → 确认 → 排队（头像不用收集，直接排）
  Future<void> _allOf(List<UpInfo> ups, Set<JobKind> kinds) async {
    final b = Batch.I;
    if (b.collecting.isNotEmpty) return;
    var faces = 0;
    if (kinds.remove(JobKind.face)) faces = b.addFaces(ups);
    if (kinds.isEmpty) {
      toast(context, '已加入 $faces 个头像下载', goTasks: widget.onGoTasks);
      return;
    }
    List<VideoItem> vs;
    try {
      vs = await b.collect(ups);
    } on ApiError catch (e) {
      if (mounted) {
        toast(
          context,
          e.isRiskControl ? '收集时被 B站风控了（${e.code}），过一阵再试' : '收集失败：$e',
        );
      }
      return;
    } catch (e) {
      if (mounted) toast(context, friendly(e));
      return;
    }
    if (!mounted) return;
    if (vs.isEmpty) {
      toast(context, '一个视频都没找到');
      return;
    }
    final who = ups.length == 1 ? '「${ups.first.name}」' : '${ups.length} 位 UP';
    if (!await confirmBatch(context, vs.length, kinds, extra: '范围：$who 的全部投稿。'))
      return;
    final n = b.addAll(vs, kinds) + faces;
    if (mounted) toast(context, '已加入 $n 个任务', goTasks: widget.onGoTasks);
  }

  Future<void> _askKind(List<UpInfo> ups, String title) async {
    final pick = await showModalBottomSheet<String>(
      isScrollControlled: true,
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: SheetScroll(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(title, style: Theme.of(ctx).textTheme.titleMedium),
              ),
              if (!Plat.noBulk) ...[
                ListTile(
                  leading: const Icon(Icons.thumb_up_alt_outlined),
                  title: const Text('全部点赞'),
                  subtitle: const Text('已经赞过的会自动跳过'),
                  onTap: () => Navigator.pop(ctx, 'like'),
                ),
                ListTile(
                  leading: const Icon(Icons.monetization_on_outlined),
                  title: const Text('全部投币'),
                  subtitle: const Text('按设置里的「每个视频投几个」，硬币用完自动停'),
                  onTap: () => Navigator.pop(ctx, 'coin'),
                ),
              ],
              ListTile(
                leading: const Icon(Icons.download),
                title: const Text('全部下载…'),
                subtitle: Text(
                  '视频（${qnLabel(Store.I.dlQn)}）/ MP3 / 封面 / UP 头像，可多选',
                ),
                onTap: () => Navigator.pop(ctx, 'dl'),
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
    if (pick == null || !mounted) return;
    final Set<JobKind>? kinds = switch (pick) {
      'like' => {JobKind.like},
      'coin' => {JobKind.coin},
      _ => await pickDlKinds(context, withFace: true),
    };
    if (kinds == null || kinds.isEmpty || !mounted) return;
    await _allOf(ups, {...kinds});
  }

  @override
  Widget build(BuildContext context) {
    final st = Store.I;
    final ups = st.selectedUps;
    final cols = wideCols(context, 460, max: 1560);
    final side = wideSide(context, cols > 1 ? 1560 : 1080);
    final on = headTone(context, context.mz.home).on;
    final pad = MediaQuery.paddingOf(context);
    return ListenableBuilder(
      listenable: Batch.I,
      builder: (context, _) {
        final collecting = Batch.I.collecting;
        final busy = collecting.isNotEmpty;
        return Stack(
          children: [
            ListView(
              padding: EdgeInsets.only(bottom: pad.bottom + 16),
              children: [
                MzHead(
                  hue: context.mz.home,
                  bite: 60,
                  over: Padding(
                    padding: EdgeInsets.symmetric(horizontal: 14 + side),
                    child: _all(context, ups, busy),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      MzTopBar(
                        fg: on,
                        actions: [
                          GlassButton(
                            icon: Icons.person_add_alt_1_rounded,
                            tooltip: '选择 UP',
                            fg: on,
                            onTap: _pickUps,
                          ),
                        ],
                      ),
                      Padding(
                        padding: EdgeInsets.fromLTRB(
                          20 + side,
                          8,
                          20 + side,
                          16,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('关注的 UP', style: Ty.hero(context, color: on)),
                            Text(
                              ups.isEmpty
                                  ? '还没挑'
                                  : Plat.ios
                                  ? '${ups.length} 位 · 看投稿、批量下载'
                                  : '${ups.length} 位 · 自动点赞 / 投币 / 下载',
                              style: TextStyle(
                                fontSize: 13.5,
                                color: on.withValues(alpha: 0.8),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: 14 + side),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (busy)
                        GlassCard(
                          margin: const EdgeInsets.only(top: 10),
                          padding: const EdgeInsets.fromLTRB(16, 6, 6, 6),
                          child: Row(
                            children: [
                              const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.5,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  collecting,
                                  style: const TextStyle(fontSize: 13),
                                ),
                              ),
                              TextButton(
                                onPressed: Batch.I.stopCollect,
                                child: const Text('停止'),
                              ),
                            ],
                          ),
                        ),
                      const SizedBox(height: 16),
                      if (ups.isEmpty)
                        MzEmpty(
                          title: '还没选 UP',
                          sub: Plat.ios
                              ? '从关注列表里挑几个，\n投稿就能在这里看、一起下载'
                              : '从关注列表里挑几个，\n新视频就能一起点赞、投币、下载',
                          icon: Icons.people_alt_rounded,
                          sticker: 'search',
                          hue: context.mz.music,
                          action: '去挑 UP',
                          actionIcon: Icons.person_add_alt_1_rounded,
                          onAction: _pickUps,
                        )
                      else ...[
                        const MzSection(
                          'UP 列表',
                          sub: '点进去多选视频，右边「…」单独处理',
                          padding: EdgeInsets.fromLTRB(6, 4, 6, 10),
                        ),
                        for (var i = 0; i < ups.length; i += cols)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: Row(
                              children: [
                                for (var k = i; k < i + cols; k++) ...[
                                  if (k > i) const SizedBox(width: 12),
                                  Expanded(
                                    child: k < ups.length
                                        ? _upTicket(ups[k], busy)
                                        : const SizedBox.shrink(),
                                  ),
                                ],
                              ],
                            ),
                          ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }

  /// 一键处理全部：压在页头下沿的大票
  Widget _all(BuildContext context, List<UpInfo> ups, bool busy) {
    final cs = Theme.of(context).colorScheme;
    final z = context.mz;
    return Ticket(
      cut: -96,
      radius: 24,
      stubColor: z.ai.vivid,
      color: z.card,
      onTap: ups.isEmpty || busy
          ? null
          : () => _askKind(ups, '${ups.length} 位 UP 的全部视频'),
      // 字号调大时跟着长高，不写死高度
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 104),
        child: IntrinsicHeight(
          child: Row(
            children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(18, 14, 12, 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        '一键处理全部',
                        style: TextStyle(
                          fontSize: 13,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 2),
                      BigNum(ups.length, suffix: ' 位 UP', size: 30),
                      const SizedBox(height: 2),
                      Text(
                        Plat.ios ? '投稿全部下载，一次排进队列' : '全部点赞 / 投币 / 下载，一次排进队列',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              SizedBox(
                width: 96,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      busy ? Icons.hourglass_top_rounded : Icons.bolt_rounded,
                      size: 34,
                      color: z.fur,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      busy ? '收集中' : '开始',
                      style: Ty.title(context, 16, color: z.ai.on),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _upTicket(UpInfo u, bool busy) {
    final noCoin = Store.I.noCoinMids;
    final cs = Theme.of(context).colorScheme;
    return Ticket(
      cut: -58,
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => VideosPage(up: u, myMid: widget.myMid),
        ),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 76),
        child: IntrinsicHeight(
          child: Row(
            children: [
              const SizedBox(width: 14),
              Avatar(u.face, r: 24),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      u.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Plat.ios
                        ? Text('UID ${u.mid}', style: Ty.sub(context))
                        : noCoin.contains(u.mid)
                        ? Pill(
                            '只点赞',
                            color: cs.outline,
                            icon: Icons.thumb_up_alt_outlined,
                          )
                        : Pill(
                            '点赞 + 投币',
                            color: context.tint.terracotta,
                            icon: Icons.monetization_on_outlined,
                          ),
                  ],
                ),
              ),
              SizedBox(
                width: 58,
                child: IconButton(
                  tooltip: '一键处理',
                  icon: const Icon(Icons.more_horiz),
                  onPressed: busy
                      ? null
                      : () => _askKind([u], '「${u.name}」的全部视频'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
