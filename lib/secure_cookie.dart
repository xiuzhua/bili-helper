import 'dart:convert';
import 'dart:io';

import 'package:cookie_jar/cookie_jar.dart';

import 'oops.dart';

/// 加密的 Cookie 存储：每个文件都用 Android Keystore 里的 AES-256-GCM 密钥加密，
/// 就算有人把 App 数据目录整个拷走，也拿不到登录态。
///
/// 思路来自 link-downloader（GPL-3.0）的 SecureStore；这里做成 cookie_jar 的 [Storage]，
/// 加解密函数从外面传进来（真机走 Native.encrypt/decrypt，测试里可以换成假的）。
///
/// 目录结构和 FileStorage 一样：`<dir>/ie{0|1}_ps{0|1}/<key>`，文件内容是 base64(IV + 密文)。
/// 第一次用时会把旧的明文目录 [legacyDir] 里的 Cookie 加密搬过来，然后删掉明文。
class SecureFileStorage implements Storage {
  SecureFileStorage(
    this.dir, {
    required this.encrypt,
    required this.decrypt,
    this.legacyDir,
    this.onLog,
  });

  /// 加密后的存放目录
  final String dir;

  /// 旧版（v0.4.0 及以前）的明文目录，迁移完即删除
  final String? legacyDir;

  /// 入参出参都是 base64
  final Future<String> Function(String b64) encrypt;
  final Future<String> Function(String b64) decrypt;

  final void Function(String msg)? onLog;

  late String _cur;

  static String _sub(bool persistSession, bool ignoreExpires) =>
      'ie${ignoreExpires ? 1 : 0}_ps${persistSession ? 1 : 0}/';

  static String _slash(String d) {
    final s = d.replaceAll('\\', '/');
    return s.endsWith('/') ? s : '$s/';
  }

  @override
  Future<void> init(bool persistSession, bool ignoreExpires) async {
    _cur = _slash(dir) + _sub(persistSession, ignoreExpires);
    await Directory(_cur).create(recursive: true);
    final old = legacyDir;
    if (old != null)
      await _migrate(
        _slash(old) + _sub(persistSession, ignoreExpires),
        _slash(old),
      );
  }

  /// 明文 → 密文。只有全部加密写成功才删旧目录，中途失败下次启动再试（不会丢登录）
  Future<void> _migrate(String oldSub, String oldRoot) async {
    final d = Directory(oldSub);
    if (!d.existsSync()) return;
    var n = 0;
    try {
      for (final f in d.listSync().whereType<File>()) {
        final key = f.uri.pathSegments.last;
        if (File('$_cur$key').existsSync()) continue; // 新目录已有（之前迁过一半）
        await write(key, await f.readAsString());
        n++;
      }
      await Directory(oldRoot).delete(recursive: true);
      if (n > 0) onLog?.call('登录信息已加密保存（迁移 $n 个 Cookie 文件）');
    } catch (e) {
      onLog?.call('Cookie 加密迁移失败，下次再试：$e');
    }
  }

  @override
  Future<String?> read(String key) async {
    final f = File('$_cur$key');
    final bad = File('$_cur$key$_badExt');
    String? now;
    if (f.existsSync()) {
      try {
        try {
          now = await _open(f);
        } catch (_) {
          // 系统密钥库有时只是一时抽风，隔一下再试一次
          await Future<void>.delayed(retryAfter);
          now = await _open(f);
        }
      } catch (e) {
        // 密钥被系统清掉（刷机 / 清除凭据）就解不开了：当作没登录。
        // v1.8：以前直接删掉，现在挪到旁边，下次打开再试
        onLog?.call('读取加密 Cookie 失败，需要重新登录：${Oops.text(e)}');
        try {
          await f.rename(bad.path);
        } catch (_) {
          // 挪不动就留在原地，重新登录时会被新的换掉
        }
        return null;
      }
    }
    if (!bad.existsSync()) return now;
    // 上次没打开的那份还在。这中间已经重新登录过就用新的，不然试试旧的
    if (now != null && now.contains('SESSDATA')) {
      await bad.delete();
      return now;
    }
    try {
      final old = await _open(bad);
      if (old == null || (now != null && !old.contains('SESSDATA'))) return now;
      await bad.rename(f.path);
      onLog?.call('上次打不开的登录信息，这次打开了');
      return old;
    } catch (_) {
      return now; // 还是打不开，接着留着
    }
  }

  static const _badExt = '.bad';

  /// 解不开时隔多久再试一次（测试里改成 0）
  static Duration retryAfter = const Duration(milliseconds: 400);

  Future<String?> _open(File f) async {
    final blob = (await f.readAsString()).trim();
    if (blob.isEmpty) return null;
    return utf8.decode(base64Decode(await decrypt(blob)));
  }

  @override
  Future<void> write(String key, String value) async {
    await Directory(_cur).create(recursive: true);
    final blob = await encrypt(base64Encode(utf8.encode(value)));
    // 先写临时文件再改名，写到一半被杀也不会留下坏文件
    final tmp = File('$_cur$key.tmp');
    await tmp.writeAsString(blob, flush: true);
    await tmp.rename('$_cur$key');
  }

  @override
  Future<void> delete(String key) async {
    for (final f in [File('$_cur$key'), File('$_cur$key$_badExt')]) {
      if (f.existsSync()) await f.delete();
    }
  }

  @override
  Future<void> deleteAll(List<String> keys) async {
    final d = Directory(_cur);
    if (d.existsSync()) await d.delete(recursive: true);
  }
}
