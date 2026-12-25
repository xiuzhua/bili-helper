// 假的 B站 登录服务器：记得谁登着、续期凭证配哪份登录、哪份已经作废。
// 装在最底下（HttpClientAdapter），上面走的都是喵载的真代码。
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bili_helper/rsa.dart';
import 'package:dio/dio.dart';

/// 测试自己用的一把 RSA，两个素数写死，别的现算
class TestKey {
  static final _p = BigInt.parse(
    '12174547950554826609964075882088221995331042652155576955971191205600212721390399568920580287715726014093589220822562529032716833429387129152701755596310447',
  );
  static final _q = BigInt.parse(
    '11047828878461884450683623454552951501652117714507426488895424580044796330502504213391345811113127209335609167554812719230533180334231750424964789798722431',
  );
  static final n = _p * _q, e = BigInt.from(65537);
  static final _d = e.modInverse((_p - BigInt.one) * (_q - BigInt.one));

  static List<int> _len(int n) => n < 128
      ? [n]
      : n < 256
      ? [0x81, n]
      : [0x82, n >> 8, n & 255];
  static List<int> _tlv(int t, List<int> v) => [t, ..._len(v.length), ...v];
  static List<int> _int(BigInt v) {
    var h = v.toRadixString(16);
    if (h.length.isOdd) h = '0$h';
    final b = [
      for (var i = 0; i < h.length; i += 2)
        int.parse(h.substring(i, i + 2), radix: 16),
    ];
    return _tlv(2, b.first > 127 ? [0, ...b] : b);
  }

  static String get pem {
    final inner = _tlv(0x30, [..._int(n), ..._int(e)]);
    final der = _tlv(0x30, [
      ..._tlv(0x30, [
        ..._tlv(6, const [0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 1, 1, 1]),
        5,
        0,
      ]),
      ..._tlv(3, [0, ...inner]),
    ]);
    final b = base64Encode(der);
    return [
      '-----BEGIN PUBLIC KEY-----',
      for (var i = 0; i < b.length; i += 64)
        b.substring(i, i + 64 > b.length ? b.length : i + 64),
      '-----END PUBLIC KEY-----',
    ].join('\n');
  }

  /// 解 PKCS#1 v1.5
  static String open(List<int> c) {
    var v = BigInt.zero;
    for (final x in c) {
      v = v << 8 | BigInt.from(x);
    }
    v = v.modPow(_d, n);
    final size = RsaPub(n, e).size;
    final b = [
      for (var i = size - 1; i >= 0; i--)
        (v >> (8 * i) & BigInt.from(255)).toInt(),
    ];
    if (b[0] != 0 || b[1] != 2) throw StateError('填充不对');
    return utf8.decode(b.sublist(b.indexOf(0, 2) + 1));
  }
}

class Ask {
  final Uri uri;
  final Map<String, String> form;
  final String cookie;
  Ask(this.uri, this.form, this.cookie);
  String get path => uri.path;
  @override
  String toString() => '$path $form';
}

/// 请求没到 B站 就断了 / B站 办完了但回话丢在路上
enum Drop { before, after }

class FakeBili implements HttpClientAdapter {
  final asked = <Ask>[];

  /// SESSDATA → (账号, bili_jct)
  final live = <String, (int, String)>{};

  /// 续期凭证 → 配哪份 SESSDATA
  final tokens = <String, String>{};
  bool refresh = false;
  int qr = 86101;
  int user = 10086;
  String password = '正确的密码Pw9';
  bool risky = false;
  int? smsCode, loginCode;

  /// 路径里带这个字的请求出事
  Map<String, Drop> drop = {};

  /// 从第几个请求起网就断了（模拟被杀在半路）；null = 不断
  int? deadAt;

  /// 收到这个路径时先做点别的（比如用户这时候切了账号）
  Map<String, Future<void> Function()> on = {};
  int _n = 0;

  void reset() {
    asked.clear();
    live.clear();
    tokens.clear();
    drop = {};
    on = {};
    deadAt = null;
    refresh = risky = false;
    qr = 86101;
    user = 10086;
    smsCode = loginCode = null;
  }

  int count(String p) => asked.where((a) => a.path.contains(p)).length;
  Ask last(String p) => asked.lastWhere((a) => a.path.contains(p));

  /// 发一份新登录。[days] 天后到期
  ({String sess, String csrf, String token, List<String> set}) mint(
    int mid, {
    int days = 180,
  }) {
    _n++;
    final till = DateTime.now().toUtc().add(Duration(days: days));
    final sess =
        'sess$_n%2C${till.millisecondsSinceEpoch ~/ 1000}%2Cab${_n}cd%2A11';
    final csrf = 'csrf$_n', token = 'refreshtoken$_n';
    live[sess] = (mid, csrf);
    tokens[token] = sess;
    final tail =
        'Path=/; Domain=.bilibili.com; Expires=${HttpDate.format(till)}';
    return (
      sess: sess,
      csrf: csrf,
      token: token,
      set: [
        'SESSDATA=$sess; $tail; HttpOnly; Secure',
        'bili_jct=$csrf; $tail',
        'DedeUserID=$mid; $tail',
        'DedeUserID__ckMd5=md$mid; $tail',
        'sid=sid$_n; $tail',
      ],
    );
  }

  static ResponseBody say(Object j, {List<String>? set, int code = 200}) =>
      ResponseBody.fromString(
        j is String ? j : jsonEncode(j),
        code,
        headers: {
          'content-type': [j is String ? 'text/html' : 'application/json'],
          'set-cookie': ?set,
        },
      );

  static Object ok([Object? d]) => {
    'code': 0,
    'message': '0',
    'data': d ?? const {},
  };
  static Object no(int c, String m) => {'code': c, 'message': m};

  static const _gee = {'gt': 'gt1', 'challenge': 'ch1'};

  bool _passed(Map f, [String p = '']) =>
      f['${p}validate'] == 'v1' &&
      f['${p}seccode'] == 'v1|jordan' &&
      f['${p}challenge'] == 'ch1x';

  @override
  Future<ResponseBody> fetch(
    RequestOptions o,
    Stream<Uint8List>? body,
    Future<void>? cancel,
  ) async {
    final raw = body == null
        ? ''
        : utf8.decode([await for (final c in body) ...c]);
    final f = Uri.splitQueryString(raw);
    final a = Ask(o.uri, f, '${o.headers['cookie'] ?? ''}');
    final hook = on.entries.where((e) => a.path.contains(e.key)).firstOrNull;
    if (hook != null) await hook.value();
    final d = drop.entries.where((e) => a.path.contains(e.key)).firstOrNull;
    if (deadAt != null && asked.length >= deadAt!) {
      asked.add(a);
      throw _cut(o);
    }
    asked.add(a);
    if (d?.value == Drop.before) throw _cut(o);
    final r = _answer(a, f);
    if (d?.value == Drop.after) throw _cut(o);
    return r;
  }

  static DioException _cut(RequestOptions o) => DioException.connectionError(
    requestOptions: o,
    reason: '断了',
    error: const SocketException('断了'),
  );

  ResponseBody _in(int mid, [Map<String, Object> more = const {}]) {
    final m = mint(mid);
    return say(
      ok({'status': 0, 'refresh_token': m.token, 'url': '', ...more}),
      set: m.set,
    );
  }

  ResponseBody _answer(Ask a, Map<String, String> f) {
    final ck = {
      for (final p in a.cookie.split('; '))
        if (p.contains('='))
          p.substring(0, p.indexOf('=')): p.substring(p.indexOf('=') + 1),
    };
    final sess = ck['SESSDATA'];
    final me = live[sess];
    final p = a.path;
    if (p.endsWith('interface/nav')) {
      return say(
        me == null
            ? {
                'code': -101,
                'message': '账号未登录',
                'data': {'isLogin': false},
              }
            : ok({
                'isLogin': true,
                'mid': me.$1,
                'uname': '用户${me.$1}',
                'money': 1,
                'level_info': {'current_level': 5},
              }),
      );
    }
    if (p.endsWith('qrcode/generate')) {
      return say(
        ok({
          'url':
              'https://account.bilibili.com/h5/account-h5/auth/scan-web?navhide=1&callback=close&qrcode_key=key${++_n}&from=',
          'qrcode_key': 'key$_n',
        }),
      );
    }
    if (p.endsWith('qrcode/poll')) {
      if (qr != 0) return say(ok({'code': qr, 'url': '', 'refresh_token': ''}));
      return _in(user, {'code': 0});
    }
    if (p.endsWith('passport-login/captcha')) {
      return say(ok({'type': 'geetest', 'token': 'tk1', 'geetest': _gee}));
    }
    if (p.endsWith('web/sms/send')) {
      if (smsCode != null) return say(no(smsCode!, '短信那边不行'));
      if (!_passed(f) || f['token'] != 'tk1') return say(no(-105, '验证码错误'));
      return say(ok({'captcha_key': 'ck${f['tel']}'}));
    }
    if (p.endsWith('web/login/sms')) {
      if (f['captcha_key'] != 'ck${f['tel']}' || f['code'] != '123456') {
        return say(no(1006, '请输入正确的短信验证码'));
      }
      return _in(user, {'is_new': f['tel'] == '13900000000'});
    }
    if (p.endsWith('web/key')) {
      return say(ok({'hash': 'salt000000000000', 'key': TestKey.pem}));
    }
    if (p.endsWith('web/login')) {
      if (loginCode != null) return say(no(loginCode!, '不让登'));
      if (!_passed(f)) return say(no(-105, '验证码错误'));
      if (TestKey.open(base64Decode(f['password']!)) !=
          'salt000000000000$password') {
        return say(no(-629, '账号或密码错误'));
      }
      if (!risky) return _in(user);
      return say(
        ok({
          'status': 2,
          'message': '本次登录环境存在风险, 需使用手机号进行验证或绑定',
          'url':
              'https://passport.bilibili.com/h5-app/passport/risk/verify?tmp_token=tmp1&request_id=rid1&source=risk',
        }),
      );
    }
    if (p.endsWith('safecenter/user/info')) {
      return say(
        ok({
          'account_info': {'hide_tel': '138*****000', 'tel_verify': true},
        }),
      );
    }
    if (p.endsWith('safecenter/captcha/pre')) {
      return say(
        ok({'gee_gt': 'gt1', 'gee_challenge': 'ch1', 'recaptcha_token': 'rt1'}),
      );
    }
    if (p.endsWith('safecenter/common/sms/send')) {
      if (!_passed(f, 'gee_') ||
          f['tmp_code'] != 'tmp1' ||
          f['recaptcha_token'] != 'rt1') {
        return say(no(-105, '验证码错误'));
      }
      return say(ok({'captcha_key': 'risk1'}));
    }
    if (p.endsWith('safecenter/login/tel/verify')) {
      if (f['code'] != '654321' ||
          f['captcha_key'] != 'risk1' ||
          f['request_id'] != 'rid1') {
        return say(no(1006, '请输入正确的短信验证码'));
      }
      return say(ok({'code': 'ex1'}));
    }
    if (p.endsWith('web/exchange_cookie')) {
      return f['code'] == 'ex1' ? _in(user) : say(no(-400, '请求错误'));
    }
    if (p.endsWith('cookie/info')) {
      if (me == null) return say(no(-101, '账号未登录'));
      return say(ok({'refresh': refresh, 'timestamp': 1684466082562}));
    }
    if (p.startsWith('/correspond/1/')) {
      final hex = p.split('/').last;
      if (me == null || !RegExp(r'^[0-9a-f]{256}$').hasMatch(hex)) {
        return say('<html>404</html>', code: 404);
      }
      return say(
        '<html><body><div id="1-name">once${me.$2}</div></body></html>',
      );
    }
    if (p.endsWith('cookie/refresh')) {
      if (me == null) return say(no(-101, '账号未登录'));
      if (f['csrf'] != me.$2) return say(no(-111, 'csrf 校验失败'));
      if (f['refresh_csrf'] != 'once${me.$2}' ||
          tokens[f['refresh_token']] != sess) {
        return say(no(86095, 'refresh_csrf 错误或 refresh_token 与 cookie 不匹配'));
      }
      return _in(me.$1);
    }
    if (p.endsWith('confirm/refresh')) {
      if (me == null) return say(no(-101, '账号未登录'));
      if (f['csrf'] != me.$2) return say(no(-111, 'csrf 校验失败'));
      live.remove(tokens.remove(f['refresh_token']));
      return say(ok());
    }
    if (p.endsWith('login/exit/v2')) {
      live.remove(sess);
      return say(ok());
    }
    return say(no(-404, '没做这个'));
  }

  @override
  void close({bool force = false}) {}
}
