// 陪刷在电脑上的麦克风和喇叭：Windows 自带的 waveIn / waveOut，不用再装别的包。
// 每 40 毫秒看一眼哪一小段录好了、放完了，不开系统回调（回调从别的线程进来，Dart 接不住）。
import 'dart:async';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'talk.dart';

final class _Fmt extends Struct {
  @Uint16()
  external int tag, ch;
  @Uint32()
  external int rate, bytes;
  @Uint16()
  external int align, bits, extra;
}

final class _Hdr extends Struct {
  external Pointer<Uint8> data;
  @Uint32()
  external int len, got;
  @UintPtr()
  external int user;
  @Uint32()
  external int flags, loops;
  external Pointer<Void> next;
  @UintPtr()
  external int res;
}

typedef _OpenN =
    Uint32 Function(
      Pointer<IntPtr>,
      Uint32,
      Pointer<_Fmt>,
      UintPtr,
      UintPtr,
      Uint32,
    );
typedef _OpenD =
    int Function(Pointer<IntPtr>, int, Pointer<_Fmt>, int, int, int);
typedef _HdrN = Uint32 Function(IntPtr, Pointer<_Hdr>, Uint32);
typedef _HdrD = int Function(int, Pointer<_Hdr>, int);
typedef _OneN = Uint32 Function(IntPtr);
typedef _OneD = int Function(int);

/// 一边（录 / 放）要用的几个函数
class _Mm {
  _Mm(String io)
    : open = _l.lookupFunction<_OpenN, _OpenD>('wave${io}Open'),
      prep = _l.lookupFunction<_HdrN, _HdrD>('wave${io}PrepareHeader'),
      unprep = _l.lookupFunction<_HdrN, _HdrD>('wave${io}UnprepareHeader'),
      push = _l.lookupFunction<_HdrN, _HdrD>(
        io == 'In' ? 'waveInAddBuffer' : 'waveOutWrite',
      ),
      reset = _l.lookupFunction<_OneN, _OneD>('wave${io}Reset'),
      close = _l.lookupFunction<_OneN, _OneD>('wave${io}Close');
  static final _l = DynamicLibrary.open('winmm.dll');
  final _OpenD open;
  final _HdrD prep, unprep, push;
  final _OneD reset, close;
  static final start = _l.lookupFunction<_OneN, _OneD>('waveInStart');

  /// 打开默认设备；返回 (句柄, 错误码)
  (int, int) go(int rate) => using((a) {
    final f = a<_Fmt>();
    f.ref
      ..tag = 1
      ..ch = 1
      ..rate = rate
      ..bytes = rate * 2
      ..align = 2
      ..bits = 16
      ..extra = 0;
    final h = a<IntPtr>();
    final e = open(h, 0xFFFFFFFF, f, 0, 0, 0);
    return (h.value, e);
  });

  Pointer<_Hdr> make(int h, int size, [Uint8List? fill]) {
    final p = calloc<_Hdr>();
    p.ref
      ..data = calloc<Uint8>(size)
      ..len = size;
    if (fill != null) p.ref.data.asTypedList(size).setAll(0, fill);
    prep(h, p, sizeOf<_Hdr>());
    return p;
  }

  void drop(int h, Pointer<_Hdr> p) {
    unprep(h, p, sizeOf<_Hdr>());
    calloc.free(p.ref.data);
    calloc.free(p);
  }
}

const _done = 1;

class WinEar {
  static final _m = _Mm('In');
  int _h = 0;
  Timer? _t;
  final _bufs = <Pointer<_Hdr>>[];

  void open(int rate, void Function(Uint8List) onPcm) {
    close();
    final (h, e) = _m.go(rate);
    if (e != 0) {
      throw TalkFail(switch (e) {
        2 || 6 => '这台电脑没找到麦克风，插上再试',
        4 => '麦克风被别的程序占着',
        1 => '麦克风开不了。看看 Windows 设置 → 隐私 → 麦克风 里，「允许桌面应用访问」开没开',
        _ => '麦克风开不了（$e）',
      });
    }
    _h = h;
    final size = rate ~/ 10 * 2; // 0.1 秒一段
    for (var i = 0; i < 6; i++) {
      final p = _m.make(h, size);
      _bufs.add(p);
      _m.push(h, p, sizeOf<_Hdr>());
    }
    _Mm.start(h);
    var at = 0;
    _t = Timer.periodic(const Duration(milliseconds: 40), (_) {
      // 按顺序收，录好一段收一段
      while (_h == h && _bufs[at].ref.flags & _done != 0) {
        final p = _bufs[at];
        at = (at + 1) % _bufs.length;
        final b = Uint8List.fromList(p.ref.data.asTypedList(p.ref.got));
        p.ref.flags &= ~_done;
        p.ref.got = 0;
        _m.push(h, p, sizeOf<_Hdr>());
        if (b.isNotEmpty) onPcm(b);
      }
    });
  }

  void close() {
    _t?.cancel();
    _t = null;
    final h = _h;
    if (h == 0) return;
    _h = 0;
    _m.reset(h);
    for (final p in _bufs) {
      _m.drop(h, p);
    }
    _bufs.clear();
    _m.close(h);
  }
}

class WinMouth {
  static final _m = _Mm('Out');
  int _h = 0, _rate = 24000;
  Timer? _t;
  final _bufs = <(Pointer<_Hdr>, int)>[];
  DateTime _head = DateTime(0);

  void play(Uint8List pcm, int rate) {
    if (pcm.isEmpty) return;
    if (_h == 0 || rate != _rate) {
      stop();
      final (h, e) = _m.go(rate);
      if (e != 0) throw TalkFail('这台电脑放不出声音（$e）');
      _h = h;
      _rate = rate;
      _t = Timer.periodic(const Duration(milliseconds: 40), (_) => _sweep());
    }
    final p = _m.make(_h, pcm.length, pcm);
    if (_bufs.isEmpty) _head = DateTime.now();
    _bufs.add((p, pcm.length));
    _m.push(_h, p, sizeOf<_Hdr>());
  }

  void _sweep() {
    while (_bufs.isNotEmpty && _bufs.first.$1.ref.flags & _done != 0) {
      _m.drop(_h, _bufs.removeAt(0).$1);
      _head = DateTime.now();
    }
  }

  /// 还有多少毫秒没放完
  int get left {
    if (_bufs.isEmpty) return 0;
    final all = _bufs.fold<int>(0, (s, e) => s + e.$2) * 1000 ~/ (_rate * 2);
    final past = DateTime.now().difference(_head).inMilliseconds;
    return (all - past).clamp(0, 1 << 30);
  }

  void stop() {
    _t?.cancel();
    _t = null;
    final h = _h;
    if (h == 0) return;
    _h = 0;
    _m.reset(h);
    for (final (p, _) in _bufs) {
      _m.drop(h, p);
    }
    _bufs.clear();
    _m.close(h);
  }
}
