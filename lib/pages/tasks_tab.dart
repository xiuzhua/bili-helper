import 'package:flutter/material.dart';

import '../batch.dart';
import '../store.dart';
import '../widgets.dart';

/// 「任务」页：批量点赞 / 投币 / 评论 / 下载的进度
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
        final ended = jobs.where((j) => j.finished).toList();
        final shown = [...running, ...waiting.reversed, ...ended];
        final dlWait = waiting.where((j) => j.kind.isDownload).length;
        return Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: Wrap(spacing: 8, runSpacing: 4, children: [
              _count('等待', b.count(JobState.waiting), cs.outline),
              _count('进行中', b.count(JobState.running), cs.primary),
              _count('完成', b.count(JobState.done), Colors.green),
              _count('跳过', b.count(JobState.skipped), Colors.orange),
              _count('失败', b.count(JobState.failed), cs.error),
            ]),
          ),
          if (dlWait > 0 || running.any((j) => j.kind.isDownload))
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
              child: Text('下载同时进行 ${Store.I.dlConcurrency} 个（设置里可改）',
                  style: Theme.of(context).textTheme.bodySmall),
            ),
          if (b.actPaused)
            Card(
              color: cs.errorContainer,
              margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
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
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(children: [
              TextButton.icon(
                icon: const Icon(Icons.stop_circle_outlined, size: 18),
                label: const Text('全部取消'),
                onPressed: b.pending == 0 ? null : b.cancelAll,
              ),
              TextButton.icon(
                icon: const Icon(Icons.replay, size: 18),
                label: const Text('重试失败'),
                onPressed: b.count(JobState.failed) == 0 ? null : b.retryFailed,
              ),
              const Spacer(),
              TextButton.icon(
                icon: const Icon(Icons.cleaning_services_outlined, size: 18),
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
                          textAlign: TextAlign.center),
                    ]),
                  )
                : ListView.builder(
                    itemCount: shown.length,
                    itemBuilder: (_, i) => _JobTile(shown[i]),
                  ),
          ),
        ]);
      },
    );
  }

  Widget _count(String label, int n, Color c) => Chip(
        visualDensity: VisualDensity.compact,
        side: BorderSide(color: c.withValues(alpha: 0.5)),
        label: Text('$label $n', style: TextStyle(fontSize: 12, color: c)),
      );
}

class _JobTile extends StatelessWidget {
  final Job j;
  const _JobTile(this.j);

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final (icon, color) = switch (j.state) {
      JobState.waiting => (Icons.schedule, cs.outline),
      JobState.running => (Icons.autorenew, cs.primary),
      JobState.done => (Icons.check_circle, Colors.green),
      JobState.skipped => (Icons.remove_circle_outline, Colors.orange),
      JobState.failed => (Icons.error_outline, cs.error),
    };
    final isFace = j.kind == JobKind.face;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
      child: Row(children: [
        isFace
            ? SizedBox(width: 80, height: 50, child: Center(child: Avatar(j.v.cover, r: 22)))
            : Cover(j.v, w: 80),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(j.v.title,
                maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)),
            const SizedBox(height: 2),
            Row(children: [
              Icon(kindIcon(j.kind), size: 14, color: cs.outline),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  [
                    j.kind.label,
                    if (!isFace && j.v.upName.isNotEmpty) j.v.upName,
                    if (j.msg.isNotEmpty) j.msg,
                  ].join(' · '),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            ]),
            if (j.kind.isDownload && j.state == JobState.running)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: LinearProgressIndicator(value: j.progress > 0 ? j.progress : null),
              ),
          ]),
        ),
        const SizedBox(width: 4),
        if (!j.finished)
          IconButton(
            tooltip: '取消',
            visualDensity: VisualDensity.compact,
            icon: Icon(Icons.close, size: 20, color: cs.outline),
            onPressed: () => Batch.I.cancelJob(j),
          )
        else
          Padding(
            padding: const EdgeInsets.all(10),
            child: Icon(icon, color: color, size: 22),
          ),
      ]),
    );
  }
}
