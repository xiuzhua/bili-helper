// 摄像头送来的一帧，和从里面抠出一小块喂给模型。
// 手机给的是 YUV（亮度一张、颜色两张小的），电脑给的是 BGRA；两边摆放也不一样：
// 手机竖着拿时传感器是横的，要转 90° 才是正的。这里把差别都收掉，外面只管「正着看」的坐标
import 'dart:math' as math;
import 'dart:typed_data';

enum FramePix { yuv, bgra, rgb }

class HandFrame {
  /// 传感器给的原始宽高（没转正）
  final int rawW, rawH;
  final FramePix pix;

  /// yuv：亮度；bgra / rgb：整张
  final Uint8List a;
  final int rowA;

  /// 颜色两张小图（yuv 才有）。[step] 两个相邻颜色点隔几个字节：分开放是 1，交错放是 2
  final Uint8List? u, v;
  final int rowUv, step;

  /// 顺时针转几个 90° 才是正的
  final int turn;

  const HandFrame({
    required this.rawW,
    required this.rawH,
    required this.pix,
    required this.a,
    required this.rowA,
    this.u,
    this.v,
    this.rowUv = 0,
    this.step = 1,
    this.turn = 0,
  });

  /// 转正以后的宽高
  int get w => turn.isOdd ? rawH : rawW;
  int get h => turn.isOdd ? rawW : rawH;

  /// 尺寸和字节数对不对得上。对不上就不能抠：越界会让整帧白算
  bool get sound {
    if (rawW < 32 || rawH < 32) return false;
    int need(int row, int rows, int last) => row * (rows - 1) + last;
    switch (pix) {
      case FramePix.bgra:
        return a.length >= need(rowA, rawH, rawW * 4);
      case FramePix.rgb:
        return a.length >= need(rowA, rawH, rawW * 3);
      case FramePix.yuv:
        final cu = u, cv = v;
        if (cu == null || cv == null) return false;
        final cw = (rawW + 1) >> 1, ch = (rawH + 1) >> 1;
        final c = need(rowUv, ch, (cw - 1) * step + 1);
        return a.length >= need(rowA, rawH, rawW) &&
            cu.length >= c &&
            cv.length >= c;
    }
  }

  /// 大概有多亮，0~255。只抽几百个点看
  double get light {
    var sum = 0, n = 0;
    final sx = math.max(1, rawW ~/ 24), sy = math.max(1, rawH ~/ 24);
    for (var y = sy >> 1; y < rawH; y += sy) {
      for (var x = sx >> 1; x < rawW; x += sx) {
        switch (pix) {
          case FramePix.yuv:
            sum += a[y * rowA + x];
          case FramePix.bgra:
            final i = y * rowA + x * 4;
            sum += (a[i] * 29 + a[i + 1] * 150 + a[i + 2] * 77) >> 8;
          case FramePix.rgb:
            final i = y * rowA + x * 3;
            sum += (a[i] * 77 + a[i + 1] * 150 + a[i + 2] * 29) >> 8;
        }
        n++;
      }
    }
    return n == 0 ? 0 : sum / n;
  }

  /// 抠一块正方形出来：中心 ([cx], [cy])、边长 [side]、转 [rot] 弧度（都是转正以后的坐标），
  /// 缩成 [n]×[n]，RGB 0~1 写进 [out]。画面外面填黑
  void crop(
    double cx,
    double cy,
    double side,
    double rot,
    int n,
    Float32List out,
  ) {
    final s = side / n;
    // 缩得很小时一格多采几个点再平均，不然远处的手指会断成一截一截的
    final k = (s / 1.6).ceil().clamp(1, 4);
    final c = math.cos(rot) * s, d = math.sin(rot) * s;
    // 转正以后的坐标：x = ox + c*i - d*j，y = oy + d*i + c*j
    final m = (n - 1) / 2;
    var ox = cx - c * m + d * m, oy = cy - d * m - c * m;
    // 换成传感器坐标
    double ax, bx, ay, by;
    switch (turn & 3) {
      case 1: // 传感器 x = 正 y，传感器 y = rawH - 正 x
        ax = d;
        bx = c;
        ay = -c;
        by = d;
        final t = ox;
        ox = oy;
        oy = rawH - t;
      case 2:
        ax = -c;
        bx = d;
        ay = -d;
        by = -c;
        ox = rawW - ox;
        oy = rawH - oy;
      case 3: // 传感器 x = rawW - 正 y，传感器 y = 正 x
        ax = -d;
        bx = -c;
        ay = c;
        by = -d;
        final t = ox;
        ox = rawW - oy;
        oy = t;
      default:
        ax = c;
        bx = -d;
        ay = d;
        by = c;
    }
    if (k == 1) {
      _one(ox - .5, oy - .5, ax, bx, ay, by, n, out);
    } else {
      _many(ox, oy, ax, bx, ay, by, n, k, out);
    }
  }

  /// 放大或者差不多大：四个点之间取中间值
  void _one(
    double ox,
    double oy,
    double ax,
    double bx,
    double ay,
    double by,
    int n,
    Float32List out,
  ) {
    const f = 1 / 255.0;
    final maxX = rawW - 1, maxY = rawH - 1;
    final a = this.a, cu = u, cv = v;
    final bpp = pix == FramePix.bgra ? 4 : 3;
    final r0 = pix == FramePix.bgra ? 2 : 0;
    var o = 0;
    for (var j = 0; j < n; j++) {
      for (var i = 0; i < n; i++, o += 3) {
        final x = ox + ax * i + bx * j, y = oy + ay * i + by * j;
        if (x < -.5 || y < -.5 || x > maxX + .5 || y > maxY + .5) {
          out[o] = out[o + 1] = out[o + 2] = 0;
          continue;
        }
        final fx = x.floor(), fy = y.floor();
        final x0 = fx < 0 ? 0 : fx, y0 = fy < 0 ? 0 : fy;
        final x1 = fx >= maxX ? maxX : fx + 1;
        final y1 = fy >= maxY ? maxY : fy + 1;
        final wx = x - fx, wy = y - fy;
        final w11 = wx * wy, w10 = wx - w11, w01 = wy - w11;
        final w00 = 1 - wx - w01;
        if (cu != null && cv != null) {
          final p0 = y0 * rowA, p1 = y1 * rowA;
          final l =
              a[p0 + x0] * w00 +
              a[p0 + x1] * w10 +
              a[p1 + x0] * w01 +
              a[p1 + x1] * w11;
          final q = (y0 >> 1) * rowUv + (x0 >> 1) * step;
          final cb = cu[q] - 128, cr = cv[q] - 128;
          out[o] = _unit((l + 1.402 * cr) * f);
          out[o + 1] = _unit((l - .344136 * cb - .714136 * cr) * f);
          out[o + 2] = _unit((l + 1.772 * cb) * f);
        } else {
          final p00 = y0 * rowA + x0 * bpp, p10 = y0 * rowA + x1 * bpp;
          final p01 = y1 * rowA + x0 * bpp, p11 = y1 * rowA + x1 * bpp;
          for (var t = 0; t < 3; t++) {
            final z = (r0 - t).abs();
            out[o + t] =
                (a[p00 + z] * w00 +
                    a[p10 + z] * w10 +
                    a[p01 + z] * w01 +
                    a[p11 + z] * w11) *
                f;
          }
        }
      }
    }
  }

  static double _unit(double x) => x < 0 ? 0 : (x > 1 ? 1 : x);

  /// 缩小：一格里采 k×k 个点平均
  void _many(
    double ox,
    double oy,
    double ax,
    double bx,
    double ay,
    double by,
    int n,
    int k,
    Float32List out,
  ) {
    final a = this.a, cu = u, cv = v;
    final bpp = pix == FramePix.bgra ? 4 : 3;
    final r0 = pix == FramePix.bgra ? 2 : 0;
    final g = 1 / (255.0 * k * k);
    var o = 0;
    for (var j = 0; j < n; j++) {
      for (var i = 0; i < n; i++, o += 3) {
        var r = 0.0, gg = 0.0, b = 0.0;
        for (var q = 0; q < k; q++) {
          final jj = j + (q + .5) / k - .5;
          for (var p = 0; p < k; p++) {
            final ii = i + (p + .5) / k - .5;
            final x = (ox + ax * ii + bx * jj).floor();
            final y = (oy + ay * ii + by * jj).floor();
            if (x < 0 || y < 0 || x >= rawW || y >= rawH) continue;
            if (cu != null && cv != null) {
              final l = a[y * rowA + x];
              final c = (y >> 1) * rowUv + (x >> 1) * step;
              final cb = cu[c] - 128, cr = cv[c] - 128;
              r += l + 1.402 * cr;
              gg += l - .344136 * cb - .714136 * cr;
              b += l + 1.772 * cb;
            } else {
              final c = y * rowA + x * bpp;
              r += a[c + r0];
              gg += a[c + 1];
              b += a[c + 2 - r0];
            }
          }
        }
        out[o] = _unit(r * g);
        out[o + 1] = _unit(gg * g);
        out[o + 2] = _unit(b * g);
      }
    }
  }
}
