// v1.3：明天预告——接下来 App 会自己做什么（定时巡检、订阅检查、排着的下载）。
import 'package:flutter/material.dart';

import '../batch.dart';
import '../kw_subs.dart';
import '../plat.dart';
import '../sched.dart';
import '../store.dart';
import '../subs.dart';
import '../adapt.dart';
import '../ui.dart';

/// 下一次按计划巡检的时间（null = 没开）
DateTime? nextPatrol(PatrolSchedule s, DateTime now, String lastDay) {
  if (!s.on) return null;
  for (var i = 0; i < 8; i++) {
    final d = DateTime(now.year, now.month, now.day + i, s.at ~/ 60, s.at % 60);
    if (!s.dayOk(d)) continue;
    if (i == 0 && (d.isBefore(now) || lastDay == PatrolSchedule.dayKey(now))) {
      continue;
    }
    return d;
  }
  return null;
}

String whenText(DateTime t, DateTime now) {
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(t.year, t.month, t.day).difference(today).inDays;
  final hm =
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
  if (!t.isAfter(now)) return '下次打开 App 时';
  return switch (day) {
    0 => '今天 $hm',
    1 => '明天 $hm',
    2 => '后天 $hm',
    _ => '${t.month}月${t.day}日 $hm',
  };
}

/// 预告的每一行（纯函数，好测）
List<String> planLines({
  required DateTime now,
  DateTime? patrol,
  String patrolLabel = '',
  DateTime? subsNext,
  int upOn = 0,
  int kwOn = 0,
  int waiting = 0,
  int paused = 0,
  bool readOnly = false,
}) {
  return [
    if (readOnly) '只读模式开着：点赞、投币、评论这类操作都会被拦下',
    if (!Plat.ios)
      patrol == null ? '定时巡检：没开' : '定时巡检（$patrolLabel）：${whenText(patrol, now)}',
    if (upOn + kwOn == 0)
      '订阅检查：没有开着的订阅'
    else
      '订阅检查（$upOn 个 UP${kwOn > 0 ? '、$kwOn 个关键词' : ''}）：${subsNext == null ? '没开' : whenText(subsNext, now)}',
    if (waiting > 0) '还有 $waiting 个任务排着队，App 开着就会接着下',
    if (paused > 0) '$paused 个任务暂停着，要你手动继续',
    if (waiting == 0 && paused == 0) '下载队列是空的',
    Plat.ios
        ? '提醒：iPhone 上要喵载开着才会到点跑，切走了就等下次打开'
        : '提醒：手机上要 App 开着（或在后台没被清掉）才会到点跑，电脑上缩到托盘也会跑',
  ];
}

class PlanPage extends StatelessWidget {
  const PlanPage({super.key});

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final s = PatrolSchedule.load();
    final jobs = Batch.I.jobs;
    final lines = planLines(
      now: now,
      patrol: nextPatrol(s, now, Store.I.str('pollAtLast')),
      patrolLabel: s.label(),
      subsNext:
          SubWatch.I.nextCheck ??
          (KwSubs.all.any((k) => k.on) && Store.I.subsOn ? now : null),
      upOn: Store.I.subsOn ? SubWatch.I.subs.where((x) => x.on).length : 0,
      kwOn: Store.I.subsOn ? KwSubs.all.where((k) => k.on).length : 0,
      waiting: jobs
          .where(
            (j) => j.state == JobState.waiting || j.state == JobState.running,
          )
          .length,
      paused: jobs.where((j) => j.state == JobState.paused).length,
      readOnly: Store.I.readOnly,
    );
    return Scaffold(
      appBar: HueBar((z) => z.down, title: const Text('明天预告')),
      body: ListView(
        padding: padWide(context, const EdgeInsets.all(12)),
        children: [
          for (final l in lines)
            ListTile(
              leading: const Icon(Icons.schedule_outlined),
              title: Text(l),
            ),
        ],
      ),
    );
  }
}
