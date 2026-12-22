import 'package:flutter/material.dart';

import '../bedtime.dart';
import '../sleep_timer.dart';

/// v1.3.0：定时关闭按钮（放在「正在听」和播放页的标题栏）。开着时显示剩余时间
class SleepButton extends StatelessWidget {
  const SleepButton({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: SleepTimer.I,
      builder: (context, _) {
        final t = SleepTimer.I;
        final icon = IconButton(
          tooltip: t.active ? '定时关闭：${t.label}' : '定时关闭',
          icon: Icon(t.active ? Icons.bedtime : Icons.bedtime_outlined),
          onPressed: () => showSleepSheet(context),
        );
        if (t.mode != SleepMode.timer) return icon;
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              t.label.replaceAll(' 后停', ''),
              style: const TextStyle(fontSize: 12),
            ),
            icon,
          ],
        );
      },
    );
  }
}

/// 选定时：15 / 30 / 45 / 60 / 90 分钟、自定义、播完这一个、取消
Future<void> showSleepSheet(BuildContext context) async {
  final t = SleepTimer.I;
  final picked = await showModalBottomSheet<int>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text(
                t.active ? '定时关闭 · ${t.label}' : '定时关闭',
                style: Theme.of(ctx).textTheme.titleMedium,
              ),
            ),
            for (final m in const [15, 30, 45, 60, 90])
              ListTile(
                leading: const Icon(Icons.timer_outlined),
                title: Text('$m 分钟后'),
                onTap: () => Navigator.pop(ctx, m),
              ),
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: const Text('自定义分钟数'),
              onTap: () => Navigator.pop(ctx, -2),
            ),
            ListTile(
              leading: const Icon(Icons.playlist_play_rounded),
              title: const Text('播完这一个就停'),
              onTap: () => Navigator.pop(ctx, -1),
            ),
            if (t.active)
              ListTile(
                leading: const Icon(Icons.close_rounded),
                title: const Text('取消定时'),
                onTap: () => Navigator.pop(ctx, 0),
              ),
          ],
        ),
      ),
    ),
  );
  if (picked == null) return;
  if (picked == 0) return t.cancel();
  if (picked == -1) return t.startEndOfItem();
  var mins = picked;
  if (picked == -2) {
    if (!context.mounted) return;
    final c = TextEditingController(text: '20');
    final v = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: const Text('多少分钟后停'),
        content: TextField(
          controller: c,
          autofocus: true,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(suffixText: '分钟'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, int.tryParse(c.text.trim())),
            child: const Text('好'),
          ),
        ],
      ),
    );
    c.dispose();
    if (v == null || v <= 0) return;
    mins = v.clamp(1, 600);
  }
  t.startTimer(
    Duration(minutes: mins),
    fade: Duration(seconds: Bedtime.fadeSec), // v1.5：最后慢慢变小声
  );
}
