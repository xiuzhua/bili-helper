// iPhone 版的不同：哪些做不了、哪些换个用法。照实写，不粉饰。
// 内容都在 [iosNotes] 里，要改字、加一条只动那张表
import 'package:flutter/material.dart';

import '../adapt.dart';
import '../ui.dart';

/// 一条说明。[cant] = iPhone 版没有；不然就是有，只是用法不一样
class IosNote {
  final IconData icon;
  final String title, text;
  final bool cant;
  const IosNote(this.icon, this.title, this.text, {this.cant = false});
}

const iosNotes = <IosNote>[
  IosNote(
    Icons.bubble_chart_outlined,
    '浮在 B站 上的悬浮窗、自动看屏',
    '苹果不许 App 浮在别的 App 上面，也不给看别的 App 的画面。',
    cant: true,
  ),
  IosNote(
    Icons.picture_in_picture_alt_outlined,
    '视频小窗（画中画）',
    '切出去视频会停。想接着听，用播放页的「只听声音」。',
    cant: true,
  ),
  IosNote(
    Icons.thumb_up_off_alt_rounded,
    '批量点赞、投币、评论、@ 人，巡检',
    '替账号批量互动容易被 B站 限制，新做的版本都不带。电脑版也没有。',
    cant: true,
  ),
  IosNote(
    Icons.pause_circle_outline_rounded,
    '切到后台，下载会停',
    '锁屏或切走大约半分钟后停下。下好的部分留着，回来接着下。同时在听歌的话，后台也能继续下。',
  ),
  IosNote(
    Icons.folder_outlined,
    '下载的东西在「文件」App 里',
    '打开系统自带的「文件」→ 我的 iPhone → 喵载。想放进相册，在「已下载」里点那一条右边的「⋮」→「存到相册」。',
  ),
  IosNote(
    Icons.movie_outlined,
    '视频只存 MP4，存哪也不能选',
    'iPhone 自带的播放器和相册都放不了 MKV；别的文件夹喵载也没法一直写。',
  ),
  IosNote(
    Icons.notifications_paused_outlined,
    '专注到点、睡前提醒',
    '要喵载开着，或者正在放歌，才会弹。锁屏、切走以后不会响，回来才告诉你。',
  ),
  IosNote(
    Icons.ios_share_rounded,
    '从 B站 分享过来',
    '分享面板里没有喵载。在 B站 点「复制链接」，再打开喵载，它会问要不要看看。',
  ),
  IosNote(
    Icons.cast_rounded,
    '投屏',
    '不一定找得到电视。找不到就从右上角下拉出控制中心，点「屏幕镜像」投整个屏幕。',
  ),
  IosNote(
    Icons.system_update_outlined,
    '更新',
    '不能在 App 里装新版。去 GitHub 下新的 ipa，重新签名，装在原来的上面，东西都还在。',
  ),
  IosNote(
    Icons.event_repeat_rounded,
    '7 天要重新签一次',
    '用免费 Apple ID 装的，7 天后会打不开，用原来的工具再签一次就好。别先删喵载，删了里面下好的也没了。',
  ),
];

class IosNotesPage extends StatelessWidget {
  const IosNotesPage({super.key});

  @override
  Widget build(BuildContext context) {
    final z = context.mz;
    Widget group(bool cant, Hue hue) => MzGroup(
      children: [
        for (final n in iosNotes)
          if (n.cant == cant)
            MzRow(icon: n.icon, hue: hue, title: n.title, sub: n.text),
      ],
    );
    return Scaffold(
      appBar: HueBar((z) => z.data, title: const Text('iPhone 版的不同')),
      body: ListView(
        padding: padWide(
          context,
          const EdgeInsets.fromLTRB(Sp.page, 0, Sp.page, 24),
          max: 760,
        ),
        children: [
          const MzSection('这几样没有'),
          group(true, z.music),
          const MzSection('这几样用法不一样'),
          group(false, z.study),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
            child: Text('别的跟安卓版差不多：听歌、学习、AI、登录、下载都在。', style: Ty.sub(context)),
          ),
        ],
      ),
    );
  }
}
