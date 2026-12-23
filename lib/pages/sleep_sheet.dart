import 'package:flutter/material.dart';

import '../bedtime.dart';
import '../adapt.dart';
import '../catfood.dart';
import '../sleep_timer.dart';
import '../ui.dart';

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
              style: const TextStyle(
                fontSize: 12,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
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
    isScrollControlled: true,
    constraints: const BoxConstraints(maxWidth: 560),
    builder: (ctx) {
      final cs = Theme.of(ctx).colorScheme;
      return SafeArea(
        child: SheetScroll(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: ListenableBuilder(
                        listenable: t,
                        builder: (ctx, _) => Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '定时关闭',
                              style: serifStyle(23, color: cs.onSurface),
                            ),
                            const SizedBox(height: 4),
                            if (t.mode == SleepMode.timer)
                              Text(
                                t.label,
                                style: TextStyle(
                                  fontSize: 26,
                                  fontWeight: FontWeight.w700,
                                  color: cs.primary,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              )
                            else
                              Text(
                                t.active
                                    ? t.label
                                    : '最后 ${Bedtime.fadeSec} 秒会慢慢变小声',
                                style: TextStyle(
                                  fontSize: 13,
                                  color: cs.onSurfaceVariant,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                    if (CatFood.on)
                      const ClipOval(child: CatSticker('sleep', size: 72)),
                  ],
                ),
                const SizedBox(height: 18),
                LayoutBuilder(
                  builder: (ctx, box) {
                    final n =
                        box.maxWidth < 300 ||
                            MediaQuery.textScalerOf(ctx).scale(10) > 14
                        ? 2
                        : 3;
                    final w = (box.maxWidth - 10 * (n - 1)) / n;
                    return Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        for (final m in const [15, 30, 45, 60, 90])
                          _Pick(
                            width: w,
                            big: '$m',
                            small: '分钟后',
                            onTap: () => Navigator.pop(ctx, m),
                          ),
                        _Pick(
                          width: w,
                          icon: Icons.edit_outlined,
                          small: '自己定',
                          onTap: () => Navigator.pop(ctx, -2),
                        ),
                      ],
                    );
                  },
                ),
                const SizedBox(height: 12),
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 6),
                  leading: const Icon(Icons.playlist_play_rounded),
                  title: const Text('播完这一个就停'),
                  trailing: t.mode == SleepMode.endOfItem
                      ? Icon(Icons.check_rounded, color: cs.primary)
                      : null,
                  onTap: () => Navigator.pop(ctx, -1),
                ),
                if (t.active)
                  ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 6),
                    leading: const Icon(Icons.close_rounded),
                    title: const Text('取消定时'),
                    onTap: () => Navigator.pop(ctx, 0),
                  ),
              ],
            ),
          ),
        ),
      );
    },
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

/// 一格时间：数字大，单位小
class _Pick extends StatelessWidget {
  final double width;
  final String? big;
  final IconData? icon;
  final String small;
  final VoidCallback onTap;
  const _Pick({
    required this.width,
    this.big,
    this.icon,
    required this.small,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: '${big ?? ''} $small',
      excludeSemantics: true,
      child: Material(
        color: cs.onSurface.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(Rd.l),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            width: width - 0.01,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: SizedBox(
                height: tallFor(context, 34),
                child: Center(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: big == null
                        ? Row(
                            children: [
                              Icon(icon, size: 20, color: cs.onSurface),
                              const SizedBox(width: 6),
                              Text(
                                small,
                                style: TextStyle(
                                  fontSize: 14,
                                  color: cs.onSurface,
                                ),
                              ),
                            ],
                          )
                        : Text.rich(
                            TextSpan(
                              children: [
                                TextSpan(
                                  text: big,
                                  style: TextStyle(
                                    fontSize: 26,
                                    fontWeight: FontWeight.w700,
                                    color: cs.onSurface,
                                  ),
                                ),
                                TextSpan(
                                  text: ' $small',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    color: cs.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
