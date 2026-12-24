// 认手放在另一个线程（isolate）里做，不挡界面。
// 一次只处理一帧，忙着的时候来的新画面直接丢掉，不排队，所以反应不会越拖越久
import 'dart:async';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;

import 'hand_frame.dart';
import 'hand_net.dart';

/// 看完一帧的结果
class HandLook {
  /// 没看到手是 null
  final HandSeen? hand;

  /// 画面多亮，0~255
  final double light;

  /// 这一帧认了多久，毫秒
  final int ms;
  const HandLook(this.hand, this.light, this.ms);
}

/// 测试里换成假的
abstract class HandFinder {
  Future<void> open();

  /// 正忙着就返回 null
  Future<HandLook?> look(HandFrame f);

  /// 还能不能用。那个线程万一没了，要重开一个
  bool get alive;
  Future<void> close();
}

class HandWorker implements HandFinder {
  Isolate? _iso;
  SendPort? _to;
  ReceivePort? _from;
  Completer<HandLook?>? _wait;
  bool _closed = false;

  static const files = ['palm', 'hand', 'embed', 'sort'];

  @override
  Future<void> open() async {
    final models = <TransferableTypedData>[];
    for (final f in files) {
      final d = await rootBundle.load('assets/hand/$f.tflite');
      models.add(
        TransferableTypedData.fromList([
          d.buffer.asUint8List(d.offsetInBytes, d.lengthInBytes),
        ]),
      );
    }
    if (_closed) return;
    final from = _from = ReceivePort();
    final ready = Completer<void>();
    from.listen((m) {
      switch (m) {
        case SendPort p:
          _to = p;
          if (!ready.isCompleted) ready.complete();
        case (String why,): // 模型打不开
          if (!ready.isCompleted) ready.completeError(StateError(why));
        case HandLook r:
          _done(r);
        case null: // 那个线程没了
          _to = null;
          if (!ready.isCompleted) ready.completeError(StateError('认手的部分没起来'));
          _done(null);
        case _: // 一帧出错：这帧不要了，接着看下一帧
          _done(null);
      }
    });
    _iso = await Isolate.spawn(
      _run,
      (from.sendPort, models),
      onExit: from.sendPort,
      errorsAreFatal: true,
      debugName: 'hand',
    );
    if (_closed) {
      await close();
      return;
    }
    await ready.future.timeout(const Duration(seconds: 25));
  }

  @override
  bool get alive => _to != null;

  void _done(HandLook? r) {
    final w = _wait;
    _wait = null;
    w?.complete(r);
  }

  @override
  Future<HandLook?> look(HandFrame f) {
    final to = _to;
    if (to == null || _wait != null) return Future.value();
    final w = _wait = Completer<HandLook?>();
    to.send((
      TransferableTypedData.fromList([f.a]),
      f.u == null ? null : TransferableTypedData.fromList([f.u!]),
      f.v == null ? null : TransferableTypedData.fromList([f.v!]),
      (f.rawW, f.rawH, f.pix.index, f.rowA, f.rowUv, f.step, f.turn),
    ));
    return w.future;
  }

  @override
  Future<void> close() async {
    _closed = true;
    final to = _to;
    _to = null;
    _done(null);
    if (to != null) {
      to.send(null); // 让它自己把模型收掉再走
      _iso = null;
      // 走了以后会发一个 null 过来，那时再关门
      final from = _from;
      _from = null;
      unawaited(
        Future.delayed(const Duration(seconds: 3), () => from?.close()),
      );
    } else {
      _iso?.kill(priority: Isolate.immediate);
      _iso = null;
      _from?.close();
      _from = null;
    }
  }

  static void _run((SendPort, List<TransferableTypedData>) a) {
    final (to, models) = a;
    final HandNet net;
    try {
      Uint8List b(int i) => models[i].materialize().asUint8List();
      net = HandNet(palm: b(0), hand: b(1), embed: b(2), sort: b(3));
    } catch (e) {
      to.send(('$e',));
      return;
    }
    final eye = HandEye(net);
    final pace = Pace();
    final stir = Stir();
    final clock = Stopwatch()..start();
    var cost = 0; // 上一次真的认了多久
    final port = ReceivePort();
    to.send(port.sendPort);
    port.listen((m) {
      if (m == null) {
        port.close();
        net.close();
        return;
      }
      try {
        final (
          TransferableTypedData a,
          TransferableTypedData? u,
          TransferableTypedData? v,
          (int w, int h, int pix, int rowA, int rowUv, int step, int turn),
        ) = m as _Msg;
        final f = HandFrame(
          rawW: w,
          rawH: h,
          pix: FramePix.values[pix],
          a: a.materialize().asUint8List(),
          rowA: rowA,
          u: u?.materialize().asUint8List(),
          v: v?.materialize().asUint8List(),
          rowUv: rowUv,
          step: step,
          turn: turn,
        );
        // 画面没动静就不认，省电。抬手一定会动
        final go = f.sound && stir.worth(f, clock.elapsedMilliseconds);
        final was = eye.following;
        if (!go && !was) {
          to.send(HandLook(null, f.light, cost));
          return;
        }
        final t = Stopwatch()..start();
        final wide = pace.wide;
        final r = eye.see(f, wide: wide);
        cost = t.elapsedMilliseconds;
        if (!was && r == null) pace.took(cost, wide);
        to.send(HandLook(r, f.light, cost));
      } catch (e) {
        to.send('$e');
      }
    });
  }
}

/// 画面里有没有东西在动。认一次手要几十毫秒，这个不到一毫秒：
/// 把画面缩成 32×24 格，和上一帧比亮度
class Stir {
  static const _w = 32, _h = 24;

  /// 一格变了这么多才算动，比暗处的噪点大一点
  static const step = 12;

  /// 动过以后接着认这么久，够把整张画面放大看两遍
  static const awake = 4000;

  /// 一直没动静，也隔一阵认一次：开摄像头时手可能已经举着了
  static const nap = 2500;

  Uint8List? _old;
  int _moved = -awake * 2, _ran = -nap * 2;

  bool worth(HandFrame f, int ms) {
    final now = _shrink(f);
    final old = _old;
    _old = now;
    var n = 0;
    if (old != null) {
      for (var i = 0; i < now.length && n < 2; i++) {
        if ((now[i] - old[i]).abs() > step) n++;
      }
    }
    if (old == null || n >= 2) _moved = ms;
    if (ms - _moved > awake && ms - _ran < nap) return false;
    _ran = ms;
    return true;
  }

  static Uint8List _shrink(HandFrame f) {
    final out = Uint8List(_w * _h);
    final dx = f.rawW / _w, dy = f.rawH / _h;
    final bpp = switch (f.pix) {
      FramePix.yuv => 1,
      FramePix.bgra => 4,
      FramePix.rgb => 3,
    };
    // 亮度直接看；彩色的看绿的那一份，差不多
    final off = f.pix == FramePix.yuv ? 0 : 1;
    for (var y = 0; y < _h; y++) {
      for (var x = 0; x < _w; x++) {
        var sum = 0;
        for (var k = 0; k < 16; k++) {
          final px = ((x + (k % 4 + .5) / 4) * dx).toInt();
          final py = ((y + (k ~/ 4 + .5) / 4) * dy).toInt();
          sum += f.a[py * f.rowA + px * bpp + off];
        }
        out[y * _w + x] = sum >> 4;
      }
    }
    return out;
  }
}

typedef _Msg = (
  TransferableTypedData,
  TransferableTypedData?,
  TransferableTypedData?,
  (int, int, int, int, int, int, int),
);

/// 机器快就一帧多放大看几块，远处的手找到得更快；慢就少看，别把手机跑烫
class Pace {
  /// 找一次手掌平均多少毫秒
  double _each = 45;
  static const budget = 130;

  int get wide => ((budget / _each).floor() - 1).clamp(1, 5);

  void took(int ms, int wide) {
    final one = ms / (wide + 1);
    _each = _each * .7 + math.max(one, 1) * .3;
  }
}
