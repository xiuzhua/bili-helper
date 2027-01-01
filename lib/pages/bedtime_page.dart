// v1.5：睡前模式（听歌区里的一个按钮）。挑好睡前歌单、定好多久、最后慢慢变小声停掉；
// 还有每晚几点提醒放下手机。
import 'package:flutter/material.dart';

import '../bedtime.dart';
import '../plat.dart';
import '../catfood.dart';
import '../music.dart';
import '../sleep_timer.dart';
import '../store.dart';
import '../ui.dart';
import '../widgets.dart';
import 'music_page.dart' show playSongs;
import '../adapt.dart';

/// 睡前模式：放睡前歌单 + 定时 + 淡出
Future<void> showBedtimeSheet(BuildContext context, List<Song> lib) async {
  var mins = Store.I.integer('bedMins', 30);
  var fade = Bedtime.fadeSec;
  var listId = Store.I.str('sleepList', '');
  final pls = Music.I.playlists.where((p) => p.songs.isNotEmpty).toList();
  final go = await showModalBottomSheet<bool>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    useSafeArea: Plat.ios, // 别伸到刘海底下，不然抓不到上面那道横条、关不掉
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) {
        final cs = Theme.of(ctx).colorScheme;
        final auto = Music.I.sleepMix(lib);
        Widget chip(String t, bool on, VoidCallback tap) => ChoiceChip(
          label: Text(t),
          selected: on,
          onSelected: (_) => set(tap),
        );
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('睡前模式', style: Ty.title(context, 22)),
                const SizedBox(height: 4),
                Text(
                  '放安静的歌，到点慢慢变小声停掉。',
                  style: TextStyle(color: cs.onSurfaceVariant),
                ),
                const SizedBox(height: 14),
                const Text('放哪些'),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    chip(
                      '自动挑（${auto.length} 首）',
                      listId.isEmpty,
                      () => listId = '',
                    ),
                    for (final p in pls.take(8))
                      chip(p.name, listId == p.id, () => listId = p.id),
                  ],
                ),
                const SizedBox(height: 14),
                const Text('多久后停'),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final m in const [15, 30, 45, 60])
                      chip('$m 分钟', mins == m, () => mins = m),
                  ],
                ),
                const SizedBox(height: 14),
                const Text('最后多久开始变小声'),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final s in const [0, 30, 60, 120])
                      chip(s == 0 ? '直接停' : '$s 秒', fade == s, () => fade = s),
                  ],
                ),
                const SizedBox(height: 8),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.alarm_rounded),
                  title: const Text('每晚提醒放下手机'),
                  subtitle: Text(
                    Bedtime.on ? '${Bedtime.hhmm(Bedtime.at)} 提醒' : '关着',
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () async {
                    await showBedtimeSettings(ctx);
                    set(() {});
                  },
                ),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    icon: const Icon(Icons.bedtime_rounded),
                    label: Text('开始，$mins 分钟后停'),
                    onPressed: () => Navigator.pop(ctx, true),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
  if (go != true || !context.mounted) return;
  await Store.I.setInteger('bedMins', mins);
  await Bedtime.setFadeSec(fade);
  await Store.I.setStr('sleepList', listId);
  final songs = Music.I.sleepMix(lib);
  if (songs.isEmpty) {
    toast(context, '曲库里没认出安静的歌。下几首纯音乐，或者建个歌单在这里选');
    return;
  }
  await playSongs(context, songs, mode: PlayMode.shuffle);
  SleepTimer.I.startTimer(
    Duration(minutes: mins),
    fade: Duration(seconds: fade),
  );
  if (context.mounted) toast(context, '晚安，$mins 分钟后停 (￣o￣) . z Z');
}

/// 每晚提醒的设置：开关、几点、到点在听歌时自动开定时
Future<void> showBedtimeSettings(BuildContext context) async {
  await showModalBottomSheet<void>(
    isScrollControlled: true,
    context: context,
    showDragHandle: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) => SafeArea(
        child: SheetScroll(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SwitchListTile(
                title: const Text('每晚提醒放下手机'),
                subtitle: const Text('App 开着（或在后台放歌）时才提醒得了'),
                value: Bedtime.on,
                onChanged: (v) async {
                  await Bedtime.setOn(v);
                  set(() {});
                },
              ),
              ListTile(
                enabled: Bedtime.on,
                leading: const Icon(Icons.schedule_rounded),
                title: const Text('几点提醒'),
                trailing: Text(Bedtime.hhmm(Bedtime.at)),
                onTap: () async {
                  final t = await showTimePicker(
                    context: ctx,
                    initialTime: TimeOfDay(
                      hour: Bedtime.at ~/ 60,
                      minute: Bedtime.at % 60,
                    ),
                  );
                  if (t == null) return;
                  await Bedtime.setAt(t.hour * 60 + t.minute);
                  // 改了时间，今晚可以再提醒一次
                  await Store.I.drop('bedDone');
                  set(() {});
                },
              ),
              ListTile(
                enabled: Bedtime.on,
                leading: const Icon(Icons.music_off_outlined),
                title: const Text('到点时还在听歌'),
                subtitle: Text(
                  Bedtime.autoSleepMin == 0
                      ? '只提醒，不停歌'
                      : '${Bedtime.autoSleepMin} 分钟后慢慢停掉',
                ),
                onTap: () async {
                  final v = await showModalBottomSheet<int>(
                    isScrollControlled: true,
                    context: ctx,
                    showDragHandle: true,
                    builder: (c2) => SafeArea(
                      child: SheetScroll(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (final m in const [0, 10, 15, 30])
                              ListTile(
                                title: Text(m == 0 ? '只提醒，不停歌' : '$m 分钟后慢慢停掉'),
                                trailing: Bedtime.autoSleepMin == m
                                    ? const Icon(Icons.check_rounded)
                                    : null,
                                onTap: () => Navigator.pop(c2, m),
                              ),
                          ],
                        ),
                      ),
                    ),
                  );
                  if (v == null) return;
                  await Bedtime.setAutoSleepMin(v);
                  set(() {});
                },
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    ),
  );
}

/// 到点时在前台：弹一个提醒（main 里调）
Future<void> showBedtimeDialog(BuildContext context) async {
  final cs = Theme.of(context).colorScheme;
  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      scrollable: true,
      icon: CatFood.on
          ? const CatSticker('sleep', size: 88)
          : Icon(Icons.bedtime_rounded, color: cs.primary, size: 36),
      title: const Text(Bedtime.title),
      content: Text(Bedtime.body(Bedtime.at)),
      actions: [
        TextButton(
          onPressed: () async {
            Navigator.pop(ctx);
            await showBedtimeSettings(context);
          },
          child: const Text('改提醒时间'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('好，去睡了'),
        ),
      ],
    ),
  );
}
