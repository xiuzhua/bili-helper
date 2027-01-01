// iPhone 版在线播放用的本机小中转。
//
// 系统播放器直接放 B站 的音轨会碰到两个麻烦：地址是 .m4s，它认不出是什么；
// 要带的请求头（Referer）也没有正式的给法。所以在手机自己身上开个小口子：
//   播放器 → http://127.0.0.1:端口/<随机钥匙>/x.m4a → B站 的服务器
// 名字、类型都改成它认识的，请求头由这里带上；一条线路不行就换下一条，
// 断在半截会从断的地方接着要，地址过期了就重新问 B站 拿。
//
// 只听本机（别的设备连不进来），钥匙每首随机，只转喵载自己登记过的地址。
// 在放歌的时候系统不会停掉喵载，所以锁屏也接着转；停太久系统会把口子收走，回来时用同一个端口重开。
import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;

import 'clip.dart';
import 'fastdl.dart' show parseContentRange;

class _Reg {
  _Reg(this.urls, this.headers, this.mime, this.again);
  List<String> urls;
  final Map<String, String> headers;
  final String mime;

  /// 地址都不行了，重新拿一遍
  final Future<List<String>> Function()? again;
  int good = 0; // 上次能用的是第几条
  DateTime? renewed;
  Future<void>? renewing; // 正在重新拿：同时来的几个一起等，不各拿各的
  double? sec;
}

/// 那边的一次回话
class _Up {
  _Up(this.r, this.start, this.end, this.total, {this.none = false});
  final HttpClientResponse r;
  final int start, end, total;
  final bool none; // 416：要的那段超出文件了

  void drop() => r.listen((_) {}, onError: (_) {}).cancel().ignore();
}

class LoopMedia {
  LoopMedia._();
  static final LoopMedia I = LoopMedia._();

  static const _max = 3000;

  HttpServer? _srv;
  HttpClient? _http;
  int _port = 0;
  final _regs = <String, _Reg>{};
  final _rnd = Random.secure();
  Future<void>? _busy;

  int get port => _port;

  HttpClient get _client => _http ??= HttpClient()
    ..connectionTimeout = const Duration(seconds: 10)
    ..autoUncompress = false
    ..userAgent = null;

  String _key() => [
    for (var i = 0; i < 16; i++)
      _rnd.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ].join();

  /// 登记一个，返回给播放器用的本机地址。[urls] 是同一个文件的几条线路
  Future<Uri> add(
    List<String> urls, {
    Map<String, String> headers = const {},
    String ext = 'm4a',
    String mime = '',
    Future<List<String>> Function()? again,
  }) async {
    if (urls.isEmpty) throw StateError('没有地址');
    await wake(open: true);
    if (_srv == null) throw StateError('本机中转没开成');
    if (_regs.length >= _max) _regs.remove(_regs.keys.first);
    final k = _key();
    _regs[k] = _Reg(
      [...urls],
      {...headers},
      mime.isNotEmpty ? mime : (ext == 'mp4' ? 'video/mp4' : 'audio/mp4'),
      again,
    );
    return Uri.parse('http://127.0.0.1:$_port/$k/x.$ext');
  }

  /// 看看口子还在不在，不在就用原来的端口重开。切回 App、点播放时调；没用过就什么都不做
  Future<void> wake({bool open = false}) {
    if (_srv == null && !open && _regs.isEmpty) return Future.value();
    return _busy ??= _wake().whenComplete(() => _busy = null);
  }

  Future<void> _wake() async {
    if (_srv != null && await _alive()) return;
    final old = _srv;
    _srv = null;
    if (old != null) {
      _http?.close(force: true);
      _http = null;
      try {
        await old.close(force: true).timeout(const Duration(seconds: 2));
      } catch (_) {
        // 反正已经坏了
      }
    }
    try {
      HttpServer s;
      try {
        s = await HttpServer.bind(InternetAddress.loopbackIPv4, _port);
      } catch (_) {
        s = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      }
      _port = s.port;
      _srv = s;
      s.listen((q) => unawaited(_serve(q)), onError: (_) {});
    } catch (_) {
      _srv = null; // 开不了，用的地方自己换别的办法
    }
  }

  Future<bool> _alive() async {
    try {
      final s = await Socket.connect(
        InternetAddress.loopbackIPv4,
        _port,
        // 口子没了会马上被拒；给长一点，免得刚切回来正忙时把好好的也当坏的关掉
        timeout: const Duration(seconds: 3),
      );
      s.destroy();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// 假装口子被系统收走了
  @visibleForTesting
  Future<void> loseForTest() async => _srv?.close(force: true);

  /// 全关掉（测试用）
  Future<void> stop() async {
    _regs.clear();
    _http?.close(force: true);
    _http = null;
    final s = _srv;
    _srv = null;
    await s?.close(force: true);
  }

  // ---------------- 转 ----------------

  static Future<void> _end(HttpResponse res, int code) async {
    res.statusCode = code;
    res.contentLength = 0;
    await res.close();
  }

  Future<void> _serve(HttpRequest q) async {
    final res = q.response;
    try {
      final seg = q.uri.pathSegments;
      final g = seg.length == 2 ? _regs[seg.first] : null;
      if (g == null) return await _end(res, HttpStatus.notFound);
      final head = q.method == 'HEAD';
      if (!head && q.method != 'GET') {
        return await _end(res, HttpStatus.methodNotAllowed);
      }
      await _forward(q, res, g, head);
    } catch (_) {
      try {
        await _end(res, HttpStatus.badGateway);
      } catch (_) {
        // 播放器已经走了，或者话说到一半：断开就行
      }
    }
  }

  Future<void> _forward(
    HttpRequest q,
    HttpResponse res,
    _Reg g,
    bool head,
  ) async {
    final m = RegExp(
      r'^bytes=(\d+-\d*|-\d+)$',
    ).firstMatch((q.headers.value('range') ?? '').replaceAll(' ', ''));
    final part = m != null;
    final want = m?[1] ?? '0-'; // 要哪段。没说就是全要
    // 问那边时一律带上范围，这样总能知道一共多大
    final ask = head ? 'bytes=0-0' : 'bytes=$want';
    final up = await _open(g, ask);
    if (up == null) return await _end(res, HttpStatus.badGateway);
    if (up.none) {
      up.drop();
      if (up.total > 0) {
        res.headers.set('content-range', 'bytes */${up.total}');
      }
      return await _end(res, HttpStatus.requestedRangeNotSatisfiable);
    }
    if (head) {
      // 只问大小：HttpResponse 不让「说了多大却一个字节不给」，自己写这几行
      up.drop();
      final s = await res.detachSocket(writeHeaders: false);
      s.write(
        'HTTP/1.1 200 OK\r\nContent-Type: ${g.mime}\r\nAccept-Ranges: bytes\r\n'
        '${up.total > 0 ? 'Content-Length: ${up.total}\r\n' : ''}Connection: close\r\n\r\n',
      );
      await s.flush();
      await s.close();
      return;
    }
    res.headers
      ..set('content-type', g.mime)
      ..set('accept-ranges', 'bytes')
      ..set('cache-control', 'no-store');
    final a = up.start;
    var b = up.end;
    // 那边不理会范围、整个给过来的话，只转要的那一段
    final to = want.startsWith('-') ? null : int.tryParse(want.split('-').last);
    if (to != null && to < b) b = to;
    res.statusCode = part ? HttpStatus.partialContent : HttpStatus.ok;
    if (part) {
      res.headers.set(
        'content-range',
        'bytes $a-$b/${up.total > 0 ? up.total : '*'}',
      );
    }
    res.contentLength = b - a + 1;
    res.bufferOutput = false;
    await _pump(res, g, up, a, b);
  }

  /// 一边收一边给。断在半截就从断的地方接着要，换一条线路
  Future<void> _pump(HttpResponse res, _Reg g, _Up first, int a, int b) async {
    var gone = false;
    unawaited(
      res.done.then<void>((_) => gone = true, onError: (_) => gone = true),
    );
    _Up? up = first;
    var at = a, fails = 0;
    while (at <= b && !gone) {
      if (up == null) {
        if (++fails > 4) break;
        // 换网、进电梯断几秒很常见：越等越久，一共等 7 秒多，别一下子就说放不了
        if (fails > 1) {
          await Future<void>.delayed(
            Duration(milliseconds: 500 << min(fails - 1, 3)),
          );
          if (gone || res.connectionInfo == null) break;
        }
        up = await _open(g, 'bytes=$at-$b');
        if (up == null) continue;
        // 大小变了就不是同一个文件，接上去会坏
        if (up.none ||
            up.start != at ||
            first.total > 0 && up.total > 0 && up.total != first.total) {
          up.drop();
          up = null;
          g.good = (g.good + 1) % g.urls.length;
          continue;
        }
      }
      try {
        await for (final c in up.r.timeout(const Duration(seconds: 20))) {
          if (gone) break;
          final room = b - at + 1;
          try {
            res.add(c.length > room ? c.sublist(0, room) : c);
            await res.flush(); // 播放器不急着要，就慢点收
            // 播放器挂断了上面也不报错，要自己看：不然会把整个文件白下完
            if (res.connectionInfo == null) gone = true;
          } catch (_) {
            gone = true;
            break;
          }
          at += min(c.length, room);
          fails = 0;
          if (at > b) break;
        }
      } catch (_) {
        // 这条线路断了，下面换一条
      }
      up = null;
      if (at <= b && !gone) g.good = (g.good + 1) % g.urls.length;
    }
    await res.close();
  }

  /// 线路挨个试；都不行就重新拿一遍地址再试一圈
  Future<_Up?> _open(_Reg g, String range) async {
    for (var round = 0; round < 2; round++) {
      final urls = g.urls; // 试到一半别的请求可能换了一批新的
      final n = urls.length, from = g.good;
      for (var k = 0; k < n; k++) {
        final i = (from + k) % n;
        final up = await _try(g, urls[i], range);
        if (up != null) {
          if (identical(urls, g.urls)) g.good = i;
          return up;
        }
      }
      if (round > 0) break;
      if (identical(urls, g.urls)) {
        await (g.renewing ??= _renew(g).whenComplete(() => g.renewing = null));
      }
    }
    return null;
  }

  Future<void> _renew(_Reg g) async {
    final f = g.again;
    final t = g.renewed;
    if (f == null) return;
    if (t != null && DateTime.now().difference(t).inSeconds < 30) return;
    g.renewed = DateTime.now();
    try {
      final l = await f().timeout(const Duration(seconds: 20));
      if (l.isEmpty) return;
      g.urls = [...l];
      g.good = 0;
    } catch (_) {
      // 没网之类的，接着用旧的试
    }
  }

  Future<_Up?> _try(_Reg g, String url, String range) async {
    HttpClientRequest? rq;
    try {
      rq = await _client
          .getUrl(Uri.parse(url))
          .timeout(const Duration(seconds: 12));
      g.headers.forEach(rq.headers.set);
      rq.headers
        ..set('accept-encoding', 'identity')
        ..set('range', range);
      final r = await rq.close().timeout(const Duration(seconds: 15));
      final cr = parseContentRange(r.headers.value('content-range'));
      if (r.statusCode == 206 && cr != null) {
        return _Up(r, cr.$1, cr.$2, cr.$3);
      }
      if (r.statusCode == 416) {
        final t = RegExp(
          r'\*/(\d+)',
        ).firstMatch(r.headers.value('content-range') ?? '')?[1];
        return _Up(r, 0, 0, int.tryParse(t ?? '') ?? -1, none: true);
      }
      // 不认范围、整个给过来：要的是开头才能用
      if (r.statusCode == 200 &&
          range.startsWith('bytes=0-') &&
          r.contentLength > 0) {
        return _Up(r, 0, r.contentLength - 1, r.contentLength);
      }
      _Up(r, 0, 0, 0).drop();
    } catch (_) {
      rq?.abort();
    }
    return null;
  }

  // ---------------- 别的 ----------------

  /// 这个文件自己写着有多长（秒），从开头的分片索引里算；没有索引是 null。
  /// 系统播放器读这种一片一片的文件，报出来的总长有时不对，拿这个比一比
  Future<double?> secondsOf(Uri u) async {
    final seg = u.pathSegments;
    final g = seg.length == 2 ? _regs[seg.first] : null;
    if (g == null) return null;
    if (g.sec != null) return g.sec;
    try {
      final up = await _open(g, 'bytes=0-65535');
      if (up == null) return null;
      if (up.none) {
        up.drop();
        return null;
      }
      final b = BytesBuilder(copy: false);
      await for (final c in up.r.timeout(const Duration(seconds: 15))) {
        b.add(c);
        if (b.length >= 65536) break;
      }
      return g.sec = sidxSeconds(b.takeBytes());
    } catch (_) {
      return null;
    }
  }

  /// 手机里带的 FFmpeg 不会 https：要读网上的视频（截一帧）也从这里走
  Future<List<String>> localize(List<String> args) async => [
    for (final a in args)
      if (a.startsWith('https://'))
        '${await add([a], headers: const {'Referer': 'https://www.bilibili.com/', 'User-Agent': 'Mozilla/5.0'}, ext: 'mp4')}'
      else
        a,
  ];
}

/// 文件开头这些字节里的分片索引一共多长（秒）
double? sidxSeconds(Uint8List b) {
  final d = ByteData.sublistView(b);
  var p = 0;
  while (p + 8 <= b.length) {
    final size = d.getUint32(p);
    if (String.fromCharCodes(b, p + 4, p + 8) == 'sidx') {
      if (size < 32 || p + size > b.length) return null;
      final l = parseSidx(Uint8List.sublistView(b, p, p + size), p);
      return l.isEmpty ? null : l.fold<double>(0, (a, r) => a + r.dur);
    }
    if (size < 8) return null;
    p += size;
  }
  return null;
}
