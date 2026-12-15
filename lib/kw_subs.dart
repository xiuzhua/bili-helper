// v1.3：关键词订阅。定时搜一下关键词，有新发布的视频就记进「新发现」并弹通知，
// 你挑了再下（关键词结果比较杂，不自动下载）。和 UP 订阅一起查，频率也一样。
import 'dart:convert';

import 'api.dart';
import 'store.dart';

class KwSub {
  final String kw;
  final int since; // 秒，只要这之后发布的
  final List<String> seen; // 已经记过的 BV（留最近 200 个）
  final bool on;
  const KwSub(this.kw, this.since, {this.seen = const [], this.on = true});

  Map<String, dynamic> toJson() => {
    'kw': kw,
    'since': since,
    'seen': seen,
    'on': on,
  };
  static KwSub fromJson(Map m) => KwSub(
    '${m['kw'] ?? ''}',
    (m['since'] as num?)?.toInt() ?? 0,
    seen: [for (final s in (m['seen'] as List?) ?? const []) '$s'],
    on: m['on'] != false,
  );
  KwSub copyWith({List<String>? seen, bool? on}) =>
      KwSub(kw, since, seen: seen ?? this.seen, on: on ?? this.on);
}

/// 新发现里的一条
class KwHit {
  final String kw;
  final VideoItem v;
  const KwHit(this.kw, this.v);
  Map<String, dynamic> toJson() => {'kw': kw, 'v': v.toJson()};
  static KwHit fromJson(Map m) => KwHit(
    '${m['kw']}',
    VideoItem.fromJson(Map<String, dynamic>.from(m['v'] as Map)),
  );
}

/// 这批搜索结果里哪些算「新的」：发布时间在订阅之后、没记过、没点过不感兴趣
List<VideoItem> kwFresh(List<VideoItem> got, KwSub s, Set<String> hidden) => [
  for (final v in got)
    if (v.pubTs > s.since &&
        !s.seen.contains(v.bvid) &&
        !hidden.contains(v.bvid))
      v,
];

class KwSubs {
  KwSubs._();

  static List<KwSub> get all {
    try {
      return [
        for (final m
            in (jsonDecode(Store.I.str('kwSubs', '[]')) as List)
                .whereType<Map>())
          KwSub.fromJson(m),
      ];
    } catch (_) {
      return [];
    }
  }

  static Future<void> save(List<KwSub> l) =>
      Store.I.setStr('kwSubs', jsonEncode([for (final s in l) s.toJson()]));

  static Future<void> add(String kw) {
    final k = kw.trim();
    if (k.isEmpty || all.any((s) => s.kw == k)) return Future.value();
    return save([
      ...all,
      KwSub(k, DateTime.now().millisecondsSinceEpoch ~/ 1000),
    ]);
  }

  static List<KwHit> get found {
    try {
      return [
        for (final m
            in (jsonDecode(Store.I.str('kwFound', '[]')) as List)
                .whereType<Map>())
          KwHit.fromJson(m),
      ];
    } catch (_) {
      return [];
    }
  }

  static Future<void> setFound(List<KwHit> l) => Store.I.setStr(
    'kwFound',
    jsonEncode([for (final h in l.take(200)) h.toJson()]),
  );

  /// 查一轮，返回新发现几个；被风控时抛出 ApiError 让调用方处理
  static Future<int> check({Future<void> Function()? gap}) async {
    final subs = all;
    if (subs.every((s) => !s.on)) return 0;
    final hidden = Store.I.notInterested;
    var hits = <KwHit>[];
    final next = <KwSub>[];
    for (final s in subs) {
      if (!s.on) {
        next.add(s);
        continue;
      }
      final got = await BiliApi.I.search(s.kw, 1, order: 'pubdate');
      final fresh = kwFresh(got, s, hidden);
      hits = [...hits, for (final v in fresh) KwHit(s.kw, v)];
      final seen = [...s.seen, ...fresh.map((v) => v.bvid)];
      next.add(
        s.copyWith(
          seen: seen.length > 200 ? seen.sublist(seen.length - 200) : seen,
        ),
      );
      await gap?.call();
    }
    await save(next);
    if (hits.isNotEmpty) await setFound([...hits, ...found]);
    return hits.length;
  }
}
