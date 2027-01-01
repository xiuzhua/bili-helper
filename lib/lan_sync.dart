// v1.3：局域网同步。不用任何服务器：一台设备开「发送」，另一台在同一个 Wi-Fi 下输入
// 它显示的地址和 6 位配对码，就能拿到设置（和备份里的内容一样，不含登录信息）
// 和「接着看」（对方最后在 App 里看的视频和进度）。
//  - 只在这个页面开着时监听，10 分钟后或关页面自动停
//  - 配对码错 5 次就停，防止同网段的人乱试
// v1.4 加固（不只靠配对码）：
//  - 配对码改成 8 位字母数字（去掉 0/O/1/I 这种容易看错的），用一次就停止发送
//  - 只回应私有网段 / 本机的连接，公网来的直接拒
//  - 配对码放在请求头里，不进 URL；比较用定长时间比较
//  - 内容用配对码派生的密钥加密（PBKDF2-HMAC-SHA256 + HMAC 流加密 + HMAC 校验），
//    同一 Wi-Fi 下抓包也只能看到乱码，被改过会直接报错
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'backup.dart';
import 'plat.dart';
import 'store.dart';

class LanPayload {
  final String backup; // 备份 JSON
  final Map<String, dynamic>? handoff; // {bvid, aid, title, upName, cid, sec}
  const LanPayload(this.backup, this.handoff);

  String encode() => jsonEncode({
    'app': 'miaozai',
    'v': 1,
    'backup': backup,
    'handoff': handoff,
  });

  static LanPayload decode(String s) {
    final m = jsonDecode(s) as Map;
    if (m['app'] != 'miaozai') throw const FormatException('对方不是喵载');
    final h = m['handoff'];
    return LanPayload(
      '${m['backup'] ?? ''}',
      h is Map ? Map<String, dynamic>.from(h) : null,
    );
  }
}

/// 播放页关掉时记下来，给「接着看」用
Future<void> saveLastPlay(Map<String, dynamic> m) =>
    Store.I.setStr('lastPlay', jsonEncode(m));

Map<String, dynamic>? lastPlay() {
  try {
    final s = Store.I.str('lastPlay');
    return s.isEmpty ? null : Map<String, dynamic>.from(jsonDecode(s) as Map);
  } catch (_) {
    return null;
  }
}

const _codeAbc = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789'; // 32 个，去掉 0 O 1 I
const pairCodeLen = 8;

String newPairCode([Random? r]) {
  final g = r ?? Random.secure();
  return List.generate(
    pairCodeLen,
    (_) => _codeAbc[g.nextInt(_codeAbc.length)],
  ).join();
}

/// 用户输入的配对码：去空格、转大写
String normCode(String c) => c.replaceAll(RegExp(r'[\s-]'), '').toUpperCase();

bool _sameCode(String a, String b) {
  final x = utf8.encode(a), y = utf8.encode(b);
  var d = x.length ^ y.length;
  for (var i = 0; i < max(x.length, y.length); i++) {
    d |= (i < x.length ? x[i] : 0) ^ (i < y.length ? y[i] : 0);
  }
  return d == 0;
}

const _kdfRounds = 20000;

List<int> _pbkdf2(String code, List<int> salt, int block) {
  final h = Hmac(sha256, utf8.encode(code));
  var u = h.convert([...salt, 0, 0, 0, block]).bytes;
  final out = List<int>.of(u);
  for (var i = 1; i < _kdfRounds; i++) {
    u = h.convert(u).bytes;
    for (var j = 0; j < out.length; j++) {
      out[j] ^= u[j];
    }
  }
  return out;
}

List<int> _stream(List<int> key, List<int> data) {
  final h = Hmac(sha256, key);
  final out = Uint8List(data.length);
  for (var i = 0, n = 0; i < data.length; n++) {
    final ks = h.convert([
      n >> 24 & 255,
      n >> 16 & 255,
      n >> 8 & 255,
      n & 255,
    ]).bytes;
    for (var j = 0; j < ks.length && i < data.length; j++, i++) {
      out[i] = data[i] ^ ks[j];
    }
  }
  return out;
}

/// 加密后发出去的样子：{"app":"miaozai","v":2,"s":盐,"c":密文,"t":校验}
String lanSeal(String plain, String code, [Random? r]) {
  final g = r ?? Random.secure();
  final salt = List.generate(16, (_) => g.nextInt(256));
  final ek = _pbkdf2(code, salt, 1), mk = _pbkdf2(code, salt, 2);
  final ct = _stream(ek, utf8.encode(plain));
  final tag = Hmac(sha256, mk).convert([...salt, ...ct]).bytes;
  return jsonEncode({
    'app': 'miaozai',
    'v': 2,
    's': base64Encode(salt),
    'c': base64Encode(ct),
    't': base64Encode(tag),
  });
}

String lanOpen(String sealed, String code) {
  final Map m;
  try {
    m = jsonDecode(sealed) as Map;
  } catch (_) {
    throw const FormatException('对方发来的不是喵载的数据');
  }
  if (m['app'] != 'miaozai') throw const FormatException('对方不是喵载');
  if (m['v'] != 2) throw const FormatException('对方的喵载太旧了，两边都升到 1.4 再试');
  final salt = base64Decode('${m['s']}'), ct = base64Decode('${m['c']}');
  final ek = _pbkdf2(code, salt, 1), mk = _pbkdf2(code, salt, 2);
  final tag = Hmac(sha256, mk).convert([...salt, ...ct]).bytes;
  if (!_sameCode(base64Encode(tag), '${m['t']}')) {
    throw const FormatException('校验没过：配对码不对，或者数据在路上被改过');
  }
  return utf8.decode(_stream(ek, ct));
}

class LanSender {
  HttpServer? _srv;
  Timer? _stop;
  int _bad = 0;
  String code = '';
  void Function(String msg)? onEvent;

  bool get running => _srv != null;
  int get port => _srv?.port ?? 0;

  /// 本机在局域网里的地址（可能有好几个）
  static Future<List<String>> localIps() async {
    final out = <String>[];
    for (final i in await NetworkInterface.list(
      type: InternetAddressType.IPv4,
    )) {
      if (Plat.ios && !wifiOnIos(i.name)) continue;
      for (final a in i.addresses) {
        if (!a.isLoopback && !a.isLinkLocal) out.add(a.address);
      }
    }
    return out;
  }

  /// iPhone 上哪块网卡能让同一个 Wi-Fi 里的设备连过来：en 是 Wi-Fi，bridge 是自己开的热点。
  /// 手机流量、VPN 的地址别的设备连不上，写出来只会让人白试
  static bool wifiOnIos(String name) =>
      name.startsWith('en') || name.startsWith('bridge');

  Future<void> start() async {
    await stop();
    code = newPairCode();
    _bad = 0;
    final s = await HttpServer.bind(
      InternetAddress.anyIPv4,
      38917,
      shared: true,
    ).catchError((_) => HttpServer.bind(InternetAddress.anyIPv4, 0));
    _srv = s;
    _stop = Timer(const Duration(minutes: 10), stop);
    s.listen(_handle);
  }

  Future<void> _handle(HttpRequest q) async {
    final res = q.response;
    final from = q.connectionInfo?.remoteAddress;
    try {
      if (from == null || !(from.isLoopback || _isLan(from.address))) {
        res.statusCode = 403; // 只认同一局域网 / 本机
      } else if (q.uri.path != '/miaozai' || q.method != 'GET') {
        res.statusCode = 404;
      } else if (code.isEmpty ||
          !_sameCode(normCode(q.headers.value('x-miaozai-code') ?? ''), code)) {
        res.statusCode = 403;
        if (++_bad >= 5) {
          onEvent?.call('配对码错了 5 次，已经停止');
          unawaited(stop());
        }
      } else {
        final used = code;
        code = ''; // 用一次就作废
        final body = lanSeal(
          LanPayload(utf8.decode(Backup.exportBytes()), lastPlay()).encode(),
          used,
        );
        res.headers.contentType = ContentType.json;
        res.write(body);
        onEvent?.call('${from.address} 已经拿到了，发送已停止');
        unawaited(Future.delayed(const Duration(milliseconds: 300), stop));
      }
    } catch (_) {
      res.statusCode = 500;
    }
    await res.close();
  }

  Future<void> stop() async {
    _stop?.cancel();
    _stop = null;
    final s = _srv;
    _srv = null;
    await s?.close(force: true);
  }
}

/// 从另一台设备拿。addr 形如 192.168.1.5:38917
Future<LanPayload> lanFetch(String addr, String code) async {
  var a = addr.trim();
  if (!a.contains(':')) a = '$a:38917';
  final k = normCode(code);
  final uri = Uri.parse('http://$a/miaozai');
  if (!_isLan(uri.host)) throw const FormatException('只能连同一个局域网里的设备');
  final c = HttpClient()..connectionTimeout = const Duration(seconds: 6);
  try {
    final rq = await c.getUrl(uri);
    rq.headers.set('x-miaozai-code', k);
    final rs = await rq.close().timeout(const Duration(seconds: 15));
    if (rs.statusCode == 403) throw const FormatException('配对码不对，或者对方已经发过一次了');
    if (rs.statusCode != 200) throw FormatException('对方回了 ${rs.statusCode}');
    final text = await rs.transform(utf8.decoder).join();
    return LanPayload.decode(lanOpen(text, k));
  } finally {
    c.close(force: true);
  }
}

/// 只允许私有网段（10.x、172.16-31.x、192.168.x）
bool _isLan(String host) {
  final p = host.split('.').map(int.tryParse).toList();
  if (p.length != 4 || p.any((e) => e == null || e < 0 || e > 255))
    return false;
  return p[0] == 10 ||
      (p[0] == 172 && p[1]! >= 16 && p[1]! <= 31) ||
      (p[0] == 192 && p[1] == 168);
}

bool isLanHostForTest(String h) => _isLan(h);
