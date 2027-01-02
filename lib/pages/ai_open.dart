// v1.6：AI 的 open_page —— 在 App 里打开一个页面给用户看 / 操作。
// 只是打开页面，不替用户点任何按钮；要确认的事还是用户自己在页面上点。
import 'package:flutter/material.dart';

import '../api.dart';
import '../main.dart' show appNav;
import '../music.dart';
import 'accounts_page.dart';
import 'ai_chat_page.dart';
import 'ai_learn_pages.dart';
import 'ai_usage_page.dart';
import 'assist_page.dart';
import 'audio_page.dart';
import 'backup_page.dart';
import 'bedtime_page.dart';
import 'cache_page.dart';
import 'clip_page.dart';
import 'cmt_scrape_page.dart';
import 'dl_stats_page.dart';
import 'downloads_page.dart';
import 'dsh_page.dart';
import 'focus_page.dart';
import 'gaokao_page.dart';
import 'guide_page.dart';
import 'lan_page.dart';
import 'lesson_page.dart';
import 'local_music_page.dart';
import 'memory_page.dart';
import 'music_page.dart';
import 'notebook_page.dart';
import 'plan_page.dart';
import 'settings_page.dart';
import 'sleep_sheet.dart';
import 'study_plan_page.dart' show StudyPlanPage;
import 'study_page.dart';
import 'subs_page.dart';
import 'theme_page.dart';
import 'update_page.dart';
import 'voice_page.dart';
import 'words_page.dart';

/// 页面名 → 中文（回给 AI 的话里用）
const aiPageNames = {
  'music': '听歌区',
  'local_music': '本地歌',
  'now_playing': '正在听',
  'playlist': '歌单',
  'downloads': '已下载',
  'dl_stats': '下载统计',
  'settings': '设置',
  'theme': '主题',
  'ai_settings': 'AI 模型设置',
  'voice': '语音朗读',
  'ai_usage': 'AI 花费',
  'memory': 'AI 记忆',
  'backup': '备份',
  'cache': '缓存',
  'lan': '局域网传输',
  'accounts': '切换账号',
  'update': '检查更新',
  'subs': '订阅',
  'focus': '开始专注',
  'words': '单词卡',
  'wrong_words': '错词本',
  'gaokao': '高考打卡',
  'lessons': '网课笔记',
  'notebooks': '学习笔记本',
  'wrong_book': '错题本',
  'diagnosis': '错题考点诊断',
  'plan': '明天预告（App 接下来自动做的事）',
  'study_plan': '每周学习计划（按月考分数和弱项排网课）',
  'review_audio': '复习音频',
  'local_search': '在下载里找',
  'research': '深度调研',
  'sleep_timer': '定时关闭',
  'bedtime': '睡前提醒设置',
  'clip': '只下载一段',
  'cmt_scrape': '抓取评论',
  'study_video': '用这个视频学习',
  'dsh': '插件库',
  'guide': '新手教程',
  'manual': '使用说明',
  'whats_new': '更新内容',
};

Future<String> openAiPage(String page, Map<String, dynamic> a) async {
  final nav = appNav.currentState;
  final ctx = appNav.currentContext;
  if (nav == null || ctx == null) return 'App 现在打不开页面（可能在后台）';
  final name = aiPageNames[page];
  if (name == null) return '没有这个页面：$page';

  Future<String> push(Widget w) async {
    nav.push(MaterialPageRoute(builder: (_) => w));
    return '打开了「$name」，用户可以在那里操作';
  }

  Future<VideoItem?> video() async {
    final bv = '${a['bvid'] ?? ''}'.trim();
    if (!bv.startsWith('BV')) return null;
    return BiliApi.I.videoInfo(bvid: bv);
  }

  final q = '${a['query'] ?? ''}'.trim();
  switch (page) {
    case 'music':
      return push(const MusicHomePage());
    case 'local_music':
      return push(const LocalMusicPage());
    case 'now_playing':
      return push(const AudioPage());
    case 'playlist':
      final n = '${a['name'] ?? ''}'.trim();
      final pls = Music.I.playlists;
      final p =
          pls.where((x) => x.name == n).firstOrNull ??
          pls.where((x) => n.isNotEmpty && x.name.contains(n)).firstOrNull;
      if (p == null) return '没有叫「$n」的歌单';
      return push(PlaylistPage(id: p.id));
    case 'downloads':
      return push(const DownloadsPage());
    case 'dl_stats':
      return push(const DlStatsPage());
    case 'settings':
      return push(const SettingsPage());
    case 'theme':
      return push(const ThemePage());
    case 'ai_settings':
      return push(const AiSettingsPage());
    case 'voice':
      return push(const VoicePage());
    case 'ai_usage':
      return push(const AiUsagePage());
    case 'memory':
      return push(const MemoryPage());
    case 'backup':
      return push(const BackupPage());
    case 'cache':
      return push(const CachePage());
    case 'lan':
      return push(const LanPage());
    case 'accounts':
      return push(const AccountsPage());
    case 'update':
      return push(const UpdatePage());
    case 'subs':
      return push(const SubsPage());
    case 'words':
      return push(const WordsPage());
    case 'wrong_words':
      return push(const WrongWordsPage());
    case 'gaokao':
      return push(const GaokaoPage());
    case 'lessons':
      return push(const LessonsPage());
    case 'notebooks':
      return push(const NotebooksPage());
    case 'wrong_book':
      return push(const WrongBookPage(today: true));
    case 'study_plan':
      return push(const StudyPlanPage());
    case 'review_audio':
      return push(const ReviewAudioPage());
    case 'diagnosis':
      return push(const DiagnosisPage());
    case 'plan':
      return push(const PlanPage());
    case 'local_search':
      return push(LocalSearchPage(query: q));
    case 'research':
      return push(ResearchPage(topic: q));
    case 'dsh':
      return push(const DshHubPage());
    case 'guide':
      return push(const GuidePage());
    case 'manual':
      return push(const ManualPage());
    case 'whats_new':
      return push(const WhatsNewPage());
    case 'focus':
      // 弹的是「开始专注」的选择框，开不开、开多久用户自己定
      showFocusStart(ctx);
      return '弹出了「开始专注」，用户自己选时长';
    case 'sleep_timer':
      showSleepSheet(ctx);
      return '弹出了「定时关闭」';
    case 'bedtime':
      showBedtimeSettings(ctx);
      return '弹出了「睡前提醒设置」';
    case 'clip':
    case 'cmt_scrape':
    case 'study_video':
      final v = await video();
      if (v == null) return '要给 BV 号（bvid）';
      return push(switch (page) {
        'clip' => ClipPage(video: v),
        'cmt_scrape' => CmtScrapePage(video: v),
        _ => StudyPage(v),
      });
  }
  return '没有这个页面：$page';
}
