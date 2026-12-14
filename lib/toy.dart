// v1.5.0：B站 Toy（互动小游戏 / 测试 / 工具）。
// 只读 Toy 广场网页（https://www.bilibili.com/btoy/square）自己调用的公开接口
// api.bilibili.com/x/toy/plaza/*，不用登录、不用签名。
// 接口地址和字段照 GitHub Olivia295/toy-maker（MIT）scripts/fetch_square.py 核对（2026-12-12）。
// 作品本身是 www.bilibili.com/toy/<slug>/ 下的网页，App 里用 WebView 打开。
import 'package:dio/dio.dart';

import 'api.dart';

/// 广场分类（接口里的 category 值 → 中文名）
const toyCategories = <String, String>{
  'GAME': '游戏',
  'INTERACTIVE_PLAY': '互动玩法',
  'TOOL': '工具',
  'TEST': '测试',
  'GUIDE': '攻略',
  'COLLECTION': '合集',
  'OTHER': '其他',
};

/// 一个 Toy 作品
class ToyWork {
  final int id;
  final String title;
  final String category;
  final int plays;

  /// 作品地址，已校验过：一定是 https://www.bilibili.com/toy/<slug>/...
  final String url;
  final String slug;
  final String author;
  final String poster;
  final String dynId;

  /// 更新了几版
  final int versions;

  /// 上线 / 最近更新（秒级时间戳，0 = 不知道）
  final int ctime;
  final int mtime;

  const ToyWork({
    required this.id,
    required this.title,
    required this.category,
    required this.plays,
    required this.url,
    required this.slug,
    this.author = '',
    this.poster = '',
    this.dynId = '',
    this.versions = 0,
    this.ctime = 0,
    this.mtime = 0,
  });

  String get categoryName =>
      toyCategories[category] ?? (category.isEmpty ? '其他' : category);

  /// 发布动态（作者写的简介、评论区）
  String get dynamicUrl =>
      dynId.isEmpty ? '' : 'https://www.bilibili.com/opus/$dynId';

  /// 接口给的一条 → 作品；地址不是 B站 Toy 页的直接丢掉（返回 null），免得 WebView 打开别的网站
  static ToyWork? fromJson(Map j) {
    final u = toyPageUri('${j['url'] ?? ''}');
    if (u == null) return null;
    final user = j['user_info'];
    final dyn = '${j['dyn_id'] ?? ''}';
    return ToyWork(
      id: toInt(j['id']),
      title: '${j['title'] ?? ''}'.trim(),
      category: '${j['category'] ?? ''}',
      plays: toInt(j['play_count']),
      url: u.toString(),
      slug: u.pathSegments[1],
      author: user is Map ? '${user['name'] ?? ''}' : '',
      poster: _https('${j['poster_url'] ?? ''}'),
      dynId: RegExp(r'^\d+$').hasMatch(dyn) ? dyn : '',
      versions: toInt(j['version']),
      ctime: toInt(j['ctime']),
      mtime: toInt(j['mtime']),
    );
  }

  static String _https(String s) {
    if (s.startsWith('//')) return 'https:$s';
    if (s.startsWith('http://')) return s.replaceFirst('http://', 'https://');
    return s.startsWith('https://') ? s : '';
  }
}

/// 只认 https://www.bilibili.com/toy/<slug>/...（或 bilibili.com），其他一律 null
Uri? toyPageUri(String s) {
  var t = s.trim();
  if (t.startsWith('//')) t = 'https:$t';
  if (t.startsWith('http://')) t = t.replaceFirst('http://', 'https://');
  final u = Uri.tryParse(t);
  if (u == null || u.scheme != 'https' || u.hasPort && u.port != 443)
    return null;
  if (u.host != 'www.bilibili.com' && u.host != 'bilibili.com') return null;
  final seg = u.pathSegments;
  if (seg.length < 2 || seg[0] != 'toy') return null;
  if (!RegExp(r'^[A-Za-z0-9_.\-]+$').hasMatch(seg[1]) ||
      seg[1] == '..' ||
      seg[1] == '.') {
    return null;
  }
  // 平台自己的页面（发布、介绍、SDK 文档）不是作品
  if (const {'publish', 'intro'}.contains(seg[1])) return null;
  return u.replace(host: 'www.bilibili.com').removeFragment();
}

/// WebView 里点了链接 / 页面要跳转时怎么办
enum ToyNav {
  /// 留在 WebView 里
  allow,

  /// 交给系统（B站 App 或浏览器）打开，先问一句
  external,

  /// 不管它
  block,
}

/// 只看主框架的跳转（作品本体在沙箱 iframe 里，iframe 自己加载的东西不经过这里）
ToyNav toyNavFor(String url) {
  final u = Uri.tryParse(url);
  if (u == null) return ToyNav.block;
  if (u.scheme == 'about' || u.scheme == 'data' || u.scheme == 'blob')
    return ToyNav.allow;
  // 作品用 toy.navigate 跳视频 / 空间 / 动态 / 其他 Toy 时，App 外会变成这些地址
  if (u.scheme == 'bilibili') return ToyNav.external;
  if (u.scheme != 'https' && u.scheme != 'http') return ToyNav.block;
  final h = u.host;
  final bili =
      h == 'bilibili.com' || h.endsWith('.bilibili.com') || h == 'b23.tv';
  // Toy 页和它的沙箱、扫码登录留在里面
  if (toyPageUri(url) != null) return ToyNav.allow;
  if (h == 'bilibilitoy.com' || h.endsWith('.bilibilitoy.com'))
    return ToyNav.allow;
  if (h == 'passport.bilibili.com') return ToyNav.allow;
  return bili ? ToyNav.external : ToyNav.block;
}

/// 一页结果
class ToyList {
  final List<ToyWork> items;

  /// 分类 / 搜索：一共多少个（拿不到时 -1）
  final int total;

  /// 本周必玩：第几期；今日推荐：哪一天
  final String label;
  const ToyList(this.items, {this.total = -1, this.label = ''});

  static ToyList parse(Map data, {String listKey = 'list'}) {
    final raw = data[listKey] ?? data['items'] ?? data['list'];
    final seen = <String>{};
    final items = <ToyWork>[
      for (final e in (raw is List ? raw : const []).whereType<Map>())
        if (ToyWork.fromJson(e) case final w? when seen.add(w.slug)) w,
    ];
    final ed = data['edition_no'];
    final label = ed != null ? '第 $ed 期' : '${data['show_date'] ?? ''}';
    return ToyList(
      items,
      total: data['total'] == null ? -1 : toInt(data['total']),
      label: label,
    );
  }
}

/// Toy 广场接口（全是 GET，只读）
class ToyApi {
  ToyApi._();
  static final ToyApi I = ToyApi._();

  static const base = 'https://api.bilibili.com/x/toy/plaza';
  static const square = 'https://www.bilibili.com/btoy/square';

  /// 每页个数（接口最多 50）
  static const pageSize = 20;

  Future<Map> _get(String path, [Map<String, dynamic>? q]) async {
    await BiliApi.I.init();
    final r = await BiliApi.I.dio.get(
      '$base$path',
      queryParameters: q,
      options: Options(
        headers: {'Referer': square, 'Origin': 'https://www.bilibili.com'},
      ),
    );
    final d = r.data is Map ? r.data as Map : const {};
    final code = toInt(d['code']);
    if (r.statusCode != 200 && code == 0)
      throw ApiError(-(r.statusCode ?? 1), 'HTTP ${r.statusCode}');
    if (code != 0 || d['data'] is! Map) {
      throw ApiError(code == 0 ? -1 : code, '${d['message'] ?? '返回格式异常'}');
    }
    return d['data'] as Map;
  }

  /// 本周必玩（运营每周一选）
  Future<ToyList> weekly() async =>
      ToyList.parse(await _get('/weekly'), listKey: 'items');

  /// 今日推荐（按游玩量自动产生）
  Future<ToyList> recommend({int page = 1}) async =>
      ToyList.parse(await _get('/recommend', {'page': page, 'days': 7}));

  /// 某个分类的总榜
  Future<ToyList> category(String cat, int pn) async => ToyList.parse(
    await _get('/category', {'category': cat, 'pn': pn, 'ps': pageSize}),
  );

  /// 搜作品
  Future<ToyList> search(String keyword, int pn) async => ToyList.parse(
    await _get('/search', {
      'keyword': keyword.trim(),
      'pn': pn,
      'ps': pageSize,
    }),
  );
}

/// 游玩次数：12345 → 1.2万
String toyPlays(int n) {
  if (n >= 100000000) return '${(n / 100000000).toStringAsFixed(1)}亿';
  if (n >= 10000) return '${(n / 10000).toStringAsFixed(1)}万';
  return '$n';
}
