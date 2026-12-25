// 陪刷在电脑上「看一眼」：用 Windows 自带的 GDI 把小窗所在的那块屏幕拍下来，缩小，压成 JPEG。
// 不写文件。点了眼睛拍一张；开发者选项里的自动看屏开着时，一秒拍一张留在内存里比。
import 'dart:ffi';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

import 'talk.dart';

final class _Rect extends Struct {
  @Int32()
  external int l, t, r, b;
}

final class _MonInfo extends Struct {
  @Uint32()
  external int size;
  external _Rect mon, work;
  @Uint32()
  external int flags;
}

final class _BmpHead extends Struct {
  @Uint32()
  external int size;
  @Int32()
  external int w, h;
  @Uint16()
  external int planes, bits;
  @Uint32()
  external int comp, image;
  @Int32()
  external int px, py;
  @Uint32()
  external int used, important;
}

/// 自动看屏在电脑上的一眼：原样留在内存里，要发才压
class WinFrame {
  final Uint8List bgra;
  final int w, h;
  const WinFrame(this.bgra, this.w, this.h);

  bool get black => WinEye.isBlack(bgra);

  /// 自己的小窗涂成这个灰，指纹里算 0（不比）
  static const veil = 0x7F;

  /// 缩成 [cols]×[rows] 个灰点。每格抽 16 个像素平均，够看出换没换画面
  Uint8List sig(int cols, int rows) {
    final out = Uint8List(cols * rows);
    for (var r = 0; r < rows; r++) {
      for (var c = 0; c < cols; c++) {
        var sum = 0, n = 0;
        for (var i = 0; i < 16; i++) {
          final x = ((c + (i % 4 + 0.5) / 4) * w / cols).floor();
          final y = ((r + (i ~/ 4 + 0.5) / 4) * h / rows).floor();
          final p = (y * w + x) * 4;
          if (bgra[p + 3] == 0xFE) continue; // 涂掉的那块
          sum += (bgra[p] * 29 + bgra[p + 1] * 150 + bgra[p + 2] * 77) >> 8;
          n++;
        }
        // 有一半以上被挡住就不算；0 留给「不比」
        out[r * cols + c] = n < 8 ? 0 : (sum ~/ n).clamp(1, 255);
      }
    }
    return out;
  }

  /// 把 [l],[t],[r],[b] 这块涂灰，第四个字节记成 0xFE 当记号
  static void cover(Uint8List d, int w, int h, int l, int t, int r, int b) {
    for (var y = t.clamp(0, h); y < b.clamp(0, h); y++) {
      for (var x = l.clamp(0, w); x < r.clamp(0, w); x++) {
        final p = (y * w + x) * 4;
        d[p] = d[p + 1] = d[p + 2] = veil;
        d[p + 3] = 0xFE;
      }
    }
  }
}

class WinEye {
  WinEye._();

  /// 最前面是哪个窗口：标题，和是不是喵载自己
  static ({String title, bool own}) front() {
    final u = DynamicLibrary.open('user32.dll');
    final fg = u.lookupFunction<IntPtr Function(), int Function()>(
      'GetForegroundWindow',
    )();
    final own = u.lookupFunction<IntPtr Function(), int Function()>(
      'GetActiveWindow',
    )();
    if (fg == 0) return (title: '', own: false);
    final text = u
        .lookupFunction<
          Int32 Function(IntPtr, Pointer<Utf16>, Int32),
          int Function(int, Pointer<Utf16>, int)
        >('GetWindowTextW');
    return using((a) {
      final b = a<Uint16>(512).cast<Utf16>();
      final n = text(fg, b, 512);
      return (title: n <= 0 ? '' : b.toDartString(length: n), own: fg == own);
    });
  }

  /// 浏览器标签、B站 客户端的窗口标题里都带着这几个字
  static bool isBili(String title) =>
      RegExp('哔哩哔哩|bilibili', caseSensitive: false).hasMatch(title) &&
      !RegExp('消息中心|私信|支付|收银台|登录').hasMatch(title);

  /// 记住自己是哪个窗口：点「自动看」那一下它正在最前面，切走以后系统就不告诉我们了
  static void remember() {
    final own = DynamicLibrary.open(
      'user32.dll',
    ).lookupFunction<IntPtr Function(), int Function()>('GetActiveWindow')();
    if (own != 0) _self = own;
  }

  /// 拍一张，自己的小窗涂掉
  static WinFrame frame(int side) {
    final (d, w, h) = shoot(side);
    final u = DynamicLibrary.open('user32.dll');
    final own = u.lookupFunction<IntPtr Function(), int Function()>(
      'GetActiveWindow',
    )();
    final win = own != 0 ? own : _self;
    if (own != 0) _self = own;
    if (win == 0) return WinFrame(d, w, h);
    using((a) {
      final r = a<_Rect>();
      final get = u
          .lookupFunction<
            Int32 Function(IntPtr, Pointer<_Rect>),
            int Function(int, Pointer<_Rect>)
          >('GetWindowRect');
      if (get(win, r) == 0) return;
      final (ox, oy, sw, sh) = _lastMon;
      int fx(int v) => ((v - ox) * w / sw).round();
      int fy(int v) => ((v - oy) * h / sh).round();
      WinFrame.cover(
        d,
        w,
        h,
        fx(r.ref.l),
        fy(r.ref.t),
        fx(r.ref.r),
        fy(r.ref.b),
      );
    });
    return WinFrame(d, w, h);
  }

  static int _self = 0;
  static (int, int, int, int) _lastMon = (0, 0, 1, 1);

  /// 压成 JPEG；[small] = 边长减半（给模型看个大概就行的旧画面）
  static Uint8List pack((Uint8List, int, int, int, bool) a) {
    final (raw, w, h, max, small) = a;
    if (!small) return encode((raw, w, h, max));
    final m = img.copyResize(
      img.Image.fromBytes(
        width: w,
        height: h,
        bytes: raw.buffer,
        bytesOffset: raw.offsetInBytes,
        numChannels: 4,
        order: img.ChannelOrder.bgra,
      ).convert(numChannels: 3),
      width: w ~/ 2,
      interpolation: img.Interpolation.average,
    );
    return img.encodeJpg(m, quality: 74);
  }

  static Future<TalkShot> grab(int side, int max) async {
    final (rgba, w, h) = shoot(side);
    if (isBlack(rgba)) return TalkShot(Uint8List(0), w, h, black: true);
    final jpg = await compute(encode, (rgba, w, h, max));
    return TalkShot(jpg, w, h);
  }

  /// BGRA 原样抓出来
  static (Uint8List, int, int) shoot(int side) {
    final u = DynamicLibrary.open('user32.dll');
    final g = DynamicLibrary.open('gdi32.dll');
    final fg = u.lookupFunction<IntPtr Function(), int Function()>(
      'GetActiveWindow',
    );
    final fg2 = u.lookupFunction<IntPtr Function(), int Function()>(
      'GetForegroundWindow',
    );
    final monOf = u
        .lookupFunction<
          IntPtr Function(IntPtr, Uint32),
          int Function(int, int)
        >('MonitorFromWindow');
    final monInfo = u
        .lookupFunction<
          Int32 Function(IntPtr, Pointer<_MonInfo>),
          int Function(int, Pointer<_MonInfo>)
        >('GetMonitorInfoW');
    final getDc = u.lookupFunction<IntPtr Function(IntPtr), int Function(int)>(
      'GetDC',
    );
    final freeDc = u
        .lookupFunction<Int32 Function(IntPtr, IntPtr), int Function(int, int)>(
          'ReleaseDC',
        );
    final newDc = g.lookupFunction<IntPtr Function(IntPtr), int Function(int)>(
      'CreateCompatibleDC',
    );
    final delDc = g.lookupFunction<Int32 Function(IntPtr), int Function(int)>(
      'DeleteDC',
    );
    final dib = g
        .lookupFunction<
          IntPtr Function(
            IntPtr,
            Pointer<_BmpHead>,
            Uint32,
            Pointer<Pointer<Uint8>>,
            IntPtr,
            Uint32,
          ),
          int Function(
            int,
            Pointer<_BmpHead>,
            int,
            Pointer<Pointer<Uint8>>,
            int,
            int,
          )
        >('CreateDIBSection');
    final pick = g
        .lookupFunction<
          IntPtr Function(IntPtr, IntPtr),
          int Function(int, int)
        >('SelectObject');
    final del = g.lookupFunction<Int32 Function(IntPtr), int Function(int)>(
      'DeleteObject',
    );
    final mode = g
        .lookupFunction<Int32 Function(IntPtr, Int32), int Function(int, int)>(
          'SetStretchBltMode',
        );
    final org = g
        .lookupFunction<
          Int32 Function(IntPtr, Int32, Int32, Pointer<Void>),
          int Function(int, int, int, Pointer<Void>)
        >('SetBrushOrgEx');
    final blt = g
        .lookupFunction<
          Int32 Function(
            IntPtr,
            Int32,
            Int32,
            Int32,
            Int32,
            IntPtr,
            Int32,
            Int32,
            Int32,
            Int32,
            Uint32,
          ),
          int Function(int, int, int, int, int, int, int, int, int, int, int)
        >('StretchBlt');
    final flush = g.lookupFunction<Int32 Function(), int Function()>(
      'GdiFlush',
    );

    return using((a) {
      final own = fg();
      final mi = a<_MonInfo>()..ref.size = sizeOf<_MonInfo>();
      if (monInfo(monOf(own != 0 ? own : fg2(), 2), mi) == 0) {
        throw const TalkFail('找不到这块屏幕，拍不了');
      }
      final r = mi.ref.mon;
      final sw = r.r - r.l, sh = r.b - r.t;
      _lastMon = (r.l, r.t, sw, sh);
      final s = sw < sh ? sw : sh;
      final k = s <= side ? 1.0 : side / s;
      final w = (sw * k).floor() ~/ 2 * 2, h = (sh * k).floor() ~/ 2 * 2;
      final screen = getDc(0);
      final mem = newDc(screen);
      final bi = a<_BmpHead>();
      bi.ref
        ..size = sizeOf<_BmpHead>()
        ..w = w
        ..h =
            -h // 负的 = 从上往下放
        ..planes = 1
        ..bits = 32;
      final bits = a<Pointer<Uint8>>();
      final bmp = dib(screen, bi, 0, bits, 0, 0);
      if (screen == 0 || mem == 0 || bmp == 0) {
        throw const TalkFail('系统没让拍屏幕');
      }
      final old = pick(mem, bmp);
      mode(mem, 4); // HALFTONE：缩小时字不会断笔画
      org(mem, 0, 0, nullptr);
      final ok = blt(mem, 0, 0, w, h, screen, r.l, r.t, sw, sh, 0x40CC0020);
      flush();
      final out = Uint8List.fromList(bits.value.asTypedList(w * h * 4));
      pick(mem, old);
      del(bmp);
      delDc(mem);
      freeDc(0, screen);
      if (ok == 0) throw const TalkFail('系统没让拍屏幕（锁屏、管理员窗口弹出来时会这样）');
      return (out, w, h);
    });
  }

  @visibleForTesting
  static bool isBlack(Uint8List b) {
    final step = (b.length ~/ 4 ~/ 600).clamp(1, 1 << 30) * 4;
    for (var i = 0; i + 2 < b.length; i += step) {
      if (b[i] > 10 || b[i + 1] > 10 || b[i + 2] > 10) return false;
    }
    return true;
  }

  /// 压到 [max] 字节以内：先降画质，还不行再缩小
  static Uint8List encode((Uint8List, int, int, int) a) {
    final (raw, w, h, max) = a;
    var m = img.Image.fromBytes(
      width: w,
      height: h,
      bytes: raw.buffer,
      bytesOffset: raw.offsetInBytes,
      numChannels: 4,
      order: img.ChannelOrder.bgra,
    ).convert(numChannels: 3);
    var q = 82;
    while (true) {
      final o = img.encodeJpg(m, quality: q);
      if (max <= 0 || o.length <= max || (q <= 50 && m.width <= 320)) return o;
      if (q > 50) {
        q -= 12;
      } else {
        m = img.copyResize(
          m,
          width: m.width * 4 ~/ 5,
          interpolation: img.Interpolation.average,
        );
        q = 74;
      }
    }
  }
}
