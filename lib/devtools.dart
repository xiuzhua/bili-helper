// v1.2.0：开发者选项用到的东西：崩溃记录、缓存大小 / 清理、导出日志（登录信息打码）
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:path_provider/path_provider.dart';

import 'logsafe.dart';
import 'store.dart';
import 'version.dart';

class CrashLog {
  CrashLog._();
  static const _max = 30;
  static String? _path;

  static Future<File> _file() async {
    _path ??= '${(await getApplicationSupportDirectory()).path}/crash.log';
    return File(_path!);
  }

  /// main() 里调：没接住的错误都记一笔（打码后），原来的处理照旧
  static void install() {
    final prev = FlutterError.onError;
    FlutterError.onError = (d) {
      record(d.exceptionAsString(), d.stack);
      prev?.call(d);
    };
    final prevP = PlatformDispatcher.instance.onError;
    PlatformDispatcher.instance.onError = (e, s) {
      record('$e', s);
      return prevP?.call(e, s) ?? false;
    };
  }

  /// 一条记录：时间、版本、错误、前 12 行堆栈。登录信息 / 签名之类会打码
  static Future<void> record(String error, StackTrace? stack) async {
    try {
      final t = DateTime.now().toIso8601String().substring(0, 19);
      final st = (stack?.toString() ?? '').split('\n').take(12).join('\n');
      final entry = redact('[$t] v$appVersion\n$error\n$st').trim();
      final all = await entries();
      all.insert(0, entry);
      final f = await _file();
      await f.writeAsString(all.take(_max).join('\n␞\n'));
    } catch (_) {}
  }

  /// 最新的在前
  static Future<List<String>> entries() async {
    try {
      final f = await _file();
      if (!await f.exists()) return [];
      final s = await f.readAsString();
      return s.trim().isEmpty ? [] : s.split('\n␞\n');
    } catch (_) {
      return [];
    }
  }

  static Future<void> clear() async {
    try {
      final f = await _file();
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }
}

/// 缓存：临时目录（预览、分享卡片、转码中间文件）+ 半成品目录 + 图片内存缓存
class CacheInfo {
  CacheInfo._();

  static Future<int> _size(Directory d) async {
    var n = 0;
    if (!await d.exists()) return 0;
    await for (final e in d.list(recursive: true, followLinks: false)) {
      if (e is File) {
        try {
          n += await e.length();
        } catch (_) {}
      }
    }
    return n;
  }

  static Future<Directory> _parts() async =>
      Directory('${(await getApplicationSupportDirectory()).path}/dl_parts');

  /// (临时文件字节, 没下完的半成品字节)
  static Future<(int, int)> sizes() async =>
      (await _size(await getTemporaryDirectory()), await _size(await _parts()));

  /// 清缓存。keepParts：有下载在跑 / 暂停时留着半成品，免得断点续传失效
  static Future<int> clear({bool keepParts = true}) async {
    var freed = 0;
    final dirs = [
      await getTemporaryDirectory(),
      if (!keepParts) await _parts(),
    ];
    for (final d in dirs) {
      if (!await d.exists()) continue;
      await for (final e in d.list(followLinks: false)) {
        try {
          if (e is File) {
            freed += await e.length();
            await e.delete();
          } else if (e is Directory) {
            freed += await _size(e);
            await e.delete(recursive: true);
          }
        } catch (_) {}
      }
    }
    PaintingBinding.instance.imageCache.clear();
    return freed;
  }
}

String bytesText(int b) {
  if (b < 1024) return '$b B';
  if (b < 1048576) return '${(b / 1024).toStringAsFixed(1)} KB';
  if (b < 1073741824) return '${(b / 1048576).toStringAsFixed(1)} MB';
  return '${(b / 1073741824).toStringAsFixed(2)} GB';
}

/// 导出用的全部日志：操作日志 + 崩溃记录，统统打码
Future<String> exportText() async {
  final crashes = await CrashLog.entries();
  final b = StringBuffer()
    ..writeln('喵载 v$appVersion 日志（已打码：Cookie、签名、令牌等都换成 ***）')
    ..writeln('导出时间 ${DateTime.now().toIso8601String().substring(0, 19)}')
    ..writeln()
    ..writeln('== 操作日志 ==');
  for (final l in Store.I.logs) {
    b.writeln(redact(l));
  }
  b
    ..writeln()
    ..writeln('== 崩溃记录（${crashes.length}）==');
  for (final c in crashes) {
    b
      ..writeln(c)
      ..writeln('---');
  }
  return b.toString();
}

/// 写到临时文件（给分享用）
Future<File> exportFile() async {
  final d = await getTemporaryDirectory();
  final f = File(
    '${d.path}/bili_helper_log_${DateTime.now().millisecondsSinceEpoch}.txt',
  );
  await f.writeAsString(await exportText());
  return f;
}
