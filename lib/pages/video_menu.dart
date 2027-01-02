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
import '../ui.dart';

/// 点一下视频：在线看。[cid] 指定哪一P，不给就从第一P（或上次看到的地方）放
Future<void> watchVideo(BuildContext context, VideoItem v, {int cid = 0}) =>
    Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => PlayerPage.online(v, cid: cid)),
    );

/// v1.2.0：长按视频弹出的菜单：在线看 / AI 总结（v1.3.0）/ 只听声音 / 分享卡片 / 选集分P。
/// 返回挑了一样没有（false = 关掉了）。[inPlayer]：从播放页里打开的，不再给「在线看」
Future<bool> videoMenu(
  BuildContext context,
  VideoItem v,
  int myMid, {
  bool inPlayer = false,
}) async {
  final did = await showModalBottomSheet<bool>(
    isScrollControlled: true,
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: SheetScroll(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // 顶上一条封面，看得出是在操作哪个视频
            Container(
              margin: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(Rd.l),
              ),
              child: Stack(
                children: [
                  Positioned.fill(child: MzCoverAura(v.cover, dim: 0.46)),
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Row(
                      children: [
                        Cover(v, w: 112),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                v.title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 15,
                                  height: 1.35,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.white,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                [
                                  if (v.upName.isNotEmpty) v.upName,
                                  if (v.pubTs > 0) agoText(v.pubTs),
                                ].join(' · '),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: Color(0xE6FFFFFF),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            if (!inPlayer)
              ListTile(
                leading: MzIcon(
                  Icons.play_circle_outline,
                  hue: ctx.mz.find,
                  size: 38,
                ),
                title: const Text('在线看'),
                subtitle: const Text('不用先下载，可换清晰度和分P'),
                onTap: () {
                  Navigator.pop(ctx, true);
                  watchVideo(context, v);
                },
              ),
            // v1.5：只下载其中一段
            ListTile(
              leading: MzIcon(
                Icons.content_cut_rounded,
                hue: ctx.mz.find,
                size: 38,
              ),
              title: const Text('只下载其中一段'),
              subtitle: const Text('填开始和结束时间，或让 AI 从字幕里挑'),
              onTap: () {
                Navigator.pop(ctx, true);
                openClip(context, v);
              },
            ),
            ListTile(
              leading: MzIcon(
                Icons.auto_awesome_outlined,
                hue: ctx.mz.ai,
                size: 38,
              ),
              title: const Text('AI 总结'),
              subtitle: const Text('打开前先看看讲了什么，点时间直接跳过去'),
              onTap: () {
                Navigator.pop(ctx, true);
                showAiSummary(context, v);
              },
            ),
            ListTile(
              leading: MzIcon(
                Icons.school_outlined,
                hue: ctx.mz.study,
                size: 38,
              ),
              title: const Text('用这个视频学习'),
              subtitle: const Text('章节、问答、笔记、导图、测验和错题本'),
              onTap: () {
                Navigator.pop(ctx, true);
                openStudy(context, v);
              },
            ),
            // v1.5：网课笔记 / 单词卡
            ListTile(
              leading: MzIcon(
                Icons.task_alt_rounded,
                hue: ctx.mz.study,
                size: 38,
              ),
              title: const Text('课后小结'),
              subtitle: const Text('看完这节课：AI 出知识点小结和几道小测，记进网课笔记'),
              onTap: () {
                Navigator.pop(ctx, true);
                openLesson(context, v);
              },
            ),
            ListTile(
              leading: MzIcon(
                Icons.style_outlined,
                hue: ctx.mz.study,
                size: 38,
              ),
              title: const Text('挑生词做单词卡'),
              subtitle: const Text('英文视频：从字幕里挑高考生词，加进每日单词卡'),
              onTap: () {
                Navigator.pop(ctx, true);
                wordsFromVideo(context, v);
              },
            ),
            // v1.3：自己的投稿可以改标题 / 封面
            if (myMid > 0 && v.upMid == myMid)
              ListTile(
                leading: MzIcon(
                  Icons.edit_note_rounded,
                  hue: ctx.mz.data,
                  size: 38,
                ),
                title: const Text('改标题 / 封面'),
                subtitle: const Text('只能改自己的投稿，改完会重新审核'),
                onTap: () {
                  Navigator.pop(ctx, true);
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => EditMyVideoPage(video: v),
                    ),
                  );
                },
              ),
            ListTile(
              leading: MzIcon(
                Icons.watch_later_outlined,
                hue: ctx.mz.data,
                size: 38,
              ),
              title: const Text('稍后再看'),
              onTap: () async {
                Navigator.pop(ctx, true);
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
              leading: MzIcon(
                Icons.thumb_down_off_alt_outlined,
                hue: ctx.mz.data,
                size: 38,
              ),
              title: const Text('取消点赞'),
              subtitle: const Text('只能撤销赞，投出去的硬币撤不回'),
              onTap: () async {
                Navigator.pop(ctx, true);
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
              leading: MzIcon(Icons.not_interested, hue: ctx.mz.data, size: 38),
              title: const Text('不感兴趣'),
              subtitle: const Text('发现页不再显示这个视频'),
              onTap: () {
                Navigator.pop(ctx, true);
                Store.I.addNotInterested(v.bvid);
                ScaffoldMessenger.of(
                  context,
                ).showSnackBar(const SnackBar(content: Text('好，不再给你看这个')));
              },
            ),
            if (v.upName.isNotEmpty)
              ListTile(
                leading: MzIcon(
                  Icons.person_off_outlined,
                  hue: ctx.mz.data,
                  size: 38,
                ),
                title: Text('屏蔽 UP「${v.upName}」'),
                subtitle: const Text('发现页不再显示 TA 的视频，可在筛选里删掉'),
                onTap: () {
                  Navigator.pop(ctx, true);
                  final b = Store.I.dfBlock.trim();
                  Store.I.dfBlock = b.isEmpty ? v.upName : '$b ${v.upName}';
                  ScaffoldMessenger.of(
                    context,
                  ).showSnackBar(SnackBar(content: Text('已屏蔽 ${v.upName}')));
                },
              ),
            ListTile(
              leading: MzIcon(Icons.call_split, hue: ctx.mz.ai, size: 38),
              title: const Text('互动视频分支'),
              subtitle: const Text('一段段选剧情，记住走过的，重看时跳过'),
              onTap: () {
                Navigator.pop(ctx, true);
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => SteinPage(video: v)),
                );
              },
            ),
            if (!StudyFocus.I.commentsHidden) // v1.5：专注时藏起评论区
              ListTile(
                leading: MzIcon(
                  Icons.forum_outlined,
                  hue: ctx.mz.down,
                  size: 38,
                ),
                title: const Text('评论区'),
                subtitle: const Text('看全部评论和楼中楼，可以一条条回复'),
                onTap: () {
                  Navigator.pop(ctx, true);
                  Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => CommentsPage(video: v)),
                  );
                },
              ),
            if (!StudyFocus.I.commentsHidden)
              ListTile(
                leading: MzIcon(
                  Icons.save_alt_rounded,
                  hue: ctx.mz.down,
                  size: 38,
                ),
                title: const Text('抓取评论'),
                subtitle: const Text('导出成网页 / Excel / CSV，可以让 AI 总结大家在说什么'),
                onTap: () {
                  Navigator.pop(ctx, true);
                  openCmtScrape(context, v);
                },
              ),
            ListTile(
              leading: MzIcon(
                Icons.headphones_rounded,
                hue: ctx.mz.music,
                size: 38,
              ),
              title: const Text('只听声音'),
              subtitle: const Text('不看画面，切到后台也接着放'),
              onTap: () async {
                Navigator.pop(ctx, true);
                await listenOnline(context, v);
              },
            ),
            ListTile(
              leading: MzIcon(
                Icons.playlist_add_rounded,
                hue: ctx.mz.music,
                size: 38,
              ),
              title: const Text('加到歌单'),
              subtitle: const Text('在线的歌也能放进听歌区的歌单'),
              onTap: () async {
                Navigator.pop(ctx, true);
                final s = await songOfVideo(context, v);
                if (s != null && context.mounted) {
                  await addToPlaylistSheet(context, [s]);
                }
              },
            ),
            ListTile(
              leading: MzIcon(Icons.image_outlined, hue: ctx.mz.down, size: 38),
              title: const Text('分享卡片'),
              subtitle: const Text('做成带封面和二维码的图片'),
              onTap: () {
                Navigator.pop(ctx, true);
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => ShareCardPage(video: v)),
                );
              },
            ),
            ListTile(
              leading: MzIcon(
                Icons.video_library_outlined,
                hue: ctx.mz.find,
                size: 38,
              ),
              title: const Text('选集 / 分P'),
              subtitle: const Text('合集里挑几个，或者多 P 视频挑几P'),
              onTap: () {
                Navigator.pop(ctx, true);
                openEpisodes(context, v, myMid);
              },
            ),
          ],
        ),
      ),
    ),
  );
  return did ?? false;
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
    if (context.mounted) toast(context, '放不了：${friendly(e)}');
  }
}
