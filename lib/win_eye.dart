// 陪刷在电脑上「看一眼」：用 Windows 自带的 GDI 把小窗所在的那块屏幕拍下来，缩小，压成 JPEG。
// 不写文件。只在点了眼睛的时候拍一张。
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

class WinEye {
  WinEye._();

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
  @visibleForTesting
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
