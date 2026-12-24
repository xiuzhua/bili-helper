// 隔空手势：手势怎么算数、画面怎么抠、什么时候开关摄像头、页面在小屏上画得下
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:bili_helper/gesture/gesture_ctl.dart';
import 'package:bili_helper/gesture/gesture_judge.dart';
import 'package:bili_helper/gesture/gesture_veil.dart';
import 'package:bili_helper/gesture/hand_cam.dart';
import 'package:bili_helper/gesture/hand_frame.dart';
import 'package:bili_helper/gesture/hand_net.dart';
import 'package:bili_helper/gesture/hand_worker.dart';
import 'package:bili_helper/pages/dev_page.dart';
import 'package:bili_helper/pages/gesture_page.dart';
import 'package:bili_helper/plat.dart';
import 'package:bili_helper/store.dart';
import 'package:bili_helper/ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:shared_preferences/shared_preferences.dart';

Glance _g(
  Sign s, {
  double score = .8,
  double sure = .9,
  double x = .5,
  double y = .5,
  double size = .2,
}) => Glance(s, score, sure, x, y, size);

/// 每 [every] 毫秒看一眼，把做了的事都记下来
List<GestureAct> _run(
  GestureJudge j,
  int from,
  int to,
  Glance? Function(int ms) at, {
  int every = 100,
}) => [for (var t = from; t < to; t += every) ?j.feed(t, at(t))];

class _Cam implements HandCam {
  static final all = <_Cam>[];
  static Object? broken;
  _Cam() {
    all.add(this);
  }
  void Function(HandFrame f)? onFrame;
  void Function(String why)? onLost;
  bool closed = false;
  String id = '';
  bool get live => onFrame != null && !closed;

  @override
  Future<List<CamChoice>> list() async => const [
    CamChoice('a', '前摄像头'),
    CamChoice('b', '一个名字特别特别长的外接摄像头 USB Camera HD Pro', front: false),
  ];
  @override
  Future<void> open(
    String id,
    void Function(HandFrame f) onFrame,
    void Function(String why) onLost,
  ) async {
    if (broken != null) throw broken!;
    this.id = id;
    this.onFrame = onFrame;
    this.onLost = onLost;
  }

  @override
  Future<void> close() async => closed = true;
  @override
  Widget? preview() => live ? const ColoredBox(color: Colors.teal) : null;
  @override
  double get aspect => 9 / 16;
  @override
  bool get flipped => true;
}

class _Eye implements HandFinder {
  static final all = <_Eye>[];
  static HandLook? sees;
  _Eye() {
    all.add(this);
  }
  bool opened = false, closed = false;
  @override
  bool get alive => opened && !closed;
  @override
  Future<void> open() async => opened = true;
  @override
  Future<HandLook?> look(HandFrame f) async => sees;
  @override
  Future<void> close() async => closed = true;
}

class _Player implements PlayerHands {
  @override
  bool playing = false;
  @override
  bool paused = false;
  final did = <GestureAct>[];
  @override
  Future<String?> doIt(GestureAct a) async {
    did.add(a);
    if (a == GestureAct.pause) {
      playing = false;
      paused = true;
    }
    if (a == GestureAct.play) playing = true;
    return a.label;
  }
}

HandLook _look(Sign s, {double score = .85}) => HandLook(
  HandSeen(
    sign: s,
    score: score,
    sure: .95,
    pts: Float32List.fromList([
      for (var i = 0; i < 21; i++) ...[.3 + i * .015, .7 - i * .02],
    ]),
    size: .2,
    x: .5,
    y: .5,
    next: const HandBox(100, 100, 80, 0),
  ),
  120,
  42,
);

final _frame = HandFrame(
  rawW: 64,
  rawH: 48,
  pix: FramePix.rgb,
  a: Uint8List(64 * 48 * 3),
  rowA: 64 * 3,
);

void main() {
  group('怎样才算数', () {
    test('手掌停住就暂停，举着不放也只做一次', () {
      final j = GestureJudge();
      expect(_run(j, 0, 5000, (_) => _g(Sign.palm)), [GestureAct.pause]);
    });

    test('手从镜头前晃过，不切歌', () {
      final j = GestureJudge();
      // 一秒半从左晃到右，全程看着都像比耶
      final did = _run(j, 0, 1500, (t) => _g(Sign.victory, x: t / 1500));
      expect(did, isEmpty);
    });

    test('只闪过几帧、把握不大的，都不算', () {
      expect(
        _run(
          GestureJudge(),
          0,
          3000,
          (t) => t % 1000 < 400 ? _g(Sign.victory) : null,
        ),
        isEmpty,
      );
      expect(
        _run(GestureJudge(), 0, 3000, (_) => _g(Sign.palm, score: .5)),
        isEmpty,
      );
      expect(
        _run(GestureJudge(), 0, 3000, (_) => _g(Sign.palm, sure: .52)),
        isEmpty,
      );
    });

    test('手机很慢、只看见两眼的，撑再久也不算', () {
      expect(
        _run(GestureJudge(), 0, 1200, (_) => _g(Sign.palm), every: 400),
        isEmpty,
      );
    });

    test('中间糊了一帧不用重来', () {
      final j = GestureJudge();
      final did = _run(j, 0, 1000, (t) => t == 300 ? null : _g(Sign.victory));
      expect(did, [GestureAct.next]);
    });

    test('比着耶夹一帧认错，不会连切两首', () {
      final j = GestureJudge();
      final did = _run(
        j,
        0,
        6000,
        (t) => _g(t % 700 == 0 ? Sign.fist : Sign.victory),
      );
      expect(did, [GestureAct.next]);
    });

    test('放下手再比，就再切一首', () {
      final j = GestureJudge();
      final did = _run(
        j,
        0,
        4000,
        (t) => t > 1200 && t < 2200 ? null : _g(Sign.victory),
      );
      expect(did, [GestureAct.next, GestureAct.next]);
    });

    test('手掌接着握拳：先停，再放', () {
      final j = GestureJudge();
      final did = _run(j, 0, 3000, (t) => _g(t < 1500 ? Sign.palm : Sign.fist));
      expect(did, [GestureAct.pause, GestureAct.play]);
    });

    test('大拇指一直竖着，音量一格一格加', () {
      final j = GestureJudge();
      final did = _run(j, 0, 2700, (_) => _g(Sign.up));
      expect(did.toSet(), {GestureAct.louder});
      expect(did.length, inInclusiveRange(4, 5));
    });

    test('认错了也不会一路冲到最响：举一次最多加五格，放下再举才接着加', () {
      final j = GestureJudge();
      expect(
        _run(j, 0, 20000, (_) => _g(Sign.up)),
        List.filled(GestureJudge.most, GestureAct.louder),
      );
      expect(_run(j, 20000, 21000, (_) => null), isEmpty);
      expect(_run(j, 21000, 22000, (_) => _g(Sign.up)), isNotEmpty);
      // 往下没这个限制
      expect(
        _run(GestureJudge(), 0, 20000, (_) => _g(Sign.down)).length,
        greaterThan(20),
      );
    });

    test('大拇指得真的翘着：手自然垂着、大拇指贴着腿的不算', () {
      // 手腕在 0，中指根在 9；大拇指尖是 4，别的指尖是 8 12 16 20
      List<double> hand(
        double wrist,
        double thumb,
        double knuckle,
        double tips,
      ) {
        final p = List.filled(63, 0.0);
        for (var i = 0; i < 21; i++) {
          p[i * 3] = i == 0 ? 0 : 40;
          p[i * 3 + 1] = switch (i) {
            0 => wrist,
            4 => thumb,
            1 || 2 || 3 => (wrist + thumb) / 2,
            8 || 12 || 16 || 20 => tips,
            _ => knuckle,
          };
        }
        return p;
      }

      final hang = hand(0, 70, 80, 150); // 手腕在上，手指朝下
      final up = hand(60, -40, 20, 40), down = hand(-60, 90, -20, 10);
      expect(HandNet.thumbOut(Sign.up, up), isTrue);
      expect(HandNet.thumbOut(Sign.down, down), isTrue);
      expect(HandNet.thumbOut(Sign.up, hang), isFalse);
      expect(HandNet.thumbOut(Sign.down, hang), isFalse);
      expect(HandNet.thumbOut(Sign.up, down), isFalse);
      expect(HandNet.thumbOut(Sign.down, up), isFalse);
      expect(HandNet.thumbOut(Sign.palm, hang), isTrue);
    });

    test('竖食指、我爱你这些不管', () {
      final j = GestureJudge();
      expect(_run(j, 0, 3000, (_) => _g(Sign.point)), isEmpty);
      expect(_run(j, 3000, 6000, (_) => _g(Sign.love)), isEmpty);
      expect(_run(j, 6000, 9000, (_) => _g(Sign.none)), isEmpty);
    });
  });

  group('抠画面', () {
    // 一张有方向的图：红从左到右、绿从上到下变亮
    img.Image pic(int w, int h) {
      final m = img.Image(width: w, height: h);
      for (final p in m) {
        p.setRgb(p.x * 255 ~/ (w - 1), p.y * 255 ~/ (h - 1), 80);
      }
      return m;
    }

    HandFrame rgb(img.Image m, int turn) => HandFrame(
      rawW: m.width,
      rawH: m.height,
      pix: FramePix.rgb,
      a: m.toUint8List(),
      rowA: m.width * 3,
      turn: turn,
    );

    Float32List cut(HandFrame f, [double rot = 0]) {
      final o = Float32List(16 * 16 * 3);
      f.crop(f.w * .4, f.h * .55, 60, rot, 16, o);
      return o;
    }

    void same(Float32List a, Float32List b, double tol) {
      for (var i = 0; i < a.length; i++) {
        expect(a[i], closeTo(b[i], tol), reason: '第 $i 个数');
      }
    }

    test('传感器怎么装、手机怎么拿，抠出来都是正的', () {
      final up = pic(120, 200);
      final want = cut(rgb(up, 0), .4);
      for (var t = 1; t < 4; t++) {
        // 转 t 次能正，说明原图是正图倒着转了 t 次
        final raw = img.copyRotate(up, angle: 360 - 90 * t);
        final f = rgb(raw, t);
        expect((f.w, f.h), (120, 200));
        same(cut(f, .4), want, .02);
      }
    });

    test('手机的 YUV（颜色交错放、每行有空位）和 RGB 抠出来一样', () {
      final m = pic(120, 200);
      const row = 128;
      final y = Uint8List(row * 200), uv = Uint8List(row * 100);
      for (final p in m) {
        final r = p.r, g = p.g, b = p.b;
        y[p.y * row + p.x] = (.299 * r + .587 * g + .114 * b).round();
        if (p.x.isEven && p.y.isEven) {
          final i = (p.y >> 1) * row + p.x;
          uv[i] = (128 - .168736 * r - .331264 * g + .5 * b).round();
          uv[i + 1] = (128 + .5 * r - .418688 * g - .081312 * b).round().clamp(
            0,
            255,
          );
        }
      }
      final f = HandFrame(
        rawW: 120,
        rawH: 200,
        pix: FramePix.yuv,
        a: y,
        rowA: row,
        u: Uint8List.sublistView(uv, 0, uv.length - 1),
        v: Uint8List.sublistView(uv, 1),
        rowUv: row,
        step: 2,
      );
      expect(f.sound, isTrue);
      same(cut(f), cut(rgb(m, 0)), .03);
    });

    test('电脑的 BGRA 和 RGB 抠出来一样，大图缩小也一样', () {
      final m = pic(120, 200);
      final b = m
          .convert(numChannels: 4)
          .getBytes(order: img.ChannelOrder.bgra);
      final f = HandFrame(
        rawW: 120,
        rawH: 200,
        pix: FramePix.bgra,
        a: b,
        rowA: 480,
      );
      same(cut(f), cut(rgb(m, 0)), .001);
      final a = Float32List(8 * 8 * 3), c = Float32List(8 * 8 * 3);
      f.crop(60, 100, 200, 0, 8, a);
      rgb(m, 0).crop(60, 100, 200, 0, 8, c);
      same(a, c, .001);
      expect(a[0], 0, reason: '画面外面填黑');
    });

    test('字节数对不上的画面不要，不会越界', () {
      HandFrame bad(int n) => HandFrame(
        rawW: 640,
        rawH: 480,
        pix: FramePix.yuv,
        a: Uint8List(n),
        rowA: 640,
        u: Uint8List(320 * 240),
        v: Uint8List(320 * 240),
        rowUv: 320,
      );
      expect(bad(640 * 480).sound, isTrue);
      expect(bad(640 * 470).sound, isFalse);
      expect(
        HandFrame(
          rawW: 0,
          rawH: 0,
          pix: FramePix.rgb,
          a: Uint8List(0),
          rowA: 0,
        ).sound,
        isFalse,
      );
    });

    test('切块盖满整张画面，手在哪都看得到', () {
      for (final (w, h) in const [
        (720, 1280),
        (1280, 720),
        (640, 480),
        (500, 500),
      ]) {
        final t = HandEye.tiles(w, h);
        for (var x = 1; x < w; x += 37) {
          for (var y = 1; y < h; y += 37) {
            expect(
              t.any(
                (b) =>
                    b.$3 < w * .99 + h * .01 + 1 &&
                    x >= b.$1 &&
                    x <= b.$1 + b.$3 &&
                    y >= b.$2 &&
                    y <= b.$2 + b.$3,
              ),
              isTrue,
              reason: '$w×$h 的 ($x, $y) 没盖到',
            );
          }
        }
      }
    });

    test('手机转着拿时画面转几下', () {
      int t(bool front, int sensor, DeviceOrientation h) =>
          RealCam.turnOf(phone: true, front: front, sensor: sensor, hold: h);
      // 前摄 270、后摄 90 是绝大多数手机的装法
      expect(t(true, 270, DeviceOrientation.portraitUp), 3);
      expect(t(false, 90, DeviceOrientation.portraitUp), 1);
      expect(t(true, 270, DeviceOrientation.landscapeLeft), 0);
      expect(t(false, 90, DeviceOrientation.landscapeLeft), 0);
      expect(t(true, 270, DeviceOrientation.landscapeRight), 2);
      expect(
        RealCam.turnOf(
          phone: false,
          front: true,
          sensor: 90,
          hold: DeviceOrientation.portraitUp,
        ),
        0,
        reason: '电脑给的本来就是正的',
      );
    });
  });

  group('真的模型', () {
    // 图是自己画的手，没有别人的照片。张开的手掌画出来不够像，手掌和比耶是拿真照片另外量的
    HandFrame hand(String n) {
      final m = img
          .decodePng(File('test/hand/$n.png').readAsBytesSync())!
          .convert(numChannels: 3);
      return HandFrame(
        rawW: m.width,
        rawH: m.height,
        pix: FramePix.rgb,
        a: m.toUint8List(),
        rowA: m.width * 3,
      );
    }

    HandNet? net;
    setUpAll(() {
      Uint8List b(String n) => File('assets/hand/$n.tflite').readAsBytesSync();
      try {
        net = HandNet(
          palm: b('palm'),
          hand: b('hand'),
          embed: b('embed'),
          sort: b('sort'),
        );
      } catch (e) {
        // 跑测试的机器上装不了那个库时，别拦着整个安装包
        markTestSkipped('这台机器跑不了模型：$e');
      }
    });
    tearDownAll(() => net?.close());

    for (final (n, want) in const [
      ('fist', Sign.fist),
      ('up', Sign.up),
      ('down', Sign.down),
    ]) {
      test('认得出 $n', () {
        final w = net;
        if (w == null) return;
        final r = HandEye(w).see(hand(n), wide: 2);
        expect(r?.sign, want);
        expect(r!.pts.every((v) => v > -.2 && v < 1.4), isTrue);
      });
    }

    test('手只占一小块、整张看不见时，放大找得到，然后一直跟着', () {
      final w = net;
      if (w == null) return;
      final small = img.copyResize(
        img.decodePng(File('test/hand/up.png').readAsBytesSync())!,
        width: 150,
        interpolation: img.Interpolation.average,
      );
      final big = img.Image(width: 720, height: 1280);
      img.fill(big, color: small.getPixel(3, 3));
      img.compositeImage(big, small, dstX: 420, dstY: 760);
      final f = HandFrame(
        rawW: 720,
        rawH: 1280,
        pix: FramePix.rgb,
        a: big.toUint8List(),
        rowA: 720 * 3,
      );
      expect(HandEye(w).see(f, wide: 0), isNull, reason: '整张看不见');
      final eye = HandEye(w);
      HandSeen? r;
      for (var i = 0; i < HandEye.tiles(720, 1280).length && r == null; i++) {
        r = eye.see(f);
      }
      expect(r?.sign, Sign.up);
      expect(eye.following, isTrue);
      for (var i = 0; i < 5; i++) {
        expect(eye.see(f)?.sign, Sign.up);
      }
    });

    testWidgets('放在另一个线程里也一样，关了就收干净', (t) async {
      if (net == null) return;
      await t.runAsync(() async {
        final w = HandWorker();
        await w.open();
        expect(w.alive, isTrue);
        final f = hand('down');
        final a = w.look(f);
        expect(await w.look(f), isNull, reason: '忙着时来的画面直接扔');
        final r = await a;
        expect(r?.hand?.sign, Sign.down);
        expect(r!.light, greaterThan(20));
        await w.close();
        expect(w.alive, isFalse);
        expect(await w.look(f), isNull);
      });
    });
  });

  group('什么时候开摄像头', () {
    late GestureCtl g;
    late _Player p;
    var allow = true;
    var now = DateTime(2026, 12, 24, 20);
    final asked = <bool>[];

    Future<void> setup(Map<String, Object> v) async {
      SharedPreferences.setMockInitialValues(v);
      await Store.I.init();
      _Cam.all.clear();
      _Cam.broken = null;
      _Eye.all.clear();
      _Eye.sees = null;
      asked.clear();
      allow = true;
      p = _Player();
      g = GestureCtl(
        cam: _Cam.new,
        finder: _Eye.new,
        player: p,
        permit: (a) async {
          asked.add(a);
          return allow;
        },
        now: () => now,
      );
    }

    Future<void> tick(WidgetTester t, [int s = 1]) async {
      for (var i = 0; i < s; i++) {
        now = now.add(const Duration(seconds: 1));
        await t.pump(const Duration(seconds: 1));
      }
      await t.pump();
    }

    const on = {'devMode': true, 'gestureOn': true};

    testWidgets('没开：放着歌也什么都不碰，不要权限、不建摄像头', (t) async {
      await setup({});
      p.playing = true;
      g.start();
      await tick(t, 3);
      expect(_Cam.all, isEmpty);
      expect(_Eye.all, isEmpty);
      expect(asked, isEmpty);
      await g.stopForTest();
    });

    testWidgets('开发者选项关着，存着的开关也不管用', (t) async {
      await setup({'gestureOn': true});
      p.playing = true;
      g.start();
      await tick(t, 2);
      expect(_Cam.all, isEmpty);
      await g.stopForTest();
    });

    testWidgets('放歌才开；停下两分钟后关；再放又开', (t) async {
      await setup(on);
      g.start();
      await tick(t, 2);
      expect(_Cam.all, isEmpty, reason: '没在放');
      p.playing = true;
      await tick(t);
      expect(_Cam.all.single.live, isTrue);
      expect(g.state, CamState.on);
      expect(asked, [false], reason: '自己开的时候不弹权限框');
      p
        ..playing = false
        ..paused = true;
      await tick(t, 110);
      expect(_Cam.all.single.live, isTrue, reason: '两分钟内还等着握拳');
      await tick(t, 15);
      expect(_Cam.all.single.closed, isTrue);
      expect(_Eye.all.single.closed, isTrue);
      expect(g.state, CamState.off);
      p.playing = true;
      await tick(t);
      expect(_Cam.all.length, 2);
      expect(_Cam.all.last.live, isTrue);
      // 歌单放空了、播放器关了：不等，直接关
      p
        ..playing = false
        ..paused = false;
      await tick(t);
      expect(_Cam.all.last.closed, isTrue);
      await g.stopForTest();
    });

    testWidgets('退到后台马上关，回来再开', (t) async {
      await setup(on);
      p.playing = true;
      g.start();
      await tick(t);
      expect(_Cam.all.single.live, isTrue);
      g.didChangeAppLifecycleState(AppLifecycleState.inactive);
      await t.pump();
      expect(_Cam.all.single.closed, isTrue);
      await tick(t, 3);
      expect(_Cam.all.length, 1);
      g.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await tick(t);
      expect(_Cam.all.length, 2);
      expect(_Cam.all.last.live, isTrue);
      await g.stopForTest();
    });

    testWidgets('比手掌就暂停，摄像头还留着等握拳', (t) async {
      await setup(on);
      p.playing = true;
      g.start();
      await tick(t);
      _Eye.sees = _look(Sign.palm);
      final cam = _Cam.all.single;
      // 用真的时间：判断靠的是秒表
      await t.runAsync(() async {
        for (var i = 0; i < 16 && p.did.isEmpty; i++) {
          cam.onFrame!(_frame);
          await Future<void>.delayed(const Duration(milliseconds: 90));
        }
      });
      expect(p.did, [GestureAct.pause]);
      expect(g.said.value, '暂停');
      await tick(t, 2);
      expect(cam.live, isTrue);
      // 说的话过一会儿自己没掉
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 1700)),
      );
      expect(g.said.value, '');
      await g.stopForTest();
    });

    testWidgets('试手势的页面：没放歌也看，但只认不做', (t) async {
      await setup({'devMode': true});
      g.enter();
      await tick(t);
      expect(_Cam.all.single.live, isTrue);
      _Eye.sees = _look(Sign.victory);
      await t.runAsync(() async {
        for (var i = 0; i < 16 && g.said.value.isEmpty; i++) {
          _Cam.all.single.onFrame!(_frame);
          await Future<void>.delayed(const Duration(milliseconds: 90));
        }
      });
      expect(g.said.value, '认到了：下一首');
      expect(p.did, isEmpty);
      g.leave();
      await t.pump();
      expect(_Cam.all.single.closed, isTrue);
      await g.stopForTest();
    });

    testWidgets('不给权限：开关开不了，也不留着摄像头', (t) async {
      await setup({'devMode': true});
      allow = false;
      expect(await g.turn(true), isFalse);
      expect(g.enabled, isFalse);
      expect(g.state, CamState.noPermission);
      expect(asked, [true]);
      expect(_Cam.all, isEmpty);
      await g.stopForTest();
    });

    testWidgets('摄像头被占着：说清楚，隔一会儿自己再试，越试越慢', (t) async {
      await setup(on);
      p.playing = true;
      _Cam.broken = StateError('Camera is in use by another client');
      g.start();
      await tick(t);
      expect(g.state, CamState.failed);
      expect(g.why, '摄像头正被别的程序用着');
      expect(_Cam.all.length, 1);
      expect(_Cam.all.single.closed, isTrue);
      expect(_Eye.all.single.closed, isTrue);
      await tick(t, 60);
      expect(_Cam.all.length, inInclusiveRange(4, 6));
      expect(_Cam.all.every((c) => c.closed), isTrue);
      _Cam.broken = null;
      await tick(t, 60);
      expect(g.state, CamState.on);
      // 用着用着断了，也会自己再开
      _Cam.all.last.onLost!('摄像头断开了');
      await t.pump();
      expect(g.state, CamState.failed);
      await tick(t, 60);
      expect(g.state, CamState.on);
      expect(_Cam.all.where((c) => c.live).length, 1);
      await g.stopForTest();
    });

    testWidgets('拨掉开关马上关', (t) async {
      await setup(on);
      p.playing = true;
      g.start();
      await tick(t);
      await g.turn(false);
      expect(_Cam.all.single.closed, isTrue);
      await tick(t, 3);
      expect(_Cam.all.length, 1);
      await g.stopForTest();
    });
  });

  group('画出来', () {
    Future<void> size(WidgetTester t, double w, double h, double text) async {
      t.view.physicalSize = Size(w * 2, h * 2);
      t.view.devicePixelRatio = 2;
      t.platformDispatcher.textScaleFactorTestValue = text;
      addTearDown(t.view.reset);
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    }

    Future<GestureCtl> ctl(Map<String, Object> v) async {
      SharedPreferences.setMockInitialValues(v);
      await Store.I.init();
      _Cam.all.clear();
      _Cam.broken = null;
      _Eye.all.clear();
      _Eye.sees = _look(Sign.palm);
      final g = GestureCtl(
        cam: _Cam.new,
        finder: _Eye.new,
        player: _Player()..playing = true,
        permit: (_) async => true,
      );
      addTearDown(g.stopForTest);
      return g;
    }

    for (final (w, h, text, b) in const [
      (320.0, 568.0, 1.6, Brightness.light),
      (360.0, 780.0, 1.0, Brightness.dark),
      (1200.0, 760.0, 1.0, Brightness.light),
    ]) {
      testWidgets('试手势的页面 ${w.round()} 宽、字号 $text', (t) async {
        await size(t, w, h, text);
        final g = await ctl({'devMode': true});
        await t.pumpWidget(
          MaterialApp(
            theme: appTheme(b),
            home: GesturePage(ctl: g),
          ),
        );
        expect(find.text('先试试认不认得你的手'), findsOneWidget);
        expect(_Cam.all, isEmpty, reason: '进页面不会自己开摄像头');
        await t.tap(find.text('打开摄像头试试'));
        for (var i = 0; i < 4; i++) {
          await t.pump(const Duration(milliseconds: 50));
        }
        expect(_Cam.all.where((c) => c.live).length, 1);
        await t.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 90));
          _Cam.all.last.onFrame!(_frame);
          await Future<void>.delayed(const Duration(milliseconds: 20));
        });
        await t.pump();
        expect(find.textContaining('张开手掌，85 分把握'), findsOneWidget);
        await t.drag(find.byType(ListView), const Offset(0, -3000));
        await t.pump();
        await t.pump(const Duration(seconds: 1));
        expect(find.textContaining('不上传'), findsOneWidget);
        // 离开页面摄像头就关
        await t.pumpWidget(const SizedBox());
        await t.pump();
        expect(_Cam.all.any((c) => c.live), isFalse);
        expect(t.takeException(), isNull);
      });
    }

    testWidgets('摄像头开着时右边有小标签，关了就没有', (t) async {
      await size(t, 360, 780, 1.3);
      final g = await ctl({'devMode': true, 'gestureOn': true});
      var taps = 0;
      await t.pumpWidget(
        MaterialApp(
          theme: appTheme(Brightness.light),
          builder: (_, c) =>
              GestureVeil(ctl: g, onTap: () => taps++, child: c!),
          home: const Scaffold(body: Center(child: Text('主页'))),
        ),
      );
      expect(find.bySemanticsLabel(RegExp('摄像头开着')), findsNothing);
      g.start();
      await t.pump(const Duration(seconds: 1));
      await t.pump();
      expect(find.bySemanticsLabel(RegExp('摄像头开着')), findsOneWidget);
      await t.tap(find.byIcon(Icons.videocam_rounded));
      expect(taps, 1);
      await t.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 90));
        _Cam.all.last.onFrame!(_frame);
        await Future<void>.delayed(const Duration(milliseconds: 20));
      });
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('暂停'), findsOneWidget);
      await g.turn(false);
      await t.pump();
      expect(find.bySemanticsLabel(RegExp('摄像头开着')), findsNothing);
      expect(t.takeException(), isNull);
    });

    testWidgets('入口在开发者选项里', (t) async {
      await size(t, 360, 780, 1);
      await ctl({'devMode': true});
      await t.pumpWidget(
        MaterialApp(theme: appTheme(Brightness.light), home: const DevPage()),
      );
      await t.pump();
      expect(find.text('隔空手势'), findsOneWidget);
      expect(find.textContaining('关着。对着摄像头'), findsOneWidget);
      await t.tap(find.text('隔空手势'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      expect(find.byType(GesturePage), findsOneWidget);
    });
  });

  test('电脑上摄像头打不开时说人话', () {
    final was = Plat.desktop;
    Plat.desktop = true;
    addTearDown(() => Plat.desktop = was);
    expect(GestureCtl.plain('Access denied'), '系统没让喵载用摄像头');
    expect(GestureCtl.plain('whatever 0x123'), '打不开摄像头');
    expect(GestureCtl.plain(TimeoutException('x')), '等了太久没反应');
  });

  test('画面没动静就不费劲认，手一抬起来马上认', () {
    final r = math.Random(5);
    // 一张有噪点的房间；[hand] 左上角多出一只手那么大的亮块（隔三米多远）
    HandFrame room({bool hand = false}) {
      final y = Uint8List(1280 * 720);
      for (var i = 0; i < y.length; i++) {
        y[i] = 70 + (i ~/ 1280) ~/ 12 + r.nextInt(17) - 8;
      }
      if (hand) {
        for (var a = 300; a < 355; a++) {
          for (var b = 500; b < 555; b++) {
            y[a * 1280 + b] = 170;
          }
        }
      }
      final c = Uint8List(640 * 360)..fillRange(0, 640 * 360, 128);
      return HandFrame(
        rawW: 1280,
        rawH: 720,
        pix: FramePix.yuv,
        a: y,
        rowA: 1280,
        u: c,
        v: c,
        rowUv: 640,
      );
    }

    final s = Stir();
    var ms = 0, ran = 0;
    for (; ms < 4000; ms += 250) {
      expect(s.worth(room(), ms), isTrue, reason: '刚开先认一会儿');
    }
    for (; ms < 24000; ms += 250) {
      if (s.worth(room(), ms)) ran++;
    }
    expect(ran, inInclusiveRange(5, 10), reason: '80 帧里只认几帧');
    expect(s.worth(room(hand: true), ms), isTrue);
    for (var k = 1; k < 16; k++) {
      expect(s.worth(room(hand: true), ms + k * 250), isTrue);
    }
  });

  test('快机器一帧多看几块，慢机器少看', () {
    final fast = Pace(), slow = Pace();
    for (var i = 0; i < 20; i++) {
      fast.took(30, 1);
      slow.took(300, 1);
    }
    expect(fast.wide, 5);
    expect(slow.wide, 1);
  });
}
