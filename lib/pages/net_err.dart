// 没网时给人看的两样：主页顶上的提醒条，和联网页面加载不出来时的说明。
// 整个项目都还用 material.dart（Flutter 3.47 起标了弃用），等统一迁到 material_ui 再一起换
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../kit.dart';
import '../online.dart';

/// 没网时的提醒条：说清什么还能用；网一通自己收起来
class OfflineBar extends StatelessWidget {
  final EdgeInsetsGeometry margin;
  const OfflineBar({super.key, this.margin = const EdgeInsets.only(top: 10)});

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: Online.I.ok,
    builder: (context, ok, _) {
      if (ok) return const SizedBox.shrink();
      final cs = Theme.of(context).colorScheme;
      return Container(
        margin: margin,
        padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
        decoration: BoxDecoration(
          color: cs.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Row(
          children: [
            Icon(Icons.wifi_off_rounded, size: 20, color: cs.onSurfaceVariant),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                '没连上网。单词、打卡、下载好的都能用，连上会自己接着来',
                style: TextStyle(
                  fontSize: 13,
                  height: 1.4,
                  color: cs.onSurfaceVariant,
                ),
              ),
            ),
            TextButton(onPressed: Online.I.poke, child: const Text('再试')),
          ],
        ),
      );
    },
  );
}

/// 要联网的页面没加载出来：说人话，给一颗「再试一次」。
/// 页面自己混进 [BackOnline] 的话，网一通会自动再来，不用点。
/// [slim]：页面上已经有内容，只在旁边放一小条
class NetErr extends StatelessWidget {
  final String err;
  final VoidCallback onAgain;
  final bool slim;
  const NetErr(this.err, {super.key, required this.onAgain, this.slim = false});

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: Online.I.ok,
    builder: (context, ok, _) {
      if (slim) {
        final cs = Theme.of(context).colorScheme;
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  err,
                  style: TextStyle(color: cs.error, fontSize: 13, height: 1.4),
                ),
              ),
              TextButton(onPressed: onAgain, child: const Text('再试')),
            ],
          ),
        );
      }
      return MzEmpty(
        sad: true,
        icon: ok ? Icons.cloud_off_rounded : Icons.wifi_off_rounded,
        sticker: 'oops',
        title: ok ? '没加载出来' : '没连上网',
        sub: ok ? err : '这一页要联网，连上会自己再来。\n单词、打卡、下载好的现在就能用',
        action: '再试一次',
        onAction: onAgain,
      );
    },
  );
}
