// 短信验证码登录、密码登录，和密码登录时 B站 要求的「再核对一下手机」。
// 全走 B站 网页自己用的接口（passport.bilibili.com），不冒充 B站 App、不带别家的密钥。
// 参数对照 pilipala（GPL-3.0）、Bili23-Downloader（GPL-3.0）等开源客户端，代码是自己写的。
//
// 说死的几条：
//  - 人机验证原样摆出来，由人自己点，喵载不代做、不绕
//  - 密码先用 B站 当场给的公钥加密再发；手机号、密码、验证码只发给 passport.bilibili.com，
//    不存、不写日志、不进备份，用完就扔
//  - B站 说太频繁（-412 / -352）就停手，不换花样重试
import 'dart:convert';

import 'package:dio/dio.dart';

import 'api.dart';
import 'rsa.dart';

/// B站 出的一道人机验证题
class Captcha {
  final String token, gt, challenge;
  const Captcha(this.token, this.gt, this.challenge);
}

/// 用户自己点过了，极验给的回执
class CaptchaPass {
  final String token, challenge, validate, seccode;
  const CaptchaPass(this.token, this.challenge, this.validate, this.seccode);

  /// 极验网页交回来的东西；缺一样都不算过
  static CaptchaPass? of(String token, Map m) {
    String g(String k) => m[k] is String ? m[k] as String : '';
    final p = CaptchaPass(
      token,
      g('geetest_challenge'),
      g('geetest_validate'),
      g('geetest_seccode'),
    );
    return p.challenge.isEmpty || p.validate.isEmpty || p.seccode.isEmpty
        ? null
        : p;
  }
}

/// 把题摆给用户；用户关掉了返回 null
typedef ShowCaptcha = Future<CaptchaPass?> Function(Captcha q);

/// 用户自己把人机验证关掉了：不算出错，页面不用报红
class CaptchaClosed implements Exception {
  const CaptchaClosed();
}

/// 喵载这边走不通了，但 B站 自己的登录页也许行
class LoginOdd implements Exception {
  final String message;
  const LoginOdd(this.message);
  @override
  String toString() => message;
}

/// 登录请求发出去以后的结果
sealed class LoginStep {
  const LoginStep();
}

class LoginDone extends LoginStep {
  /// 这个手机号原来没注册过，B站 顺手开了个新号
  final bool isNew;
  const LoginDone({this.isNew = false});
}

/// 密码对了，但 B站 觉得这次登录眼生，要再收一条短信核对手机
class LoginPhoneCheck extends LoginStep {
  final String tmp, requestId, source, url;
  const LoginPhoneCheck(this.tmp, this.requestId, this.source, this.url);
}

class LoginApi {
  LoginApi._();

  static const _host = 'https://passport.bilibili.com';
  static const _web = '$_host/x/passport-login';
  static const _safe = '$_host/x/safecenter';

  static Future<Map<String, dynamic>> _call(
    String url, {
    Map<String, dynamic>? q,
    Map<String, String>? form,
    String? referer,
  }) async {
    final o = Options(
      responseType: ResponseType.plain,
      followRedirects: false, // 登录的东西绝不跟着跳去别的地址
      contentType: form == null ? null : Headers.formUrlEncodedContentType,
      headers: {'Referer': ?referer},
    );
    final dio = BiliApi.I.dio;
    final r = form == null
        ? await dio.get<String>(url, queryParameters: q, options: o)
        : await dio.post<String>(url, data: form, options: o);
    Object? j;
    try {
      j = jsonDecode(r.data ?? '');
    } on FormatException {
      // 不能把原文带进报错里，下面统一说
    }
    if (j is! Map<String, dynamic>) {
      throw ApiError(-1, 'B站 没正经回话，可能是这个网要先登录才能用');
    }
    final code = toInt(j['code']);
    if (code != 0) throw ApiError(code, '${j['message'] ?? ''}');
    return j;
  }

  // ---------------- 人机验证 ----------------

  static Future<Captcha> captcha() async {
    final d = dataOf(
      await _call('$_web/captcha', q: const {'source': 'main_web'}),
    );
    final g = d['geetest'];
    final gt = g is Map ? '${g['gt'] ?? ''}' : '';
    final ch = g is Map ? '${g['challenge'] ?? ''}' : '';
    if ('${d['type'] ?? 'geetest'}' != 'geetest' || gt.isEmpty || ch.isEmpty) {
      throw const LoginOdd('B站 换了一种人机验证，喵载还不认识');
    }
    return Captcha('${d['token'] ?? ''}', gt, ch);
  }

  static Future<CaptchaPass> _solve(Captcha q, ShowCaptcha show) async =>
      await show(q) ?? (throw const CaptchaClosed());

  // ---------------- 短信 ----------------

  /// 发短信。返回登录时要带上的 captcha_key
  static Future<String> smsSend(
    String cid,
    String tel,
    ShowCaptcha show,
  ) async {
    final p = await _solve(await captcha(), show);
    final d = dataOf(
      await _call(
        '$_web/web/sms/send',
        form: {
          'cid': cid,
          'tel': tel,
          'source': 'main_web',
          'token': p.token,
          'challenge': p.challenge,
          'validate': p.validate,
          'seccode': p.seccode,
        },
      ),
    );
    final k = '${d['captcha_key'] ?? ''}';
    if (k.isEmpty) throw const LoginOdd('B站 没说短信发没发出去');
    return k;
  }

  static Future<LoginStep> smsLogin(
    String cid,
    String tel,
    String code,
    String key,
  ) async => _after(
    await _call(
      '$_web/web/login/sms',
      form: {
        'cid': cid,
        'tel': tel,
        'code': code,
        'source': 'main_web',
        'captcha_key': key,
        'go_url': 'https://www.bilibili.com/',
        'keep': 'true',
      },
    ),
  );

  // ---------------- 密码 ----------------

  static Future<LoginStep> passwordLogin(
    String user,
    String password,
    ShowCaptcha show,
  ) async {
    final p = await _solve(await captcha(), show);
    // 盐只管二十秒，所以等人机验证点完了才去要
    final k = dataOf(await _call('$_web/web/key'));
    final String enc;
    try {
      enc = base64Encode(
        RsaPub.pem(
          '${k['key']}',
        ).encryptV15(utf8.encode('${k['hash'] ?? ''}$password')),
      );
    } on FormatException {
      throw const LoginOdd('B站 换了加密密码的办法，喵载还不会');
    } on ArgumentError {
      throw ApiError(-1, '密码太长了');
    }
    return _after(
      await _call(
        '$_web/web/login',
        form: {
          'username': user,
          'password': enc,
          'keep': '0',
          'token': p.token,
          'challenge': p.challenge,
          'validate': p.validate,
          'seccode': p.seccode,
          'source': 'main_web',
          'go_url': 'https://www.bilibili.com/',
        },
      ),
    );
  }

  /// 登录接口回了 0 不等于登上了：可能要再核对手机
  static Future<LoginStep> _after(Map<String, dynamic> j) async {
    final d = dataOf(j);
    if (toInt(d['status']) != 0) {
      final u = Uri.tryParse('${d['url'] ?? ''}');
      final tmp = u?.queryParameters['tmp_token'] ?? '';
      if (u == null || tmp.isEmpty || !_isPassport(u)) {
        throw LoginOdd('${d['message'] ?? 'B站 这次没让登'}');
      }
      return LoginPhoneCheck(
        tmp,
        u.queryParameters['request_id'] ?? '',
        u.queryParameters['source'] ?? 'risk',
        '$u',
      );
    }
    await _landed(d);
    return LoginDone(isNew: d['is_new'] == true);
  }

  static bool _isPassport(Uri u) =>
      u.scheme == 'https' && u.host == 'passport.bilibili.com';

  static Future<void> _landed(Map d) async {
    await BiliApi.I.signedIn(d);
    if (!(await BiliApi.I.loginCookies()).containsKey('SESSDATA')) {
      throw const LoginOdd('B站 说登上了，却没给登录信息');
    }
  }

  // ---------------- 再核对一下手机 ----------------

  /// 打了星号的手机号；这个账号收不了短信核对时返回 null
  static Future<String?> phoneOf(LoginPhoneCheck c) async {
    final d = dataOf(
      await _call('$_safe/user/info', q: {'tmp_code': c.tmp}, referer: c.url),
    );
    final a = d['account_info'];
    if (a is! Map || a['tel_verify'] == false) return null;
    final t = '${a['hide_tel'] ?? ''}';
    return t.isEmpty ? null : t;
  }

  static Future<String> phoneSend(LoginPhoneCheck c, ShowCaptcha show) async {
    final d = dataOf(
      await _call(
        '$_safe/captcha/pre',
        form: {'source': c.source},
        referer: c.url,
      ),
    );
    final q = Captcha(
      '${d['recaptcha_token'] ?? ''}',
      '${d['gee_gt'] ?? ''}',
      '${d['gee_challenge'] ?? ''}',
    );
    if (q.gt.isEmpty || q.challenge.isEmpty) {
      throw const LoginOdd('B站 换了一种人机验证，喵载还不认识');
    }
    final p = await _solve(q, show);
    final r = dataOf(
      await _call(
        '$_safe/common/sms/send',
        form: {
          'sms_type': 'loginTelCheck',
          'tmp_code': c.tmp,
          'gee_challenge': p.challenge,
          'gee_validate': p.validate,
          'gee_seccode': p.seccode,
          'recaptcha_token': p.token,
        },
        referer: c.url,
      ),
    );
    final k = '${r['captcha_key'] ?? ''}';
    if (k.isEmpty) throw const LoginOdd('B站 没说短信发没发出去');
    return k;
  }

  static Future<LoginStep> phoneVerify(
    LoginPhoneCheck c,
    String code,
    String key,
  ) async {
    final r = dataOf(
      await _call(
        '$_safe/login/tel/verify',
        form: {
          'type': 'loginTelCheck',
          'code': code,
          'tmp_code': c.tmp,
          'request_id': c.requestId,
          'source': c.source,
          'captcha_key': key,
        },
        referer: c.url,
      ),
    );
    final done = await _call(
      '$_web/web/exchange_cookie',
      form: {'source': c.source, 'code': '${r['code'] ?? ''}'},
      referer: c.url,
    );
    final d = done['data'];
    await _landed(d is Map ? d : const {});
    return const LoginDone();
  }
}

/// 登录出错时给人看的话。B站 自己说得清楚的就用它的原话
String loginSay(Object e) {
  if (e is LoginOdd) return e.message;
  if (e is ApiError) {
    final s = switch (e.code) {
      -400 => 'B站 说填的东西不对，检查一下再试',
      -105 => '人机验证没过，再来一次',
      -629 => '账号或密码不对',
      -662 => '等太久了，再点一次登录',
      1002 => '手机号格式不对',
      1003 => '验证码刚发过，看看短信',
      1006 => '验证码不对',
      1007 => '验证码过期了，重新发一条',
      86203 => '今天发的短信太多了，换个办法登吧',
      -412 || -352 => 'B站 觉得太频繁，这会儿不让登。先放一放，或者用 B站 App 登',
      _ => null,
    };
    if (s != null) return s;
  }
  return friendly(e);
}
