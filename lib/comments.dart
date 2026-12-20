// v1.3：读整个评论区（翻页 + 楼中楼），给 AI 总结 / 回答，也给「评论区」页面用。
// 回复只能一条一条发，每条都要你按「发送」；不做自动回复、批量回复。
import 'dart:convert';
import 'dart:math';

import 'api.dart';

/// v1.5：评论里的一张图
class CmtPic {
  final String url;
  final int w, h;
  const CmtPic(this.url, this.w, this.h);
  bool get isGif => url.toLowerCase().split('?').first.endsWith('.gif');
}

class Cmt {
  final int rpid, root, parent, mid, like, rcount, ts;
  final String uname, text;
  final List<Cmt> subs;
  final bool top;

  /// v1.5：头像、评论里的图（抓取评论导出时用）
  final String face;
  final List<CmtPic> pics;
  Cmt({
    required this.rpid,
    required this.root,
    required this.parent,
    required this.mid,
    required this.uname,
    required this.text,
    this.like = 0,
    this.rcount = 0,
    this.ts = 0,
    List<Cmt>? subs,
    this.top = false,
    this.face = '',
    this.pics = const [],
  }) : subs = subs ?? [];

  factory Cmt.parse(Map e, {bool top = false}) => Cmt(
    rpid: toInt(e['rpid']),
    root: toInt(e['root']),
    parent: toInt(e['parent']),
    mid: toInt(e['mid'] ?? (e['member'] as Map?)?['mid']),
    uname: '${(e['member'] as Map?)?['uname'] ?? ''}',
    text: '${(e['content'] as Map?)?['message'] ?? ''}',
    like: toInt(e['like']),
    rcount: toInt(e['rcount']),
    ts: toInt(e['ctime']),
    top: top,
    face: '${(e['member'] as Map?)?['avatar'] ?? ''}',
    pics: [
      for (final p
          in ((e['content'] as Map?)?['pictures'] as List?) ?? const [])
        if (p is Map && '${p['img_src'] ?? ''}'.startsWith('http'))
          CmtPic(
            '${p['img_src']}'.replaceFirst('http://', 'https://'),
            toInt(p['img_width']),
            toInt(p['img_height']),
          ),
    ],
    subs: [
      for (final s in (e['replies'] as List?) ?? const [])
        if (s is Map) Cmt.parse(s),
    ],
  );
}

/// 一页主楼：(评论, 下一页 offset, 是否到底, 总数)
(List<Cmt>, String, bool, int) parseCmtPage(Map data) {
  final list = <Cmt>[
    for (final e in (data['top_replies'] as List?) ?? const [])
      if (e is Map) Cmt.parse(e, top: true),
    for (final e in (data['replies'] as List?) ?? const [])
      if (e is Map) Cmt.parse(e),
  ];
  final cur = (data['cursor'] as Map?) ?? const {};
  final next = '${(cur['pagination_reply'] as Map?)?['next_offset'] ?? ''}';
  return (
    list,
    next,
    cur['is_end'] == true || next.isEmpty,
    toInt(cur['all_count']),
  );
}

/// v1.4：一页评论里点赞最多的 [n] 条（置顶的也算，按赞数排），给 AI 看视频时一起参考
List<Cmt> topLiked(List<Cmt> l, [int n = 5]) {
  final seen = <int>{};
  final u = [
    for (final c in l)
      if (seen.add(c.rpid)) c,
  ]..sort((a, b) => b.like.compareTo(a.like));
  return u.take(n).toList();
}

/// 热评的简短文字：「1. 名字（👍123）：内容」，每条最多 200 字
String topCmtsText(List<Cmt> l) => [
  for (final (i, c) in l.indexed)
    '${i + 1}. ${c.uname}（${c.like} 赞）：'
        '${c.text.length > 200 ? '${c.text.substring(0, 200)}…' : c.text}',
].join('\n');

/// 给 AI 看的文字：#rpid 名字（赞）：内容，楼中楼缩进
String cmtsForAi(List<Cmt> l, {int maxChars = 30000}) {
  final b = StringBuffer();
  for (final c in l) {
    b.writeln(
      '${c.top ? '[置顶] ' : ''}#${c.rpid} ${c.uname}（赞${c.like}${c.rcount > 0 ? '，${c.rcount}条回复' : ''}）：${c.text}',
    );
    for (final s in c.subs) {
      b.writeln('  ↳ #${s.rpid} ${s.uname}（赞${s.like}）：${s.text}');
    }
    if (b.length > maxChars) {
      b.writeln('…（太长，后面的省略了）');
      break;
    }
  }
  return b.toString();
}

class Comments {
  Comments._();
  static final _rand = Random();
  static Future<void> _gap() =>
      Future.delayed(Duration(milliseconds: 400 + _rand.nextInt(500)));

  /// 读评论区：最多 [maxTop] 条主楼；每条楼中楼多于预览的，最多再翻 [subPages] 页。
  /// 每页之间停 0.4～0.9 秒，别太快被风控。
  static Future<(List<Cmt>, int)> fetch(
    int aid, {
    int maxTop = 200,
    int subPages = 2,
    bool hot = true,
    bool Function()? cancelled,
    void Function(int)? onProgress,
  }) async {
    final api = BiliApi.I;
    final out = <Cmt>[];
    var offset = '', total = 0;
    while (out.length < maxTop && cancelled?.call() != true) {
      final d = await api.replyMainRaw(aid, offset, mode: hot ? 3 : 2);
      final (l, next, end, all) = parseCmtPage(d);
      if (total == 0) total = all;
      for (final c in l) {
        if (!out.any((o) => o.rpid == c.rpid)) out.add(c);
      }
      onProgress?.call(out.length);
      if (end || l.isEmpty || next == offset) break;
      offset = next;
      await _gap();
    }
    // 楼中楼：预览一般只有 3 条，回复多的再翻
    for (final c in out.take(maxTop)) {
      if (cancelled?.call() == true) break;
      if (c.rcount <= c.subs.length) continue;
      final got = <Cmt>[];
      for (var pn = 1; pn <= subPages; pn++) {
        await _gap();
        final d = await api.replySubRaw(aid, c.rpid, pn);
        final l = [
          for (final e in (d['replies'] as List?) ?? const [])
            if (e is Map) Cmt.parse(e),
        ];
        got.addAll(l);
        if (l.length < 20) break;
      }
      if (got.isNotEmpty) {
        c.subs
          ..clear()
          ..addAll(got);
      }
    }
    return (out.take(maxTop).toList(), total);
  }

  /// 简单的 JSON 用于缓存 / 调试
  static String dump(List<Cmt> l) => jsonEncode([
    for (final c in l)
      {'rpid': c.rpid, 'u': c.uname, 't': c.text, 'sub': c.subs.length},
  ]);
}
