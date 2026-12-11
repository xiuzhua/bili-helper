import 'package:flutter/services.dart';

/// 和安卓原生代码（android_src/MainActivity.kt）打交道：打开 / 分享 / 删除文件、读系统信息
class Native {
  static const _c = MethodChannel('bili_helper/files');

  /// 让相册 / 音乐 App 马上看到新文件
  static Future<void> scan(List<String> paths) async {
    if (paths.isEmpty) return;
    try {
      await _c.invokeMethod('scan', {'paths': paths});
    } catch (_) {}
  }

  /// 用系统默认应用打开；返回 null = 成功，否则是错误说明
  static Future<String?> open(String path) async {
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
    try {
      final r = await _c.invokeMethod<String>('share', {'paths': paths});
      return (r == null || r.isEmpty) ? null : r;
    } on PlatformException catch (e) {
      return '分享失败：${e.message}';
    } catch (e) {
      return '分享失败：$e';
    }
  }

  /// 删除文件，返回删掉（或本来就不在）的个数
  static Future<int> delete(List<String> paths) async {
    try {
      return await _c.invokeMethod<int>('delete', {'paths': paths}) ?? 0;
    } catch (_) {
      return 0;
    }
  }

  static DeviceInfo? _dev;

  static Future<DeviceInfo> device() async {
    final d = _dev;
    if (d != null) return d;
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
      return DeviceInfo(sdk: 0, release: '', brand: '', manufacturer: '', model: '', harmony: '', abis: '');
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
  });

  bool get isHuawei {
    final s = '$brand $manufacturer'.toLowerCase();
    return s.contains('huawei') || s.contains('honor');
  }
}
