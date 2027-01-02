// v1.2.0：开发者选项用到的东西：崩溃记录、缓存大小 / 清理、导出日志（登录信息打码）
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:path_provider/path_provider.dart';

import 'keep.dart';
import 'logsafe.dart';
import 'native.dart';
import 'online.dart';
import 'oops.dart';
import 'plat.dart';
import 'store.dart';
import 'version.dart';

class CrashLog {
  CrashLog._();
  static const _max = 30;
  static const _sep = '\n␞\n';
  static String? _path;

  /// 排队写：几个错误挨着来时不会互相盖掉
  static Future<void> _queue = Future.value();

  static Future<File> _file() async {
    _path ??= '${(await getApplicationSupportDirectory()).path}/crash.log';
    return File(_path!);
  }

  /// main() 里调：没接住的错误都记一笔（打码后），原来的处理照旧
  static void install() {
    final prev = FlutterError.onError;
    FlutterError.onError = (d) {
      // 没网时图片下不来不是毛病，记下来只会把真的出错挤掉
      if (d.exception is NetworkImageLoadException ||
          (d.library == 'image resource service' && isOffline(d.exception))) {
        prev?.call(d);
        return;
      }
      final where = d.context == null ? '' : '（${d.context}）';
      record(
        d.exception is FormatException
            ? '${Oops.text(d.exception)}$where'
            : '${d.exceptionAsString()}$where',
        d.stack,
      );
      prev?.call(d);
    };
    final prevP = PlatformDispatcher.instance.onError;
    PlatformDispatcher.instance.onError = (e, s) {
      record(e is FormatException ? Oops.text(e) : '$e', s);
      return prevP?.call(e, s) ?? false;
    };
  }

  /// 一条记录：时间、版本、错误、前 12 行堆栈。登录信息 / 签名之类会打码
  static Future<void> record(String error, StackTrace? stack) {
    final t = DateTime.now().toIso8601String().substring(0, 19);
    final st = (stack?.toString() ?? '').split('\n').take(12).join('\n');
    return add('[$t] v$appVersion\n$error\n$st');
  }

  /// 加一条写好的记录（第一行是时间和版本）。同一个错只留一条，记着出了几次：
  /// 以前一个反复出现的小错能把 30 条全占满，真正的闪退就被挤掉了
  static Future<void> add(String entry) => _queue = _queue.then((_) async {
    try {
      final e = redact(entry).trim();
      final cut = e.indexOf('\n');
      var head = cut < 0 ? e : e.substring(0, cut);
      final body = cut < 0 ? '' : e.substring(cut);
      final all = await entries();
      final i = all.indexWhere((x) => body.isNotEmpty && x.endsWith(body));
      if (i >= 0) {
        final old = all.removeAt(i).split('\n').first;
        final n = int.tryParse(RegExp(r' ×(\d+)$').firstMatch(old)?[1] ?? '1')!;
        head = '$head ×${n + 1}';
      }
      all.insert(0, '$head$body');
      final f = await _file();
      final tmp = File('${f.path}.tmp');
      await tmp.writeAsString(all.take(_max).join(_sep), flush: true);
      await tmp.rename(f.path);
    } catch (_) {
      // 记录本身写不了（存储满了、测试里没有目录），没别的办法
    }
  });

  /// 最新的在前
  static Future<List<String>> entries() async {
    final File f;
    try {
      f = await _file();
      if (!await f.exists()) return [];
    } catch (_) {
      return []; // 测试里没有目录
    }
    try {
      // 写到一半断了也照样读，坏的字换成问号
      final s = utf8.decode(await f.readAsBytes(), allowMalformed: true);
      return s.trim().isEmpty ? [] : s.split(_sep);
    } catch (e) {
      Oops.note('出错记录', '读不出来', e);
      return [];
    }
  }

  static Future<void> clear() async {
    try {
      final f = await _file();
      if (await f.exists()) await f.delete();
    } catch (e) {
      Oops.note('出错记录', '没清掉', e);
    }
  }

  /// 测试里换目录用
  @visibleForTesting
  static void resetForTest() => _path = null;
}

/// 缓存：临时目录（预览、分享卡片、转码中间文件）+ 半成品目录 + 图片内存缓存
class CacheInfo {
  CacheInfo._();

  /// 电脑上的临时文件夹是所有程序合用的：只认喵载自己放进去的名字，别的一个都不碰
  static final _ours = RegExp(
    r'^(voice_|mz_(say|sys)_\d|dyn\d+_\d|img\d+\.|review_\d{8}|asr_\d{8}|share_card_|'
    r'cache_merge$|playable$|just_audio_(asset_)?cache$|bili_helper_log_|喵载|AI总结_)',
  );
  static bool ours(FileSystemEntity e) =>
      !Plat.desktop || _ours.hasMatch(Plat.norm(e.path).split('/').last);

  static Future<int> _temp(Directory d) async {
    if (!Plat.desktop) return _size(d);
    var n = 0;
    if (!await d.exists()) return 0;
    await for (final e in d.list(followLinks: false)) {
      if (!ours(e)) continue;
      try {
        n += e is Directory ? await _size(e) : await File(e.path).length();
      } catch (_) {}
    }
    return n;
  }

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
  static Future<(int, int)> sizes() async {
    var tmp = 0;
    for (final d in await _temps()) {
      tmp += await _temp(d);
    }
    return (tmp, await _size(await _parts()));
  }

  /// 临时目录。iPhone 上有两个：选文件时系统拷进来的那份在另一个里
  static Future<List<Directory>> _temps() async => [
    await getTemporaryDirectory(),
    if (Platform.isIOS) Directory.systemTemp,
  ];

  /// 清缓存。keepParts：有下载在跑 / 暂停时留着半成品，免得断点续传失效
  static Future<int> clear({bool keepParts = true}) async {
    var freed = 0;
    final temps = await _temps();
    final dirs = [...temps, if (!keepParts) await _parts()];
    for (final d in dirs) {
      if (!await d.exists()) continue;
      await for (final e in d.list(followLinks: false)) {
        if (temps.contains(d) && !ours(e)) continue;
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

/// 导出用的全部日志：操作日志 + 崩溃记录，统统打码。
/// v1.8：[forAuthor] 发给作者看的：崩溃记录放最前面，加上机型和系统，账号名也去掉
Future<String> exportText({bool forAuthor = false}) async {
  final crashes = await CrashLog.entries();
  String mask(String s) {
    final t = redact(s);
    return forAuthor ? t.replaceAll(RegExp('账号「[^」]*」'), '账号「***」') : t;
  }

  final b = StringBuffer()
    ..writeln('喵载 v$appVersion 日志（已打码：Cookie、签名、令牌等都换成 ***）')
    ..writeln('导出时间 ${DateTime.now().toIso8601String().substring(0, 19)}');
  if (forAuthor) {
    final d = await Native.device();
    b.writeln(
      d.desktop
          ? 'Windows ${d.release}'
          : Plat.ios
          ? '${d.model} · iOS ${d.release}'
          : '${d.manufacturer} ${d.model} · 安卓 ${d.release}（API ${d.sdk}）'
                '${d.harmony.isEmpty ? '' : ' · ${d.harmony}'}',
    );
    for (final k in Keep.all) {
      b.writeln(
        '留着的原件：${k.label}，${k.at.toIso8601String().substring(0, 16)}，${bytesText(k.raw.length)}',
      );
    }
  }
  void log() {
    b
      ..writeln()
      ..writeln('== 操作日志 ==');
    for (final l in Store.I.logs) {
      b.writeln(mask(l));
    }
  }

  void crash() {
    b
      ..writeln()
      ..writeln('== 崩溃记录（${crashes.length}）==');
    for (final c in crashes) {
      b
        ..writeln(mask(c))
        ..writeln('---');
    }
  }

  forAuthor ? crash() : log();
  forAuthor ? log() : crash();
  return b.toString();
}

/// 写到临时文件（给分享用）
Future<File> exportFile({bool forAuthor = false}) async {
  final d = await getTemporaryDirectory();
  final f = File(
    '${d.path}/bili_helper_log_${DateTime.now().millisecondsSinceEpoch}.txt',
  );
  await f.writeAsString(await exportText(forAuthor: forAuthor));
  return f;
}
