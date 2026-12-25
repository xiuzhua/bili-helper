// 几样和登录一样要紧的小东西（续期凭证、跳去 B站 时手里的那张码）放这里：
// 和登录 Cookie 用同一把系统密钥加密、写法也一样，只是各放各的文件。
// 不进设置，所以备份、局域网同步、日志都碰不到；「清空全部数据」会连目录一起删。
// 手机的密钥库用不了就干脆不存：少一个功能，好过明文躺在那里。
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'native.dart';
import 'oops.dart';
import 'secure_cookie.dart';

class SecretBox {
  SecretBox._();

  static SecureFileStorage? _s;

  static Future<SecureFileStorage?> _open() async {
    final s = _s;
    if (s != null) return s;
    if (!await Native.secureOk()) return null;
    final dir = await getApplicationSupportDirectory();
    final n = SecureFileStorage(
      '${dir.path}/login_box/',
      encrypt: Native.encrypt,
      decrypt: Native.decrypt,
    );
    await n.init(true, false);
    return _s = n;
  }

  /// 没存过、解不开、密钥库坏了，都是 null
  static Future<String?> read(String name) async {
    try {
      return await (await _open())?.read(name);
    } catch (e) {
      Oops.note('登录', '「$name」读不出来，先当没有', e);
      return null;
    }
  }

  /// 存没存上
  static Future<bool> write(String name, String value) async {
    try {
      final s = await _open();
      if (s == null) return false;
      await s.write(name, value);
      return true;
    } catch (e) {
      Oops.note('登录', '「$name」没存上', e);
      return false;
    }
  }

  static Future<void> drop(String name) async {
    try {
      await (await _open())?.delete(name);
    } catch (e) {
      Oops.note('登录', '「$name」没删掉', e);
    }
  }

  @visibleForTesting
  static void reset() => _s = null;
}
