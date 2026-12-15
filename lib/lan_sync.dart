// v1.3：局域网同步。不用任何服务器：一台设备开「发送」，另一台在同一个 Wi-Fi 下输入
// 它显示的地址和 6 位配对码，就能拿到设置（和备份里的内容一样，不含登录信息）
// 和「接着看」（对方最后在 App 里看的视频和进度）。
//  - 只在这个页面开着时监听，10 分钟后或关页面自动停
//  - 配对码错 5 次就停，防止同网段的人乱试
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'backup.dart';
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

String newPairCode([Random? r]) {
  final g = r ?? Random.secure();
  return List.generate(6, (_) => g.nextInt(10)).join();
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
      for (final a in i.addresses) {
        if (!a.isLoopback && !a.isLinkLocal) out.add(a.address);
      }
    }
    return out;
  }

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
    try {
      if (q.uri.path != '/miaozai' || q.method != 'GET') {
        res.statusCode = 404;
      } else if (q.uri.queryParameters['code'] != code) {
        res.statusCode = 403;
        if (++_bad >= 5) {
          onEvent?.call('配对码错了 5 次，已经停止');
          unawaited(stop());
        }
      } else {
        final body = LanPayload(
          utf8.decode(Backup.exportBytes()),
          lastPlay(),
        ).encode();
        res.headers.contentType = ContentType.json;
        res.write(body);
        onEvent?.call(
          '${q.connectionInfo?.remoteAddress.address ?? '对方'} 已经拿到了',
        );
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
  final uri = Uri.parse(
    'http://$a/miaozai?code=${Uri.encodeQueryComponent(code.trim())}',
  );
  if (!_isLan(uri.host)) throw const FormatException('只能连同一个局域网里的设备');
  final c = HttpClient()..connectionTimeout = const Duration(seconds: 6);
  try {
    final rq = await c.getUrl(uri);
    final rs = await rq.close().timeout(const Duration(seconds: 15));
    if (rs.statusCode == 403) throw const FormatException('配对码不对');
    if (rs.statusCode != 200) throw FormatException('对方回了 ${rs.statusCode}');
    final text = await rs.transform(utf8.decoder).join();
    return LanPayload.decode(text);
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
