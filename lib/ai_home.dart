// v1.3：AI 首页的问候语和「试试这样问」卡片。
//  - 问候语：按时段 + 随机换着说，不带用户名
//  - 卡片：从你的首页推荐里挑真实视频和 UP 主，拼出不同类型的问法；拿不到推荐时用通用问法
import 'dart:math';

import 'package:flutter/material.dart';

import 'api.dart';

/// 问候语（同一时段里随机挑一句）
String aiGreeting([DateTime? now, Random? rand]) {
  final t = now ?? DateTime.now();
  final r = rand ?? Random();
  final h = t.hour;
  final pool = <String>[
    if (h < 5) ...['夜深了，还在逛 B站 喵？', '这么晚还没睡呀', '夜猫子模式已开启'],
    if (h >= 5 && h < 11) ...['早上好，今天想看点什么', '早安喵，来点新鲜的', '新的一天，从哪个视频开始'],
    if (h >= 11 && h < 14) ...['午饭时间，来点下饭视频', '中午好，歇一会儿吧', '吃饱了吗？'],
    if (h >= 14 && h < 18) ...['下午好，摸会儿鱼', '下午茶配什么视频', '有点困？来点提神的'],
    if (h >= 18) ...['晚上好，今天辛苦了', '晚上想放松一下吗', '夜晚是追番的时间'],
    // 不分时段的
    '有什么交给我喵', '想下载、总结还是找 UP？', '今天也一起逛 B站 吧',
    if (t.weekday >= DateTime.saturday) '周末愉快，慢慢看',
  ];
  return pool[r.nextInt(pool.length)];
}

enum IdeaKind { summarize, download, audio, upRecent, similar, upCovers, ask }

class AiIdea {
  final IdeaKind kind;
  final String label; // 卡片上的小标题
  final String prompt; // 点了填进输入框的话
  final VideoItem? video;
  const AiIdea(this.kind, this.label, this.prompt, [this.video]);

  IconData get icon => switch (kind) {
    IdeaKind.summarize => Icons.summarize_outlined,
    IdeaKind.download => Icons.download_rounded,
    IdeaKind.audio => Icons.music_note_rounded,
    IdeaKind.upRecent => Icons.person_search_outlined,
    IdeaKind.similar => Icons.travel_explore_rounded,
    IdeaKind.upCovers => Icons.image_outlined,
    IdeaKind.ask => Icons.auto_awesome_outlined,
  };
}

String _short(String t, [int n = 18]) =>
    t.length > n ? '${t.substring(0, n)}…' : t;

/// 通用问法（没登录 / 推荐拿不到时用）
const genericIdeas = <AiIdea>[
  AiIdea(IdeaKind.ask, '你能做什么', '你能帮我做哪些事？按类别列一下'),
  AiIdea(IdeaKind.upRecent, '找 UP', '帮我找几个讲科普的 UP 主，说说各自的风格'),
  AiIdea(IdeaKind.summarize, '读字幕总结', '我发一个 BV 号，你读字幕帮我总结要点'),
  AiIdea(IdeaKind.download, '批量下载', '把某个 UP 最新 5 个视频下载成 1080P，带字幕'),
  AiIdea(IdeaKind.audio, '只要音频', '把一个视频转成 MP3，我想通勤路上听'),
];

/// 从推荐视频里拼 5 种不同的问法；视频和 UP 尽量不重复
List<AiIdea> ideasFrom(List<VideoItem> vids, [Random? rand]) {
  final r = rand ?? Random();
  final pool = [...vids.where((v) => v.bvid.isNotEmpty && v.title.isNotEmpty)]
    ..shuffle(r);
  if (pool.length < 3) return genericIdeas;
  final usedUp = <int>{};
  VideoItem? next({bool newUp = false}) {
    for (final v in pool) {
      if (newUp && (v.upMid == 0 || usedUp.contains(v.upMid))) continue;
      pool.remove(v);
      usedUp.add(v.upMid);
      return v;
    }
    return pool.isEmpty ? null : pool.removeAt(0);
  }

  final out = <AiIdea>[];
  final a = next();
  if (a != null) {
    out.add(
      AiIdea(
        IdeaKind.summarize,
        '读字幕总结',
        '总结一下「${_short(a.title, 30)}」（${a.bvid}）讲了什么，列出要点',
        a,
      ),
    );
  }
  final b = next(newUp: true);
  if (b != null && b.upName.isNotEmpty) {
    out.add(
      AiIdea(
        IdeaKind.upRecent,
        '看看这个 UP',
        '「${b.upName}」（mid ${b.upMid}）最近都发了什么？挑 3 个最值得看的说说理由',
        b,
      ),
    );
  }
  final c = next();
  if (c != null) {
    out.add(
      AiIdea(
        IdeaKind.download,
        '下载',
        '把 ${c.bvid}「${_short(c.title)}」下载成 1080P，字幕和封面也要',
        c,
      ),
    );
  }
  final d = next();
  if (d != null) {
    out.add(
      AiIdea(
        IdeaKind.similar,
        '找相似',
        '找几个跟「${_short(d.title, 24)}」（${d.bvid}）类似的视频',
        d,
      ),
    );
  }
  final e = next(newUp: true);
  if (e != null) {
    out.add(
      r.nextBool() || e.upName.isEmpty
          ? AiIdea(
              IdeaKind.audio,
              '只要音频',
              '把 ${e.bvid}「${_short(e.title)}」转成 MP3',
              e,
            )
          : AiIdea(
              IdeaKind.upCovers,
              'UP 封面合集',
              '下载「${e.upName}」（mid ${e.upMid}）最新 10 个视频的封面',
              e,
            ),
    );
  }
  for (final g in genericIdeas) {
    if (out.length >= 5) break;
    if (!out.any((o) => o.kind == g.kind)) out.add(g);
  }
  return out.take(5).toList();
}

/// 首页卡片的缓存：一次打开 App 只拉一次，「换一批」再拉
class AiIdeas extends ChangeNotifier {
  AiIdeas._();
  static final I = AiIdeas._();
  List<AiIdea> list = genericIdeas;
  bool loading = false;
  bool fromFeed = false;
  int _fresh = 0;
  bool _tried = false;

  Future<void> ensure() async {
    if (_tried) return;
    await refresh();
  }

  Future<void> refresh() async {
    if (loading) return;
    _tried = true;
    loading = true;
    notifyListeners();
    try {
      final v = await BiliApi.I.recommend(++_fresh, ps: 14);
      final l = ideasFrom(v);
      fromFeed = !identical(l, genericIdeas);
      list = l;
    } catch (_) {
      fromFeed = false;
      list = genericIdeas;
    }
    loading = false;
    notifyListeners();
  }
}
