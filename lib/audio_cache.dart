import 'dart:async';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'dl_guard.dart';
import 'ios_playable.dart';
import 'native.dart';
import 'plat.dart';
import 'store.dart';

/// v1.4：边听边存（参考 bmsc）。在线「只听声音」时，后台顺手把音轨存到 App 自己的目录，
/// 下次再听同一个视频直接放本地文件：不用联网，拖进度也快。
/// 只存在 App 私有目录里，不进相册 / 下载目录；「退出登录并清空数据」会一起删掉。
class AudioCache {
  AudioCache._();

  static const maxBytes = 300 * 1024 * 1024; // 最多占 300 MB，超了先删最久没听的

  static bool get enabled {
    try {
      return Store.I.flag('audioCache', true);
    } catch (_) {
      return false;
    }
  }

  /// 用流量时也边听边存（默认关）
  static bool get wifiOnlyOff {
    try {
      return Store.I.flag('audioCacheMetered', false);
    } catch (e) {
      return false;
    }
  }

  static Directory? _dir;
  static set testDir(Directory d) => _dir = d; // 测试用
  static Future<Directory> dir() async {
    if (_dir != null) return _dir!;
    final base = await getApplicationSupportDirectory();
    return _dir = await Directory(
      '${base.path}/audio_cache',
    ).create(recursive: true);
  }

  static String name(String bvid, int cid) => '${bvid}_$cid.m4a';

  /// 存过就返回文件（顺便更新时间，清理时最后删它）
  static Future<File?> hit(String bvid, int cid) async {
    if (!enabled || bvid.isEmpty) return null;
    final f = File('${(await dir()).path}/${name(bvid, cid)}');
    if (!await f.exists() || await f.length() == 0) return null;
    try {
      await f.setLastModified(DateTime.now());
    } catch (e) {
      DlGuard.warn('边听边存 更新时间', e);
    }
    return f;
  }

  static final Set<String> _busy = {};

  /// 后台下载；失败就算了，不影响正在放的
  static Future<void> fill(
    String bvid,
    int cid,
    List<String> urls,
    Map<String, String> headers,
  ) async {
    if (!enabled || bvid.isEmpty || urls.isEmpty) return;
    // v1.4-B2：默认只在 Wi-Fi 下边听边存，用流量时不再多下一份（设置里可以打开）
    if (!wifiOnlyOff && await Native.metered()) return;
    final n = name(bvid, cid);
    if (!_busy.add(n)) return;
    final d = await dir();
    final part = File('${d.path}/$n.part');
    final c = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      for (final u in urls) {
        try {
          final rq = await c.getUrl(Uri.parse(u));
          headers.forEach(rq.headers.set);
          final rs = await rq.close();
          if (rs.statusCode != 200) {
            await rs.drain<void>();
            continue;
          }
          final sink = part.openWrite();
          await rs.pipe(sink);
          final got = await part.length();
          // 网断了会只下一半：长度对不上就不留
          if (got > 0 && (rs.contentLength <= 0 || got == rs.contentLength)) {
            // iPhone：B站 给的是一片一片的，重新装成普通 m4a，时长和拖进度才准
            final flat = '${d.path}/$n.flat.part';
            if (Plat.ios &&
                await IosPlayable.run(
                  IosPlayable.audioArgs(part.path, flat),
                  flat,
                )) {
              await File(flat).rename('${d.path}/$n');
            } else {
              await part.rename('${d.path}/$n');
            }
            await trim();
            return;
          }
        } catch (e) {
          DlGuard.warn('边听边存', e);
        }
      }
    } finally {
      c.close(force: true);
      _busy.remove(n);
      if (await part.exists()) await part.delete();
    }
  }

  /// 超过上限就从最久没听的开始删
  static Future<void> trim([int limit = maxBytes]) async {
    final fs = <File>[];
    await for (final e in (await dir()).list()) {
      if (e is File && !e.path.endsWith('.part')) fs.add(e);
    }
    var total = 0;
    final info = <(File, int, DateTime)>[];
    for (final f in fs) {
      final s = await f.stat();
      total += s.size;
      info.add((f, s.size, s.modified));
    }
    info.sort((a, b) => a.$3.compareTo(b.$3));
    for (final (f, size, _) in info) {
      if (total <= limit) break;
      try {
        await f.delete();
        total -= size;
      } catch (e) {
        DlGuard.warn('边听边存 清理', e);
      }
    }
  }

  static Future<int> size() async {
    var t = 0;
    await for (final e in (await dir()).list()) {
      if (e is File) t += await e.length();
    }
    return t;
  }

  static Future<void> clear() async {
    await for (final e in (await dir()).list()) {
      try {
        await e.delete(recursive: true);
      } catch (e2) {
        DlGuard.warn('边听边存 清空', e2);
      }
    }
  }
}
