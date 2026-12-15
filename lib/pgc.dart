// v1.3.0：番剧 / 影视（B站 叫 PGC）下载。
//
// 只下你这个账号本来就能看的集：
//  - 免费集：谁都能下
//  - 会员集：你自己登录的是大会员才能下（用的是你自己的登录，和网页上看是同一套取流）
//  - 要单独付费的、有版权加密（DRM）的、地区限制的、只给试看片段的：一律不下，标出原因跳过
// 不绕过会员、付费、地区限制或 DRM。
//
// 接口参考 SocialSisterYi/bilibili-API-collect 的 bangumi 文档，以及 PiliPlus / BBDown 的做法（只看思路，代码是自己写的）。
import 'api.dart';

/// 一部番 / 剧
class PgcSeason {
  final int seasonId;
  final String title;
  final String cover;
  final String typeName; // 番剧 / 国创 / 电影 / 纪录片 …
  final int total;
  final String progress; // 「看到第 3 话」之类
  final String newest; // 「更新至第 12 话」
  const PgcSeason({
    required this.seasonId,
    required this.title,
    this.cover = '',
    this.typeName = '',
    this.total = 0,
    this.progress = '',
    this.newest = '',
  });
}

/// 能不能下
enum PgcAccess {
  free('免费'),
  vip('大会员'),
  pay('付费'),
  other('受限');

  const PgcAccess(this.label);
  final String label;
}

/// 一集
class PgcEp {
  final int epId;
  final int aid;
  final String bvid;
  final int cid;
  final int index; // 第几集（正片从 1 开始；花絮 / PV 为 0）
  final String title; // 「1」「SP」
  final String longTitle;
  final String badge; // 「会员」「限免」「付费」
  final PgcAccess access;
  final int durSec;
  final String cover;
  final String section; // 空 = 正片；否则是「PV」「花絮」这类分区名
  const PgcEp({
    required this.epId,
    required this.aid,
    required this.cid,
    this.bvid = '',
    this.index = 0,
    this.title = '',
    this.longTitle = '',
    this.badge = '',
    this.access = PgcAccess.free,
    this.durSec = 0,
    this.cover = '',
    this.section = '',
  });

  /// 列表上显示的名字：「第 3 话 标题」
  String get display {
    final t = title.trim();
    final head = int.tryParse(t) != null ? '第 $t 话' : t;
    final lt = longTitle.trim();
    if (head.isEmpty) return lt;
    return lt.isEmpty ? head : '$head $lt';
  }
}

/// 某集现在能不能下，不能的话为什么（vip = 你登录的账号是不是大会员）
String? pgcBlockReason(PgcEp e, {required bool vip, required bool loggedIn}) {
  switch (e.access) {
    case PgcAccess.free:
      return null;
    case PgcAccess.vip:
      if (!loggedIn) return '会员集，要先登录';
      return vip ? null : '会员集，你的账号不是大会员';
    case PgcAccess.pay:
      return '要单独付费的集，不下载';
    case PgcAccess.other:
      return '这一集你的账号看不了';
  }
}

/// 分类：status 2 = 免费，13 = 大会员，12 / 14 等 = 付费；badge 也看一下（「会员」「付费」「限免」）
PgcAccess pgcAccessOf(int status, String badge) {
  final b = badge.trim();
  if (b.contains('限免') || b.contains('免费')) return PgcAccess.free;
  if (b.contains('付费') || b.contains('用券') || b.contains('点播'))
    return PgcAccess.pay;
  if (b.contains('会员') || status == 13) return PgcAccess.vip;
  if (status == 2 || status == 0) return PgcAccess.free;
  if (status == 12 || status == 14) return PgcAccess.pay;
  return PgcAccess.other;
}

/// /pgc/view/web/season 的 result → (这部番, 全部集数)。正片在前，PV / 花絮跟在后面
(PgcSeason, List<PgcEp>) parsePgcSeason(Map result) {
  PgcEp epOf(Map e, String section) {
    final badge = '${(e['badge_info'] as Map?)?['text'] ?? e['badge'] ?? ''}';
    final dur = toInt(e['duration']);
    return PgcEp(
      epId: toInt(e['ep_id'] ?? e['id']),
      aid: toInt(e['aid']),
      bvid: '${e['bvid'] ?? ''}',
      cid: toInt(e['cid']),
      title: '${e['title'] ?? ''}',
      longTitle: '${e['long_title'] ?? ''}',
      badge: badge,
      access: pgcAccessOf(toInt(e['status']), badge),
      // 接口给的是毫秒（老接口偶尔是秒）
      durSec: dur > 100000 ? dur ~/ 1000 : dur,
      cover: '${e['cover'] ?? ''}',
      section: section,
    );
  }

  final main = <PgcEp>[];
  var i = 0;
  for (final e
      in ((result['episodes'] as List?) ?? const []).whereType<Map>()) {
    i++;
    final ep = epOf(e, '');
    main.add(
      PgcEp(
        epId: ep.epId,
        aid: ep.aid,
        bvid: ep.bvid,
        cid: ep.cid,
        index: i,
        title: ep.title,
        longTitle: ep.longTitle,
        badge: ep.badge,
        access: ep.access,
        durSec: ep.durSec,
        cover: ep.cover,
      ),
    );
  }
  final extra = <PgcEp>[];
  for (final s in ((result['section'] as List?) ?? const []).whereType<Map>()) {
    final name = '${s['title'] ?? '其它'}';
    for (final e in ((s['episodes'] as List?) ?? const []).whereType<Map>()) {
      extra.add(epOf(e, name.isEmpty ? '其它' : name));
    }
  }
  final newEp = (result['new_ep'] as Map?) ?? const {};
  final season = PgcSeason(
    seasonId: toInt(result['season_id']),
    title: '${result['season_title'] ?? result['title'] ?? ''}',
    cover: '${result['cover'] ?? ''}',
    typeName: '${result['type_name'] ?? ''}',
    total: main.length,
    newest: '${newEp['desc'] ?? ''}',
  );
  return (
    season,
    [...main, ...extra].where((e) => e.epId > 0 && e.cid > 0).toList(),
  );
}

/// 追番 / 追剧列表的一项
PgcSeason parseFollowItem(Map e) => PgcSeason(
  seasonId: toInt(e['season_id']),
  title: '${e['title'] ?? ''}',
  cover: '${e['cover'] ?? ''}',
  typeName: '${e['season_type_name'] ?? ''}',
  total: toInt(e['total_count']),
  progress: '${e['progress'] ?? ''}',
  newest: '${(e['new_ep'] as Map?)?['index_show'] ?? ''}',
);

/// 取流结果检查：DRM、试看片段、没地址 → 说清楚原因，不下载。null = 可以下
String? pgcPlayBlock(Map result) {
  if (result['is_drm'] == true || toInt(result['is_drm']) == 1) {
    return '这一集有版权加密（DRM），不能下载';
  }
  final dash = result['dash'];
  if (dash is Map) {
    for (final v in ((dash['video'] as List?) ?? const []).whereType<Map>()) {
      final drm = '${v['drm_type'] ?? v['drm_tech_type'] ?? ''}';
      if (drm.isNotEmpty && drm != '0') return '这一集有版权加密（DRM），不能下载';
    }
  }
  if (result['is_preview'] == true || toInt(result['is_preview']) == 1) {
    return '你的账号只能看这一集的试看片段，不下载';
  }
  final hasDash =
      dash is Map && ((dash['video'] as List?) ?? const []).isNotEmpty;
  final hasDurl = ((result['durl'] as List?) ?? const []).isNotEmpty;
  if (!hasDash && !hasDurl) return '这一集拿不到地址（你的账号可能看不了）';
  return null;
}

/// 取流接口报错时的说明（-10403 一般是要大会员或者地区限制）
String pgcErrorText(int code, String message) => switch (code) {
  -10403 =>
    message.contains('地区')
        ? '这一集有地区限制，你所在的地区看不了，不下载'
        : '这一集要大会员（或单独购买），你的账号看不了，不下载',
  -404 => '这一集不存在或已经下架',
  6002003 => '这一集有地区限制，不下载',
  _ => message.isEmpty ? '取流失败（$code）' : message,
};
