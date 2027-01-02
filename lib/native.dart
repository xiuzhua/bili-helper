import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'local_songs.dart';
import 'oops.dart';
import 'plat.dart';
import 'win.dart';
import 'desk_shell.dart';

/// 和安卓原生代码（android_src/MainActivity.kt）打交道：打开 / 分享 / 删除文件、读系统信息。
/// iPhone 上由 Swift 那边用同样的名字接着；系统根本没有的东西（画中画、多播锁…）这里直接不问
class Native {
  static const _c = MethodChannel('bili_helper/files');

  /// 让相册 / 音乐 App 马上看到新文件
  static Future<void> scan(List<String> paths) async {
    // iPhone 没有相册扫描这一说，想进相册要自己存（saveToPhotos）
    if (paths.isEmpty || Plat.desktop || Plat.ios) return;
    try {
      await _c.invokeMethod('scan', {'paths': paths});
    } catch (e) {
      Oops.note('文件', '没能通知相册刷新，新文件可能要等一会儿才看得到', e);
    }
  }

  /// 用系统默认应用打开；返回 null = 成功，否则是错误说明
  static Future<String?> open(String path) async {
    if (Plat.desktop) return Win.open(path);
    try {
      final r = await _c.invokeMethod<String>('open', {'path': path});
      return (r == null || r.isEmpty) ? null : r;
    } on PlatformException catch (e) {
      return '打开失败：${e.message}';
    } catch (e) {
      return '打开失败：$e';
    }
  }

  /// 调系统分享（微信 / QQ / 蓝牙…）；返回 null = 成功
  static Future<String?> share(List<String> paths) async {
    if (Plat.desktop) return paths.isEmpty ? null : Win.reveal(paths.first);
    try {
      final r = await _c.invokeMethod<String>('share', {'paths': paths});
      return (r == null || r.isEmpty) ? null : r;
    } on PlatformException catch (e) {
      return '分享失败：${e.message}';
    } catch (e) {
      return '分享失败：$e';
    }
  }

  /// 删除文件，返回删掉（或本来就不在）的个数。
  /// 扫进曲库的本地歌是用户自己的文件，不管从哪里来的都不删
  static Future<int> delete(List<String> paths) async {
    final mine = await LocalSongs.I.keep(paths);
    paths = [
      for (final p in paths)
        if (!mine.contains(p)) p,
    ];
    if (paths.isEmpty) return 0;
    if (Plat.desktop) return Win.delete(paths);
    try {
      return await _c.invokeMethod<int>('delete', {'paths': paths}) ?? 0;
    } catch (e) {
      Oops.note('文件', '删文件没成功', e);
      return 0;
    }
  }

  /// 系统媒体库里的歌（LocalMusic.kt）：songs 每首的位置、标签、大小，lists 歌单文件，
  /// flac 这台手机放不放得了。没读出来返回 null。要先有读音乐的权限（见 LocalSongs）
  static Future<Map<String, Object?>?> localSongs() async {
    if (Plat.desktop || Plat.ios) return null;
    try {
      return await _c.invokeMapMethod<String, Object?>('localSongs');
    } catch (e) {
      Oops.note('本地歌', '系统的媒体库没读出来', e);
      return null;
    }
  }

  static DeviceInfo? _dev;

  /// 测试里换机型用
  @visibleForTesting
  static void resetForTest() => _dev = null;

  static Future<DeviceInfo> device() async {
    final d = _dev;
    if (d != null) return d;
    if (Plat.desktop) {
      return _dev = DeviceInfo(
        sdk: 0,
        release: Platform.operatingSystemVersion,
        brand: 'Windows',
        manufacturer: '',
        model: '电脑',
        harmony: '',
        abis: '',
        desktop: true,
      );
    }
    try {
      final m = await _c.invokeMapMethod<String, dynamic>('device') ?? const {};
      return _dev = DeviceInfo(
        sdk: (m['sdk'] as int?) ?? 0,
        release: '${m['release'] ?? ''}',
        brand: '${m['brand'] ?? ''}',
        manufacturer: '${m['manufacturer'] ?? ''}',
        model: '${m['model'] ?? ''}',
        harmony: '${m['harmony'] ?? ''}',
        abis: '${m['abis'] ?? ''}',
      );
    } catch (_) {
      return DeviceInfo(
        sdk: 0,
        release: '',
        brand: '',
        manufacturer: '',
        model: '',
        harmony: '',
        abis: '',
      );
    }
  }

  // ---------- 主题：壁纸主色 ----------

  /// 系统壁纸的主色（ARGB）。安卓 7 ~ 8.0、拿不到、或者不是安卓时返回 null。
  /// source：system = 安卓 12+ 系统取色；wallpaper = 安卓 8.1 ~ 11 从壁纸算的
  static Future<({int color, String source})?> wallpaperColor() async {
    if (Plat.ios) return null; // 系统不给
    try {
      final m = await _c.invokeMapMethod<String, dynamic>('wallpaperColor');
      final v = m?['color'];
      if (v is! int) return null;
      return (color: v & 0xFFFFFFFF, source: '${m?['source'] ?? ''}');
    } catch (_) {
      return null;
    }
  }

  // ---------- 从别的 App 分享进来的链接 ----------
  static void Function(String text)? _onShared;

  /// 注册"别的 App 分享文字进来"的回调（App 已在运行时由原生主动推）
  static void listenShared(void Function(String text) cb) {
    _onShared = cb;
    _listen();
  }

  /// 原生主动推过来的：分享进来的文字、v1.3.0 画中画开关
  static void _listen() {
    _c.setMethodCallHandler((call) async {
      if (call.method == 'shared' && call.arguments is String) {
        _onShared?.call(call.arguments as String);
      } else if (call.method == 'pip') {
        inPip.value = call.arguments == true;
      }
      return null;
    });
  }

  // ---------- v1.3.0：画中画 ----------
  /// 现在是不是在小窗里（原生在进出小窗时推过来）
  static final inPip = ValueNotifier<bool>(false);

  // ---------------- v1.7：手机自带的语音朗读 ----------------

  /// 能不能用系统朗读：(能用, 有中文)。电脑版 / 没装引擎 = (false, false)
  static Future<(bool, bool)> ttsStatus() async {
    if (Plat.desktop) return (false, false);
    try {
      final m = await _c.invokeMapMethod<String, Object?>('ttsStatus');
      return (m?['ok'] == true, m?['zh'] == true);
    } catch (_) {
      return (false, false);
    }
  }

  /// 把一段字读成 WAV 存到 [path]；成功返回 true
  static Future<bool> ttsToFile(
    String text,
    String path, {
    double rate = 1.0,
    double pitch = 1.0,
  }) async {
    if (Plat.desktop) return false;
    try {
      return await _c.invokeMethod<bool>('ttsToFile', {
            'text': text,
            'path': path,
            'rate': rate,
            'pitch': pitch,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> pipSupported() async {
    if (Plat.desktop) return true; // 电脑版：缩成置顶小窗
    if (Plat.ios) return false; // 按钮不出来
    try {
      return await _c.invokeMethod<bool>('pipSupported') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// 马上缩成小窗（宽高比按视频来）
  static Future<bool> pipEnter(int w, int h) async {
    if (Plat.desktop) {
      final ok = await Win.miniEnter(w, h);
      if (ok) inPip.value = true;
      return ok;
    }
    if (Plat.ios) return false;
    _listen();
    try {
      return await _c.invokeMethod<bool>('pipEnter', {'w': w, 'h': h}) ?? false;
    } catch (_) {
      return false;
    }
  }

  /// 视频页开着、正在放时 arm = true：按 Home 键自动进小窗
  /// v1.4 电脑版：从小窗还原
  static Future<void> pipExit() async {
    if (!Plat.desktop) return;
    await Win.miniExit();
    inPip.value = false;
  }

  static Future<void> pipArm(bool on, {int w = 16, int h = 9}) async {
    if (Plat.desktop || Plat.ios) return; // 电脑没有 Home 键，不自动进小窗
    _listen();
    try {
      await _c.invokeMethod('pipArm', {'on': on, 'w': w, 'h': h});
    } catch (_) {}
  }

  /// v1.4-B：[path] 所在分区还剩多少字节；查不到返回 null（不拦下载）
  static Future<int?> freeBytes(String path) async {
    try {
      if (Plat.desktop) return Platform.isWindows ? Win.freeBytes(path) : null;
      final r = await _c.invokeMethod<num>('freeBytes', {'path': path});
      return r?.toInt();
    } catch (e) {
      return null;
    }
  }

  /// v1.4-B2：现在是不是手机流量 / 热点这种按流量计费的网络；电脑和查不到时当不计费
  static Future<bool> metered() async {
    if (Plat.desktop) return false;
    try {
      return await _c.invokeMethod<bool>('metered') ?? false;
    } catch (e) {
      return false;
    }
  }

  /// 媒体音量加 / 减一格，返回现在是百分之几。电脑版、调不了时返回 null
  static Future<int?> volumeStep(bool up) async {
    if (Plat.desktop || Plat.ios) return null;
    try {
      return await _c.invokeMethod<int>('volumeStep', {'up': up});
    } catch (_) {
      return null; // 原生没接上就让喵载自己调
    }
  }

  // ---------- v1.3.0：投屏找设备要临时打开多播 ----------
  static Future<void> multicastLock(bool on) async {
    if (Plat.ios) return;
    try {
      await _c.invokeMethod('multicastLock', {'on': on});
    } catch (_) {}
  }

  /// 冷启动时取走分享进来的文字（只取一次）
  static Future<String?> sharedText() async {
    try {
      final s = await _c.invokeMethod<String>('sharedText');
      return (s == null || s.trim().isEmpty) ? null : s;
    } catch (_) {
      return null;
    }
  }

  // ---------- 前台服务（后台下载不被杀） ----------
  /// 返回 null = 启动成功，否则是原因（比如 App 在后台、没通知权限也会照常跑但看不到进度）
  static Future<String?> svcStart(String title, String text) async {
    if (Plat.desktop) return null; // 电脑上不用前台服务，开着就一直下
    try {
      final r = await _c.invokeMethod<String>('svcStart', {
        'title': title,
        'text': text,
      });
      return (r == null || r.isEmpty) ? null : r;
    } catch (e) {
      return '$e';
    }
  }

  /// pct：0~100，-1 = 不确定进度
  static Future<void> svcUpdate(String title, String text, int pct) async {
    if (Plat.desktop) return DeskShell.progress(pct); // 任务栏图标上的进度
    if (Plat.ios) return; // 没有常驻的进度通知
    try {
      await _c.invokeMethod('svcUpdate', {
        'title': title,
        'text': text,
        'pct': pct,
      });
    } catch (_) {}
  }

  static Future<void> svcStop() async {
    if (Plat.desktop) return DeskShell.progress(null);
    try {
      await _c.invokeMethod('svcStop');
    } catch (_) {}
  }

  /// 下载完成 / 失败的通知；path 非空时点通知直接打开文件
  static Future<void> notifyResult(
    String title,
    String text, [
    String path = '',
  ]) async {
    if (Plat.desktop) {
      await DeskShell.notify(
        title,
        text,
        quiet: true,
        onTap: path.isEmpty ? null : () => unawaited(Win.open(path)),
      );
      return;
    }
    try {
      await _c.invokeMethod('notifyResult', {
        'title': title,
        'text': text,
        'path': path,
      });
    } catch (e) {
      Oops.note('通知', '「$title」没弹出来', e);
    }
  }

  // ---------- 电池优化 ----------
  static Future<bool> batteryIgnored() async {
    if (Plat.desktop || Plat.ios) return true; // iPhone 没有这个开关
    try {
      return await _c.invokeMethod<bool>('batteryIgnored') ?? true;
    } catch (_) {
      return true;
    }
  }

  /// 返回 null = 已弹出系统对话框；'list' = 弹的是列表页（要自己找到本 App）；其他 = 错误
  static Future<String?> requestBattery() async {
    if (Plat.ios) return null;
    try {
      final r = await _c.invokeMethod<String>('requestBattery');
      return (r == null || r.isEmpty) ? null : r;
    } catch (e) {
      return '$e';
    }
  }

  /// 华为 / 鸿蒙：直接打开「应用启动管理」。
  /// 返回 null = 打开了；'app' = 没有那一页，改开了本 App 的设置页；其他 = 错误
  static Future<String?> launchManager() async {
    try {
      final r = await _c.invokeMethod<String>('launchManager');
      return (r == null || r.isEmpty) ? null : r;
    } catch (e) {
      return '$e';
    }
  }

  /// 打开本 App 的系统设置页（华为：在这里改「启动管理」）
  static Future<String?> appSettings() async {
    try {
      final r = await _c.invokeMethod<String>('appSettings');
      return (r == null || r.isEmpty) ? null : r;
    } catch (e) {
      return '$e';
    }
  }

  /// v1.5.0：交给系统打开 B站 链接（装了 B站 App 一般由它接手），v1.8 起也认喵载自己的 GitHub 仓库。
  /// null = 成功，否则是错误说明
  static Future<String?> openLink(String url) async {
    if (Plat.desktop) return Win.openLink(url);
    try {
      final r = await _c.invokeMethod<String>('openLink', {'url': url});
      return (r == null || r.isEmpty) ? null : r;
    } catch (e) {
      return '$e';
    }
  }

  // ---------- 登录 ----------

  /// 把扫码登录那条链接交给 B站 App 打开，它会直接出「确认登录」。只交给 B站 自己的 App：
  /// 随便哪个 App 都能说自己认识 bilibili:// 开头的链接，而这条链接里有登录用的钥匙。
  /// 返回 true = 跳过去了；false = 没装，或者系统不让跳
  static Future<bool> openBili(String url) async {
    if (Plat.desktop) return false;
    try {
      return await _c.invokeMethod<bool>('biliConfirm', {'url': url}) ?? false;
    } catch (e) {
      Oops.note('登录', '没能跳到 B站 App', e);
      return false;
    }
  }

  /// 打开后这个窗口截不了屏、录不了屏（截出来是黑的）
  static Future<void> secureScreen(bool on) async {
    if (Plat.desktop || Plat.ios) return; // iPhone 不让 App 挡截屏
    try {
      await _c.invokeMethod('secureScreen', {'on': on});
    } catch (e) {
      if (on) Oops.note('登录', '没能挡住截屏', e);
    }
  }

  /// 系统网页控件里存着的 B站 登录 Cookie（「名字=值; 名字=值」）。没有就是空串
  static Future<String> webLogin() async {
    if (Plat.desktop) return '';
    try {
      return await _c.invokeMethod<String>('webLogin') ?? '';
    } catch (_) {
      return '';
    }
  }

  /// 把网页控件里的 B站 登录擦掉，不留第二份
  static Future<void> webLogout() async {
    if (Plat.desktop) return;
    try {
      await _c.invokeMethod('webLogout');
    } catch (_) {}
  }

  // ---------- v1.8：上次是不是闪退了 ----------
  /// 手机开机的时间（毫秒）；电脑和查不到时是 0
  static Future<int> bootAt() async {
    if (Plat.desktop) return 0;
    try {
      return (await _c.invokeMethod<num>('bootAt'))?.toInt() ?? 0;
    } catch (_) {
      return 0;
    }
  }

  /// [since] 以后系统记下的闪退、卡死（安卓 11 起才有）
  static Future<List<Map<String, Object?>>> exits(int since) async {
    if (Plat.desktop || Plat.ios) return const [];
    try {
      final l = await _c.invokeListMethod<Map>('exits', {'since': since});
      return [for (final m in l ?? const <Map>[]) m.cast<String, Object?>()];
    } catch (e) {
      Oops.note('闪退', '问系统要闪退记录没成功', e);
      return const [];
    }
  }

  // ---------- iPhone 才有的 ----------

  /// 存进系统相册（第一次会问要不要允许）。返回 null = 存好了，否则是原因
  static Future<String?> saveToPhotos(String path, {bool video = false}) async {
    if (!Plat.ios) return '这台设备用不到';
    try {
      final r = await _c.invokeMethod<String>('saveToPhotos', {
        'path': path,
        'video': video,
      });
      return (r == null || r.isEmpty) ? null : r;
    } on PlatformException catch (e) {
      return '没存上：${e.message}';
    } catch (e) {
      return '没存上：$e';
    }
  }

  /// 剪贴板里像不像有链接。只问系统，不读内容，不会弹「允许粘贴」
  static Future<bool> clipHint() async {
    if (!Plat.ios) return false;
    try {
      return await _c.invokeMethod<bool>('clipHint') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// 剪贴板换过几次（系统记的数，复制一次就变）。问不到是 0
  static Future<int> clipCount() async {
    if (!Plat.ios) return 0;
    try {
      return (await _c.invokeMethod<num>('clipCount'))?.toInt() ?? 0;
    } catch (_) {
      return 0;
    }
  }

  // ---------- 登录信息加密（Android Keystore，iPhone 是钥匙串） ----------
  static bool? _secureOk;

  /// 本机 Keystore 能不能正常加解密（有些魔改系统会坏，坏了就退回明文存储）
  static Future<bool> secureOk() async {
    final c = _secureOk;
    if (c != null) return c;
    if (Plat.desktop) return _secureOk = await Win.secureOk();
    try {
      return _secureOk = await _c.invokeMethod<bool>('secureOk') ?? false;
    } catch (_) {
      return _secureOk = false;
    }
  }

  /// 入参出参都是 base64；失败抛异常
  static Future<String> encrypt(String b64) async => Plat.desktop
      ? Win.encrypt(b64)
      : (await _c.invokeMethod<String>('encrypt', {'data': b64}))!;

  static Future<String> decrypt(String b64) async => Plat.desktop
      ? Win.decrypt(b64)
      : (await _c.invokeMethod<String>('decrypt', {'data': b64}))!;

  // ---------- 解码能力 ----------
  static final Map<String, Map<String, bool>> _caps = {};

  /// 这台手机在 w×h@fps 下能解哪些编码：avc / hevc / av1（含软解），avcHw / hevcHw / av1Hw（仅硬解）
  static Future<Map<String, bool>> codecs({
    int w = 1920,
    int h = 1080,
    double fps = 30,
  }) async {
    final k = '${w}x$h@$fps';
    final c = _caps[k];
    if (c != null) return c;
    if (Plat.desktop) {
      // 电脑上 H.264 都能放；HEVC / AV1 要装微软商店的扩展，保守只报 avc
      return _caps[k] = {
        'avc': true,
        'hevc': false,
        'av1': false,
        'avcHw': true,
        'hevcHw': false,
        'av1Hw': false,
      };
    }
    try {
      final m =
          await _c.invokeMapMethod<String, dynamic>('codecs', {
            'w': w,
            'h': h,
            'fps': fps,
          }) ??
          const {};
      return _caps[k] = {for (final e in m.entries) e.key: e.value == true};
    } catch (_) {
      // 查不到就当只有 avc 能放，保守
      return {
        'avc': true,
        'hevc': false,
        'av1': false,
        'avcHw': true,
        'hevcHw': false,
        'av1Hw': false,
      };
    }
  }
}

class DeviceInfo {
  final int sdk;
  final String release, brand, manufacturer, model, harmony, abis;
  DeviceInfo({
    required this.sdk,
    required this.release,
    required this.brand,
    required this.manufacturer,
    required this.model,
    required this.harmony,
    required this.abis,
    this.desktop = false,
  });

  /// v1.4：电脑版
  final bool desktop;

  bool get isHuawei {
    final s = '$brand $manufacturer'.toLowerCase();
    return s.contains('huawei') || s.contains('honor');
  }
}
