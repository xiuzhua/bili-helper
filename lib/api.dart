// B站接口封装
// 接口地址与参数均对照以下来源核对（2026-12-10）：
//   - guohuiyuan/biligo v1.0.0（秀猪 B站后台在用的 Go 库）
//   - bggRGjQaUbCoE/PiliPlus main 分支 lib/http/api.dart
import 'dart:convert';
import 'dart:io' show Cookie;

import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:dio_cookie_manager/dio_cookie_manager.dart';
import 'package:path_provider/path_provider.dart';

class ApiError implements Exception {
  final int code;
  final String message;
  ApiError(this.code, this.message);

  /// -412 / -352 为风控拦截，遇到应立即停手
  bool get isRiskControl => code == -412 || code == -352;

  @override
  String toString() => '[$code] $message';
}

int toInt(dynamic v) => v is int ? v : int.tryParse('$v') ?? 0;

class UpInfo {
  final int mid;
  final String name;
  final String face;
  UpInfo({required this.mid, required this.name, required this.face});

  Map<String, dynamic> toJson() => {'mid': mid, 'name': name, 'face': face};
  factory UpInfo.fromJson(Map<String, dynamic> j) =>
      UpInfo(mid: toInt(j['mid']), name: '${j['name'] ?? ''}', face: '${j['face'] ?? ''}');
}

class VideoItem {
  final int aid;
  final String bvid;
  final String title;
  final int upMid;
  final String upName;
  final int pubTs;
  VideoItem({
    required this.aid,
    required this.bvid,
    required this.title,
    required this.upMid,
    required this.upName,
    required this.pubTs,
  });
}

class NavInfo {
  final bool isLogin;
  final int mid;
  final String uname;
  final double money;
  final String face;
  final int level;
  final int curExp;
  final int nextExp;
  NavInfo(this.isLogin, this.mid, this.uname, this.money,
      {this.face = '', this.level = 0, this.curExp = 0, this.nextExp = 0});
}

/// 每日经验任务完成情况（/x/member/web/exp/reward）
class DailyReward {
  final bool login;
  final bool watch;
  final bool share;
  final int coinsExp; // 投币获得的经验，满 50
  DailyReward(this.login, this.watch, this.share, this.coinsExp);
}

class BiliApi {
  BiliApi._();
  static final BiliApi I = BiliApi._();

  static const _ua =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/141.0.0.0 Safari/537.36';
  static const _api = 'https://api.bilibili.com';
  static const _passport = 'https://passport.bilibili.com';

  late Dio _dio;
  late PersistCookieJar _jar;
  bool _inited = false;

  Future<void> init() async {
    if (_inited) return;
    final dir = await getApplicationSupportDirectory();
    _jar = PersistCookieJar(storage: FileStorage('${dir.path}/cookies/'));
    _dio = Dio(BaseOptions(
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 15),
      headers: {
        'User-Agent': _ua,
        'Referer': 'https://www.bilibili.com/',
        'Origin': 'https://www.bilibili.com',
        'Accept': 'application/json, text/plain, */*',
        'Accept-Language': 'zh-CN,zh;q=0.9',
      },
      validateStatus: (s) => s != null && s < 500,
    ));
    _dio.interceptors.add(CookieManager(_jar));
    _inited = true;
  }

  /// 访问一次主站，拿到 buvid3 等基础 cookie
  Future<void> warmUp() async {
    try {
      await _dio.get('https://www.bilibili.com/',
          options: Options(responseType: ResponseType.plain));
    } catch (_) {}
  }

  Map<String, dynamic> _json(dynamic data) {
    if (data is Map<String, dynamic>) return data;
    if (data is String) return jsonDecode(data) as Map<String, dynamic>;
    throw ApiError(-1, '返回格式异常');
  }

  void _check(Map<String, dynamic> d) {
    final code = toInt(d['code']);
    if (code != 0) throw ApiError(code, '${d['message'] ?? '未知错误'}');
  }

  Future<Map<String, dynamic>> _get(String url, [Map<String, dynamic>? q]) async {
    final r = await _dio.get(url, queryParameters: q);
    return _json(r.data);
  }

  Future<Map<String, dynamic>> _postForm(String url, Map<String, dynamic> form) async {
    final r = await _dio.post(url,
        data: form, options: Options(contentType: Headers.formUrlEncodedContentType));
    return _json(r.data);
  }

  Future<String> _csrf() async {
    final cookies = await _jar.loadForRequest(Uri.parse(_api));
    for (final c in cookies) {
      if (c.name == 'bili_jct') return c.value;
    }
    throw ApiError(-101, '登录信息缺少 bili_jct，请重新扫码登录');
  }

  // ---------------- 登录 ----------------

  /// 返回 (二维码内容, qrcode_key)
  Future<(String, String)> qrGenerate() async {
    final d = await _get('$_passport/x/passport-login/web/qrcode/generate');
    _check(d);
    return ('${d['data']['url']}', '${d['data']['qrcode_key']}');
  }

  /// 返回扫码状态码：0 成功 / 86101 未扫码 / 86090 已扫码待确认 / 86038 已过期
  Future<int> qrPoll(String key) async {
    final d = await _get('$_passport/x/passport-login/web/qrcode/poll', {'qrcode_key': key});
    _check(d);
    final data = d['data'] as Map<String, dynamic>;
    final code = toInt(data['code']);
    if (code == 0) await _saveCookiesFromUrl('${data['url'] ?? ''}');
    return code;
  }

  /// 兜底：如果 Set-Cookie 没被写入，就从登录成功返回的跳转链接里补齐
  Future<void> _saveCookiesFromUrl(String url) async {
    final existing = await _jar.loadForRequest(Uri.parse(_api));
    if (existing.any((c) => c.name == 'SESSDATA')) return;
    final qi = url.indexOf('?');
    if (qi < 0) return;
    final wanted = {'SESSDATA', 'bili_jct', 'DedeUserID', 'DedeUserID__ckMd5'};
    final cookies = <Cookie>[];
    for (final part in url.substring(qi + 1).split('&')) {
      final eq = part.indexOf('=');
      if (eq <= 0) continue;
      final k = part.substring(0, eq);
      final v = part.substring(eq + 1);
      if (!wanted.contains(k)) continue;
      try {
        cookies.add(Cookie(k, v)
          ..domain = '.bilibili.com'
          ..path = '/');
      } catch (_) {}
    }
    if (cookies.isNotEmpty) {
      await _jar.saveFromResponse(Uri.parse('https://www.bilibili.com/'), cookies);
    }
  }

  Future<void> logout() async => _jar.deleteAll();

  Future<NavInfo> nav() async {
    final d = await _get('$_api/x/web-interface/nav');
    final data = (d['data'] as Map<String, dynamic>?) ?? {};
    final money = data['money'];
    final lv = (data['level_info'] as Map?) ?? const {};
    final level = toInt(lv['current_level']);
    return NavInfo(
      data['isLogin'] == true,
      toInt(data['mid']),
      '${data['uname'] ?? ''}',
      money is num ? money.toDouble() : double.tryParse('$money') ?? 0,
      face: '${data['face'] ?? ''}',
      level: level,
      curExp: toInt(lv['current_exp']),
      // 6 级满级时 next_exp 是字符串 "--"
      nextExp: level >= 6 ? toInt(lv['current_exp']) : toInt(lv['next_exp']),
    );
  }

  // ---------------- 每日任务 ----------------

  Future<DailyReward> dailyReward() async {
    final r = await _dio.get('$_api/x/member/web/exp/reward',
        options: Options(headers: {
          'Referer': 'https://account.bilibili.com/account/home',
          'Origin': 'https://account.bilibili.com',
        }));
    final d = _json(r.data);
    _check(d);
    final data = d['data'] as Map<String, dynamic>;
    return DailyReward(data['login'] == true, data['watch'] == true,
        data['share'] == true, toInt(data['coins']));
  }

  /// 返回 (cid, 时长秒, 是否原创)。原创 copyright=1，转载=2
  Future<(int, int, bool)> videoView(int aid) async {
    final d = await _get('$_api/x/web-interface/view', {'aid': aid});
    _check(d);
    final data = d['data'] as Map<String, dynamic>;
    return (toInt(data['cid']), toInt(data['duration']), toInt(data['copyright']) != 2);
  }

  /// 上报观看进度（BiliBiliToolPro 同款字段）
  Future<void> heartbeat({
    required int aid,
    required String bvid,
    required int cid,
    required int mid,
    required int playedTime,
    required int startTs,
  }) async {
    final r = await _dio.post(
      '$_api/x/click-interface/web/heartbeat',
      queryParameters: {'aid': aid, 'played_time': playedTime},
      data: {
        'aid': aid,
        'cid': cid,
        'bvid': bvid,
        'mid': mid,
        'csrf': await _csrf(),
        'played_time': playedTime,
        'real_played_time': playedTime,
        'realtime': playedTime,
        'start_ts': startTs,
        'type': 3,
        'dt': 2,
        'play_type': 3,
      },
      options: Options(contentType: Headers.formUrlEncodedContentType),
    );
    _check(_json(r.data));
  }

  Future<void> share(int aid) async {
    final d = await _postForm('$_api/x/web-interface/share/add', {
      'aid': aid,
      'csrf': await _csrf(),
      'eab_x': 1,
      'ramval': 3 + DateTime.now().millisecond % 17,
      'source': 'web_normal',
      'ga': 1,
    });
    _check(d);
  }

  // ---------------- 关注列表 ----------------

  Future<List<UpInfo>> followings(int myMid) async {
    final out = <UpInfo>[];
    for (var pn = 1; pn <= 40; pn++) {
      final d = await _get('$_api/x/relation/followings', {
        'vmid': myMid,
        'pn': pn,
        'ps': 50,
        'order': 'desc',
        'order_type': '',
      });
      _check(d);
      final list = (d['data']?['list'] as List?) ?? const [];
      for (final e in list) {
        out.add(UpInfo(
          mid: toInt(e['mid']),
          name: '${e['uname'] ?? ''}',
          face: '${e['face'] ?? ''}',
        ));
      }
      if (list.length < 50) break;
      await Future.delayed(const Duration(milliseconds: 800));
    }
    return out;
  }

  // ---------------- 某个关注 UP 的最近投稿 ----------------

  /// 按 UP 单独拉关注动态（feed/all + host_mid，PiliPlus 同款写法，不需要 wbi 签名）。
  /// 旧版是拉"全部关注的混合动态"再筛，关注多的号 3 页翻不到冷门 UP，会漏。
  /// 返回该 UP 自己发的视频（不含转发），按发布时间从新到旧。
  Future<List<VideoItem>> upVideos(int mid, {int maxPages = 2}) async {
    final out = <VideoItem>[];
    var offset = '';
    for (var p = 0; p < maxPages; p++) {
      final d = await _get('$_api/x/polymer/web-dynamic/v1/feed/all', {
        'host_mid': mid,
        'features': 'itemOpusStyle',
        if (offset.isNotEmpty) 'offset': offset,
      });
      if (toInt(d['code']) == 4101132) break; // 没有数据
      _check(d);
      final data = d['data'] as Map<String, dynamic>;
      for (final it in (data['items'] as List?) ?? const []) {
        final m = it['modules'];
        final author = m?['module_author'];
        final archive = m?['module_dynamic']?['major']?['archive'];
        if (author == null || archive == null) continue;
        if (toInt(author['mid']) != mid) continue;
        final aid = toInt(archive['aid']);
        if (aid <= 0) continue;
        out.add(VideoItem(
          aid: aid,
          bvid: '${archive['bvid'] ?? ''}',
          title: '${archive['title'] ?? ''}',
          upMid: mid,
          upName: '${author['name'] ?? ''}',
          pubTs: toInt(author['pub_ts']),
        ));
      }
      // 第一页已经有视频就够了；全是图文动态才翻第二页
      if (out.isNotEmpty || data['has_more'] != true) break;
      offset = '${data['offset'] ?? ''}';
      if (offset.isEmpty) break;
      await Future.delayed(const Duration(milliseconds: 1200));
    }
    out.sort((a, b) => b.pubTs.compareTo(a.pubTs)); // 置顶的老视频也能排对
    return out;
  }

  // ---------------- 点赞 / 投币 ----------------

  /// 返回 (是否已点赞, 已投币数)
  Future<(bool, int)> relation(int aid) async {
    final d = await _get('$_api/x/web-interface/archive/relation', {'aid': aid});
    _check(d);
    final data = d['data'] as Map<String, dynamic>;
    return (data['like'] == true, toInt(data['coin']));
  }

  Future<void> like(int aid) async {
    final d = await _postForm('$_api/x/web-interface/archive/like', {
      'aid': aid,
      'like': 1,
      'csrf': await _csrf(),
    });
    _check(d);
  }

  /// multiply：投几个（B站规定原创最多 2、转载最多 1）
  Future<void> coin(int aid, {int multiply = 1}) async {
    final d = await _postForm('$_api/x/web-interface/coin/add', {
      'aid': aid,
      'multiply': multiply,
      'select_like': 0,
      'csrf': await _csrf(),
    });
    _check(d);
  }
}
