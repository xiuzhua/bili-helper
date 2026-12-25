// 登录自动续期。B站 网页隔一阵子会说「该换一份新的 Cookie 了」，浏览器里是网页自己悄悄换的，喵载照着做：
//   问要不要换 → 拿一个一次性口令 → 用续期凭证换一份新登录 → 告诉 B站 旧的可以作废了
// 做法对照公开的接口说明和 link-downloader（GPL-3.0）、bili-sync（MIT）的写法，代码是自己写的。
//
// 最要紧的一条：还能用的登录绝不能弄丢。旧登录要到最后一步才作废，所以
//  1. 新的先试一下，B站 认得、还是同一个账号，才换上去
//  2. 换之前先把新旧两头都记在一张条子上（和 Cookie 一样加密），中途被杀，下次照着条子收尾
//  3. 本机和「切换账号」列表里都换成新的了，才去告诉 B站 旧的作废；哪一步拿不准就不说，两份都能用
// 续不成就留着现在的登录，不出声，过几个小时再试。
import 'dart:async';
import 'dart:convert';
import 'dart:io' show Cookie;

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';

import 'accounts.dart';
import 'api.dart';
import 'oops.dart';
import 'rsa.dart';
import 'secret_box.dart';
import 'store.dart';

/// 这次续期怎么样了
enum Renew {
  /// 续上了
  done,

  /// 还没到时候
  notYet,

  /// 手里没有这份登录的续期凭证（旧版登的、用 B站 登录页登的），重新登录一次就有了
  noToken,

  /// 没续成，登录还是原来那份
  failed,
}

class LoginRenew {
  LoginRenew._();
  static final LoginRenew I = LoginRenew._();

  static const _passport = 'https://passport.bilibili.com/x/passport-login/web';
  static const _box = 'renew';

  /// B站 网页里写着的公钥，只用来加密时间戳
  static final _pub = RsaPub.pem('''
-----BEGIN PUBLIC KEY-----
MIGfMA0GCSqGSIb3DQEBAQUAA4GNADCBiQKBgQDLgd2OAkcGVtoE3ThUREbio0Eg
Uc/prcajMKXvkCKFCWhJYJcLkcM2DKKcSeFpD/j6Boy538YXnR6VhcuUJOhH2x71
nzPjfdTcqMz7djHum0qSZA0AyCBDABUqCrfNgCiJ00Ra7GmRj+YCK1NJEuewlb40
JNrRuoEUXpabUzGB8QIDAQAB
-----END PUBLIC KEY-----
''');

  /// 换好以后等一会儿再让旧的作废：这时候可能还有请求带着旧登录在路上
  static Duration grace = const Duration(seconds: 8);

  // ---------------- 本机那一小段不许插队 ----------------

  Completer<void>? _at;

  Future<T> _alone<T>(Future<T> Function() f) async {
    await idle();
    final c = _at = Completer<void>();
    try {
      return await f();
    } finally {
      _at = null;
      c.complete();
    }
  }

  /// 换账号、退出登录之前先等手上这点本机的活做完（不等联网）
  Future<void> idle() async {
    while (_at != null) {
      await _at!.future;
    }
  }

  // ---------------- 存着的东西 ----------------

  /// {'tokens': {账号: {'t': 凭证, 's': 配的是哪份登录}}, 'todo': 条子}
  Future<Map<String, dynamic>> _load() async {
    try {
      final j = jsonDecode(await SecretBox.read(_box) ?? '{}');
      if (j is Map<String, dynamic>) return j;
    } catch (_) {
      // 读坏了只是续不了期，登录不受影响
    }
    return {};
  }

  Future<bool> _save(Map<String, dynamic> j) =>
      SecretBox.write(_box, jsonEncode(j));

  static Map<String, dynamic> _sub(Map j, String k) {
    final v = j[k];
    return v is Map ? v.cast<String, dynamic>() : {};
  }

  /// 登录的指纹：只用来认「凭证配的是不是这份登录」，反推不出原文
  static String mark(String sess) =>
      '${sha256.convert(utf8.encode(sess))}'.substring(0, 16);

  /// 刚登录成功：记下 B站 给的续期凭证（没给就把旧的扔掉，那是上一份登录的）
  Future<void> remember(String token) => _alone(() async {
    final now = await BiliApi.I.loginCookies();
    final mid = now['DedeUserID'], sess = now['SESSDATA'];
    if (mid == null || sess == null) return;
    final j = await _load();
    final t = _sub(j, 'tokens');
    if (token.isEmpty && !t.containsKey(mid)) return;
    token.isEmpty ? t.remove(mid) : t[mid] = {'t': token, 's': mark(sess)};
    j['tokens'] = t;
    await _save(j);
  });

  /// 退出登录、从列表移除账号
  Future<void> forget(int mid) => _alone(() async {
    final j = await _load();
    final t = _sub(j, 'tokens');
    final todo = '${_sub(j, 'todo')['mid']}' == '$mid';
    if (t.remove('$mid') == null && !todo) return;
    if (todo) j.remove('todo');
    j['tokens'] = t;
    await _save(j);
  });

  /// 现在这份登录能不能自动续
  Future<bool> ready() async {
    final now = await BiliApi.I.loginCookies();
    return _tokenFor(await _load(), now) != null;
  }

  static String? _tokenFor(Map<String, dynamic> j, Map<String, String> now) {
    final e = _sub(_sub(j, 'tokens'), now['DedeUserID'] ?? '');
    final sess = now['SESSDATA'];
    return sess != null && e['s'] == mark(sess) ? '${e['t']}' : null;
  }

  // ---------------- 续期 ----------------

  bool _busy = false;

  /// 续一次。只在 B站 说该换了的时候才真换
  Future<Renew> run() async {
    if (_busy) return Renew.notYet;
    _busy = true;
    try {
      return await _run();
    } catch (e) {
      Oops.note('登录', '这次没续上期，登录还是原来那份，过几个小时再试', e);
      return Renew.failed;
    } finally {
      _busy = false;
    }
  }

  Future<Renew> _run() async {
    await settle();
    final old = await BiliApi.I.loginCookies();
    final mid = old['DedeUserID'], csrf = old['bili_jct'];
    final token = _tokenFor(await _load(), old);
    if (token == null || mid == null || csrf == null) return Renew.noToken;

    final info = await _ask('$_passport/cookie/info', old, q: {'csrf': csrf});
    final d = dataOf(info.$1);
    if (d['refresh'] != true) return Renew.notYet;

    // 一次性口令藏在一个网页里，网址是加密过的时间戳
    final path = _pub
        .encryptOaep(utf8.encode('refresh_${toInt(d['timestamp'])}'))
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
    final page = await _dio().get<String>(
      'https://www.bilibili.com/correspond/1/$path',
      options: _opt(old, ResponseType.plain),
    );
    final once = RegExp(
      r'''id=["']?1-name["']?[^>]*>\s*([0-9a-zA-Z]+)\s*<''',
    ).firstMatch(page.data ?? '')?[1];
    if (once == null) throw '没拿到续期口令（${page.statusCode}）';

    final (r, set) = await _ask(
      '$_passport/cookie/refresh',
      old,
      form: {
        'csrf': csrf,
        'refresh_csrf': once,
        'source': 'main_web',
        'refresh_token': token,
      },
    );
    final code = toInt(r['code']);
    if (code == 86095) {
      await _dropToken(mid, token); // 凭证和这份登录对不上，留着也没用
      throw 'B站 说续期凭证对不上';
    }
    if (code != 0) throw ApiError(code, '${r['message'] ?? ''}');
    final next = '${dataOf(r)['refresh_token'] ?? ''}';
    final fresh = {for (final c in set) c.name: c.value};
    if (next.isEmpty ||
        (fresh['SESSDATA'] ?? '').isEmpty ||
        (fresh['bili_jct'] ?? '').isEmpty ||
        fresh['DedeUserID'] != mid) {
      throw 'B站 给的新登录不完整';
    }
    // 新的先试一下能不能用，不能用就当没这回事，旧的还好好的
    final nav = await _ask(
      'https://api.bilibili.com/x/web-interface/nav',
      fresh,
    );
    final who = _sub(nav.$1, 'data');
    if (who['isLogin'] != true || '${who['mid']}' != mid) throw '新登录 B站 不认';

    final todo = <String, dynamic>{
      'mid': mid,
      'was': mark(old['SESSDATA']!),
      'old': token,
      'new': next,
      'cookies': [for (final c in set) '$c'],
    };
    final ok = await _alone(() async {
      // 联网这会儿用户可能已经退出、换了账号、重新登过：那就不动
      final now = await BiliApi.I.loginCookies();
      if (now['SESSDATA'] != old['SESSDATA']) return false;
      final j = await _load();
      j['todo'] = todo;
      if (!await _save(j)) return false; // 条子写不下就不冒这个险
      return _swap(j);
    });
    if (!ok) return Renew.failed;
    unawaited(Future<void>.delayed(grace, settle));
    return Renew.done;
  }

  Future<void> _dropToken(String mid, String token) => _alone(() async {
    final j = await _load();
    final t = _sub(j, 'tokens');
    if (_sub(t, mid)['t'] != token) return;
    t.remove(mid);
    j['tokens'] = t;
    await _save(j);
  });

  /// 照条子把本机的登录换成新的。做到一半再来一遍也没事
  Future<bool> _swap(Map<String, dynamic> j) async {
    final todo = _sub(j, 'todo');
    final mid = '${todo['mid']}';
    final cs = _cookies(todo);
    final sess = _val(cs, 'SESSDATA');
    if (sess == null) return false;
    final now = await BiliApi.I.loginCookies();
    if (now['DedeUserID'] == mid) {
      final m = mark(now['SESSDATA'] ?? '');
      // 又重新登过了：手上这张条子作废，新登录有它自己的凭证
      if (m != todo['was'] && m != mark(sess)) return false;
      await BiliApi.I.putLoginCookies(cs);
      final got = await BiliApi.I.loginCookies();
      if (got['SESSDATA'] != sess) throw '新登录没存进去';
    }
    await Accounts.renewed(int.parse(mid), '${todo['was']}', cs);
    final t = _sub(j, 'tokens');
    t[mid] = {'t': todo['new'], 's': mark(sess)};
    j['tokens'] = t;
    await _save(j);
    return true;
  }

  static List<Cookie> _cookies(Map todo) => [
    for (final s
        in todo['cookies'] is List ? todo['cookies'] as List : const [])
      Cookie.fromSetCookieValue('$s'),
  ];

  static String? _val(List<Cookie> cs, String name) {
    for (final c in cs) {
      if (c.name == name) return c.value;
    }
    return null;
  }

  /// 收尾：条子还在就把没做完的做完，再告诉 B站 旧的可以作废了。
  /// 没条子时什么也不做。打开 App、切回来体检时都会来看一眼
  Future<void> settle() async {
    Map<String, dynamic>? todo;
    try {
      final go = await _alone(() async {
        final j = await _load();
        final t = _sub(j, 'todo');
        if (t.isEmpty) return false;
        todo = t;
        return await _swap(j) && await _safe(t);
      });
      if (todo == null) return;
      if (go) {
        final cs = _cookies(todo!);
        final (r, _) = await _ask(
          '$_passport/confirm/refresh',
          {for (final c in cs) c.name: c.value},
          form: {
            'csrf': _val(cs, 'bili_jct') ?? '',
            'refresh_token': '${todo!['old']}',
          },
        );
        // 没答应也不追：旧的只是会活到自己到期，不碍事
        if (toInt(r['code']) != 0) {
          Oops.note('登录', '续上了，但 B站 没让旧的作废（${toInt(r['code'])}）');
        }
      }
    } catch (e) {
      if (e is DioException) return; // 没网：条子留着，下次再说
      Oops.note('登录', '续期收尾没做完，登录不受影响', e);
    }
    if (todo == null) return;
    await _alone(() async {
      final j = await _load();
      if (_sub(j, 'todo')['new'] != todo!['new']) return; // 已经是另一张条子了
      j.remove('todo');
      await _save(j);
    });
  }

  /// 能让旧的作废了吗：新的在本机存着，而且哪儿都没有还在用旧的
  Future<bool> _safe(Map todo) async {
    final sess = _val(_cookies(todo), 'SESSDATA');
    final here = [
      (await BiliApi.I.loginCookies())['SESSDATA'],
      await Accounts.sessOf(int.parse('${todo['mid']}')),
    ].nonNulls.toList();
    return here.contains(sess) && !here.any((s) => mark(s) == todo['was']);
  }

  // ---------------- 联网 ----------------

  /// 单独一套：不经过存 Cookie 的那一层，新登录拿到手里自己决定什么时候换
  Dio _dio() =>
      Dio(BiliApi.I.dio.options.copyWith(followRedirects: false))
        ..httpClientAdapter = BiliApi.I.dio.httpClientAdapter;

  static Options _opt(Map<String, String> cookies, [ResponseType? t]) =>
      Options(
        responseType: t,
        headers: {
          'cookie': [
            for (final e in cookies.entries) '${e.key}=${e.value}',
          ].join('; '),
        },
      );

  Future<(Map<String, dynamic>, List<Cookie>)> _ask(
    String url,
    Map<String, String> cookies, {
    Map<String, String>? q,
    Map<String, String>? form,
  }) async {
    final o = _opt(cookies, ResponseType.plain);
    final r = form == null
        ? await _dio().get<String>(url, queryParameters: q, options: o)
        : await _dio().post<String>(
            url,
            data: form,
            options: o.copyWith(contentType: Headers.formUrlEncodedContentType),
          );
    Object? j;
    try {
      j = jsonDecode(r.data ?? '');
    } on FormatException {
      throw 'B站 没正经回话（${r.statusCode}）';
    }
    if (j is! Map<String, dynamic>) throw 'B站 没正经回话';
    final set = <Cookie>[];
    for (final s in r.headers['set-cookie'] ?? const <String>[]) {
      try {
        final c = Cookie.fromSetCookieValue(s);
        c.domain ??= '.bilibili.com';
        if (BiliApi.loginCookieNames.contains(c.name)) set.add(c);
      } catch (_) {
        // 不认识的 Cookie 不管，缺了要紧的后面会发现
      }
    }
    return (j, set);
  }

  /// 续上以后的一句话，写进日志
  static Future<void> say(DateTime? until) => Store.I.addLog(
    until == null
        ? '登录自动续上了'
        : '登录自动续上了，能用到 ${until.year} 年 ${until.month} 月 ${until.day} 日',
  );
}
