// 认手：一帧画面进去，出来手在哪、21 个关节、比的是什么手势。全在本机算，不联网。
//
// 四个小模型都是谷歌 MediaPipe 的（Apache 2.0，assets/hand/）：
//  palm  在画面里找手掌    hand  描出 21 个关节
//  embed 把关节变成一串数  sort  这串数是哪个手势
// 怎么接是照 MediaPipe 公开的源码写的（锚点、转正、归一化的数都一样），没带它那套几十兆的库。
//
// 比原版多做了一件事：离得远时手在整张画面里只剩几个像素，原版就看不见了。
// 这里整张找不到时，再把画面切成几块放大了找（[HandEye.tiles]）。
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_litert/native.dart';

import 'hand_frame.dart';

/// 认得的手势。前八个的顺序就是模型给的顺序，不能动
enum Sign { none, fist, palm, point, down, up, victory, love }

/// 转正以后画面上的一块方的：中心、边长、转多少
class HandBox {
  final double x, y, side, rot;
  final double score;
  const HandBox(this.x, this.y, this.side, this.rot, [this.score = 1]);
}

/// 看见的一只手
class HandSeen {
  final Sign sign;

  /// 手势有几成把握
  final double score;

  /// 真的是只手的把握
  final double sure;

  /// 21 个关节，x y 挨着放，占画面宽高的几分之几
  final Float32List pts;

  /// 手有多大：手指尖到手腕，占画面短边的几分之几（远近就看它）
  final double size;

  /// 手掌心在哪，单位和 [size] 一样
  final double x, y;

  final HandBox next;
  const HandSeen({
    required this.sign,
    required this.score,
    required this.sure,
    required this.pts,
    required this.size,
    required this.x,
    required this.y,
    required this.next,
  });
}

/// 四个模型
class HandNet {
  final Interpreter _palm, _hand, _embed, _sort;
  final List<Delegate> _fast;
  final _palmIn = Float32List(_pn * _pn * 3);
  final _handIn = Float32List(_hn * _hn * 3);
  bool _closed = false;

  static const _pn = 192, _hn = 224;

  HandNet._(this._palm, this._hand, this._embed, this._sort, this._fast);

  factory HandNet({
    required Uint8List palm,
    required Uint8List hand,
    required Uint8List embed,
    required Uint8List sort,
    int threads = 2,
  }) {
    final open = <Interpreter>[];
    final fast = <Delegate>[];
    // [quick]：两个大的交给 XNNPACK 算，快六七倍。它接不上（老机器）就用普通的算，慢但能用
    Interpreter make(Uint8List b, {bool quick = false}) {
      if (quick) {
        final (o, d) = InterpreterFactory.create(
          PerformanceConfig.xnnpack(numThreads: threads),
        );
        try {
          final i = Interpreter.fromBuffer(b, options: o)..allocateTensors();
          if (d != null) fast.add(d);
          open.add(i);
          return i;
        } catch (_) {
          d?.delete();
        } finally {
          o.delete();
        }
      }
      final o = InterpreterOptions()..threads = threads;
      try {
        final i = Interpreter.fromBuffer(b, options: o)..allocateTensors();
        open.add(i);
        return i;
      } finally {
        o.delete();
      }
    }

    try {
      return HandNet._(
        make(palm, quick: true),
        make(hand, quick: true),
        make(embed),
        make(sort),
        fast,
      );
    } catch (_) {
      for (final i in open) {
        i.close();
      }
      for (final d in fast) {
        d.delete();
      }
      rethrow;
    }
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _palm.close();
    _hand.close();
    _embed.close();
    _sort.close();
    for (final d in _fast) {
      d.delete();
    }
  }

  static Float32List _in(Interpreter i, int k) =>
      i.getInputTensor(k).asFloat32View();
  static Float32List _out(Interpreter i, int k) =>
      i.getOutputTensor(k).asFloat32View();

  /// 2016 个锚点的中心：24×24 格每格 2 个，再 12×12 格每格 6 个
  static final Float32List _anchors = () {
    final l = Float32List(2016 * 2);
    var o = 0;
    for (final (cells, each) in const [(24, 2), (12, 6)]) {
      for (var y = 0; y < cells; y++) {
        for (var x = 0; x < cells; x++) {
          for (var k = 0; k < each; k++) {
            l[o++] = (x + .5) / cells;
            l[o++] = (y + .5) / cells;
          }
        }
      }
    }
    return l;
  }();

  /// 在画面的一块方的里找手掌。[x0] [y0] 左上角，[side] 边长。最像的在前，最多 [most] 个
  List<HandBox> palms(
    HandFrame f,
    double x0,
    double y0,
    double side, {
    double min = .5,
    int most = 2,
  }) {
    f.crop(x0 + side / 2, y0 + side / 2, side, 0, _pn, _palmIn);
    _in(_palm, 0).setAll(0, _palmIn);
    _palm.invoke();
    final r0 = _out(_palm, 0), r1 = _out(_palm, 1);
    final (box, sc) = r0.length > r1.length ? (r0, r1) : (r1, r0);
    // 先比没过 sigmoid 的，省得算两千次
    final cut = math.log(min / (1 - min));
    final hits = <(int, double)>[];
    for (var i = 0; i < 2016; i++) {
      if (sc[i] >= cut) hits.add((i, 1 / (1 + math.exp(-sc[i]))));
    }
    if (hits.isEmpty) return const [];
    hits.sort((a, b) => b.$2.compareTo(a.$2));
    // 每个：x0 y0 x1 y1 + 手腕 xy + 中指根 xy
    final all = <(double, Float64List)>[];
    for (final (i, s) in hits.take(60)) {
      final ax = _anchors[i * 2], ay = _anchors[i * 2 + 1], b = i * 18;
      final cx = box[b] / _pn + ax, cy = box[b + 1] / _pn + ay;
      final w = box[b + 2] / _pn, h = box[b + 3] / _pn;
      all.add((
        s,
        Float64List.fromList([
          cx - w / 2,
          cy - h / 2,
          cx + w / 2,
          cy + h / 2,
          box[b + 4] / _pn + ax,
          box[b + 5] / _pn + ay,
          box[b + 8] / _pn + ax,
          box[b + 9] / _pn + ay,
        ]),
      ));
    }
    final out = <HandBox>[];
    while (all.isNotEmpty && out.length < most) {
      final top = all.first;
      // 叠在一起的按把握大小平均成一个
      final near = [
        for (final d in all)
          if (_iou(d.$2, top.$2) > .3) d,
      ];
      all.removeWhere(near.contains);
      final m = Float64List(8);
      var t = 0.0;
      for (final d in near.isEmpty ? [top] : near) {
        t += d.$1;
        for (var k = 0; k < 8; k++) {
          m[k] += d.$2[k] * d.$1;
        }
      }
      if (near.isEmpty) all.remove(top);
      for (var k = 0; k < 8; k++) {
        m[k] = m[k] / t * side + (k.isEven ? x0 : y0);
      }
      final rot = _turn(m[4], m[5], m[6], m[7]);
      final w = m[2] - m[0], h = m[3] - m[1];
      if (w <= 0 || h <= 0) continue;
      // 手掌往手指那头挪半个身子，再放大 2.6 倍，正好框住整只手
      final cx = (m[0] + m[2]) / 2 + h * .5 * math.sin(rot);
      final cy = (m[1] + m[3]) / 2 - h * .5 * math.cos(rot);
      out.add(HandBox(cx, cy, math.max(w, h) * 2.6, rot, top.$1));
    }
    return out;
  }

  static double _iou(Float64List a, Float64List b) {
    final w = math.min(a[2], b[2]) - math.max(a[0], b[0]);
    final h = math.min(a[3], b[3]) - math.max(a[1], b[1]);
    if (w <= 0 || h <= 0) return 0;
    final i = w * h;
    final u = (a[2] - a[0]) * (a[3] - a[1]) + (b[2] - b[0]) * (b[3] - b[1]) - i;
    return u <= 0 ? 0 : i / u;
  }

  /// 从手腕指向手指的方向，和「朝上」差多少
  static double _turn(double x0, double y0, double x1, double y1) {
    final r = math.pi / 2 - math.atan2(y0 - y1, x1 - x0);
    return r - 2 * math.pi * ((r + math.pi) / (2 * math.pi)).floor();
  }

  /// 在框里描关节、认手势。不像手就返回 null
  HandSeen? look(HandFrame f, HandBox b, {double min = .5}) {
    f.crop(b.x, b.y, b.side, b.rot, _hn, _handIn);
    _in(_hand, 0).setAll(0, _handIn);
    _hand.invoke();
    // 四样输出：关节 63、像不像手 1、是不是右手 1、关节的真实比例 63
    final lm = _out(_hand, 0);
    final sure = _out(_hand, 1)[0], right = _out(_hand, 2)[0];
    final real = _out(_hand, 3);
    if (!(sure >= min)) return null;
    final c = math.cos(b.rot), s = math.sin(b.rot);
    final px = Float64List(63);
    for (var i = 0; i < 63; i += 3) {
      final x = (lm[i] / _hn - .5) * b.side,
          y = (lm[i + 1] / _hn - .5) * b.side;
      px[i] = b.x + x * c - y * s;
      px[i + 1] = b.y + x * s + y * c;
      px[i + 2] = lm[i + 2] / _hn / .4 * b.side;
    }
    final rl = Float64List(63);
    for (var i = 0; i < 63; i += 3) {
      rl[i] = real[i] * c - real[i + 1] * s;
      rl[i + 1] = real[i] * s + real[i + 1] * c;
      rl[i + 2] = real[i + 2];
    }
    _shrink(px, _in(_embed, 0));
    _in(_embed, 1)[0] = right;
    _shrink(rl, _in(_embed, 2));
    _embed.invoke();
    _in(_sort, 0).setAll(0, _out(_embed, 0));
    _sort.invoke();
    final p = _out(_sort, 0);
    var best = 0;
    for (var i = 1; i < 8; i++) {
      if (p[i] > p[best]) best = i;
    }
    if (!thumbOut(Sign.values[best], px)) best = 0;
    final pts = Float32List(42);
    for (var i = 0; i < 21; i++) {
      pts[i * 2] = px[i * 3] / f.w;
      pts[i * 2 + 1] = px[i * 3 + 1] / f.h;
    }
    // 手的长短：手掌长的两倍差不多就是整只手，握拳时也准
    final len =
        2 *
        math.sqrt(math.pow(px[27] - px[0], 2) + math.pow(px[28] - px[1], 2));
    final unit = math.min(f.w, f.h);
    return HandSeen(
      sign: Sign.values[best],
      score: p[best],
      sure: sure,
      pts: pts,
      size: len / unit,
      x: (px[0] + px[15] + px[51]) / 3 / unit,
      y: (px[1] + px[16] + px[52]) / 3 / unit,
      next: _follow(px),
    );
  }

  /// 大拇指朝上，指尖得是整只手最高的一处；朝下就得是最低的。
  /// 手自然垂着、大拇指贴着腿，模型有时也说「朝上」，音量就自己往上爬了，这里拦住。
  /// [px] 是 21 个关节，x y z 挨着放，y 往下变大。别的手势一律放行
  static bool thumbOut(Sign s, List<double> px) {
    if (s != Sign.up && s != Sign.down) return true;
    final dir = s == Sign.up ? -1 : 1;
    final long = math.sqrt(
      math.pow(px[27] - px[0], 2) + math.pow(px[28] - px[1], 2),
    );
    final tip = px[13] * dir - long * .1;
    for (var i = 0; i < 21; i++) {
      // 1 到 4 是大拇指自己
      if (i >= 1 && i <= 4) continue;
      if (px[i * 3 + 1] * dir > tip) return false;
    }
    return true;
  }

  /// 挪到手腕是原点、最长的一边是 1。远近、在哪都不影响认手势
  static void _shrink(Float64List p, Float32List out) {
    var x0 = 0.0, x1 = 0.0, y0 = 0.0, y1 = 0.0;
    for (var i = 0; i < 63; i += 3) {
      x0 = math.min(x0, p[i] - p[0]);
      x1 = math.max(x1, p[i] - p[0]);
      y0 = math.min(y0, p[i + 1] - p[1]);
      y1 = math.max(y1, p[i + 1] - p[1]);
    }
    final k = math.max(x1 - x0, y1 - y0) + 1e-5;
    for (var i = 0; i < 63; i++) {
      out[i] = (p[i] - p[i % 3]) / k;
    }
  }

  /// 下一帧手大概在哪：跟着关节走，不用每帧都满画面找
  static HandBox _follow(Float64List p) {
    double x(int i) => p[i * 3];
    double y(int i) => p[i * 3 + 1];
    final mx = ((x(6) + x(14)) / 2 + x(10)) / 2;
    final my = ((y(6) + y(14)) / 2 + y(10)) / 2;
    final rot = _turn(x(0), y(0), mx, my);
    final c = math.cos(-rot), s = math.sin(-rot);
    var x0 = double.infinity, y0 = double.infinity;
    var x1 = -double.infinity, y1 = -double.infinity;
    for (final i in const [0, 1, 2, 3, 5, 6, 9, 10, 13, 14, 17, 18]) {
      final rx = x(i) * c - y(i) * s, ry = x(i) * s + y(i) * c;
      x0 = math.min(x0, rx);
      x1 = math.max(x1, rx);
      y0 = math.min(y0, ry);
      y1 = math.max(y1, ry);
    }
    final h = y1 - y0;
    final rx = (x0 + x1) / 2, ry = (y0 + y1) / 2 - h * .1;
    return HandBox(
      rx * c + ry * s,
      -rx * s + ry * c,
      math.max(x1 - x0, h) * 2,
      rot,
    );
  }
}

/// 一帧一帧地看：上一帧有手就跟着它，没有再找。
/// 每帧最多找两块地方，手机也跟得上；几帧下来整张画面都放大看过一遍
class HandEye {
  final HandNet net;
  HandEye(this.net);

  HandBox? _at;
  int _turnNo = 0;

  /// 跟着的时候隔一阵也抬头看看：手势可能是另一只手比的
  int _since = 0;

  void reset() {
    _at = null;
    _turnNo = 0;
    _since = 0;
  }

  bool get following => _at != null;

  /// 放大看的几块：先是短边那么大的几块，再是六成大的几块。
  /// 互相叠着一点，手正好在缝上也不会漏
  static List<(double, double, double)> tiles(int w, int h) {
    final s = math.min(w, h).toDouble(), l = math.max(w, h).toDouble();
    final out = <(double, double, double)>[];
    void row(double size, double cross) {
      final n = ((l - size * .25) / (size * .75)).ceil().clamp(1, 6);
      for (var i = 0; i < n; i++) {
        final at = n == 1 ? (l - size) / 2 : (l - size) * i / (n - 1);
        out.add(w >= h ? (at, cross, size) : (cross, at, size));
      }
    }

    if (l > s * 1.05) row(s, 0);
    final t = s * .6;
    row(t, 0);
    row(t, s - t);
    return out;
  }

  /// [wide]：每帧除了整张，再放大看几块
  HandSeen? see(HandFrame f, {int wide = 1}) {
    if (!f.sound) return null;
    final at = _at;
    if (at != null) {
      final r = net.look(f, at);
      if (r != null && _ok(r.next, f)) {
        _at = r.next;
        // 跟着的手一直没比手势：每八帧重新找一次，换成比着手势的那只
        if (r.sign != Sign.none || ++_since < 8) {
          if (r.sign != Sign.none) _since = 0;
          return r;
        }
        _since = 0;
        final o = _find(f, 0, 0);
        if (o != null && o.sign != Sign.none) {
          _at = o.next;
          return o;
        }
        return r;
      }
      _at = null;
      _since = 0;
    }
    final hit = _find(f, wide, _turnNo);
    _turnNo += wide;
    if (hit != null) {
      _at = hit.next;
      _turnNo = 0;
    }
    return hit;
  }

  static bool _ok(HandBox b, HandFrame f) =>
      b.side.isFinite &&
      b.side > 12 &&
      b.x > 0 &&
      b.y > 0 &&
      b.x < f.w &&
      b.y < f.h;

  HandSeen? _find(HandFrame f, int wide, int from) {
    final l = math.max(f.w, f.h).toDouble();
    final first = _best(f, net.palms(f, (f.w - l) / 2, (f.h - l) / 2, l));
    if (first != null) return first;
    final ts = tiles(f.w, f.h);
    for (var i = 0; i < wide; i++) {
      final (x, y, s) = ts[(from + i) % ts.length];
      final r = _best(f, net.palms(f, x, y, s));
      if (r != null) return r;
    }
    return null;
  }

  /// 两只手都在时，要比着手势的那只
  HandSeen? _best(HandFrame f, List<HandBox> bs) {
    HandSeen? best;
    for (final b in bs) {
      final r = net.look(f, b);
      if (r == null) continue;
      if (best == null ||
          (best.sign == Sign.none && r.sign != Sign.none) ||
          (best.sign != Sign.none &&
              r.sign != Sign.none &&
              r.score > best.score)) {
        best = r;
      }
    }
    return best;
  }
}
