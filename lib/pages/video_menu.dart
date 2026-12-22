import 'package:flutter/material.dart';

import '../api.dart';
import '../media.dart';
import '../store.dart';
import '../study_focus.dart';
import '../widgets.dart';
import 'ai_summary_sheet.dart';
import 'study_page.dart';
import 'audio_page.dart';
import 'clip_page.dart';
import 'cmt_scrape_page.dart';
import 'comments_page.dart';
import 'edit_my_video_page.dart';
import 'episodes_page.dart';
import 'lesson_page.dart';
import 'music_page.dart';
import 'player_page.dart';
import 'share_card_page.dart';
import 'stein_page.dart';
import 'words_page.dart';
import '../adapt.dart';

/// v1.2.0：长按视频弹出的菜单：在线预览 / AI 总结（v1.3.0）/ 只听声音 / 分享卡片 / 选集分P
Future<void> videoMenu(BuildContext context, VideoItem v, int myMid) {
  return showModalBottomSheet<void>(
    isScrollControlled: true,
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: SheetScroll(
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
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => PlayerPage.online(v)),
                );
              },
            ),
            // v1.5：只下载其中一段
            ListTile(
              leading: const Icon(Icons.content_cut_rounded),
              title: const Text('只下载其中一段'),
              subtitle: const Text('填开始和结束时间，或让 AI 从字幕里挑'),
              onTap: () {
                Navigator.pop(ctx);
                openClip(context, v);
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
              leading: const Icon(Icons.school_outlined),
              title: const Text('用这个视频学习'),
              subtitle: const Text('章节、问答、笔记、导图、测验和错题本'),
              onTap: () {
                Navigator.pop(ctx);
                openStudy(context, v);
              },
            ),
            // v1.5：网课笔记 / 单词卡
            ListTile(
              leading: const Icon(Icons.task_alt_rounded),
              title: const Text('课后小结'),
              subtitle: const Text('看完这节课：AI 出知识点小结和几道小测，记进网课笔记'),
              onTap: () {
                Navigator.pop(ctx);
                openLesson(context, v);
              },
            ),
            ListTile(
              leading: const Icon(Icons.style_outlined),
              title: const Text('挑生词做单词卡'),
              subtitle: const Text('英文视频：从字幕里挑高考生词，加进每日单词卡'),
              onTap: () {
                Navigator.pop(ctx);
                wordsFromVideo(context, v);
              },
            ),
            // v1.3：自己的投稿可以改标题 / 封面
            if (myMid > 0 && v.upMid == myMid)
              ListTile(
                leading: const Icon(Icons.edit_note_rounded),
                title: const Text('改标题 / 封面'),
                subtitle: const Text('只能改自己的投稿，改完会重新审核'),
                onTap: () {
                  Navigator.pop(ctx);
                  Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => EditMyVideoPage(video: v)),
                  );
                },
              ),
            ListTile(
              leading: const Icon(Icons.watch_later_outlined),
              title: const Text('稍后再看'),
              onTap: () async {
                Navigator.pop(ctx);
                final m = ScaffoldMessenger.of(context);
                if (Store.I.readOnly) {
                  m.showSnackBar(const SnackBar(content: Text('只读模式开着，没加')));
                  return;
                }
                try {
                  await BiliApi.I.toViewAdd(v.aid);
                  m.showSnackBar(const SnackBar(content: Text('加到稍后再看了喵')));
                } catch (e) {
                  m.showSnackBar(SnackBar(content: Text(friendly(e))));
                }
              },
            ),
            ListTile(
              leading: const Icon(Icons.thumb_down_off_alt_outlined),
              title: const Text('取消点赞'),
              subtitle: const Text('只能撤销赞，投出去的硬币撤不回'),
              onTap: () async {
                Navigator.pop(ctx);
                final m = ScaffoldMessenger.of(context);
                if (Store.I.readOnly) {
                  m.showSnackBar(const SnackBar(content: Text('只读模式开着，没动')));
                  return;
                }
                try {
                  await BiliApi.I.unlike(v.aid);
                  m.showSnackBar(const SnackBar(content: Text('赞已经取消了')));
                } catch (e) {
                  m.showSnackBar(SnackBar(content: Text(friendly(e))));
                }
              },
            ),
            ListTile(
              leading: const Icon(Icons.not_interested),
              title: const Text('不感兴趣'),
              subtitle: const Text('发现页不再显示这个视频'),
              onTap: () {
                Navigator.pop(ctx);
                Store.I.addNotInterested(v.bvid);
                ScaffoldMessenger.of(
                  context,
                ).showSnackBar(const SnackBar(content: Text('好，不再给你看这个')));
              },
            ),
            if (v.upName.isNotEmpty)
              ListTile(
                leading: const Icon(Icons.person_off_outlined),
                title: Text('屏蔽 UP「${v.upName}」'),
                subtitle: const Text('发现页不再显示 TA 的视频，可在筛选里删掉'),
                onTap: () {
                  Navigator.pop(ctx);
                  final b = Store.I.dfBlock.trim();
                  Store.I.dfBlock = b.isEmpty ? v.upName : '$b ${v.upName}';
                  ScaffoldMessenger.of(
                    context,
                  ).showSnackBar(SnackBar(content: Text('已屏蔽 ${v.upName}')));
                },
              ),
            ListTile(
              leading: const Icon(Icons.call_split),
              title: const Text('互动视频分支'),
              subtitle: const Text('一段段选剧情，记住走过的，重看时跳过'),
              onTap: () {
                Navigator.pop(ctx);
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => SteinPage(video: v)),
                );
              },
            ),
            if (!StudyFocus.I.commentsHidden) // v1.5：专注时藏起评论区
              ListTile(
                leading: const Icon(Icons.forum_outlined),
                title: const Text('评论区'),
                subtitle: const Text('看全部评论和楼中楼，可以一条条回复'),
                onTap: () {
                  Navigator.pop(ctx);
                  Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => CommentsPage(video: v)),
                  );
                },
              ),
            if (!StudyFocus.I.commentsHidden)
              ListTile(
                leading: const Icon(Icons.save_alt_rounded),
                title: const Text('抓取评论'),
                subtitle: const Text('导出成网页 / Excel / CSV，可以让 AI 总结大家在说什么'),
                onTap: () {
                  Navigator.pop(ctx);
                  openCmtScrape(context, v);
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
              leading: const Icon(Icons.playlist_add_rounded),
              title: const Text('加到歌单'),
              subtitle: const Text('在线的歌也能放进听歌区的歌单'),
              onTap: () async {
                Navigator.pop(ctx);
                final s = await songOfVideo(context, v);
                if (s != null && context.mounted) {
                  await addToPlaylistSheet(context, [s]);
                }
              },
            ),
            ListTile(
              leading: const Icon(Icons.image_outlined),
              title: const Text('分享卡片'),
              subtitle: const Text('做成带封面和二维码的图片'),
              onTap: () {
                Navigator.pop(ctx);
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => ShareCardPage(video: v)),
                );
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
