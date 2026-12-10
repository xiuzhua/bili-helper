import 'package:flutter/material.dart';

import '../batch.dart';
import '../widgets.dart';

/// 「任务」页：批量点赞 / 投币 / 下载的进度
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
        final rest = jobs.where((j) => j.state != JobState.running).toList();
        final shown = [...running, ...rest];
        return Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: Wrap(spacing: 8, runSpacing: 4, children: [
              _count(context, '等待', b.count(JobState.waiting), cs.outline),
              _count(context, '进行中', b.count(JobState.running), cs.primary),
              _count(context, '完成', b.count(JobState.done), Colors.green),
              _count(context, '跳过', b.count(JobState.skipped), Colors.orange),
              _count(context, '失败', b.count(JobState.failed), cs.error),
            ]),
          ),
          if (b.actPaused)
            Card(
              color: cs.errorContainer,
              margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: ListTile(
                leading: Icon(Icons.pause_circle, color: cs.onErrorContainer),
                title: Text('点赞/投币被风控，已暂停',
                    style: TextStyle(color: cs.onErrorContainer)),
                subtitle: Text('建议等十几分钟再继续',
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
                onPressed: jobs.any((j) => j.finished) ? b.clearFinished : null,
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
                      const Text('没有任务\n去「UP 主」页多选视频或一键处理',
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

  Widget _count(BuildContext context, String label, int n, Color c) => Chip(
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
    final kindIcon = switch (j.kind) {
      JobKind.like => Icons.thumb_up_alt_outlined,
      JobKind.coin => Icons.monetization_on_outlined,
      JobKind.download => Icons.download,
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
      child: Row(children: [
        Cover(j.v, w: 80),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(j.v.title,
                maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)),
            const SizedBox(height: 2),
            Row(children: [
              Icon(kindIcon, size: 14, color: cs.outline),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  j.msg.isEmpty ? j.v.upName : '${j.v.upName} · ${j.msg}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            ]),
            if (j.kind == JobKind.download && j.state == JobState.running)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: LinearProgressIndicator(value: j.progress > 0 ? j.progress : null),
              ),
          ]),
        ),
        const SizedBox(width: 8),
        Icon(icon, color: color, size: 22),
      ]),
    );
  }
}
