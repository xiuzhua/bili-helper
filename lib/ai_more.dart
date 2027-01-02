// v1.6：AI 的歌单、播放器、学习、跳页面工具，和「工具按组按需加载」。
//
// 工具设计参考（只借了思路，代码都是自己写的）：
//  - Spotify Web API / spotify-mcp（llyfn/spotify-mcp，MIT）：歌单拆成 看 / 建 / 改名 / 加 / 删 / 排顺序，
//    播放器拆成 状态 / 播放 / 暂停 / 上下首 / 跳到 / 循环 / 随机 / 音量 / 队列
//  - Android MediaSession、MPRIS：播放器动作的名字和「上一首：放了 3 秒以上先回开头」这类约定
//  - 工具多了以后先给目录、要用再打开一组（Anthropic 的 tool search、MCP 客户端常见的按需加载做法），
//    每次请求带的工具说明少一大截，模型也不容易挑错工具
//
// 规矩不变：点赞、投币、评论、回复、私信、改自己的稿件还是每次在 App 里问用户；
// 这里新加的只动本机的东西（歌单、播放器、学习记录、打开页面），删歌单会先问一句。
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:just_audio/just_audio.dart';

import 'ai.dart';
import 'ai_study.dart' show WrongBook;
import 'api.dart';
import 'bedtime.dart';
import 'gaokao.dart';
import 'lesson.dart';
import 'lyrics.dart';
import 'media.dart';
import 'music.dart';
import 'notebook.dart';
import 'sleep_timer.dart';
import 'song_meta.dart';
import 'plat.dart';
import 'study_focus.dart';
import 'study_plan.dart';
import 'words.dart';

// ----------------------------- 工具分组 -----------------------------

class AiToolGroup {
  final String key;
  final String name;

  /// 给模型看的一句话：这组能干什么
  final String desc;
  final Set<String> tools;

  /// 用户这句话里有这些词，就不用模型先 open_tools，直接带上这组
  final RegExp hint;
  const AiToolGroup(this.key, this.name, this.desc, this.tools, this.hint);

  /// 这台设备上怎么说：iPhone 版没有点赞投币、巡检那几样，别让 AI 当成有
  String get say => Plat.ios
      ? switch (key) {
          'interact' =>
            '取消赞、稍后再看、回复评论、看私信（发不了）、改自己投稿的标题（每次都会在 App 里问用户）',
          'settings' =>
            '读 / 改 App 设置（下载规格、睡前提醒、单词数量…）、我的数据（历史、收藏、投币过、点赞过、已下载、日志、统计）',
          _ => desc,
        }
      : desc;

  /// 这台设备上真有的那几个
  List<String> get here => [
    for (final t in tools)
      if (!Plat.ios || !Plat.skips(t)) t,
  ];
}

/// 每次都带的：找东西、放东西、打开页面、开工具组
const aiCoreTools = {
  'find_up',
  'search_videos',
  'list_videos',
  'get_subtitles',
  'play_video',
  'search_downloads',
  'my_status',
  'music_play',
  'player',
  'open_page',
  'open_tools',
};

final aiToolGroups = <AiToolGroup>[
  AiToolGroup(
    'music',
    '听歌',
    '曲库和歌单（看 / 建 / 改名 / 删 / 加歌 / 删歌 / 排顺序 / 按心情自动建歌单 / 我喜欢）、播放器（暂停、上下首、跳到几分几秒、循环随机、音量、队列）、定时关闭、歌词',
    {
      'music_library',
      'music_play',
      'add_to_playlist',
      'playlist',
      'playlist_auto',
      'player',
      'sleep_timer',
      'lyrics',
    },
    RegExp(
      r'歌|听|音乐|播放|暂停|继续放|下一首|上一首|切歌|循环|随机|歌词|睡前|定时|关掉|音量|大声|小声|倍速|mp3|m4a|队列',
      caseSensitive: false,
    ),
  ),
  AiToolGroup('video', '看视频', '看视频截图、UP 资料、在字幕里找、读评论区、保存笔记', {
    'watch_video',
    'up_profile',
    'search_subtitles',
    'read_comments',
    'save_note',
  }, RegExp(r'看看|画面|截图|讲了|内容|总结|评论区|热评|资料|粉丝|字幕里|笔记|保存', caseSensitive: false)),
  AiToolGroup(
    'interact',
    '互动',
    '点赞、取消赞、投币、稍后再看、评论、回复、私信、@ 名单、巡检、关注要处理的 UP、改自己投稿的标题（每次都会在 App 里问用户）',
    {
      'like',
      'unlike',
      'coin',
      'to_view',
      'comment',
      'reply',
      'reply_comment',
      'reply_notices',
      'dm_sessions',
      'dm_read',
      'dm_send',
      'at_lists',
      'at_users',
      'patrol',
      'manage_ups',
      'edit_my_title',
    },
    RegExp(r'赞|投币|硬币|评论|回复|私信|@|巡检|稍后再看|改标题|标题改', caseSensitive: false),
  ),
  AiToolGroup(
    'download',
    '下载',
    '下载视频 / 音频 / 字幕 / 封面、动态原图、任务队列（暂停 / 继续 / 重试）、订阅 UP 自动下新视频',
    {'download', 'dyn_images', 'queue', 'subs'},
    RegExp(r'下载|下好|下来|保存到手机|队列|任务|订阅|原图|重试', caseSensitive: false),
  ),
  AiToolGroup(
    'study',
    '学习',
    '学习笔记本、深度调研、关注更新摘要、高考打卡、专注模式、网课笔记、单词卡',
    {'make_notebook', 'research', 'up_digest', 'study', 'words'},
    RegExp(r'学|笔记本|单词|背词|打卡|专注|高考|复习|调研|网课|错题|摘要|倒计时|考试', caseSensitive: false),
  ),
  AiToolGroup(
    'settings',
    '设置和数据',
    '读 / 改 App 设置（下载规格、巡检、睡前提醒、单词数量…）、我的数据（历史、收藏、投币过、点赞过、已下载、日志、统计）',
    {'get_settings', 'set_setting', 'my_data', 'manage_ups'},
    RegExp(
      r'设置|设成|改成|开关|打开.*功能|关掉.*功能|历史|收藏|投币过|点赞过|日志|统计|记录|码率|清晰度|画质',
      caseSensitive: false,
    ),
  ),
  AiToolGroup('plugins', '插件', '在 Dsh 插件库里搜插件', {
    'dsh_plugins',
  }, RegExp(r'插件|dsh|mcp', caseSensitive: false)),
];

AiToolGroup? aiGroupOf(String key) =>
    aiToolGroups.where((g) => g.key == key).firstOrNull;

/// 这一轮要带给模型的工具：常用的 + 打开了的组 + 不属于任何组的（以后新加的工具默认都带上）
List<AiTool> pickTools(List<AiTool> all, Set<String> open) {
  final grouped = {for (final g in aiToolGroups) ...g.tools};
  final want = {
    for (final g in aiToolGroups)
      if (open.contains(g.key)) ...g.tools,
  };
  return [
    for (final t in all)
      if (aiCoreTools.contains(t.name) ||
          want.contains(t.name) ||
          !grouped.contains(t.name))
        t,
  ];
}

/// 用户这句话、以及最近用过的工具，该自动打开哪些组
Set<String> guessGroups(String userText, Iterable<String> usedTools) {
  final out = <String>{};
  for (final g in aiToolGroups) {
    if (g.hint.hasMatch(userText) || usedTools.any(g.tools.contains)) {
      out.add(g.key);
    }
  }
  return out;
}

/// 系统提示里的工具目录（一组一行）
String toolCatalog(Set<String> open) {
  final b = StringBuffer(
    '\n工具是按组给你的：常用的一直在；下面这些组要用时先调用 open_tools 打开（可以一次开几组），下一步就能用。'
    '用户问「你能做什么」时把每组都讲到。\n',
  );
  for (final g in aiToolGroups) {
    b.writeln(
      '- ${g.key}（${g.name}${open.contains(g.key) ? '，已打开' : ''}）：${g.say}',
    );
  }
  b.write('找不到对应工具的功能，用 open_page 打开那个页面让用户自己点（比如只下载一段、抓取评论、主题、备份）。');
  return b.toString();
}

// ----------------------------- 工具说明 -----------------------------

const _songsArg = {
  'type': 'array',
  'items': {'type': 'string'},
  'description': '曲库里的歌：写歌名或 UP / 歌手里的关键词，每个词挑最像的一首',
};

final aiMoreTools = <AiTool>[
  AiTool(
    'open_tools',
    '打开一组或几组工具，下一步就能用。组：${aiToolGroups.map((g) => '${g.key}=${g.name}').join('、')}',
    {
      'groups': {
        'type': 'array',
        'items': {
          'type': 'string',
          'enum': [for (final g in aiToolGroups) g.key],
        },
      },
    },
    ['groups'],
  ),
  const AiTool(
    'playlist',
    '管理听歌区的歌单（只改本机，不动 B站）。'
        'list 看全部歌单 / show 看歌单里的歌（带序号）/ create 新建 / rename 改名或简介 / delete 删歌单（会问用户）/ '
        'add 加歌 / remove 删歌 / move 调顺序 / sort 换排序方式。歌单名写「我喜欢」就是改「我喜欢」',
    {
      'action': {
        'type': 'string',
        'enum': [
          'list',
          'show',
          'create',
          'rename',
          'delete',
          'add',
          'remove',
          'move',
          'sort',
        ],
      },
      'name': {'type': 'string', 'description': '歌单名字'},
      'new_name': {'type': 'string', 'description': 'rename 用：新名字'},
      'desc': {'type': 'string', 'description': 'create / rename 用：简介'},
      'songs': _songsArg,
      'bvids': {
        'type': 'array',
        'items': {'type': 'string'},
        'description': 'add 用：把 B站 视频当在线的歌加进去',
      },
      'indexes': {
        'type': 'array',
        'items': {'type': 'integer'},
        'description': 'remove 用：show 里的序号（从 1 开始）',
      },
      'from': {'type': 'integer', 'description': 'move 用：把第几首（show 里的序号）'},
      'to': {'type': 'integer', 'description': 'move 用：挪到第几首'},
      'sort': {
        'type': 'string',
        'enum': ['custom', 'added', 'title', 'artist', 'plays'],
        'description': 'sort 用：自己排的 / 最近加的在前 / 按歌名 / 按 UP / 听得最多的在前',
      },
    },
    ['action'],
  ),
  const AiTool(
    'playlist_auto',
    '按心情或学习场景，让 AI 从曲库和已有歌单里挑歌，存成一个新歌单（可以顺便开始放）',
    {
      'want': {'type': 'string', 'description': '想要什么，比如「刷数学题时听的纯音乐」「睡前」'},
      'name': {'type': 'string', 'description': '歌单名字；不填让 AI 起'},
      'n': {'type': 'integer', 'description': '挑几首，5～50，默认 20'},
      'play': {'type': 'boolean', 'description': 'true = 建好就开始放'},
    },
    ['want'],
  ),
  const AiTool(
    'player',
    '控制 App 里正在放的歌：status 现在放什么 / play 继续 / pause 暂停 / next 下一首 / prev 上一首 / '
        'seek 跳到 position / forward 快进 / back 快退 / jump 放队列里第 index 首 / queue 看队列 / '
        'mode 播放方式 / volume 音量 / speed 倍速 / stop 停下',
    {
      'action': {
        'type': 'string',
        'enum': [
          'status',
          'play',
          'pause',
          'next',
          'prev',
          'seek',
          'forward',
          'back',
          'jump',
          'queue',
          'mode',
          'volume',
          'speed',
          'stop',
        ],
      },
      'position': {
        'type': 'string',
        'description': 'seek 用：「1:23」「1:02:03」或秒数',
      },
      'seconds': {
        'type': 'integer',
        'description': 'forward / back 用：几秒，默认 15',
      },
      'index': {'type': 'integer', 'description': 'jump 用：队列里第几首（从 1 开始）'},
      'mode': {
        'type': 'string',
        'enum': ['order', 'loopAll', 'loopOne', 'shuffle'],
        'description': 'mode 用：顺序 / 列表循环 / 单曲循环 / 随机',
      },
      'value': {
        'type': 'number',
        'description': 'volume 用 0～100；speed 用 0.5～2',
      },
    },
    ['action'],
  ),
  const AiTool(
    'sleep_timer',
    '定时关闭：status 看还剩多久 / set 几分钟后停（最后慢慢变小声）/ end_of_song 放完这首就停 / off 取消',
    {
      'action': {
        'type': 'string',
        'enum': ['status', 'set', 'end_of_song', 'off'],
      },
      'minutes': {'type': 'integer', 'description': 'set 用：1～300 分钟'},
    },
    ['action'],
  ),
  const AiTool(
    'lyrics',
    '正在放的这首的歌词：status 有没有、从哪来 / from_file 用手机里的 .lrc / .srt 文件 / '
        'from_video 用某个 B站 视频的字幕当歌词 / forget 去掉导入的歌词',
    {
      'action': {
        'type': 'string',
        'enum': ['status', 'from_file', 'from_video', 'forget'],
      },
      'path': {'type': 'string', 'description': 'from_file 用：文件完整路径'},
      'bvid': {'type': 'string', 'description': 'from_video 用：BV 号'},
    },
    ['action'],
  ),
  const AiTool(
    'study',
    '学习：status 高考倒计时、今天打卡、连续天数、专注、单词进度 / tick 勾掉（或取消）今天的一项打卡 / '
        'focus_start 开始专注（minutes，0 = 不限时；结束要用户自己在 App 里点）/ lessons 最近学过的网课和小测 / '
        'notebooks 学习笔记本列表 / plan 这周的学习计划和进度（按月考分数排的网课）/ review 今天该复习的错题',
    {
      'action': {
        'type': 'string',
        'enum': [
          'status',
          'tick',
          'focus_start',
          'lessons',
          'notebooks',
          'plan',
          'review',
        ],
      },
      'item': {'type': 'string', 'description': 'tick 用：打卡项的名字，比如「物理」'},
      'done': {
        'type': 'boolean',
        'description': 'tick 用：true 勾上（默认）/ false 取消',
      },
      'minutes': {'type': 'integer', 'description': 'focus_start 用'},
    },
    ['action'],
  ),
  const AiTool(
    'words',
    '每日单词卡：status 进度 / today 今天的新词 / wrong 错词本 / add 加词（items 每项「word|意思」）/ daily 改每天几个新词',
    {
      'action': {
        'type': 'string',
        'enum': ['status', 'today', 'wrong', 'add', 'daily'],
      },
      'items': {
        'type': 'array',
        'items': {'type': 'string'},
        'description': 'add 用：如 ["abandon|放弃", "benefit|好处"]',
      },
      'count': {'type': 'integer', 'description': 'daily 用：5～100'},
    },
    ['action'],
  ),
  const AiTool(
    'open_page',
    '在 App 里打开一个页面给用户看 / 操作（用户要自己点的功能用它）。需要视频的页面给 bvid',
    {
      'page': {
        'type': 'string',
        'enum': [
          'music',
          'local_music',
          'now_playing',
          'playlist',
          'downloads',
          'dl_stats',
          'settings',
          'theme',
          'ai_settings',
          'voice',
          'ai_usage',
          'memory',
          'backup',
          'cache',
          'lan',
          'accounts',
          'update',
          'subs',
          'focus',
          'words',
          'wrong_words',
          'gaokao',
          'lessons',
          'notebooks',
          'wrong_book',
          'diagnosis',
          'plan',
          'study_plan',
          'review_audio',
          'local_search',
          'research',
          'sleep_timer',
          'bedtime',
          'clip',
          'cmt_scrape',
          'study_video',
          'dsh',
          'guide',
          'manual',
          'whats_new',
        ],
        'description':
            'music 听歌区 / local_music 本地歌（扫描本来就有的歌、按文件夹建歌单、导入 m3u 歌单文件）/ now_playing 正在听 / playlist 某个歌单（name）/ downloads 已下载 / dl_stats 下载统计 / '
            'settings 设置 / theme 主题 / ai_settings AI 模型 / voice 语音朗读（文字转语音填在这）/ ai_usage AI 花费 / memory AI 记忆 / backup 备份 / '
            'cache 缓存 / lan 局域网传输 / accounts 切换账号 / update 检查更新 / subs 订阅 / focus 开始专注 / '
            'words 单词卡 / wrong_words 错词本 / gaokao 高考打卡 / lessons 网课笔记 / notebooks 学习笔记本 / '
            'wrong_book 错题本（先看今天该复习的）/ diagnosis 错题考点诊断 / plan 明天预告（App 自动做的事）/ '
            'study_plan 每周学习计划 / review_audio 复习音频 / local_search 在下载里找（query）/ '
            'research 深度调研（query）/ sleep_timer 定时关闭 / bedtime 睡前提醒设置 / '
            'clip 只下载一段（bvid）/ cmt_scrape 抓取评论（bvid）/ study_video 用这个视频学习（bvid）/ dsh 插件库 / '
            'guide 新手教程 / manual 使用说明 / whats_new 更新内容',
      },
      'name': {'type': 'string', 'description': 'playlist 用：歌单名字'},
      'bvid': {'type': 'string'},
      'query': {'type': 'string'},
    },
    ['page'],
  ),
];

/// 给聊天里「正在做…」那一行用
String? moreToolLabel(AiCall c) {
  final a = c.args;
  return switch (c.name) {
    'open_tools' =>
      '打开工具：${(a['groups'] as List?)?.map((g) => aiGroupOf('$g')?.name ?? g).join('、') ?? ''}',
    'playlist' => switch ('${a['action']}') {
      'list' => '看歌单',
      'show' => '看歌单「${a['name'] ?? ''}」',
      'create' => '新建歌单「${a['name'] ?? ''}」',
      'rename' => '改歌单名字',
      'delete' => '删歌单「${a['name'] ?? ''}」',
      'add' => '往「${a['name'] ?? ''}」加歌',
      'remove' => '从「${a['name'] ?? ''}」删歌',
      'move' => '调歌单顺序',
      'sort' => '换歌单排序',
      _ => '歌单',
    },
    'playlist_auto' => '按「${a['want'] ?? ''}」建歌单',
    'player' => '播放器：${_playerVerb('${a['action']}')}',
    'sleep_timer' => '定时关闭',
    'lyrics' => '歌词',
    'study' => '学习：${a['action'] ?? ''}',
    'words' => '单词卡：${a['action'] ?? ''}',
    'open_page' => '打开页面：${a['page'] ?? ''}',
    _ => null,
  };
}

String _playerVerb(String a) => switch (a) {
  'status' => '现在放什么',
  'play' => '继续放',
  'pause' => '暂停',
  'next' => '下一首',
  'prev' => '上一首',
  'seek' => '跳到',
  'forward' => '快进',
  'back' => '快退',
  'jump' => '换一首',
  'queue' => '看队列',
  'mode' => '播放方式',
  'volume' => '音量',
  'speed' => '倍速',
  'stop' => '停下',
  _ => a,
};

// ----------------------------- 找歌 -----------------------------

String _norm(String s) => cleanSongTitle(
  s,
).toLowerCase().replaceAll(RegExp(r'[\s\-_·・|【】\[\]（）()《》「」]'), '');

/// 按关键词在一堆歌里挑最像的一首：整句包含 > 每个词都包含；同样像时挑标题短的（多半是原曲不是合集）
Song? matchSong(List<Song> pool, String query) {
  final q = _norm(query);
  if (q.isEmpty) return null;
  Song? best;
  var bestScore = 0;
  final words = query
      .toLowerCase()
      .split(RegExp(r'\s+'))
      .map(_norm)
      .where((w) => w.isNotEmpty)
      .toList();
  for (final s in pool) {
    final t = _norm(s.title), a = _norm(s.artist);
    var score = 0;
    if (t == q) {
      score = 1000;
    } else if (t.contains(q)) {
      score = 800;
    } else if ('$a$t'.contains(q) || '$t$a'.contains(q)) {
      score = 600;
    } else if (words.length > 1 &&
        words.every((w) => t.contains(w) || a.contains(w))) {
      score = 400;
    } else if (a == q) {
      score = 300;
    }
    if (score == 0) continue;
    score -= (t.length ~/ 10).clamp(0, 99);
    if (score > bestScore) {
      bestScore = score;
      best = s;
    }
  }
  return best;
}

/// 「1:23」「1:02:03」「83」→ 时长
Duration? parsePos(Object? v) {
  if (v == null) return null;
  if (v is num) return Duration(milliseconds: (v * 1000).round());
  final s = '$v'.trim();
  if (s.isEmpty) return null;
  final n = num.tryParse(s);
  if (n != null) return Duration(milliseconds: (n * 1000).round());
  final parts = s.split(RegExp(r'[:：]'));
  if (parts.length < 2 || parts.length > 3) return null;
  final xs = parts.map((p) => num.tryParse(p.trim())).toList();
  if (xs.any((x) => x == null || x < 0)) return null;
  var sec = 0.0;
  for (final x in xs) {
    sec = sec * 60 + x!;
  }
  return Duration(milliseconds: (sec * 1000).round());
}

/// 歌词 → LRC 文字
String toLrc(List<LyricLine> lines) {
  String two(int x) => '$x'.padLeft(2, '0');
  final b = StringBuffer();
  for (final l in lines) {
    final ms = l.at.inMilliseconds;
    b.writeln(
      '[${two(ms ~/ 60000)}:${two(ms ~/ 1000 % 60)}.${two(ms % 1000 ~/ 10)}]${l.text.replaceAll('\n', ' ')}',
    );
  }
  return b.toString();
}

// ----------------------------- 执行 -----------------------------

class AiMore {
  AiMore._();

  /// 打开页面由界面层接上（main.dart），这里不碰 UI。返回给 AI 的一句话
  static Future<String> Function(String page, Map<String, dynamic> args)?
  openPage;

  static const names = {
    'playlist',
    'playlist_auto',
    'player',
    'sleep_timer',
    'lyrics',
    'study',
    'words',
    'open_page',
  };

  /// 能处理就返回结果；不是这里的工具返回 null
  static Future<String?> run(
    AiCall k, {
    required Future<bool> Function(String title, String detail) confirm,
    void Function(String)? status,
    CancelToken? cancel,
  }) async {
    if (!names.contains(k.name)) return null;
    final a = k.args;
    final act = '${a['action'] ?? ''}';
    return switch (k.name) {
      'playlist' => _playlist(act, a, confirm),
      'playlist_auto' => _auto(a, status, cancel),
      'player' => _player(act, a),
      'sleep_timer' => _sleep(act, a),
      'lyrics' => _lyrics(act, a),
      'study' => _study(act, a),
      'words' => _words(act, a),
      'open_page' => _open(a),
      _ => Future.value(null),
    };
  }

  // ---------------- 歌单 ----------------

  static List<Song> _pool() {
    final m = <String, Song>{};
    for (final s in Music.I.library()) {
      m[s.id] = s;
    }
    for (final s in Music.I.liked) {
      m.putIfAbsent(s.id, () => s);
    }
    for (final p in Music.I.playlists) {
      for (final s in p.songs) {
        m.putIfAbsent(s.id, () => s);
      }
    }
    return m.values.toList();
  }

  static String _line(int i, Song s) =>
      '${i + 1}. ${s.title}${s.artist.isEmpty ? '' : ' — ${s.artist}'}${s.local ? '' : '（在线）'}';

  static Playlist? _find(String name) {
    final n = name.trim();
    if (n.isEmpty) return null;
    final pls = Music.I.playlists;
    return pls.where((p) => p.name == n).firstOrNull ??
        pls.where((p) => p.name.toLowerCase() == n.toLowerCase()).firstOrNull ??
        pls.where((p) => p.name.contains(n) || n.contains(p.name)).firstOrNull;
  }

  static bool _isLiked(String name) =>
      const {'我喜欢', '喜欢', '红心', '收藏的歌'}.contains(name.trim());

  /// 把 songs（关键词）和 bvids 换成歌，返回 (歌, 没找到的词)
  static Future<(List<Song>, List<String>)> _resolve(
    Map<String, dynamic> a,
  ) async {
    final pool = _pool();
    final out = <Song>[];
    final miss = <String>[];
    for (final q in (a['songs'] as List?) ?? const []) {
      final s = matchSong(pool, '$q');
      if (s == null) {
        miss.add('$q');
      } else if (!out.any((x) => x.id == s.id)) {
        out.add(s);
      }
    }
    final bv = [
      for (final b in (a['bvids'] as List?) ?? const [])
        if ('$b'.trim().startsWith('BV')) '$b'.trim(),
    ];
    for (final b in bv.take(50)) {
      try {
        final v = await BiliApi.I.videoInfo(bvid: b);
        var cid = v.cids.isEmpty ? 0 : v.cids.first;
        if (cid == 0) {
          final pages = await BiliApi.I.videoPages(v.aid);
          if (pages.isNotEmpty) cid = pages.first.$1;
        }
        if (cid > 0) {
          out.add(Song.ofVideo(v, cid: cid));
        } else {
          miss.add(b);
        }
      } on ApiError catch (e) {
        if (e.isRiskControl) rethrow;
        miss.add(b);
      }
    }
    return (out, miss);
  }

  static String _missText(List<String> miss) => miss.isEmpty
      ? ''
      : '\n没找到：${miss.join('、')}（可以先用 music_library 或 playlist show 看看准确的名字）';

  static Future<String> _playlist(
    String act,
    Map<String, dynamic> a,
    Future<bool> Function(String, String) confirm,
  ) async {
    final m = Music.I;
    final name = '${a['name'] ?? ''}'.trim();
    final plays = m.plays;
    switch (act) {
      case 'list':
        final pls = m.playlists;
        final lib = m.library();
        final mixes = m.autoMixes(lib);
        return '歌单（${pls.length} 个）：${pls.isEmpty ? '还没有' : pls.map((p) => '${p.name}（${p.songs.length} 首）').join('、')}\n'
            '自动合集（不能改，只能放）：${mixes.map((x) => '${x.name}（${x.songs.length}）').join('、')}';
      case 'show':
        if (_isLiked(name)) {
          final l = m.liked;
          if (l.isEmpty) return '「我喜欢」是空的';
          return '「我喜欢」${l.length} 首：\n${[for (var i = 0; i < l.length && i < 150; i++) _line(i, l[i])].join('\n')}';
        }
        final p = _find(name);
        if (p == null) return '没有叫「$name」的歌单，先 list 看看';
        final l = p.sorted(plays);
        if (l.isEmpty) return '「${p.name}」是空的';
        return '「${p.name}」${l.length} 首（排序：${p.sort.label}${p.desc.isEmpty ? '' : '，简介：${p.desc}'}）：\n'
            '${[for (var i = 0; i < l.length && i < 150; i++) _line(i, l[i])].join('\n')}${l.length > 150 ? '\n…' : ''}';
      case 'create':
        if (name.isEmpty) return '要给歌单起个名字（name）';
        if (_find(name)?.name == name) return '已经有叫「$name」的歌单了，要加歌用 add';
        final (songs, miss) = await _resolve(a);
        await m.createPlaylist(
          name,
          songs: songs,
          desc: '${a['desc'] ?? ''}'.trim(),
        );
        return '新建了歌单「$name」，放进 ${songs.length} 首${_missText(miss)}';
      case 'rename':
        final p = _find(name);
        if (p == null) return '没有叫「$name」的歌单';
        final nn = '${a['new_name'] ?? ''}'.trim();
        final old = p.name;
        if (nn.isNotEmpty) p.name = nn;
        if (a['desc'] != null) p.desc = '${a['desc']}'.trim();
        await m.savePlaylist(p);
        return nn.isNotEmpty ? '「$old」改名叫「$nn」了' : '「$old」的简介改好了';
      case 'delete':
        if (_isLiked(name)) return '「我喜欢」不能删，可以用 remove 一首首拿掉';
        final p = _find(name);
        if (p == null) return '没有叫「$name」的歌单';
        if (!await confirm(
          '删掉歌单「${p.name}」？',
          '${p.songs.length} 首歌只是从歌单里拿掉，歌的文件不会删',
        )) {
          return '用户取消了';
        }
        await m.deletePlaylist(p.id);
        return '删掉了歌单「${p.name}」（文件都还在）';
      case 'add':
        final (songs, miss) = await _resolve(a);
        if (songs.isEmpty) return '没有要加的歌${_missText(miss)}';
        if (_isLiked(name)) {
          var n = 0;
          for (final s in songs) {
            if (!m.isLiked(s.id)) {
              await m.toggleLike(s);
              n++;
            }
          }
          return '加到「我喜欢」$n 首${_missText(miss)}';
        }
        if (name.isEmpty) return '要说加到哪个歌单（name）';
        final p = _find(name);
        if (p == null) {
          await m.createPlaylist(name, songs: songs);
          return '没有「$name」，新建了一个，放进 ${songs.length} 首${_missText(miss)}';
        }
        final n = await m.addTo(p.id, songs);
        return '加到「${p.name}」$n 首（已经有的跳过了）：${songs.map((s) => s.title).take(10).join('、')}${_missText(miss)}';
      case 'remove':
        final liked = _isLiked(name);
        final p = liked ? null : _find(name);
        if (!liked && p == null) return '没有叫「$name」的歌单';
        final shown = liked ? m.liked : p!.sorted(plays);
        final ids = <String>{};
        for (final i in (a['indexes'] as List?) ?? const []) {
          final x = toInt(i);
          if (x >= 1 && x <= shown.length) ids.add(shown[x - 1].id);
        }
        final miss = <String>[];
        for (final q in (a['songs'] as List?) ?? const []) {
          final s = matchSong(shown, '$q');
          if (s == null) {
            miss.add('$q');
          } else {
            ids.add(s.id);
          }
        }
        if (ids.isEmpty) return '没对上要删的歌${_missText(miss)}';
        final gone = shown
            .where((s) => ids.contains(s.id))
            .map((s) => s.title)
            .toList();
        if (liked) {
          for (final s in shown.where((s) => ids.contains(s.id))) {
            await m.toggleLike(s);
          }
          return '从「我喜欢」拿掉了 ${gone.length} 首：${gone.join('、')}${_missText(miss)}';
        }
        p!.songs.removeWhere((s) => ids.contains(s.id));
        await m.savePlaylist(p);
        return '从「${p.name}」拿掉了 ${gone.length} 首：${gone.join('、')}（文件还在）${_missText(miss)}';
      case 'move':
        final p = _find(name);
        if (p == null) return '没有叫「$name」的歌单';
        final shown = p.sorted(plays);
        final from = toInt(a['from']), to = toInt(a['to']);
        if (from < 1 || from > shown.length || to < 1 || to > shown.length) {
          return 'from / to 要在 1～${shown.length} 之间';
        }
        // 原来按别的方式排的，先把现在看到的顺序存成「自己排的」再挪
        final l = [...shown];
        final s = l.removeAt(from - 1);
        l.insert(to - 1, s);
        p.songs
          ..clear()
          ..addAll(l);
        p.sort = SongSort.custom;
        await m.savePlaylist(p);
        return '把《${s.title}》挪到了第 $to 首（排序换成「自己排的顺序」）';
      case 'sort':
        final p = _find(name);
        if (p == null) return '没有叫「$name」的歌单';
        final so = SongSort.values
            .where((x) => x.name == '${a['sort']}')
            .firstOrNull;
        if (so == null) return 'sort 要 custom / added / title / artist / plays';
        p.sort = so;
        await m.savePlaylist(p);
        return '「${p.name}」改成${so.label}';
    }
    return 'action 不对';
  }

  static Future<String> _auto(
    Map<String, dynamic> a,
    void Function(String)? status,
    CancelToken? cancel,
  ) async {
    final want = '${a['want'] ?? ''}'.trim();
    if (want.isEmpty) return '要说想要什么样的歌单（want）';
    final n = (a['n'] == null ? 20 : toInt(a['n'])).clamp(5, 50);
    status?.call('挑歌…');
    final (pn, songs, why) = await Music.I.aiPick(
      _pool(),
      want,
      n: n,
      cancel: cancel,
    );
    var name = '${a['name'] ?? ''}'.trim();
    if (name.isEmpty) name = pn;
    if (Music.I.playlists.any((p) => p.name == name)) {
      name = '$name ${DateTime.now().month}-${DateTime.now().day}';
    }
    await Music.I.createPlaylist(name, songs: songs, desc: why);
    if (a['play'] == true) await Music.I.play(songs);
    return '建好了歌单「$name」，${songs.length} 首：$why\n${songs.take(20).map((s) => s.title).join('、')}'
        '${a['play'] == true ? '\n已经开始放了' : ''}';
  }

  // ---------------- 播放器 ----------------

  static String _state() {
    final hub = AudioHub.I;
    if (!hub.active) return '现在没有在放歌';
    final p = hub.player;
    final cur = hub.current;
    final i = p.currentIndex ?? 0;
    final mode = switch (p.loopMode) {
      LoopMode.one => '单曲循环',
      LoopMode.all => p.shuffleModeEnabled ? '随机播放' : '列表循环',
      LoopMode.off => '顺序播放',
    };
    return '${p.playing ? '正在放' : '暂停着'}：${cur?.title ?? '?'}${(cur?.artist ?? '').isEmpty ? '' : ' — ${cur!.artist}'}\n'
        '进度 ${clock(p.position)} / ${clock(p.duration ?? Duration.zero)}，队列第 ${i + 1} / ${hub.queue.length} 首，$mode，'
        '音量 ${(p.volume * 100).round()}，倍速 ${p.speed}'
        '${SleepTimer.I.active ? '，定时关闭：${SleepTimer.I.label}' : ''}';
  }

  static Future<String> _player(String act, Map<String, dynamic> a) async {
    final hub = AudioHub.I;
    if (act == 'status') return _state();
    if (!hub.active) return '现在没有在放歌。要放的话用 music_play（歌单名或心情）';
    final p = hub.player;
    switch (act) {
      case 'play':
        await p.play();
        return '继续放了：${hub.current?.title ?? ''}';
      case 'pause':
        await p.pause();
        return '暂停了';
      case 'next':
        if (p.hasNext) {
          await p.seekToNext();
        } else if (hub.queue.length > 1) {
          await p.seek(Duration.zero, index: 0);
        } else {
          return '队列里只有这一首';
        }
        return '下一首：${hub.current?.title ?? ''}';
      case 'prev':
        if (p.position > const Duration(seconds: 3) || !p.hasPrevious) {
          await p.seek(Duration.zero);
          return '回到这首开头了';
        }
        await p.seekToPrevious();
        return '上一首：${hub.current?.title ?? ''}';
      case 'seek':
        final d = parsePos(a['position']);
        if (d == null) return 'position 要像「1:23」或秒数';
        final dur = p.duration;
        if (dur != null && d > dur) return '这首只有 ${clock(dur)}';
        await p.seek(d);
        return '跳到 ${clock(d)} 了';
      case 'forward':
      case 'back':
        final s = a['seconds'] == null
            ? 15
            : toInt(a['seconds']).clamp(1, 3600);
        var to = p.position + Duration(seconds: act == 'back' ? -s : s);
        if (to < Duration.zero) to = Duration.zero;
        final dur = p.duration;
        if (dur != null && to > dur) to = dur;
        await p.seek(to);
        return '${act == 'back' ? '退' : '进'}了 $s 秒，现在 ${clock(to)}';
      case 'jump':
        final i = toInt(a['index']);
        if (i < 1 || i > hub.queue.length)
          return 'index 要在 1～${hub.queue.length} 之间';
        await p.seek(Duration.zero, index: i - 1);
        if (!p.playing) await p.play();
        return '换到第 $i 首：${hub.queue[i - 1].title}';
      case 'queue':
        final cur = p.currentIndex ?? -1;
        final q = hub.queue;
        return '队列 ${q.length} 首：\n${[for (var i = 0; i < q.length && i < 80; i++) '${i == cur ? '▶ ' : ''}${i + 1}. ${q[i].title}'].join('\n')}';
      case 'mode':
        final m = PlayMode.values
            .where((x) => x.name == '${a['mode']}')
            .firstOrNull;
        if (m == null) return 'mode 要 order / loopAll / loopOne / shuffle';
        await Music.I.applyMode(m);
        return '换成${m.label}了';
      case 'volume':
        final v = a['value'];
        if (v is! num) return 'value 要 0～100';
        await p.setVolume((v / 100).clamp(0.0, 1.0).toDouble());
        return '音量调到 ${v.clamp(0, 100).round()}（这是 App 里的音量，手机音量键另算）';
      case 'speed':
        final v = a['value'];
        if (v is! num) return 'value 要 0.5～2';
        final sp = v.clamp(0.5, 2.0).toDouble();
        await p.setSpeed(sp);
        return '倍速 $sp';
      case 'stop':
        await hub.stop();
        return '停下了';
    }
    return 'action 不对';
  }

  static Future<String> _sleep(String act, Map<String, dynamic> a) async {
    final t = SleepTimer.I;
    switch (act) {
      case 'status':
        return t.active ? '定时关闭：${t.label}' : '没开定时关闭';
      case 'set':
        final m = toInt(a['minutes']);
        if (m < 1 || m > 300) return 'minutes 要 1～300';
        t.startTimer(
          Duration(minutes: m),
          fade: Duration(seconds: Bedtime.fadeSec),
        );
        return '$m 分钟后停${Bedtime.fadeSec > 0 ? '，最后 ${Bedtime.fadeSec} 秒慢慢变小声' : ''}';
      case 'end_of_song':
        t.startEndOfItem();
        return '放完这首就停';
      case 'off':
        t.cancel();
        return '定时关闭取消了';
    }
    return 'action 不对';
  }

  static Future<String> _lyrics(String act, Map<String, dynamic> a) async {
    final cur = AudioHub.I.current;
    if (cur == null) return '现在没有在放歌，歌词是给正在放的这首加的';
    switch (act) {
      case 'status':
        final (lines, from) = await Lyrics.load(cur);
        return lines.isEmpty
            ? '《${cur.title}》没有歌词。可以 from_file 用手机里的 .lrc，或者 from_video 用某个视频的字幕'
            : '《${cur.title}》有歌词，${lines.length} 句，来自$from';
      case 'from_file':
        final path = '${a['path'] ?? ''}'.trim();
        if (path.isEmpty)
          return '要给文件完整路径（path）；不知道路径就用 open_page 打开正在听，让用户点「导入歌词」';
        final ext = path.split('.').last.toLowerCase();
        if (!{'lrc', 'srt', 'txt'}.contains(ext)) return '只认 .lrc / .srt 文件';
        final f = File(path);
        if (!await f.exists()) return '找不到这个文件';
        if (await f.length() > 2 * 1024 * 1024) return '文件太大，不像歌词';
        try {
          final n = await Lyrics.import(cur, await f.readAsBytes(), path);
          return '给《${cur.title}》导入了歌词，$n 句';
        } on FormatException catch (e) {
          return e.message;
        }
      case 'from_video':
        final bv = '${a['bvid'] ?? ''}'.trim();
        if (!bv.startsWith('BV')) return '要给 BV 号';
        final v = await BiliApi.I.videoInfo(bvid: bv);
        final pages = await BiliApi.I.videoPages(v.aid);
        if (pages.isEmpty) return '没拿到分P信息';
        final tracks = await BiliApi.I.subtitles(bv, pages.first.$1);
        if (tracks.isEmpty) return '这个视频没有字幕，当不了歌词';
        final subs = await BiliApi.I.subtitleBody(tracks.first.url);
        if (subs.isEmpty) return '字幕是空的';
        final lrc = toLrc(lyricsFromSubs(subs));
        final n = await Lyrics.import(cur, utf8.encode(lrc), '$bv.lrc');
        return '用《${v.title}》的字幕给《${cur.title}》做了歌词，$n 句。时间轴是那个视频的，要是对不上可以 forget 去掉';
      case 'forget':
        if (!Lyrics.imported(cur)) return '这首没有导入过歌词';
        await Lyrics.forget(cur);
        return '去掉了导入的歌词';
    }
    return 'action 不对';
  }

  // ---------------- 学习 ----------------

  static Future<String> _study(String act, Map<String, dynamic> a) async {
    final now = DateTime.now();
    switch (act) {
      case 'status':
        final e = Gaokao.next(now: now);
        final bl = Gaokao.blocks;
        final done = Gaokao.doneOn(now);
        final f = StudyFocus.I;
        final w = WordBook.I;
        return [
          if (e != null) '${e.name}还有 ${Gaokao.daysLeft(e, now: now)} 天',
          '今天打卡：${bl.map((b) => '${done.contains(b.id) ? '✓' : '○'}${b.label}').join('、')}',
          '连续全部打卡 ${Gaokao.streak(now: now)} 天',
          f.on
              ? '专注中：已经 ${f.elapsed.inMinutes} 分钟${f.left == null ? '（不限时）' : '，还剩 ${f.left!.inMinutes} 分钟'}'
              : '没在专注',
          '单词卡：学过 ${w.learned} 个，掌握 ${w.mastered} 个，今天新词 ${w.todayNew().length} 个，待复习 ${w.dueReview().length} 个',
        ].join('\n');
      case 'tick':
        final item = '${a['item'] ?? ''}'.trim();
        final bl = Gaokao.blocks;
        final b =
            bl.where((x) => x.name == item).firstOrNull ??
            bl
                .where(
                  (x) =>
                      item.isNotEmpty &&
                      (x.name.contains(item) || item.contains(x.name)),
                )
                .firstOrNull;
        if (b == null)
          return '没有叫「$item」的打卡项。有：${bl.map((x) => x.name).join('、')}';
        final on = a['done'] != false;
        await Gaokao.tick(b.id, on, now: now);
        return on ? '勾上了「${b.name}」' : '取消了「${b.name}」';
      case 'focus_start':
        final f = StudyFocus.I;
        if (f.on) return '已经在专注了（${f.elapsed.inMinutes} 分钟）';
        final m = toInt(a['minutes']).clamp(0, 600);
        await f.start(minutes: m);
        return '开始专注${m > 0 ? ' $m 分钟' : '（不限时）'}。主页换成学习页了；要结束请用户自己在 App 里点（防手滑，AI 不替你结束）';
      case 'lessons':
        final l = Lessons.all();
        if (l.isEmpty) return '还没有网课记录';
        return l
            .take(30)
            .map((r) {
              final d = DateTime.fromMillisecondsSinceEpoch(r.at);
              return '${d.month}-${d.day} | ${r.title}${r.up.isEmpty ? '' : ' | ${r.up}'}${r.total > 0 ? ' | 小测 ${r.right}/${r.total}' : ''} | ${r.bvid}';
            })
            .join('\n');
      case 'plan':
        final p = StudyPlan.current(now: now);
        final e = StudyPlan.latest;
        final head = [
          if (e != null)
            '最近一次${e.name}：${e.scores.entries.map((x) => '${x.key} ${x.value}/${e.fullOf(x.key)}').join('、')}',
          if (StudyPlan.weak.isNotEmpty) '自己勾的弱项：${StudyPlan.weak.join('、')}',
          '每周 ${StudyPlan.weekMin} 分钟',
        ];
        if (p == null) {
          return [
            ...head,
            '这周还没排计划（可以用 open_page study_plan 打开让用户排）',
          ].join('\n');
        }
        final (d, t) = StudyPlan.progress(p);
        return [
          ...head,
          '这周看完 $d / $t 节；${StudyPlan.bySubject(p).entries.map((x) => '${x.key} ${x.value.$1}/${x.value.$2}').join('、')}',
          for (final v in p.items)
            '${StudyPlan.isDone(p, v) ? '✓' : '○'} ${v.subject} | ${v.title} | ${v.bvid}',
          if (p.gaps.isNotEmpty) '收藏里没找到网课的科目：${p.gaps.join('、')}',
        ].join('\n');
      case 'review':
        final l = WrongBook.due(now: now);
        if (l.isEmpty) return '今天没有该复习的错题（错题本一共 ${WrongBook.all().length} 道）';
        return [
          '今天该复习 ${l.length} 道（让用户在错题本里自己做，别直接给答案）：',
          for (final w in l.take(20)) '- ${w.q.q}（${w.title}，错过 ${w.wrong} 次）',
        ].join('\n');
      case 'notebooks':
        final l = Notebooks.all();
        if (l.isEmpty) return '还没有学习笔记本（可以用 make_notebook 建）';
        return l
            .map(
              (n) => '${n.name}：${n.srcs.length} 个视频，学完 ${n.learned.length} 个',
            )
            .join('\n');
    }
    return 'action 不对';
  }

  static Future<String> _words(String act, Map<String, dynamic> a) async {
    final w = WordBook.I;
    switch (act) {
      case 'status':
        return '每天 ${w.daily} 个新词；学过 ${w.learned} 个，掌握 ${w.mastered} 个；今天新词 ${w.todayNew().length} 个，待复习 ${w.dueReview().length} 个，错词本 ${w.prog.values.where((p) => p.wrong).length} 个';
      case 'today':
        final l = w.todayNew();
        return l.isEmpty ? '今天没有新词了' : l.map((c) => '${c.w}：${c.m}').join('\n');
      case 'wrong':
        final ws = [
          for (final e in w.prog.entries)
            if (e.value.wrong) ?w.find(e.key),
        ];
        return ws.isEmpty
            ? '错词本是空的'
            : ws.map((c) => '${c.w}：${c.m}').join('\n');
      case 'add':
        final cards = <WordCard>[];
        final bad = <String>[];
        for (final x in (a['items'] as List?) ?? const []) {
          final parts = '$x'.split(RegExp(r'[|｜]'));
          final word = parts.first.trim();
          final mean = parts.length > 1
              ? parts.sublist(1).join('|').trim()
              : '';
          if (word.isEmpty ||
              mean.isEmpty ||
              !RegExp(r"^[A-Za-z][A-Za-z '\-]*$").hasMatch(word)) {
            bad.add('$x');
            continue;
          }
          cards.add(WordCard(word, mean, src: 'ai'));
        }
        if (cards.isEmpty) return '没有能加的词（格式「word|意思」）';
        final n = await w.add(cards);
        return '加了 $n 个新词${cards.length > n ? '（${cards.length - n} 个本来就有）' : ''}${bad.isEmpty ? '' : '；格式不对没加：${bad.join('、')}'}';
      case 'daily':
        final c = toInt(a['count']);
        if (c < 5 || c > 100) return 'count 要 5～100';
        await w.setDaily(c);
        return '每天新词改成 $c 个（明天起生效）';
    }
    return 'action 不对';
  }

  // ---------------- 打开页面 ----------------

  static Future<String> _open(Map<String, dynamic> a) async {
    final f = openPage;
    if (f == null) return '这里打不开页面';
    return f('${a['page'] ?? ''}', a);
  }
}
