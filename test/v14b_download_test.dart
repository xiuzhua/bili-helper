// v1.4-B：下载系统的自动测试（断网续传、连接卡住、空间不够、FFmpeg 卡住、队列恢复、暂停）
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bili_helper/api.dart';
import 'package:bili_helper/batch.dart';
import 'package:bili_helper/dl_guard.dart';
import 'package:bili_helper/fastdl.dart';
import 'package:bili_helper/ff.dart';
import 'package:bili_helper/store.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Uint8List _payload(int n) =>
    Uint8List.fromList(List.generate(n, (i) => (i * 7 + (i >> 9)) & 0xff));

/// 手写 HTTP 的假 CDN：可以让前几个分段请求发一半就掐断，或者干脆不发数据（卡住）
class RawCdn {
  RawCdn(this.data);
  final Uint8List data;
  int cutFirst = 0; // 前几个分段请求：发一半就断
  int stallFirst = 0; // 前几个分段请求：只发响应头，不发数据
  int segRequests = 0;
  late ServerSocket _srv;
  final _held = <Socket>[];

  String get url => 'http://127.0.0.1:${_srv.port}/v.m4s';

  Future<void> start() async {
    _srv = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    _srv.listen(_handle);
  }

  Future<void> stop() async {
    for (final s in _held) {
      s.destroy();
    }
    await _srv.close();
  }

  Future<void> _handle(Socket s) async {
    final buf = <int>[];
    late final StreamSubscription<Uint8List> sub;
    sub = s.listen((d) async {
      buf.addAll(d);
      final head = latin1.decode(buf);
      if (!head.contains('\r\n\r\n')) return;
      await sub.cancel();
      final m = RegExp(
        r'range:\s*bytes=(\d+)-(\d*)',
        caseSensitive: false,
      ).firstMatch(head);
      var a = 0, b = data.length - 1;
      if (m != null) {
        a = int.parse(m[1]!);
        if (m[2]!.isNotEmpty) b = int.parse(m[2]!).clamp(0, data.length - 1);
      }
      final probe = a == 0 && b == 0;
      s.add(
        latin1.encode(
          'HTTP/1.1 206 Partial Content\r\n'
          'Content-Range: bytes $a-$b/${data.length}\r\n'
          'Content-Length: ${b - a + 1}\r\n'
          'Connection: close\r\n\r\n',
        ),
      );
      if (!probe) {
        segRequests++;
        if (stallFirst > 0) {
          stallFirst--;
          _held.add(s); // 不发数据，一直挂着
          return;
        }
        if (cutFirst > 0) {
          cutFirst--;
          s.add(Uint8List.sublistView(data, a, a + (b - a + 1) ~/ 2));
          await s.flush();
          s.destroy(); // 发一半就断
          return;
        }
      }
      s.add(Uint8List.sublistView(data, a, b + 1));
      await s.flush();
      await s.close();
    });
  }
}

void main() {
  group('下载：断网、卡住、空间', () {
    late Directory tmp;
    late Dio dio;
    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('bh_14b_');
      dio = Dio();
    });
    tearDown(() async {
      dio.close(force: true);
      try {
        await tmp.delete(recursive: true);
      } catch (_) {}
    });

    test('网络中途断开：自动重连接着下，内容一致', () async {
      final data = _payload(600 * 1000 + 3);
      final cdn = RawCdn(data)..cutFirst = 3;
      await cdn.start();
      try {
        final d = FastDownloader(
          dio: dio,
          urls: [cdn.url],
          path: '${tmp.path}/cut.m4s',
          conns: 3,
          minChunk: 100 * 1000,
          slowBytesPerSec: 0,
        );
        await d.run();
        expect(await File('${tmp.path}/cut.m4s').readAsBytes(), data);
        expect(cdn.segRequests, greaterThan(3)); // 断掉的段重新请求过
      } finally {
        await cdn.stop();
      }
    });

    test('连接卡住没数据：看门狗断开换连接，照样下完', () async {
      final data = _payload(200 * 1000);
      final cdn = RawCdn(data)..stallFirst = 1;
      await cdn.start();
      try {
        final d = FastDownloader(
          dio: dio,
          urls: [cdn.url],
          path: '${tmp.path}/stall.m4s',
          conns: 1,
          minChunk: 100 * 1000,
        );
        await d.run();
        expect(await File('${tmp.path}/stall.m4s').readAsBytes(), data);
        expect(cdn.segRequests, 2);
      } finally {
        await cdn.stop();
      }
    }, timeout: const Timeout(Duration(seconds: 40)));

    test('开始前空间不够：直接报「空间不够」，不写文件', () async {
      final data = _payload(300 * 1000);
      final cdn = RawCdn(data);
      await cdn.start();
      try {
        int? asked;
        final d = FastDownloader(
          dio: dio,
          urls: [cdn.url],
          path: '${tmp.path}/full.m4s',
          conns: 2,
          minChunk: 100 * 1000,
          beforeWrite: (left) async {
            asked = left;
            final why = DlGuard.spaceProblem(
              need: DlGuard.need(left),
              free: 10 * 1048576,
            );
            if (why != null) throw NoSpace(why);
          },
        );
        // 10 MB 剩余 < 300 KB×1.1 + 64 MB 余量
        await expectLater(d.run(), throwsA(isA<NoSpace>()));
        expect(asked, data.length);
        expect(File('${tmp.path}/full.m4s').existsSync(), isFalse);
      } finally {
        await cdn.stop();
      }
    });

    test('续传时只按还没下的部分算空间', () async {
      final data = _payload(400 * 1000);
      final cdn = RawCdn(data);
      await cdn.start();
      try {
        final path = '${tmp.path}/half.m4s';
        // 假装上次已经下好前一半
        await File(path).writeAsBytes(
          Uint8List.fromList([
            ...data.sublist(0, 200 * 1000),
            ...Uint8List(200 * 1000),
          ]),
        );
        await File('$path.part.json').writeAsString(
          jsonEncode({
            'total': data.length,
            'segs': [
              Seg(0, 199999, 200000).toJson(),
              Seg(200000, 399999).toJson(),
            ],
          }),
        );
        int? asked;
        final d = FastDownloader(
          dio: dio,
          urls: [cdn.url],
          path: path,
          conns: 2,
          minChunk: 100 * 1000,
          slowBytesPerSec: 0,
          beforeWrite: (left) async => asked = left,
        );
        await d.run();
        expect(asked, 200 * 1000);
        expect(d.resumed, isTrue);
        expect(await File(path).readAsBytes(), data);
      } finally {
        await cdn.stop();
      }
    });
  });

  group('DlGuard', () {
    test('need / spaceProblem', () {
      expect(DlGuard.need(0), DlGuard.reserve);
      expect(DlGuard.need(1000), 1100 + DlGuard.reserve);
      expect(DlGuard.spaceProblem(need: 100, free: null), isNull);
      expect(DlGuard.spaceProblem(need: 100, free: 100), isNull);
      final why = DlGuard.spaceProblem(need: 3 * 1073741824, free: 1073741824)!;
      expect(why, contains('空间不够'));
      expect(why, contains('还差 2.0 GB'));
    });

    test('认得出「磁盘满了」', () {
      const enospc = OSError('No space left on device', 28);
      final fse = FileSystemException('write failed', '/x', enospc);
      expect(DlGuard.isNoSpace(fse), isTrue);
      expect(
        DlGuard.isNoSpace(
          const FileSystemException('x', 'y', OSError('磁盘空间不足。', 112)),
        ),
        isTrue,
      );
      expect(
        DlGuard.isNoSpace(
          DioException(requestOptions: RequestOptions(), error: fse),
        ),
        isTrue,
      );
      expect(
        DlGuard.isNoSpace(
          const FileSystemException('x', 'y', OSError('Permission denied', 13)),
        ),
        isFalse,
      );
      expect(DlGuard.isNoSpace(const SocketException('reset')), isFalse);
    });

    test('磁盘满了不自动重试，别的网络错误照旧重试', () {
      expect(Batch.retryable(NoSpace('满了')), isFalse);
      expect(
        Batch.retryable(
          DioException(
            requestOptions: RequestOptions(),
            error: const FileSystemException(
              'w',
              'p',
              OSError('No space left on device', 28),
            ),
          ),
        ),
        isFalse,
      );
      expect(
        Batch.retryable(
          DioException(
            requestOptions: RequestOptions(),
            type: DioExceptionType.connectionError,
          ),
        ),
        isTrue,
      );
    });

    test('friendly 把磁盘满说成人话', () {
      final s = friendly(
        const FileSystemException(
          'w',
          'p',
          OSError('No space left on device', 28),
        ),
      );
      expect(s, contains('空间写满了'));
    });

    test('合并后检查', () {
      expect(DlGuard.mergedProblem(size: 0), contains('空的'));
      expect(DlGuard.mergedProblem(size: 10), isNull); // 时长查不到只看大小
      expect(DlGuard.mergedProblem(size: 10, outSec: 299, srcSec: 300), isNull);
      expect(
        DlGuard.mergedProblem(size: 10, outSec: 120, srcSec: 300),
        contains('不完整'),
      );
      expect(
        DlGuard.mergedProblem(size: 10, outSec: 1, srcSec: 3),
        isNull, // 太短的视频不比时长
      );
    });

    test('报错写进日志（经过 sink）', () {
      final lines = <String>[];
      final old = DlGuard.sink;
      DlGuard.sink = lines.add;
      try {
        DlGuard.warn('删临时文件', const FileSystemException('busy'));
      } finally {
        DlGuard.sink = old;
      }
      expect(lines.single, startsWith('[下载] 删临时文件：'));
    });
  });

  group('FFmpeg 看门狗', () {
    test('StallWatch：没动静到点触发，有动静就续，关掉不触发', () async {
      var n = 0;
      final w = StallWatch(const Duration(milliseconds: 150), () => n++);
      for (var i = 0; i < 4; i++) {
        await Future.delayed(const Duration(milliseconds: 80));
        w.beat();
      }
      expect(n, 0);
      await Future.delayed(const Duration(milliseconds: 250));
      expect(n, 1);
      expect(w.fired, isTrue);
      final w2 = StallWatch(const Duration(milliseconds: 50), () => n++);
      w2.close();
      await Future.delayed(const Duration(milliseconds: 120));
      expect(n, 1);
    });

    late Directory bin;
    setUpAll(() async => bin = await Directory.systemTemp.createTemp('bh_ff_'));
    tearDownAll(() async => bin.delete(recursive: true));

    Future<String> script(String name, String body) async {
      final f = File('${bin.path}/$name');
      await f.writeAsString('#!/bin/sh\n$body\n');
      await Process.run('chmod', ['+x', f.path]);
      return f.path;
    }

    test('ffmpeg 卡住：到点停掉，报「卡住了」，不算用户取消', () async {
      final exe = await script('hang.sh', 'exec sleep 30');
      final t = await Ff.runExe(exe, [
        '-i',
        'x',
      ], stall: const Duration(milliseconds: 500));
      final r = await t.done.timeout(const Duration(seconds: 10));
      expect(r.ok, isFalse);
      expect(r.cancelled, isFalse);
      expect(r.code, -9);
      expect(r.tail, contains('卡住了'));
    }, skip: Platform.isWindows);

    test('ffmpeg 异常退出：带回最后一行报错 / 退出码', () async {
      final e1 = await script(
        'err.sh',
        'echo first >&2\necho "Invalid data found" >&2\nexit 3',
      );
      final r1 = await (await Ff.runExe(e1, [])).done;
      expect(r1.ok, isFalse);
      expect(r1.code, 3);
      expect(r1.tail, 'Invalid data found');
      final e2 = await script('quiet.sh', 'exit 1');
      final r2 = await (await Ff.runExe(e2, [])).done;
      expect(r2.tail, contains('退出码 1'));
      final e3 = await script('ok.sh', 'echo progress=end\nexit 0');
      final r3 = await (await Ff.runExe(e3, [])).done;
      expect(r3.ok, isTrue);
    }, skip: Platform.isWindows);
  });

  group('队列：恢复和暂停', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await Store.I.init();
      Batch.I.jobs.clear();
    });
    tearDown(() => Batch.I.jobs.clear());

    VideoItem v(int aid) => VideoItem(
      aid: aid,
      bvid: 'BV$aid',
      title: '视频$aid',
      upMid: 1,
      upName: 'up',
      pubTs: 0,
    );

    test('App 被杀后重开：没下完的变成「已暂停」，同一个任务不重复', () async {
      await Store.I.setPendingJobs([
        Job(v(1), JobKind.video).toJson(),
        Job(v(2), JobKind.mp3).toJson(),
        Job(v(1), JobKind.video).toJson(), // 重复的
        {'k': 'like', 'v': v(3).toJson()}, // 不是下载，不恢复
        {'k': '乱写', 'v': 1}, // 坏数据跳过
      ]);
      await Batch.I.restore();
      final js = Batch.I.jobs;
      expect(js.length, 2);
      expect(js.every((j) => j.state == JobState.paused), isTrue);
      expect(js.first.msg, contains('继续'));
      expect(js.map((j) => j.kind), [JobKind.video, JobKind.mp3]);
    });

    test('暂停：排队中的下载变「已暂停」，点赞之类不动', () async {
      final a = Job(v(1), JobKind.video);
      final b = Job(v(2), JobKind.like);
      Batch.I.jobs.addAll([a, b]);
      Batch.I.pauseDownloads();
      expect(a.state, JobState.paused);
      expect(b.state, JobState.waiting);
      // 暂停中的任务会存下来，下次打开还能接着下
      expect(Store.I.pendingJobs.length, 1);
    });

    test('续传前缀稳定：同一个视频每次算出来都一样', () {
      expect(
        Job(v(5), JobKind.video).partPrefix,
        Job(v(5), JobKind.video).partPrefix,
      );
      expect(
        Job(v(5), JobKind.video).partPrefix,
        isNot(Job(v(5), JobKind.mp3).partPrefix),
      );
    });
  });
}
