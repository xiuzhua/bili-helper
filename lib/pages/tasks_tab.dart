import 'package:flutter/material.dart';

import '../batch.dart';
import '../store.dart';
import '../widgets.dart';
import 'downloads_page.dart';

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
        final shown = [...running, ...waiting.reversed, ...paused.reversed, ...ended];
        final dlWait = waiting.where((j) => j.kind.isDownload).length;
        final dlActive = dlWait + running.where((j) => j.kind.isDownload).length;
        return Column(children: [
          // 已下载入口：App 重开后也能找到之前下好的文件
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Material(
              color: cs.secondaryContainer,
              borderRadius: BorderRadius.circular(16),
              child: InkWell(
                borderRadius: BorderRadius.circular(16),
                onTap: () => Navigator.push(
                    context, MaterialPageRoute(builder: (_) => const DownloadsPage())),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                  child: Row(children: [
                    Icon(Icons.folder_special_outlined, color: cs.onSecondaryContainer),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('已下载的文件',
                            style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                                color: cs.onSecondaryContainer)),
                        const SizedBox(height: 2),
                        Text('共 ${Store.I.dlHistory.length} 条 · 打开 / 分享 / 删除',
                            style: TextStyle(fontSize: 12, color: cs.onSecondaryContainer)),
                      ]),
                    ),
                    Icon(Icons.chevron_right, color: cs.onSecondaryContainer),
                  ]),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Wrap(spacing: 8, runSpacing: 6, children: [
              _count('等待', b.count(JobState.waiting), cs.outline),
              _count('进行中', b.count(JobState.running), cs.primary),
              if (paused.isNotEmpty) _count('暂停', paused.length, cs.tertiary),
              _count('完成', b.count(JobState.done), Colors.green),
              _count('跳过', b.count(JobState.skipped), Colors.orange),
              _count('失败', b.count(JobState.failed), cs.error),
            ]),
          ),
          if (dlActive > 0)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 6, 20, 0),
              child: Text(
                  '同时下 ${Store.I.dlConcurrency} 个 · 每个 ${Store.I.dlConns} 条连接'
                  '${Store.I.dlNotify ? ' · 切到后台也会继续（看通知栏）' : ''}',
                  style: Theme.of(context).textTheme.bodySmall),
            ),
          if (paused.isNotEmpty || dlActive > 0)
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 2, 8, 0),
              child: Row(children: [
                if (dlActive > 0)
                  TextButton.icon(
                    icon: const Icon(Icons.pause_circle_outline, size: 20),
                    label: const Text('暂停下载'),
                    onPressed: b.pauseDownloads,
                  ),
                if (paused.isNotEmpty)
                  FilledButton.tonalIcon(
                    icon: const Icon(Icons.play_arrow, size: 20),
                    label: Text('继续 ${paused.length} 个'),
                    onPressed: b.resumePaused,
                  ),
              ]),
            ),
          if (b.actPaused)
            Card(
              color: cs.errorContainer,
              margin: const EdgeInsets.fromLTRB(16, 10, 16, 0),
              child: ListTile(
                leading: Icon(Icons.pause_circle, color: cs.onErrorContainer),
                title: Text('点赞 / 投币 / 评论被风控，已暂停',
                    style: TextStyle(color: cs.onErrorContainer)),
                subtitle: Text('下载不受影响。建议等十几分钟再继续',
                    style: TextStyle(color: cs.onErrorContainer)),
                trailing: FilledButton(onPressed: b.resume, child: const Text('继续')),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
            child: Row(children: [
              TextButton.icon(
                icon: const Icon(Icons.stop_circle_outlined, size: 20),
                label: const Text('全部取消'),
                onPressed: b.pending == 0 ? null : b.cancelAll,
              ),
              TextButton.icon(
                icon: const Icon(Icons.replay, size: 20),
                label: const Text('重试失败'),
                onPressed: b.count(JobState.failed) == 0 ? null : b.retryFailed,
              ),
              const Spacer(),
              TextButton.icon(
                icon: const Icon(Icons.cleaning_services_outlined, size: 20),
                label: const Text('清除已结束'),
                onPressed: ended.isNotEmpty ? b.clearFinished : null,
              ),
            ]),
          ),
          const Divider(height: 1),
          Expanded(
            child: shown.isEmpty
                ? Center(
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Icon(Icons.inbox_outlined, size: 64, color: cs.outline),
                      const SizedBox(height: 12),
                      const Text('没有任务\n去「UP 主」或「发现」页多选视频',
                          textAlign: TextAlign.center, style: TextStyle(height: 1.6)),
                    ]),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.only(bottom: 16),
                    itemCount: shown.length,
                    separatorBuilder: (_, _) =>
                        Divider(height: 1, indent: 16, endIndent: 16, color: cs.outlineVariant),
                    itemBuilder: (_, i) => _JobTile(shown[i]),
                  ),
          ),
        ]);
      },
    );
  }

  Widget _count(String label, int n, Color c) => Chip(
        side: BorderSide(color: c.withValues(alpha: 0.5)),
        label: Text('$label $n', style: TextStyle(fontSize: 13, color: c)),
      );
}

class _JobTile extends StatelessWidget {
  final Job j;
  const _JobTile(this.j);

  void _menu(BuildContext context) {
    fileSheet(context,
        title: j.v.title, paths: List.of(j.files), onDeleted: () => Batch.I.filesDeleted(j));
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
    final (icon, color) = switch (j.state) {
      JobState.waiting => (Icons.schedule, cs.outline),
      JobState.running => (Icons.autorenew, cs.primary),
      JobState.done => (Icons.check_circle, Colors.green),
      JobState.skipped => (Icons.remove_circle_outline, Colors.orange),
      JobState.failed => (Icons.error_outline, cs.error),
      JobState.paused => (Icons.pause_circle_outline, cs.tertiary),
    };
    final isFace = j.kind == JobKind.face;
    final hasFiles = j.finished && j.files.isNotEmpty;
    return InkWell(
      onTap: hasFiles ? () => _tap(context) : null,
      onLongPress: hasFiles ? () => _menu(context) : null,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 4, 12),
        child: Row(children: [
          isFace
              ? SizedBox(width: 96, height: 60, child: Center(child: Avatar(j.v.cover, r: 26)))
              : Cover(j.v, w: 96),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(j.v.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 14, height: 1.3)),
              const SizedBox(height: 6),
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: Icon(kindIcon(j.kind), size: 15, color: cs.outline),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    [
                      j.kind.label,
                      if (j.v.cids.isNotEmpty) '挑了 ${j.v.cids.length} 个分P',
                      if (!isFace && j.v.upName.isNotEmpty) j.v.upName,
                      if (j.msg.isNotEmpty) j.msg,
                    ].join(' · '),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(height: 1.4),
                  ),
                ),
              ]),
              if (j.kind.isDownload && (j.state == JobState.running || j.state == JobState.paused))
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                        minHeight: 5,
                        color: j.state == JobState.paused ? cs.tertiary : null,
                        value: j.progress > 0 || j.state == JobState.paused ? j.progress : null),
                  ),
                ),
              if (hasFiles)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    j.files.length == 1 ? '点一下打开 · 长按分享 / 删除' : '${j.files.length} 个文件 · 点一下选择',
                    style: TextStyle(fontSize: 12, color: cs.primary),
                  ),
                ),
            ]),
          ),
          const SizedBox(width: 4),
          if (!j.finished)
            Column(mainAxisSize: MainAxisSize.min, children: [
              if (j.kind.isDownload)
                IconButton(
                  tooltip: j.state == JobState.paused ? '继续' : '暂停',
                  icon: Icon(j.state == JobState.paused ? Icons.play_arrow : Icons.pause,
                      size: 22, color: cs.primary),
                  onPressed: () => Batch.I.togglePause(j),
                ),
              IconButton(
                tooltip: '取消',
                icon: Icon(Icons.close, size: 22, color: cs.outline),
                onPressed: () => Batch.I.cancelJob(j),
              ),
            ])
          else if (hasFiles)
            Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(icon, color: color, size: 20),
              IconButton(
                tooltip: '更多',
                icon: const Icon(Icons.more_vert),
                onPressed: () => _menu(context),
              ),
            ])
          else
            Padding(
              padding: const EdgeInsets.all(12),
              child: Icon(icon, color: color, size: 24),
            ),
        ]),
      ),
    );
  }
}
