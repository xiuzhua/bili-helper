// 写日志 / 复制日志前把敏感内容打码。
// 移植自 link-downloader（https://github.com/MoyerZhang-Claude/link-downloader，GPL-3.0）app/logsafe.py：
// - 常见的签名 / 令牌 / 登录 Cookie 的值换成 ***（参数名留着，方便看是哪一类地址）；
// - 请求头里的 Cookie、Authorization 整行打码。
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
  return t;
}
