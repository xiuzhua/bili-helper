// 写日志 / 复制日志前把敏感内容打码。
// 移植自 link-downloader（https://github.com/MoyerZhang-Claude/link-downloader，GPL-3.0）app/logsafe.py：
// - 常见的签名 / 令牌 / 登录 Cookie 的值换成 ***（参数名留着，方便看是哪一类地址）；
// - 请求头里的 Cookie、Authorization 整行打码。
// v1.8：出错记录可能会发给作者看，又补了几种：JSON 里的 "token":"xxx"、sk- 开头的 Key、Bearer、
// 网址里的账号密码、%3D 形式的 Cookie、手机号、邮箱、Windows 用户名（常是真名）。
// 另外加了：B站 下载地址里的 upsig / uparams / mid 等，以及「SESSDATA 值」常见的 %2C 形式。

const _names = <String>[
  'sign',
  'signature',
  'sig',
  'lsig',
  'upsig',
  'ssig',
  'token',
  'access_token',
  'refresh_token',
  'id_token',
  'access_key',
  'ak',
  'apikey',
  'api_key',
  'appkey',
  'auth_key',
  'authkey',
  'auth_token',
  'auth',
  'key',
  'wts',
  'w_rid',
  'hdnts',
  'hdnea',
  'policy',
  'key-pair-id',
  'x-amz-signature',
  'x-amz-credential',
  'x-amz-security-token',
  'x-goog-signature',
  'x-oss-signature',
  'pwd',
  'passwd',
  'password',
  'passcode',
  'code',
  'csrf',
  'csrf_token',
  'sessdata',
  'bili_jct',
  'dedeuserid',
  'dedeuserid__ckmd5',
  'buvid3',
  'buvid4',
  'sid',
  'mid',
  'uparams',
  'qrcode_key',
  'captcha_key',
  'recaptcha_token',
  'tmp_code',
  'tmp_token',
  'request_id',
  'bilicsrf',
  'challenge',
  'validate',
  'seccode',
  'gee_challenge',
  'gee_validate',
  'gee_seccode',
  'username',
  'tel',
  'refresh_csrf',
  'ac_time_value',
  'b_nut',
  '_uuid',
  'bili_ticket',
  'deadline',
  'nonce',
  'oi',
];

final RegExp _param = RegExp(
  r'(?<![\w.\-])(' +
      ([..._names]..sort((a, b) => b.length.compareTo(a.length)))
          .map(RegExp.escape)
          .join('|') +
      r'|__secure-[\w\-]+)=([^&;\s'
          "'"
          r'"<>#,]+)',
  caseSensitive: false,
);

final RegExp _header = RegExp(
  r'\b((?:set-)?cookie|authorization)\b(["'
  "'"
  r']?\s*[:=]\s*)[^\r\n]+',
  caseSensitive: false,
);

/// JSON 里的 "token": "xxx"
final RegExp _json = RegExp(
  r'''(["'])(''' +
      ([..._names]..sort((a, b) => b.length.compareTo(a.length)))
          .map(RegExp.escape)
          .join('|') +
      r''')\1(\s*:\s*)(["'])(?:\\.|(?!\4).)*\4''',
  caseSensitive: false,
);

/// 不看名字、看样子就知道不能外传的：(怎么认, 换成什么)
final List<(RegExp, String Function(Match m))> _shapes = [
  (
    RegExp(
      r'\b(sk|pk|rk|ghp|gho|ghs|github_pat|glpat|xox[abp]|ms)([-_])[A-Za-z0-9_\-]{12,}',
    ),
    (m) => '${m[1]}${m[2]}***',
  ),
  (
    RegExp(r'\b(Bearer|Basic)\s+[A-Za-z0-9._~+/=\-]{8,}', caseSensitive: false),
    (m) => '${m[1]} ***',
  ),
  // 输入框出错时，框架会把框里的字夹在这两个符号中间带出来（可能是密码、验证码）
  (RegExp(r'┤[\s\S]*?├'), (m) => '┤***├'),
  (RegExp(r'(https?://)[^/\s:@]+:[^/\s@]+@'), (m) => '${m[1]}***@'),
  (
    RegExp(
      r'(SESSDATA|bili_jct|access_key|DedeUserID|qrcode_key|tmp_token|auth_code)%3D[^&\s;"%]+',
      caseSensitive: false,
    ),
    (m) => '${m[1]}%3D***',
  ),
  (
    RegExp(
      r'([A-Za-z]:[\\/]+Users[\\/]+)[^\\/\r\n"<>|]+',
      caseSensitive: false,
    ),
    (m) => '${m[1]}***',
  ),
  (RegExp(r'(?<![\w.])1[3-9]\d{9}(?!\w)'), (m) => '***'), // 手机号
  (RegExp(r'[\w.+\-]+@[\w\-]+(?:\.[\w\-]+)+'), (m) => '***@***'), // 邮箱
];

/// 把一段文字里的敏感值打码
String redact(String text) {
  if (text.isEmpty) return text;
  var t = text;
  final lower = t.toLowerCase();
  if (lower.contains('cookie') || lower.contains('authorization')) {
    t = t.replaceAllMapped(_header, (m) => '${m[1]}${m[2]}***');
  }
  if (t.contains('=')) {
    t = t.replaceAllMapped(_param, (m) => '${m[1]}=***');
  }
  if (t.contains(':')) {
    t = t.replaceAllMapped(
      _json,
      (m) => '${m[1]}${m[2]}${m[1]}${m[3]}${m[4]}***${m[4]}',
    );
  }
  for (final (re, to) in _shapes) {
    t = t.replaceAllMapped(re, to);
  }
  return t;
}
