// v1.3.0：DLNA 投屏（投到电视 / 盒子）。纯 Dart：SSDP 找设备 + UPnP AVTransport 控制。
//
// B站 的视频地址要带 Referer 才给下，电视自己去拉会 403，所以手机上开一个小服务器：
// 电视找手机要，手机带上请求头去 B站 拿，再原样转给电视（在线预览那档 MP4）。
// 本地下载好的文件也从这个小服务器给电视，支持拖进度（Range）。
// 协议细节参考 UPnP AVTransport:1 规范，以及 PiliPalaX / pilipala 投屏的思路（代码是自己写的）。
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart' show visibleForTesting;

import 'native.dart';
import 'plat.dart';
import 'store.dart';

const _ssdpAddr = '239.255.255.250';
const _ssdpPort = 1900;
const avTransport = 'urn:schemas-upnp-org:service:AVTransport:1';

/// 一台能投的设备
class DlnaDevice {
  final String name;
  final String location; // 设备描述 xml 的地址
  final String controlUrl; // AVTransport 的控制地址（完整 URL）
  const DlnaDevice({
    required this.name,
    required this.location,
    required this.controlUrl,
  });

  String get host => Uri.tryParse(location)?.host ?? '';
}

/// SSDP 回复 → 头（键都转小写）
Map<String, String> parseSsdp(String resp) {
  final out = <String, String>{};
  for (final l in const LineSplitter().convert(resp)) {
    final i = l.indexOf(':');
    if (i <= 0) continue;
    out[l.substring(0, i).trim().toLowerCase()] = l.substring(i + 1).trim();
  }
  return out;
}

String _tag(String xml, String name) {
  final m = RegExp(
    '<(?:[a-zA-Z0-9]+:)?$name[^>]*>([\\s\\S]*?)</(?:[a-zA-Z0-9]+:)?$name>',
  ).firstMatch(xml);
  return m == null ? '' : _unescape(m[1]!.trim());
}

String _unescape(String s) => s
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&quot;', '"')
    .replaceAll('&apos;', "'")
    .replaceAll('&amp;', '&');

String xmlEscape(String s) => s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&apos;');

/// 设备描述 xml → 设备（没有 AVTransport 的返回 null）
DlnaDevice? parseDescription(String xml, String location) {
  final services = RegExp(r'<service>([\s\S]*?)</service>').allMatches(xml);
  String control = '';
  for (final s in services) {
    final body = s[1]!;
    if (_tag(
      body,
      'serviceType',
    ).startsWith('urn:schemas-upnp-org:service:AVTransport')) {
      control = _tag(body, 'controlURL');
      break;
    }
  }
  if (control.isEmpty) return null;
  final base = _tag(xml, 'URLBase');
  final root = Uri.parse(base.isNotEmpty ? base : location);
  final url = root.resolve(control).toString();
  final name = _tag(xml, 'friendlyName');
  return DlnaDevice(
    name: name.isEmpty ? (Uri.tryParse(location)?.host ?? '电视') : name,
    location: location,
    controlUrl: url,
  );
}

// ---------------- iPhone 怎么找电视 ----------------
// 安卓、电脑是朝整个局域网喊一声（组播），电视自己应。iPhone 要苹果单独批准才许这么喊，
// 自己签名装的 App 批不到。所以改成拿着同一个 Wi-Fi 里的地址，一家一家去问。
// 有的电视只认喊话、不理单独问，那就找不到，得老实说

/// 手机在 Wi-Fi 里的地址。[nets] 是（网卡名, 地址）
String? pickLanIp(Iterable<(String, String)> nets, {bool? ios}) {
  final iphone = ios ?? Plat.ios;
  String? any;
  for (final (name, ip) in nets) {
    if (!isPrivateIp(ip)) continue;
    if (iphone) {
      // en0 是 Wi-Fi，bridge 是开给别人连的热点。流量（pdp_ip）、VPN（utun）也会给内网地址，不能当成 Wi-Fi
      if (name == 'en0') return ip;
      if (name.startsWith('en') || name.startsWith('bridge')) any ??= ip;
      continue;
    }
    if (name.startsWith('wlan') ||
        name.startsWith('ap') ||
        name.startsWith('eth')) {
      return ip;
    }
    any ??= ip;
  }
  return any;
}

/// 家里、宿舍里用的那几段地址
bool isPrivateIp(String ip) =>
    RegExp(r'^\d+\.\d+\.\d+\.\d+$').hasMatch(ip) &&
    (ip.startsWith('192.168.') ||
        ip.startsWith('10.') ||
        RegExp(r'^172\.(1[6-9]|2\d|3[01])\.').hasMatch(ip));

/// 同一个 Wi-Fi 里挨家挨户的地址，不算自己
List<String> neighbours(String ip) {
  final p = ip.split('.');
  final me = int.parse(p[3]);
  final top = ip.startsWith('172.20.10.') ? 14 : 254; // 自己开的热点就这么几个位置
  return [
    for (var i = 1; i <= top; i++)
      if (i != me) '${p[0]}.${p[1]}.${p[2]}.$i',
  ];
}

const _tvKey = 'castHosts';

/// 投成功过的电视，下次先问它们
Future<void> rememberTv(String location) async {
  final l = Store.I.list(_tvKey);
  await Store.I.setList(_tvKey, [
    location,
    for (final x in l)
      if (x != location) x,
  ].take(5).toList());
}

/// 单独问一家：你能投屏吗。应了就把介绍页的地址交给 [got]。
/// 每家用一个自己的口子：问一个没人的地址，系统会报错，Dart 会顺手把口子关掉，
/// 大家共用一个的话，后面的就全问不成了
@visibleForTesting
Future<void> knock(
  String ip,
  void Function(String location) got, {
  int port = _ssdpPort,
  Duration wait = const Duration(milliseconds: 900),
}) async {
  RawDatagramSocket? sock;
  try {
    final s = sock = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    s.listen((e) {
      if (e != RawSocketEvent.read) return;
      final d = s.receive();
      if (d == null) return;
      final h = parseSsdp(utf8.decode(d.data, allowMalformed: true));
      final loc = h['location'] ?? '';
      if (loc.startsWith('http')) got(loc);
    }, onError: (Object _) {});
    // 有的电视认喊话时的那个名头，有的认自己的地址，两种都问一遍
    for (final (host, want) in [
      ('$_ssdpAddr:$_ssdpPort', avTransport),
      ('$ip:$port', 'urn:schemas-upnp-org:device:MediaRenderer:1'),
    ]) {
      s.send(
        utf8.encode(
          'M-SEARCH * HTTP/1.1\r\n'
          'HOST: $host\r\n'
          'MAN: "ssdp:discover"\r\n'
          'MX: 1\r\n'
          'ST: $want\r\n\r\n',
        ),
        InternetAddress(ip),
        port,
      );
      await Future.delayed(const Duration(milliseconds: 250));
    }
    await Future.delayed(wait);
  } catch (_) {
    // 这家问不了就算了，接着问别家
  } finally {
    sock?.close();
  }
}

Future<List<DlnaDevice>> _askAround(bool all) async {
  final ip = await CastServer.lanIp();
  if (ip == null) throw const SocketException('手机没连 Wi-Fi，找不了电视');
  List<DlnaDevice> sorted(Iterable<DlnaDevice?> l) {
    final m = <String, DlnaDevice>{};
    for (final d in l) {
      if (d != null) m[d.controlUrl] = d;
    }
    return m.values.toList()..sort((a, b) => a.name.compareTo(b.name));
  }

  final old = [
    for (final l in Store.I.list(_tvKey))
      if (isPrivateIp(Uri.tryParse(l)?.host ?? '')) l,
  ];
  final known = sorted(await Future.wait(old.map(_describe)));
  if (!all && known.isNotEmpty) return known;
  final locations = <String>{};
  final pending = <Future<DlnaDevice?>>[];
  void got(String l) {
    if (locations.length >= 64 || !isPrivateIp(Uri.tryParse(l)?.host ?? '')) {
      return;
    }
    if (locations.add(l)) pending.add(_describe(l));
  }

  // 老系统、有那张批准的，喊一声也行，顺便试试
  final todo = [_ssdpAddr, ...neighbours(ip)];
  // 一次 64 家：口子开太多，系统不给
  for (var i = 0; i < todo.length; i += 64) {
    await Future.wait(todo.skip(i).take(64).map((h) => knock(h, got)));
  }
  return sorted([...known, ...await Future.wait(pending)]);
}

/// 找局域网里能投屏的设备（大约 [wait] 秒）。
/// [all]：只有 iPhone 用，false = 投过的电视应了就不再挨个问
Future<List<DlnaDevice>> discoverDlna({
  Duration wait = const Duration(seconds: 4),
  bool all = true,
}) async {
  if (Plat.ios) return _askAround(all);
  await Native.multicastLock(true);
  final found = <String, DlnaDevice>{};
  final locations = <String>{};
  RawDatagramSocket? sock;
  try {
    sock = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    final msg = utf8.encode(
      'M-SEARCH * HTTP/1.1\r\n'
      'HOST: $_ssdpAddr:$_ssdpPort\r\n'
      'MAN: "ssdp:discover"\r\n'
      'MX: 3\r\n'
      'ST: $avTransport\r\n\r\n',
    );
    final pending = <Future<void>>[];
    sock.listen((e) {
      if (e != RawSocketEvent.read) return;
      final d = sock!.receive();
      if (d == null) return;
      final h = parseSsdp(utf8.decode(d.data, allowMalformed: true));
      final loc = h['location'] ?? '';
      if (!loc.startsWith('http') || !locations.add(loc)) return;
      pending.add(
        _describe(loc).then((dev) {
          if (dev != null) found[dev.controlUrl] = dev;
        }),
      );
    });
    for (var i = 0; i < 3; i++) {
      sock.send(msg, InternetAddress(_ssdpAddr), _ssdpPort);
      await Future.delayed(const Duration(milliseconds: 300));
    }
    await Future.delayed(wait);
    await Future.wait(
      pending,
    ).timeout(const Duration(seconds: 4), onTimeout: () => const []);
  } finally {
    sock?.close();
    await Native.multicastLock(false);
  }
  return found.values.toList()..sort((a, b) => a.name.compareTo(b.name));
}

Future<DlnaDevice?> _describe(String location) async {
  final c = HttpClient()..connectionTimeout = const Duration(seconds: 3);
  try {
    final req = await c.getUrl(Uri.parse(location));
    final res = await req.close().timeout(const Duration(seconds: 4));
    final body = await res
        .transform(utf8.decoder)
        .join()
        .timeout(const Duration(seconds: 4));
    return parseDescription(body, location);
  } catch (_) {
    return null;
  } finally {
    c.close(force: true);
  }
}

/// 「01:02:03」
String hms(Duration d) {
  final s = d.inSeconds.clamp(0, 359999);
  String two(int x) => x.toString().padLeft(2, '0');
  return '${two(s ~/ 3600)}:${two(s % 3600 ~/ 60)}:${two(s % 60)}';
}

Duration parseHms(String s) {
  final p = s
      .split('.')
      .first
      .split(':')
      .map((x) => int.tryParse(x) ?? 0)
      .toList();
  if (p.length != 3) return Duration.zero;
  return Duration(hours: p[0], minutes: p[1], seconds: p[2]);
}

/// SOAP 请求体
String soapEnvelope(String action, Map<String, String> args) {
  final b = StringBuffer()
    ..write('<?xml version="1.0" encoding="utf-8"?>')
    ..write(
      '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" '
      's:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/"><s:Body>',
    )
    ..write('<u:$action xmlns:u="$avTransport">');
  for (final e in args.entries) {
    b.write('<${e.key}>${xmlEscape(e.value)}</${e.key}>');
  }
  b.write('</u:$action></s:Body></s:Envelope>');
  return b.toString();
}

/// 告诉电视「这是个视频，叫什么」
String didlFor(String title, String url, String mime) =>
    '<DIDL-Lite xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/" '
    'xmlns:dc="http://purl.org/dc/elements/1.1/" '
    'xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/">'
    '<item id="0" parentID="-1" restricted="1">'
    '<dc:title>${xmlEscape(title)}</dc:title>'
    '<upnp:class>object.item.videoItem.movie</upnp:class>'
    '<res protocolInfo="http-get:*:$mime:*">${xmlEscape(url)}</res>'
    '</item></DIDL-Lite>';

/// 控制一台电视
class DlnaCtl {
  final DlnaDevice dev;
  DlnaCtl(this.dev);

  Future<String> _call(
    String action, [
    Map<String, String> args = const {},
  ]) async {
    final c = HttpClient()..connectionTimeout = const Duration(seconds: 4);
    try {
      final req = await c.postUrl(Uri.parse(dev.controlUrl));
      req.headers
        ..set('Content-Type', 'text/xml; charset="utf-8"')
        ..set('SOAPACTION', '"$avTransport#$action"');
      req.add(utf8.encode(soapEnvelope(action, {'InstanceID': '0', ...args})));
      final res = await req.close().timeout(const Duration(seconds: 8));
      final body = await res.transform(utf8.decoder).join();
      if (res.statusCode >= 300) {
        final why = _tag(body, 'errorDescription');
        throw HttpException(
          '电视拒绝了 $action（${res.statusCode}${why.isEmpty ? '' : '：$why'}）',
        );
      }
      return body;
    } finally {
      c.close();
    }
  }

  Future<void> load(
    String url,
    String title, {
    String mime = 'video/mp4',
  }) async {
    await _call('SetAVTransportURI', {
      'CurrentURI': url,
      'CurrentURIMetaData': didlFor(title, url, mime),
    });
    await play();
  }

  Future<void> play() => _call('Play', {'Speed': '1'});
  Future<void> pause() => _call('Pause');
  Future<void> stop() => _call('Stop');
  Future<void> seek(Duration to) =>
      _call('Seek', {'Unit': 'REL_TIME', 'Target': hms(to)});

  /// (已播, 总长)
  Future<(Duration, Duration)> position() async {
    final b = await _call('GetPositionInfo');
    return (parseHms(_tag(b, 'RelTime')), parseHms(_tag(b, 'TrackDuration')));
  }
}

/// 「bytes=100-」→ (100, null)；认不出 → null
(int, int?)? parseRange(String? h) {
  if (h == null) return null;
  final m = RegExp(r'bytes=(\d*)-(\d*)').firstMatch(h);
  if (m == null || (m[1]!.isEmpty && m[2]!.isEmpty)) return null;
  if (m[1]!.isEmpty) return (-int.parse(m[2]!), null); // 最后 N 字节
  return (int.parse(m[1]!), m[2]!.isEmpty ? null : int.parse(m[2]!));
}

/// 要投的东西：本地文件，或者要带请求头才能拿的在线地址
class CastSource {
  final String file;
  final List<String> urls;
  final Map<String, String> headers;
  final String mime;
  const CastSource.file(this.file, {this.mime = 'video/mp4'})
    : urls = const [],
      headers = const {};
  const CastSource.remote(this.urls, this.headers, {this.mime = 'video/mp4'})
    : file = '';
}

String mimeOfVideo(String path) {
  final p = path.toLowerCase();
  if (p.endsWith('.mkv')) return 'video/x-matroska';
  if (p.endsWith('.webm')) return 'video/webm';
  if (p.endsWith('.flv')) return 'video/x-flv';
  if (p.endsWith('.mp3')) return 'audio/mpeg';
  if (p.endsWith('.m4a')) return 'audio/mp4';
  return 'video/mp4';
}

/// 手机上给电视用的小服务器（只在投屏时开，退出投屏就关）
class CastServer {
  CastServer._();
  static final CastServer I = CastServer._();

  HttpServer? _srv;
  final Map<String, CastSource> _items = {};
  final _rnd = Random.secure();

  /// 局域网 IP（优先 Wi-Fi 那张网卡）
  static Future<String?> lanIp() async {
    final list = await NetworkInterface.list(type: InternetAddressType.IPv4);
    return pickLanIp([
      for (final n in list)
        for (final a in n.addresses)
          if (!a.isLoopback) (n.name, a.address),
    ]);
  }

  /// 登记一个东西，返回电视能访问的地址
  Future<String> serve(CastSource s) async {
    final ip = await lanIp();
    if (ip == null) throw const SocketException('手机没连 Wi-Fi，投不了');
    // iPhone 切出去久了，系统会把开着的口子收走，留着的也是坏的：每次投都重开
    if (Plat.ios) await close();
    final srv = _srv ??= await _start();
    final token = List.generate(
      16,
      (_) => _rnd.nextInt(16).toRadixString(16),
    ).join();
    _items
      ..clear()
      ..[token] = s;
    final ext = s.mime.contains('matroska') ? 'mkv' : 'mp4';
    return 'http://$ip:${srv.port}/v/$token.$ext';
  }

  Future<void> close() async {
    _items.clear();
    await _srv?.close(force: true);
    _srv = null;
  }

  Future<HttpServer> _start() async {
    final s = await HttpServer.bind(InternetAddress.anyIPv4, 0);
    s.listen(_handle, onError: (_) {});
    return s;
  }

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    try {
      final seg = req.uri.pathSegments;
      final token = seg.length == 2 && seg[0] == 'v'
          ? seg[1].split('.').first
          : '';
      final item = _items[token];
      if (item == null) {
        res.statusCode = HttpStatus.notFound;
        await res.close();
        return;
      }
      if (item.file.isNotEmpty) {
        await _sendFile(req, item);
      } else {
        await _proxy(req, item);
      }
    } catch (_) {
      try {
        await res.close();
      } catch (_) {}
    }
  }

  Future<void> _sendFile(HttpRequest req, CastSource item) async {
    final res = req.response;
    final f = File(item.file);
    final len = await f.length();
    res.headers
      ..set('Accept-Ranges', 'bytes')
      ..set('Content-Type', item.mime)
      ..set('transferMode.dlna.org', 'Streaming');
    final r = parseRange(req.headers.value('range'));
    var start = 0, end = len - 1;
    if (r != null) {
      start = r.$1 < 0 ? max(0, len + r.$1) : r.$1;
      end = min(r.$2 ?? len - 1, len - 1);
      if (start > end || start >= len) {
        res.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        res.headers.set('Content-Range', 'bytes */$len');
        await res.close();
        return;
      }
      res.statusCode = HttpStatus.partialContent;
      res.headers.set('Content-Range', 'bytes $start-$end/$len');
    }
    res.contentLength = end - start + 1;
    if (req.method == 'HEAD') {
      await res.close();
      return;
    }
    await res.addStream(f.openRead(start, end + 1));
    await res.close();
  }

  Future<void> _proxy(HttpRequest req, CastSource item) async {
    final res = req.response;
    final c = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      Object? last;
      for (final u in item.urls) {
        try {
          final up = await c.openUrl(
            req.method == 'HEAD' ? 'HEAD' : 'GET',
            Uri.parse(u),
          );
          item.headers.forEach(up.headers.set);
          final range = req.headers.value('range');
          if (range != null) up.headers.set('Range', range);
          final r = await up.close();
          if (r.statusCode >= 400) {
            last = HttpException('${r.statusCode}');
            await r.drain<void>();
            continue;
          }
          res.statusCode = r.statusCode;
          for (final h in const [
            'content-length',
            'content-range',
            'accept-ranges',
          ]) {
            final v = r.headers.value(h);
            if (v != null) res.headers.set(h, v);
          }
          res.headers
            ..set('Content-Type', item.mime)
            ..set('transferMode.dlna.org', 'Streaming');
          await res.addStream(r);
          await res.close();
          return;
        } catch (e) {
          last = e;
        }
      }
      res.statusCode = HttpStatus.badGateway;
      res.write('$last');
      await res.close();
    } finally {
      c.close();
    }
  }
}
