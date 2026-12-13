import 'package:flutter/material.dart';

import '../api.dart';
import '../media.dart';
import '../widgets.dart';
import 'ai_summary_sheet.dart';
import 'audio_page.dart';
import 'episodes_page.dart';
import 'player_page.dart';
import 'share_card_page.dart';

/// v1.2.0：长按视频弹出的菜单：在线预览 / AI 总结（v1.3.0）/ 只听声音 / 分享卡片 / 选集分P
Future<void> videoMenu(BuildContext context, VideoItem v, int myMid) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
            child: Text(
              v.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(ctx).textTheme.titleMedium,
            ),
          ),
          ListTile(
            leading: const Icon(Icons.play_circle_outline),
            title: const Text('在线预览'),
            subtitle: const Text('下载前先看一眼，可换清晰度和分P'),
            onTap: () {
              Navigator.pop(ctx);
              Navigator.push(context, MaterialPageRoute(builder: (_) => PlayerPage.online(v)));
            },
          ),
          ListTile(
            leading: const Icon(Icons.auto_awesome_outlined),
            title: const Text('AI 总结'),
            subtitle: const Text('打开前先看看讲了什么，点时间直接跳过去'),
            onTap: () {
              Navigator.pop(ctx);
              showAiSummary(context, v);
            },
          ),
          ListTile(
            leading: const Icon(Icons.headphones_rounded),
            title: const Text('只听声音'),
            subtitle: const Text('不看画面，切到后台也接着放'),
            onTap: () async {
              Navigator.pop(ctx);
              await listenOnline(context, v);
            },
          ),
          ListTile(
            leading: const Icon(Icons.image_outlined),
            title: const Text('分享卡片'),
            subtitle: const Text('做成带封面和二维码的图片'),
            onTap: () {
              Navigator.pop(ctx);
              Navigator.push(context, MaterialPageRoute(builder: (_) => ShareCardPage(video: v)));
            },
          ),
          ListTile(
            leading: const Icon(Icons.video_library_outlined),
            title: const Text('选集 / 分P'),
            subtitle: const Text('合集里挑几个，或者多 P 视频挑几P'),
            onTap: () {
              Navigator.pop(ctx);
              openEpisodes(context, v, myMid);
            },
          ),
        ],
      ),
    ),
  );
}

/// 在线听一个视频的声音（多 P 的听 P1，或挑好的那 P）
Future<void> listenOnline(BuildContext context, VideoItem v) async {
  try {
    var cid = v.cids.isEmpty ? 0 : v.cids.first;
    if (cid == 0) {
      final pages = await BiliApi.I.videoPages(v.aid);
      if (pages.isEmpty) throw ApiError(-1, '没拿到分P信息');
      cid = pages.first.$1;
    }
    await AudioHub.I.play([
      AudioEntry(
        id: '${v.bvid}_$cid',
        title: v.title,
        artist: v.upName,
        cover: v.cover,
        bvid: v.bvid,
        cid: cid,
      ),
    ]);
    if (context.mounted) openAudioPage(context);
  } on ApiError catch (e) {
    if (context.mounted) toast(context, '放不了：${e.message}');
  } catch (e) {
    if (context.mounted) toast(context, '放不了：$e');
  }
}
