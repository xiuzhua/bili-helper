import 'package:flutter/material.dart';

import 'net_err.dart';
import '../api.dart';
import '../batch.dart';
import '../store.dart';
import '../ui.dart';
import '../widgets.dart';
import 'downloads_page.dart';
import 'plan_page.dart';
import 'login_warn.dart';
import '../desk_keys.dart';
import '../adapt.dart';
import '../plat.dart';

/// 「任务」页：批量点赞 / 投币 / 评论 / 下载的进度。
/// 下载好的任务：点一下打开，长按或点「⋮」可以分享 / 删除 / 复制位置
class TasksTab extends StatelessWidget {
  const TasksTab({super.key});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: Batch.I,
      builder: (context, _) {
        final b = Batch.I;
        final jobs = b.jobs.reversed.toList(); // 新加的在上面
        final running = jobs.where((j) => j.state == JobState.running).toList();
        final waiting = jobs.where((j) => j.state == JobState.waiting).toList();
        final paused = jobs.where((j) => j.state == JobState.paused).toList();
        final ended = jobs.where((j) => j.finished).toList();
        // v1.3：等着的按真正的下载顺序排，排在上面的先下
        final shown = [...running, ...waiting, ...paused.reversed, ...ended];
        final dlWait = waiting.where((j) => j.kind.isDownload).length;
        final dlActive =
            dlWait + running.where((j) => j.kind.isDownload).length;
        final pad = MediaQuery.paddingOf(context);
        // 窄屏大字放不下两个带字的按钮，只留图标，长按有说明
        final tight =
            MediaQuery.sizeOf(context).width /
                MediaQuery.textScalerOf(context).scale(1) <
            300;
        final head = <Widget>[
          BigHeader(
            flush: true,
            title: '任务',
            sub: b.pending > 0 ? '还有 ${b.pending} 个没做完' : '队列空闲',
            actions: [
              GlassButton(
                icon: Icons.event_note_outlined,
                label: tight ? null : '明天预告',
                tooltip: '明天预告',
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const PlanPage()),
                ),
              ),
              GlassButton(
                icon: Icons.folder_special_outlined,
                label: tight ? null : '已下载 ${Store.I.dlHistory.length}',
                tooltip: '已下载',
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const DownloadsPage()),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          if (jobs.isNotEmpty)
            _summary(context, b, jobs, ended.length, paused.length),
          if (dlActive > 0)
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 10, 6, 0),
              child: Text(
                '同时下 ${Store.I.dlConcurrency} 个 · 每个 ${Store.I.dlConns} 条连接'
                '${Store.I.dlNotify
                    ? Plat.desktop
                          ? ' · 缩到托盘也会继续'
                          : ' · 切到后台也会继续（看通知栏）'
                    : ''}',
                style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
              ),
            ),
          if (b.actPaused)
            GlassCard(
              margin: const EdgeInsets.only(top: 10),
              color: cs.errorContainer,
              padding: const EdgeInsets.fromLTRB(16, 10, 10, 10),
              child: Row(
                children: [
                  Icon(Icons.pause_circle, color: cs.onErrorContainer),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      '点赞 / 投币 / 评论被风控，已暂停\n下载不受影响。建议等十几分钟再继续',
                      style: TextStyle(
                        color: cs.onErrorContainer,
                        fontSize: 13,
                      ),
                    ),
                  ),
                  FilledButton(onPressed: b.resume, child: const Text('继续')),
                ],
              ),
            ),
          const OfflineBar(),
          const LoginWarnBanner(),
          const SizedBox(height: 12),
          if (jobs.isNotEmpty)
            HDrag(
              child: SingleChildScrollView(
                clipBehavior: Clip.none,
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    if (paused.isNotEmpty)
                      _act(
                        context,
                        Icons.play_arrow_rounded,
                        '继续 ${paused.length} 个',
                        b.resumePaused,
                        main: true,
                      ),
                    if (dlActive > 0)
                      _act(
                        context,
                        Icons.pause_rounded,
                        '暂停下载',
                        b.pauseDownloads,
                      ),
                    if (dlWait > 1)
                      _act(
                        context,
                        Icons.sort_rounded,
                        '短的先下',
                        b.sortWaitingShortFirst,
                      ),
                    _act(
                      context,
                      Icons.stop_circle_outlined,
                      '全部取消',
                      b.pending == 0 ? null : b.cancelAll,
                    ),
                    _act(
                      context,
                      Icons.replay_rounded,
                      '重试失败',
                      b.count(JobState.failed) == 0 ? null : b.retryFailed,
                    ),
                    _act(
                      context,
                      Icons.restart_alt_rounded,
                      '失败的全部重下',
                      b.jobs.any(
                            (j) =>
                                j.kind.isDownload && j.state == JobState.failed,
                          )
                          ? b.redownloadFailed
                          : null,
                    ),
                    _act(
                      context,
                      Icons.cleaning_services_outlined,
                      '清除已结束',
                      ended.isNotEmpty ? b.clearFinished : null,
                    ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 4),
        ];
        // 分组标题插在任务中间
        final rows = <Object>[
          for (final (t, l) in [
            ('正在做', running),
            ('排队中', waiting),
            ('暂停的', paused.reversed.toList()),
            ('做完的', ended),
          ])
            if (l.isNotEmpty) ...['$t  ${l.length}', ...l],
        ];
        return Stack(
          children: [
            const MzAura(height: 260),
            shown.isEmpty
                ? ListView(
                    padding: EdgeInsets.fromLTRB(
                      14 + wideSide(context, 1080),
                      pad.top + 4,
                      14 + wideSide(context, 1080),
                      pad.bottom + 16,
                    ),
                    children: [
                      ...head,
                      const SizedBox(height: 36),
                      const MzEmpty(
                        title: '没有任务',
                        sub: '去「UP 主」或「发现」页多选视频，\n点下载就会排到这里',
                        icon: Icons.inbox_rounded,
                        sticker: 'sleep',
                      ),
                    ],
                  )
                : ListView.builder(
                    padding: EdgeInsets.fromLTRB(
                      14 + wideSide(context, 1080),
                      pad.top + 4,
                      14 + wideSide(context, 1080),
                      pad.bottom + 16,
                    ),
                    itemCount: head.length + rows.length,
                    itemBuilder: (_, i) {
                      if (i < head.length) return head[i];
                      final r = rows[i - head.length];
                      if (r is! Job) {
                        return Padding(
                          padding: const EdgeInsets.fromLTRB(6, 14, 6, 8),
                          child: Text('$r', style: Ty.section(context)),
                        );
                      }
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: _JobTile(r),
                      );
                    },
                  ),
          ],
        );
      },
    );
  }

  /// 总览：左边圆环是整个队列做到哪了，右边各种状态有几个
  Widget _summary(
    BuildContext context,
    Batch b,
    List<Job> jobs,
    int ended,
    int paused,
  ) {
    final cs = Theme.of(context).colorScheme;
    final z = context.mz;
    final part = jobs
        .where((j) => !j.finished)
        .fold<double>(0, (a, j) => a + j.progress.clamp(0, 1));
    final v = (ended + part) / jobs.length;
    return MzCard(
      radius: 26,
      padding: const EdgeInsets.fromLTRB(18, 16, 14, 16),
      child: Row(
        children: [
          MzRing(
            v,
            size: 84,
            stroke: 9,
            child: Text(
              '${(v * 100).floor()}%',
              textScaler: TextScaler.noScaling,
              style: Ty.num(21, color: cs.onSurface),
            ),
          ),
          const SizedBox(width: 18),
          Expanded(
            // 六个数要一样大，大字号下封个顶
            child: MediaQuery.withClampedTextScaling(
              maxScaleFactor: 1.2,
              child: Column(
                children: [
                  for (final row in [
                    [
                      ('进行中', b.count(JobState.running), z.find.base),
                      ('等待', b.count(JobState.waiting), cs.onSurfaceVariant),
                      ('暂停', paused, z.ai.base),
                    ],
                    [
                      ('完成', b.count(JobState.done), z.down.base),
                      ('跳过', b.count(JobState.skipped), z.data.base),
                      ('失败', b.count(JobState.failed), cs.error),
                    ],
                  ]) ...[
                    if (row.first.$1 == '完成') const SizedBox(height: 10),
                    Row(
                      children: [
                        for (final (t, n, c) in row)
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerLeft,
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '$n',
                                      style: Ty.num(
                                        21,
                                        color: n == 0 ? cs.outline : c,
                                      ),
                                    ),
                                    const SizedBox(height: 1),
                                    Text(t, style: Ty.sub(context)),
                                  ],
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _act(
    BuildContext context,
    IconData i,
    String t,
    VoidCallback? f, {
    bool main = false,
  }) => Padding(
    padding: const EdgeInsets.only(right: 8),
    child: main
        ? FilledButton.icon(
            icon: Icon(i, size: 18),
            label: Text(t),
            onPressed: f,
          )
        : GlassButton(icon: i, label: t, onTap: f, onDark: false),
  );
}

class _JobTile extends StatelessWidget {
  final Job j;
  const _JobTile(this.j);

  void _menu(BuildContext context) {
    fileSheet(
      context,
      title: j.v.title,
      paths: List.of(j.files),
      onDeleted: () => Batch.I.filesDeleted(j),
    );
  }

  void _tap(BuildContext context) {
    if (j.files.length == 1) {
      openFile(context, j.files.first);
    } else {
      _menu(context); // 多 P：让用户挑打开哪个
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final z = context.mz;
    final (icon, color, word, tint) = switch (j.state) {
      JobState.waiting => (
        Icons.schedule_rounded,
        cs.onSurfaceVariant,
        '等待',
        z.sunk,
      ),
      JobState.running => (
        Icons.autorenew_rounded,
        z.find.base,
        '进行中',
        z.find.soft,
      ),
      JobState.done => (
        Icons.check_circle_rounded,
        z.down.base,
        '完成',
        z.down.soft,
      ),
      JobState.skipped => (
        Icons.remove_circle_outline_rounded,
        z.data.base,
        '跳过',
        z.data.soft,
      ),
      JobState.failed => (
        Icons.error_outline_rounded,
        cs.error,
        '失败',
        cs.errorContainer.withValues(alpha: 0.6),
      ),
      JobState.paused => (
        Icons.pause_circle_outline_rounded,
        z.ai.base,
        '暂停',
        z.ai.soft,
      ),
    };
    final isFace = j.kind == JobKind.face;
    final hasFiles = j.finished && j.files.isNotEmpty;
    final pct =
        j.kind.isDownload && j.state == JobState.running && j.progress > 0
        ? '${(j.progress * 100).round()}%'
        : null;
    const stubW = 92.0;
    return Ticket(
      cut: -stubW,
      stubColor: tint,
      onTap: hasFiles ? () => _tap(context) : null,
      onLongPress: hasFiles ? () => _menu(context) : null,
      child: Row(
        children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 10, 10, 10),
              child: Row(
                children: [
                  isFace
                      ? SizedBox(
                          width: 88,
                          height: 55,
                          child: Center(child: Avatar(j.v.cover, r: 24)),
                        )
                      : Cover(j.v, w: 88, radius: 10),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          j.v.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 13.5,
                            height: 1.3,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Padding(
                              padding: const EdgeInsets.only(top: 1),
                              child: Icon(
                                kindIcon(j.kind),
                                size: 14,
                                color: cs.outline,
                              ),
                            ),
                            const SizedBox(width: 3),
                            Expanded(
                              child: Text(
                                [
                                  j.kind.label,
                                  // v1.5：一次挑了好几个清晰度 / 格式时标出来
                                  if (j.qn > 0) qnLabel(j.qn),
                                  if (j.afmt.isNotEmpty) j.afmt.toUpperCase(),
                                  if (j.v.cids.isNotEmpty)
                                    '挑了 ${j.v.cids.length} 个分P',
                                  if (!isFace && j.v.upName.isNotEmpty)
                                    j.v.upName,
                                  if (j.msg.isNotEmpty) j.msg,
                                ].join(' · '),
                                maxLines: 3,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  height: 1.35,
                                  color: cs.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ],
                        ),
                        if (j.kind.isDownload &&
                            (j.state == JobState.running ||
                                j.state == JobState.paused))
                          Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: MzBar(
                              j.progress > 0 || j.state == JobState.paused
                                  ? j.progress
                                  : null,
                              gradient: j.state == JobState.paused
                                  ? LinearGradient(
                                      colors: [z.ai.soft, z.ai.base],
                                    )
                                  : null,
                            ),
                          ),
                        if (hasFiles)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(
                              j.files.length == 1
                                  ? Plat.words('点一下打开 · 长按分享 / 删除')
                                  : '${j.files.length} 个文件 · 点一下选择',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: cs.primary,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          // 右边存根：状态 + 操作
          SizedBox(
            width: stubW,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!j.finished) ...[
                  Text(
                    pct ?? word,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                      color: color,
                    ),
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (j.kind.isDownload)
                        _mini(
                          j.state == JobState.paused
                              ? Icons.play_arrow
                              : Icons.pause,
                          j.state == JobState.paused ? '继续' : '暂停',
                          cs.primary,
                          () => Batch.I.togglePause(j),
                        ),
                      // v1.3：插到最前
                      if (j.state == JobState.waiting && j.kind.isDownload)
                        _mini(
                          Icons.vertical_align_top_rounded,
                          '插到最前',
                          cs.primary,
                          () => Batch.I.moveFront(j),
                        ),
                      _mini(
                        Icons.close,
                        '取消',
                        cs.outline,
                        () => Batch.I.cancelJob(j),
                      ),
                    ],
                  ),
                ] else ...[
                  Icon(icon, color: color, size: 24),
                  const SizedBox(height: 2),
                  Text(
                    word,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: color,
                    ),
                  ),
                  if (hasFiles)
                    _mini(
                      Icons.more_horiz,
                      '更多',
                      cs.onSurfaceVariant,
                      () => _menu(context),
                    ),
                  // v1.4.0：失败的下载可以删掉半成品从头重下（坏文件导致合并失败时有用）
                  if (j.kind.isDownload && j.state == JobState.failed)
                    _mini(
                      Icons.restart_alt,
                      '删掉重下',
                      cs.primary,
                      () => Batch.I.redownload(j),
                    ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _mini(IconData i, String tip, Color c, VoidCallback f) => IconButton(
    tooltip: tip,
    // v1.3：存根里最多放 3 个按钮，收窄一点
    style: IconButton.styleFrom(
      padding: EdgeInsets.zero,
      minimumSize: const Size(30, 34),
      fixedSize: const Size(30, 34),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    ),
    icon: Icon(i, size: 20, color: c),
    onPressed: f,
  );
}
