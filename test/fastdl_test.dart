import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:bili_helper/fastdl.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

/// 本地假 CDN：支持 / 不支持 Range、可以故意拖慢
class FakeCdn {
  final Uint8List data;
  bool ranged;
  int chunk;
  Duration delay;
  int requests = 0;
  final ranges = <String>[];
  late HttpServer _srv;

  FakeCdn(
    this.data, {
    this.ranged = true,
    this.chunk = 64 * 1024,
    this.delay = Duration.zero,
  });

  String get url => 'http://127.0.0.1:${_srv.port}/v.m4s';

  Future<void> start() async {
    _srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _srv.listen(_handle);
  }

  Future<void> stop() => _srv.close(force: true);

  Future<void> _handle(HttpRequest q) async {
    requests++;
    final res = q.response;
    try {
      final range = q.headers.value('range');
      var a = 0, b = data.length - 1;
      if (ranged && range != null) {
        ranges.add(range);
        final m = RegExp(r'bytes=(\d+)-(\d*)').firstMatch(range)!;
        a = int.parse(m[1]!);
        if (m[2]!.isNotEmpty) b = int.parse(m[2]!).clamp(0, data.length - 1);
        res.statusCode = 206;
        res.headers.set('content-range', 'bytes $a-$b/${data.length}');
      } else {
        res.statusCode = 200;
      }
      res.contentLength = b - a + 1;
      for (var p = a; p <= b; p += chunk) {
        final e = (p + chunk - 1).clamp(0, b);
        res.add(Uint8List.sublistView(data, p, e + 1));
        await res.flush();
        if (delay > Duration.zero) await Future.delayed(delay);
      }
      await res.close();
    } catch (_) {
      // 客户端主动断开
    }
  }
}

Uint8List _payload(int n) =>
    Uint8List.fromList(List.generate(n, (i) => (i * 31 + (i >> 8)) & 0xff));

void main() {
  group('纯函数', () {
    test('planSegments', () {
      expect(planSegments(0, 4), isEmpty);
      expect(planSegments(100, 4, minChunk: 1000), [(0, 99)]); // 太小不切
      expect(planSegments(4000, 4, minChunk: 1000), [
        (0, 999),
        (1000, 1999),
        (2000, 2999),
        (3000, 3999),
      ]);
      expect(planSegments(4003, 3, minChunk: 1000), [
        (0, 1333),
        (1334, 2667),
        (2668, 4002),
      ]);
      expect(planSegments(2500, 8, minChunk: 1000), [(0, 1249), (1250, 2499)]);
    });

    test('parseContentRange', () {
      expect(parseContentRange('bytes 0-0/12345'), (0, 0, 12345));
      expect(parseContentRange('bytes 100-199/*'), (100, 199, -1));
      expect(parseContentRange(null), isNull);
      expect(parseContentRange('items 0-1/2'), isNull);
    });

    test('takeSeg：先领空闲段，再劈最慢的', () {
      final segs = [Seg(0, 999)..owned = true, Seg(1000, 1999)];
      expect(takeSeg(segs, minChunk: 100), same(segs[1]));
      segs[1].owned = true;
      segs[0].speed = 1000; // 段 0 快
      segs[1].speed = 10; // 段 1 慢 → 劈它
      final n = takeSeg(segs, minChunk: 100)!;
      expect((n.start, n.end), (1500, 1999));
      expect(segs[1].end, 1499);
      expect(segs.length, 3);
      expect(segs[2], same(n));
    });

    test('takeSeg：剩的太少不劈', () {
      final segs = [Seg(0, 150)..owned = true];
      expect(takeSeg(segs, minChunk: 100), isNull);
    });
  });

  group('FastDownloader', () {
    late Directory tmp;
    late Dio dio;
    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('bh_fastdl_');
      dio = Dio();
    });
    tearDown(() async {
      dio.close(force: true);
      try {
        await tmp.delete(recursive: true);
      } catch (_) {}
    });

    test('多连接分段下载，内容一致', () async {
      final data = _payload(1000 * 1000 + 7);
      final cdn = FakeCdn(data);
      await cdn.start();
      try {
        final path = '${tmp.path}/a.m4s';
        var last = 0;
        final d = FastDownloader(
          dio: dio,
          urls: [cdn.url],
          path: path,
          conns: 4,
          minChunk: 100 * 1000,
          slowBytesPerSec: 0,
          onProgress: (g, t) => last = g,
        );
        await d.run();
        expect(d.ranged, isTrue);
        expect(d.usedConns, 4);
        expect(await File(path).readAsBytes(), data);
        expect(last, data.length);
        expect(File(d.statePath).existsSync(), isFalse);
      } finally {
        await cdn.stop();
      }
    });

    test('服务器不支持 Range：退回单连接', () async {
      final data = _payload(300 * 1000);
      final cdn = FakeCdn(data, ranged: false);
      await cdn.start();
      try {
        final path = '${tmp.path}/b.m4s';
        final d = FastDownloader(
          dio: dio,
          urls: [cdn.url],
          path: path,
          conns: 4,
          minChunk: 10 * 1000,
        );
        await d.run();
        expect(d.ranged, isFalse);
        expect(await File(path).readAsBytes(), data);
      } finally {
        await cdn.stop();
      }
    });

    test('第一个地址坏了换备用地址', () async {
      final data = _payload(200 * 1000);
      final cdn = FakeCdn(data);
      await cdn.start();
      final bad = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      bad.listen((q) {
        q.response.statusCode = 404;
        q.response.close();
      });
      try {
        final path = '${tmp.path}/c.m4s';
        final d = FastDownloader(
          dio: dio,
          urls: ['http://127.0.0.1:${bad.port}/x', cdn.url],
          path: path,
          conns: 2,
          minChunk: 50 * 1000,
          slowBytesPerSec: 0,
        );
        await d.run();
        expect(await File(path).readAsBytes(), data);
      } finally {
        await bad.close(force: true);
        await cdn.stop();
      }
    });

    test('全部 404 报错', () async {
      final bad = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      bad.listen((q) {
        q.response.statusCode = 404;
        q.response.close();
      });
      try {
        final d = FastDownloader(
          dio: dio,
          urls: ['http://127.0.0.1:${bad.port}/x'],
          path: '${tmp.path}/d',
        );
        await expectLater(
          d.run(),
          throwsA(isA<DlError>().having((e) => e.code, 'code', 404)),
        );
      } finally {
        await bad.close(force: true);
      }
    });

    test('中途取消后续传：不重下已完成的部分', () async {
      final data = _payload(800 * 1000);
      final cdn = FakeCdn(
        data,
        chunk: 16 * 1000,
        delay: const Duration(milliseconds: 15),
      );
      await cdn.start();
      try {
        final path = '${tmp.path}/e.m4s';
        final tok = CancelToken();
        var got1 = 0;
        final d1 = FastDownloader(
          dio: dio,
          urls: [cdn.url],
          path: path,
          conns: 4,
          minChunk: 100 * 1000,
          slowBytesPerSec: 0,
          cancel: tok,
          onProgress: (g, t) {
            got1 = g;
            if (g > 250 * 1000 && !tok.isCancelled) tok.cancel();
          },
        );
        await expectLater(
          d1.run(),
          throwsA(
            isA<DioException>().having(
              (e) => e.type,
              'type',
              DioExceptionType.cancel,
            ),
          ),
        );
        expect(File(d1.statePath).existsSync(), isTrue);
        expect(got1, lessThan(data.length));

        cdn.delay = Duration.zero;
        cdn.ranges.clear();
        var first = -1;
        final d2 = FastDownloader(
          dio: dio,
          urls: [cdn.url],
          path: path,
          conns: 4,
          minChunk: 100 * 1000,
          slowBytesPerSec: 0,
          onProgress: (g, t) {
            if (first < 0) first = g;
          },
        );
        await d2.run();
        expect(d2.resumed, isTrue);
        expect(first, greaterThan(0)); // 一开始就带着上次的进度
        // 续传时不会再从各段起点请求（除了探测用的 0-0）
        expect(
          cdn.ranges.where((r) => r != 'bytes=0-0' && r.startsWith('bytes=0-')),
          isEmpty,
        );
        expect(await File(path).readAsBytes(), data);
        expect(File(d2.statePath).existsSync(), isFalse);
      } finally {
        await cdn.stop();
      }
    });

    test('文件大小变了就不续传', () async {
      final data = _payload(300 * 1000);
      final cdn = FakeCdn(data);
      await cdn.start();
      try {
        final path = '${tmp.path}/f.m4s';
        File(path).writeAsBytesSync(Uint8List(100));
        File(
          '$path.part.json',
        ).writeAsStringSync('{"total":100,"segs":[{"s":0,"e":99,"p":50}]}');
        final d = FastDownloader(
          dio: dio,
          urls: [cdn.url],
          path: path,
          conns: 2,
          minChunk: 50 * 1000,
          slowBytesPerSec: 0,
        );
        await d.run();
        expect(d.resumed, isFalse);
        expect(await File(path).readAsBytes(), data);
      } finally {
        await cdn.stop();
      }
    });

    test('removePartial', () async {
      final p = '${tmp.path}/g';
      File(p).writeAsStringSync('x');
      File('$p.part.json').writeAsStringSync('{}');
      await removePartial(p);
      expect(File(p).existsSync(), isFalse);
      expect(File('$p.part.json').existsSync(), isFalse);
    });
  });
}
