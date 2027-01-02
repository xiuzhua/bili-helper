// v1.4：电脑版（Windows 10 / 11）替代手机原生功能的部分。
//  - 打开文件 / 打开链接 / 在文件夹里选中：交给资源管理器
//  - 登录信息加密：Windows 自带的 DPAPI（按当前 Windows 账号加密，拷到别的电脑解不开）
//  - 画中画：把窗口缩成置顶小窗（window_manager）
import 'dart:convert';
import 'dart:ffi' hide Size;
import 'dart:io';
import 'dart:ui' show Offset, Size;

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart' show Alignment;
import 'package:window_manager/window_manager.dart';

import 'desk_shell.dart';
import 'plat.dart';
import 'win_state.dart';

class Win {
  Win._();

  // ---------------- 窗口 ----------------
  static const minSize = Size(400, 520);

  /// main() 里调一次：标题、最小尺寸，照上次的大小和位置摆好。
  /// [hidden]：开机自动启动，先不露面
  static Future<void> initWindow({bool hidden = false}) async {
    await windowManager.ensureInitialized();
    final last = await WinState.load();
    final at = WinState.fit(last.rect, await WinState.screens());
    await windowManager.waitUntilReadyToShow(
      const WindowOptions(title: '喵载', minimumSize: minSize),
      () async {
        await windowManager.setBounds(at);
        await _resizable(); // v1.3：确保能拖边框缩放、能最大化
        if (hidden) {
          if (last.max) await DeskShell.maxLater();
        } else {
          await show(max: last.max);
        }
        WinWatch.I.start(WinState(at, last.max));
      },
    );
  }

  /// 从托盘里、从提醒里把窗口叫出来
  static Future<void> show({bool max = false}) async {
    if (await DeskShell.show(max: max)) return;
    // 原生那头没接上（自己 flutter run 时），用插件的
    if (await windowManager.isMinimized()) await windowManager.restore();
    await windowManager.show();
    await windowManager.focus();
    if (max) await windowManager.maximize();
  }

  /// v1.3：有的电脑上窗口拖不动边框（尤其是退出全屏 / 小窗以后），每次都明确打开一次
  static Future<void> _resizable() async {
    try {
      await windowManager.setResizable(true);
      await windowManager.setMaximizable(true);
      await windowManager.setMinimumSize(minSize);
    } catch (_) {}
  }

  static _WinRect? _before;
  static bool _beforeMax = false;

  /// 「小窗播放」：记下原来的位置大小，缩到右下角置顶
  static Future<bool> miniEnter(int w, int h) async {
    WinWatch.I.paused = true; // 小窗的大小不记
    try {
      _beforeMax = await windowManager.isMaximized();
      if (_beforeMax) await windowManager.unmaximize();
      final b = await windowManager.getBounds();
      _before = _WinRect(b.left, b.top, b.width, b.height);
      final ratio = (w > 0 && h > 0) ? w / h : 16 / 9;
      const mw = 400.0;
      final mh = (mw / ratio).clamp(160.0, 420.0);
      await windowManager.setMinimumSize(const Size(200, 120));
      await windowManager.setAlwaysOnTop(true);
      await windowManager.setSize(Size(mw, mh));
      await windowManager.setAlignment(Alignment.bottomRight);
      return true;
    } catch (_) {
      WinWatch.I.paused = false;
      return false;
    }
  }

  /// 陪刷：缩成右下角一块竖着的置顶小窗，用 [miniExit] 变回去
  static Future<bool> talkEnter() async {
    WinWatch.I.paused = true;
    try {
      _beforeMax = await windowManager.isMaximized();
      if (_beforeMax) await windowManager.unmaximize();
      final b = await windowManager.getBounds();
      _before = _WinRect(b.left, b.top, b.width, b.height);
      await windowManager.setMinimumSize(const Size(280, 320));
      await windowManager.setAlwaysOnTop(true);
      await windowManager.setSize(const Size(360, 520));
      await windowManager.setAlignment(Alignment.bottomRight);
      return true;
    } catch (_) {
      WinWatch.I.paused = false;
      return false;
    }
  }

  /// 拍屏幕的一瞬间自己先变透明，免得挡着
  static Future<void> ghost(bool on) async {
    try {
      await windowManager.setOpacity(on ? 0 : 1);
    } catch (_) {
      // 老显卡驱动不支持就算了，拍到自己也没关系
    }
  }

  static Future<void> miniExit() async {
    try {
      await windowManager.setAlwaysOnTop(false);
      await windowManager.setMinimumSize(minSize);
      final b = _before;
      if (b != null) {
        await windowManager.setBounds(
          null,
          position: Offset(b.left, b.top),
          size: Size(b.width, b.height),
        );
      }
      if (_beforeMax) await windowManager.maximize();
    } catch (_) {}
    WinWatch.I.paused = false;
    await _resizable();
  }

  /// v1.4.0：铺满整个屏幕 / 退回窗口（播放器「全屏」里再按 F 或 F11）
  static Future<bool> screenFull(bool on) async {
    try {
      await windowManager.setFullScreen(on);
      if (!on) await _resizable();
      return on;
    } catch (_) {
      return false;
    }
  }

  /// 小窗里按住拖动整个窗口
  static Future<void> drag() async {
    try {
      await windowManager.startDragging();
    } catch (_) {}
  }

  // ---------------- 文件 / 链接 ----------------

  /// 用默认程序打开文件；null = 成功
  static Future<String?> open(String path) async {
    if (!await File(path).exists() && !await Directory(path).exists())
      return '文件不在了';
    try {
      await Process.start('explorer.exe', [Plat.winPath(path)]);
      return null;
    } catch (e) {
      return '打开失败：$e';
    }
  }

  /// 电脑上没有系统分享：在文件夹里选中，拖到微信 / QQ 就能发
  static Future<String?> reveal(String path) async {
    try {
      await Process.start('explorer.exe', ['/select,', Plat.winPath(path)]);
      return '电脑上没有「分享」，已在文件夹里选中，拖到微信 / QQ 窗口就能发';
    } catch (e) {
      return '打不开文件夹：$e';
    }
  }

  /// 用默认浏览器打开网址；null = 成功
  static Future<String?> openLink(String url) async {
    final u = Uri.tryParse(url);
    if (u == null || (u.scheme != 'https' && u.scheme != 'http'))
      return '只能打开网页链接';
    try {
      await Process.start('rundll32.exe', [
        'url.dll,FileProtocolHandler',
        u.toString(),
      ]);
      return null;
    } catch (e) {
      return '$e';
    }
  }

  static Future<int> delete(List<String> paths) async {
    var n = 0;
    for (final p in paths) {
      try {
        final f = File(p);
        if (await f.exists()) await f.delete();
        n++;
      } catch (_) {}
    }
    return n;
  }

  // ---------------- DPAPI ----------------
  static bool? _ok;

  /// 加解密来回试一次，通了才用；不通就退回普通文件（和手机上 Keystore 坏了一样）
  static Future<bool> secureOk() async {
    final c = _ok;
    if (c != null) return c;
    try {
      const probe = 'bili-helper';
      final back = utf8.decode(_crypt(_crypt(utf8.encode(probe), true), false));
      return _ok = back == probe;
    } catch (_) {
      return _ok = false;
    }
  }

  static Future<String> encrypt(String b64) async =>
      base64Encode(_crypt(base64Decode(b64), true));
  static Future<String> decrypt(String b64) async =>
      base64Encode(_crypt(base64Decode(b64), false));

  /// v1.4-B：所在磁盘剩余空间（当前用户能用的部分），查不到返回 null
  static int? freeBytes(String path) {
    final kernel32 = DynamicLibrary.open('kernel32.dll');
    final f = kernel32
        .lookupFunction<
          Int32 Function(
            Pointer<Utf16>,
            Pointer<Uint64>,
            Pointer<Uint64>,
            Pointer<Uint64>,
          ),
          int Function(
            Pointer<Utf16>,
            Pointer<Uint64>,
            Pointer<Uint64>,
            Pointer<Uint64>,
          )
        >('GetDiskFreeSpaceExW');
    // 文件夹可能还没建：往上找一个存在的
    var dir = Directory(path);
    while (!dir.existsSync() && dir.parent.path != dir.path) {
      dir = dir.parent;
    }
    final p = dir.path.toNativeUtf16();
    final avail = calloc<Uint64>();
    try {
      if (f(p, avail, nullptr, nullptr) == 0) return null;
      return avail.value;
    } finally {
      calloc.free(p);
      calloc.free(avail);
    }
  }

  /// 「音乐」文件夹现在在哪（可能被挪到 D 盘了），问不到返回 null
  static String? musicDir() {
    final shell32 = DynamicLibrary.open('shell32.dll');
    final ole32 = DynamicLibrary.open('ole32.dll');
    final ask = shell32
        .lookupFunction<
          Int32 Function(
            Pointer<Uint8>,
            Uint32,
            IntPtr,
            Pointer<Pointer<Utf16>>,
          ),
          int Function(Pointer<Uint8>, int, int, Pointer<Pointer<Utf16>>)
        >('SHGetKnownFolderPath');
    final free = ole32
        .lookupFunction<
          Void Function(Pointer<Utf16>),
          void Function(Pointer<Utf16>)
        >('CoTaskMemFree');
    // FOLDERID_Music {4BD8D571-6D19-48D3-BE97-422220080E43}
    const id = [
      0x71, 0xD5, 0xD8, 0x4B, 0x19, 0x6D, 0xD3, 0x48, //
      0xBE, 0x97, 0x42, 0x22, 0x20, 0x08, 0x0E, 0x43,
    ];
    final guid = calloc<Uint8>(16);
    final out = calloc<Pointer<Utf16>>();
    try {
      for (var i = 0; i < 16; i++) {
        guid[i] = id[i];
      }
      final ok = ask(guid, 0, 0, out) == 0;
      final p = ok && out.value != nullptr ? out.value.toDartString() : null;
      free(out.value); // 没成功也要还，给空的它不介意
      return p;
    } finally {
      calloc.free(guid);
      calloc.free(out);
    }
  }

  /// 测试里换掉 [_look]
  @visibleForTesting
  static (int, int) Function(String path)? testLook;

  /// 文件、文件夹的 (属性, 重解析标记)，问不到是两个 0。扫本地歌时在别的线程里用
  static (int, int) _look(String path) {
    if (testLook case final f?) return f(path);
    if (!Platform.isWindows) return (0, 0);
    final p = longPath(path).toNativeUtf16();
    final d = calloc<Uint32>(148); // WIN32_FIND_DATAW，592 个字节
    try {
      final h = _findFirst(p, d);
      if (h == -1) return (0, 0);
      _findClose(h);
      final a = d[0]; // 标记在 dwReserved0，有重解析点时才算数
      return (a, a & _reparse != 0 ? d[9] : 0);
    } finally {
      calloc.free(p);
      calloc.free(d);
    }
  }

  static const _reparse = 0x400;
  static final _kernel = DynamicLibrary.open('kernel32.dll');
  static final _findFirst = _kernel
      .lookupFunction<
        IntPtr Function(Pointer<Utf16>, Pointer<Uint32>),
        int Function(Pointer<Utf16>, Pointer<Uint32>)
      >('FindFirstFileW');
  static final _findClose = _kernel
      .lookupFunction<Int32 Function(IntPtr), int Function(int)>('FindClose');

  /// 直接问系统时用的写法：反斜杠；太长的（260 个字以上系统默认不认）前面加 \\?\
  static String longPath(String path) {
    final p = Plat.winPath(path);
    if (p.length < 248 || p.startsWith(r'\\?\')) return p;
    return p.startsWith(r'\\') ? r'\\?\UNC' + p.substring(1) : r'\\?\' + p;
  }

  /// 隐藏的文件夹。只看「隐藏」不看「系统」：换过图标的音乐文件夹也会带上「系统」
  static bool hiddenDir(String path) => _look(path).$1 & 0x2 != 0;

  /// 只在 OneDrive 这类网盘上、还没下到电脑里的文件：一读就会去下
  static bool cloudOnly(String path) => _look(path).$1 & 0x441000 != 0;

  /// Dart 把 OneDrive 里的东西也报成「快捷方式」（它们带着网盘自己的标记）。
  /// 返回 true = 其实是文件夹，false = 其实是文件，null = 真的快捷方式、目录联接，或者问不到
  static bool? behindLink(String path) {
    final (a, tag) = _look(path);
    // 0x20000000 这一位：指向别处的（快捷方式、目录联接都有），网盘的没有
    if (a & _reparse == 0 || tag == 0 || tag & 0x20000000 != 0) return null;
    return a & 0x10 != 0;
  }

  static Uint8List _crypt(List<int> data, bool protect) {
    final crypt32 = DynamicLibrary.open('crypt32.dll');
    final kernel32 = DynamicLibrary.open('kernel32.dll');
    final localFree = kernel32
        .lookupFunction<IntPtr Function(IntPtr), int Function(int)>(
          'LocalFree',
        );
    final inBlob = calloc<_DataBlob>();
    final outBlob = calloc<_DataBlob>();
    final buf = calloc<Uint8>(data.isEmpty ? 1 : data.length);
    try {
      buf.asTypedList(data.length).setAll(0, data);
      inBlob.ref
        ..cbData = data.length
        ..pbData = buf;
      final int ok;
      if (protect) {
        final f = crypt32.lookupFunction<_ProtectC, _ProtectDart>(
          'CryptProtectData',
        );
        ok = f(
          inBlob,
          nullptr,
          nullptr,
          nullptr,
          nullptr,
          _uiForbidden,
          outBlob,
        );
      } else {
        final f = crypt32.lookupFunction<_UnprotectC, _UnprotectDart>(
          'CryptUnprotectData',
        );
        ok = f(
          inBlob,
          nullptr,
          nullptr,
          nullptr,
          nullptr,
          _uiForbidden,
          outBlob,
        );
      }
      if (ok == 0) throw StateError('DPAPI 失败');
      final out = Uint8List.fromList(
        outBlob.ref.pbData.asTypedList(outBlob.ref.cbData),
      );
      localFree(outBlob.ref.pbData.address);
      return out;
    } finally {
      calloc.free(buf);
      calloc.free(inBlob);
      calloc.free(outBlob);
    }
  }

  static const _uiForbidden = 0x1; // CRYPTPROTECT_UI_FORBIDDEN
}

/// 只给小窗记位置用的简单矩形
class _WinRect {
  final double left, top, width, height;
  const _WinRect(this.left, this.top, this.width, this.height);
}

final class _DataBlob extends Struct {
  @Uint32()
  external int cbData;
  external Pointer<Uint8> pbData;
}

typedef _ProtectC =
    Int32 Function(
      Pointer<_DataBlob>,
      Pointer<Utf16>,
      Pointer<_DataBlob>,
      Pointer<Void>,
      Pointer<Void>,
      Uint32,
      Pointer<_DataBlob>,
    );
typedef _ProtectDart =
    int Function(
      Pointer<_DataBlob>,
      Pointer<Utf16>,
      Pointer<_DataBlob>,
      Pointer<Void>,
      Pointer<Void>,
      int,
      Pointer<_DataBlob>,
    );
typedef _UnprotectC =
    Int32 Function(
      Pointer<_DataBlob>,
      Pointer<Pointer<Utf16>>,
      Pointer<_DataBlob>,
      Pointer<Void>,
      Pointer<Void>,
      Uint32,
      Pointer<_DataBlob>,
    );
typedef _UnprotectDart =
    int Function(
      Pointer<_DataBlob>,
      Pointer<Pointer<Utf16>>,
      Pointer<_DataBlob>,
      Pointer<Void>,
      Pointer<Void>,
      int,
      Pointer<_DataBlob>,
    );
