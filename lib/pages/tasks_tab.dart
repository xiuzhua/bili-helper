import 'package:flutter/material.dart';

import '../api.dart';
import '../batch.dart';
import '../store.dart';
import '../ui.dart';
import '../widgets.dart';
import 'downloads_page.dart';
import 'plan_page.dart';
import 'login_warn.dart';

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
        final head = <Widget>[
          BigHeader(
            title: '任务',
            sub: b.pending > 0 ? '还有 ${b.pending} 个没做完' : '队列空闲',
            actions: [
              GlassButton(
                icon: Icons.event_note_outlined,
                label: '明天预告',
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const PlanPage()),
                ),
              ),
              GlassButton(
                icon: Icons.folder_special_outlined,
                label: '已下载 ${Store.I.dlHistory.length}',
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const DownloadsPage()),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          // 计数：日历格子那种小方块
          GlassCard(
            radius: 24,
            padding: const EdgeInsets.fromLTRB(8, 12, 8, 12),
            child: Row(
              children: [
                _count(context, '等待', b.count(JobState.waiting), cs.outline),
                _count(context, '进行中', b.count(JobState.running), cs.primary),
                _count(context, '暂停', paused.length, context.tint.indigo),
                _count(
                  context,
                  '完成',
                  b.count(JobState.done),
                  const Color(0xFF2E8B57),
                ),
                _count(context, '跳过', b.count(JobState.skipped), Colors.orange),
                _count(context, '失败', b.count(JobState.failed), cs.error),
              ],
            ),
          ),
          if (dlActive > 0)
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 8, 6, 0),
              child: Text(
                '同时下 ${Store.I.dlConcurrency} 个 · 每个 ${Store.I.dlConns} 条连接'
                '${Store.I.dlNotify ? ' · 切到后台也会继续（看通知栏）' : ''}',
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
          const LoginWarnBanner(),
          const SizedBox(height: 8),
          SingleChildScrollView(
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
                  _act(context, Icons.pause_rounded, '暂停下载', b.pauseDownloads),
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
                        (j) => j.kind.isDownload && j.state == JobState.failed,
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
          const SizedBox(height: 12),
        ];
        return Backdrop(
          color: context.tint.plum,
          height: 280,
          child: shown.isEmpty
              ? ListView(
                  padding: EdgeInsets.fromLTRB(
                    14,
                    pad.top + 4,
                    14,
                    pad.bottom + 16,
                  ),
                  children: [
                    ...head,
                    const SizedBox(height: 40),
                    Icon(Icons.inbox_outlined, size: 64, color: cs.outline),
                    const SizedBox(height: 12),
                    const Text(
                      '没有任务\n去「UP 主」或「发现」页多选视频',
                      textAlign: TextAlign.center,
                      style: TextStyle(height: 1.6),
                    ),
                  ],
                )
              : ListView.builder(
                  padding: EdgeInsets.fromLTRB(
                    14,
                    pad.top + 4,
                    14,
                    pad.bottom + 16,
                  ),
                  itemCount: head.length + shown.length,
                  itemBuilder: (_, i) => i < head.length
                      ? head[i]
                      : Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: _JobTile(shown[i - head.length]),
                        ),
                ),
        );
      },
    );
  }

  Widget _count(BuildContext context, String label, int n, Color c) => Expanded(
    child: Column(
      children: [
        Text(
          '$n',
          style: TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w800,
            color: n == 0 ? Theme.of(context).colorScheme.outline : c,
          ),
        ),
        Text(
          label,
          style: TextStyle(
            fontSize: 11,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    ),
  );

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
    final dark = isDark(context);
    final (icon, color, word, tint) = switch (j.state) {
      JobState.waiting => (
        Icons.schedule,
        cs.outline,
        '等待',
        context.tint.lavender,
      ),
      JobState.running => (
        Icons.autorenew,
        cs.primary,
        '进行中',
        context.tint.peach,
      ),
      JobState.done => (
        Icons.check_circle,
        const Color(0xFF2E8B57),
        '完成',
        context.tint.mint,
      ),
      JobState.skipped => (
        Icons.remove_circle_outline,
        Colors.orange,
        '跳过',
        context.tint.lemon,
      ),
      JobState.failed => (
        Icons.error_outline,
        cs.error,
        '失败',
        context.tint.rose,
      ),
      JobState.paused => (
        Icons.pause_circle_outline,
        context.tint.indigo,
        '暂停',
        context.tint.sky,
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
      stubColor: dark ? Color.lerp(tint, Colors.black, 0.65) : tint,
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
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(4),
                              child: LinearProgressIndicator(
                                minHeight: 5,
                                color: j.state == JobState.paused
                                    ? context.tint.indigo
                                    : null,
                                value:
                                    j.progress > 0 || j.state == JobState.paused
                                    ? j.progress
                                    : null,
                              ),
                            ),
                          ),
                        if (hasFiles)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(
                              j.files.length == 1
                                  ? '点一下打开 · 长按分享 / 删除'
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
