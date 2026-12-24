// v1.4-C1：AI 结果缓存。同一个视频的总结、章节、导图、问答等存在本地，再看不用再花钱。
// 一类结果一个文件，按「种类 + 视频 + 模型 + 提示词版本」算名字；最多留 [maxFiles] 个，满了删最久没用的。
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

import 'dl_guard.dart';

class AiCache {
  static const maxFiles = 2000;

  /// 测试可以换成临时目录
  static Directory? dirOverride;
  static Directory? _dir;

  static Future<Directory> dir() async {
    final o = dirOverride;
    if (o != null) {
      await o.create(recursive: true);
      return o;
    }
    final d = _dir ??= Directory(
      '${(await getApplicationSupportDirectory()).path}/ai_cache',
    );
    await d.create(recursive: true);
    return d;
  }

  /// 缓存名：[kind] 种类（sum / chapters / mindmap …），[id] 视频（bvid_cid），
  /// [model] 用的模型，[ver] 提示词版本（改了提示词就换版本，旧结果自动作废）
  static String name(String kind, String id, {String model = '', int ver = 1}) {
    final h = sha1.convert(utf8.encode('$kind|$id|$model|$ver')).toString();
    return '${kind}_${h.substring(0, 20)}.json';
  }

  static int get _now => DateTime.now().millisecondsSinceEpoch;

  static Future<File> _file(String n) async => File('${(await dir()).path}/$n');

  /// 读缓存；没有或坏了返回 null
  static Future<String?> get(
    String kind,
    String id, {
    String model = '',
    int ver = 1,
  }) async {
    if (id.isEmpty) return null;
    try {
      final f = await _file(name(kind, id, model: model, ver: ver));
      if (!await f.exists()) return null;
      final Object? j;
      try {
        j = jsonDecode(await f.readAsString());
      } on FormatException {
        // v1.8：里面可能是问答记录，别让下一次保存盖掉：挪到旁边留着
        final bad = File('${f.path}.bad');
        await f.rename(await bad.exists() ? '${f.path}.$_now.bad' : bad.path);
        rethrow;
      }
      if (j is! Map || j['text'] is! String) return null;
      try {
        await f.setLastModified(DateTime.now());
      } catch (_) {}
      return j['text'] as String;
    } catch (e) {
      DlGuard.warn('AI 缓存 读', e);
      return null;
    }
  }

  static Future<void> put(
    String kind,
    String id,
    String text, {
    String model = '',
    int ver = 1,
  }) async {
    if (id.isEmpty || text.trim().isEmpty) return;
    try {
      final f = await _file(name(kind, id, model: model, ver: ver));
      // 先写临时文件再改名，写到一半被关掉也不会剩半截
      final tmp = File('${f.path}.tmp');
      await tmp.writeAsString(
        jsonEncode({
          'kind': kind,
          'id': id,
          'model': model,
          'at': _now,
          'text': text,
        }),
        flush: true,
      );
      await tmp.rename(f.path);
      await _trim();
    } catch (e) {
      DlGuard.warn('AI 缓存 写', e);
    }
  }

  static Future<void> drop(
    String kind,
    String id, {
    String model = '',
    int ver = 1,
  }) async {
    try {
      final f = await _file(name(kind, id, model: model, ver: ver));
      if (await f.exists()) await f.delete();
    } catch (e) {
      DlGuard.warn('AI 缓存 删', e);
    }
  }

  static Future<void> _trim() async {
    final fs = <(File, DateTime)>[];
    await for (final e in (await dir()).list()) {
      if (e is File && e.path.endsWith('.json')) {
        fs.add((e, (await e.stat()).modified));
      }
    }
    if (fs.length <= maxFiles) return;
    fs.sort((a, b) => a.$2.compareTo(b.$2));
    for (final (f, _) in fs.take(fs.length - maxFiles)) {
      try {
        await f.delete();
      } catch (_) {}
    }
  }

  /// (文件数, 字节)
  static Future<(int, int)> size() async {
    var n = 0, b = 0;
    try {
      await for (final e in (await dir()).list()) {
        if (e is File) {
          n++;
          b += await e.length();
        }
      }
    } catch (_) {}
    return (n, b);
  }

  static Future<void> clear() async {
    try {
      final d = await dir();
      await for (final e in d.list()) {
        await e.delete(recursive: true);
      }
    } catch (e) {
      DlGuard.warn('AI 缓存 清空', e);
    }
  }
}
