// v1.4：FFmpeg 统一入口。
//  - 手机：ffmpeg_kit（App 自带）
//  - 电脑：调 ffmpeg.exe（安装包自带在 ffmpeg\ 文件夹；也认系统 PATH 或设置里选的）
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ffmpeg_kit_flutter_new_audio/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_audio/ffprobe_kit.dart';
import 'package:ffmpeg_kit_flutter_new_audio/return_code.dart';

import 'dl_guard.dart';
import 'ios_loop.dart';
import 'plat.dart';
import 'store.dart';

class FfResult {
  final bool ok;
  final bool cancelled;
  final int code;

  /// 最后一行出错信息
  final String tail;
  const FfResult(this.ok, this.cancelled, this.code, this.tail);
}

/// 一次正在跑的 FFmpeg
class FfTask {
  FfTask._(this.done, this._cancel);
  final Future<FfResult> done;
  final Future<void> Function() _cancel;
  bool _stopped = false;

  Future<void> cancel() async {
    if (_stopped) return;
    _stopped = true;
    try {
      await _cancel();
    } catch (e) {
      DlGuard.warn('停 FFmpeg', e);
    }
  }
}

class Ff {
  Ff._();

  /// v1.3：电脑版正在跑的 ffmpeg.exe。退出 App 时一起结束，免得留在后台（link-downloader v2.5.0 踩过的坑）
  static final running = <Process>{};
  static void killAll() {
    for (final p in running.toList()) {
      try {
        p.kill();
      } catch (e) {
        DlGuard.warn('退出时结束 ffmpeg.exe', e);
      }
    }
    running.clear();
  }

  static const prefKey = 'ffmpegPath';

  /// 从 `-progress` 输出里挑出已处理到的时间（秒）
  static double? progressSec(String line) {
    final m = RegExp(r'^out_time_(?:us|ms)=(\d+)').firstMatch(line.trim());
    if (m == null) return null;
    return int.parse(m.group(1)!) / 1e6; // 两个字段 ffmpeg 都给的是微秒
  }

  /// 从 `ffmpeg -i` 的输出里挑出时长（秒）
  static double? durationOf(String text) {
    final m = RegExp(
      r'Duration:\s*(\d+):(\d{2}):(\d{2}(?:\.\d+)?)',
    ).firstMatch(text);
    if (m == null) return null;
    return int.parse(m.group(1)!) * 3600 +
        int.parse(m.group(2)!) * 60 +
        double.parse(m.group(3)!);
  }

  static String? _exe;

  /// 电脑版：ffmpeg.exe 在哪。顺序：设置里选的 → 程序旁 ffmpeg\ffmpeg.exe → 程序旁 → PATH
  static Future<String?> exe({bool fresh = false}) async {
    if (!fresh && _exe != null) return _exe;
    final picked = Store.I.str(prefKey);
    final dir = File(Platform.resolvedExecutable).parent.path;
    for (final p in [
      if (picked.isNotEmpty) picked,
      '$dir\\ffmpeg\\ffmpeg.exe',
      '$dir\\ffmpeg.exe',
    ]) {
      if (await File(p).exists()) return _exe = p;
    }
    try {
      final r = await Process.run('where', ['ffmpeg']);
      final first = '${r.stdout}'
          .split(RegExp(r'[\r\n]+'))
          .firstWhere((l) => l.trim().isNotEmpty, orElse: () => '');
      if (r.exitCode == 0 && first.isNotEmpty) return _exe = first.trim();
    } catch (e) {
      DlGuard.warn('在 PATH 里找 ffmpeg', e);
    }
    return null;
  }

  /// 跑一次 FFmpeg。[args] 不含 -hide_banner / -loglevel，这里会加。
  /// [onTime]：转码进度，回调已处理到的输出时间（秒）
  /// v1.4-B：[stall] 这么久没有任何进度 / 输出就当卡住了，停掉并报错（不算用户取消）
  static Future<FfTask> start(
    List<String> args, {
    void Function(double sec)? onTime,
    Duration stall = StallWatch.defaultLimit,
  }) => Plat.desktop
      ? _startExe(args, onTime, stall)
      : _startKit(args, onTime, stall);

  static String stallText(Duration d) =>
      'FFmpeg 卡住了：${d.inMinutes >= 1 ? '${d.inMinutes} 分钟' : '${d.inSeconds} 秒'}没有任何进度，已停掉';

  static Future<FfTask> _startKit(
    List<String> args,
    void Function(double sec)? onTime,
    Duration stall,
  ) async {
    if (Plat.ios) args = await LoopMedia.I.localize(args); // 读 https 的
    final finished = Completer<void>();
    var stalled = false;
    int? id;
    // 看门狗：统计回调和日志回调都算「有动静」
    final watch = StallWatch(stall, () {
      stalled = true;
      final i = id;
      if (i != null) unawaited(FFmpegKit.cancel(i));
    });
    final s = await FFmpegKit.executeWithArgumentsAsync(
      ['-hide_banner', '-loglevel', 'error', '-stats', ...args],
      (_) {
        if (!finished.isCompleted) finished.complete();
      },
      (_) => watch.beat(),
      (st) {
        watch.beat();
        onTime?.call(st.getTime() / 1000);
      },
    );
    id = s.getSessionId();
    if (watch.fired) unawaited(FFmpegKit.cancel(id));
    var cancelled = false;
    Future<FfResult> result() async {
      await finished.future;
      watch.close();
      final rc = await s.getReturnCode();
      if (stalled) return FfResult(false, false, -9, stallText(stall));
      if (ReturnCode.isSuccess(rc)) return const FfResult(true, false, 0, '');
      final log = (await s.getAllLogsAsString()) ?? '';
      final tail = log
          .trim()
          .split('\n')
          .where((l) => l.trim().isNotEmpty)
          .toList();
      return FfResult(
        false,
        cancelled || ReturnCode.isCancel(rc),
        rc?.getValue() ?? -1,
        tail.isEmpty ? '' : tail.last,
      );
    }

    return FfTask._(result(), () async {
      cancelled = true;
      watch.close();
      final i = id;
      if (i != null) await FFmpegKit.cancel(i);
    });
  }

  static Future<FfTask> _startExe(
    List<String> args,
    void Function(double sec)? onTime,
    Duration stall,
  ) async {
    final exe = await Ff.exe();
    if (exe == null) {
      return FfTask._(
        Future.value(
          const FfResult(
            false,
            false,
            -1,
            '找不到 ffmpeg.exe：在 设置 → 下载 里选一下 ffmpeg.exe',
          ),
        ),
        () async {},
      );
    }
    return runExe(exe, args, onTime: onTime, stall: stall);
  }

  /// 电脑版：真正去跑 ffmpeg.exe（测试里可以换成别的程序）
  static Future<FfTask> runExe(
    String exe,
    List<String> args, {
    void Function(double sec)? onTime,
    Duration stall = StallWatch.defaultLimit,
  }) async {
    // v1.4-B：总是开 -progress，让看门狗能看到动静
    final p = await Process.start(exe, [
      '-hide_banner',
      '-nostdin',
      '-loglevel',
      'error',
      '-nostats',
      '-progress',
      'pipe:1',
      ...args,
    ]);
    running.add(p);
    unawaited(p.exitCode.then((_) => running.remove(p)));
    var cancelled = false, stalled = false;
    final watch = StallWatch(stall, () {
      stalled = true;
      p.kill();
    });
    final errs = <String>[];
    final outDone = p.stdout
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .listen((l) {
          watch.beat();
          final s = progressSec(l);
          if (s != null) onTime?.call(s);
        })
        .asFuture<void>()
        .catchError((Object e) => DlGuard.warn('读 FFmpeg 输出', e));
    final errDone = p.stderr
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .listen((l) {
          watch.beat();
          if (l.trim().isEmpty) return;
          errs.add(l);
          if (errs.length > 20) errs.removeAt(0);
        })
        .asFuture<void>()
        .catchError((Object e) => DlGuard.warn('读 FFmpeg 报错', e));
    Future<FfResult> result() async {
      final code = await p.exitCode;
      watch.close();
      await Future.wait([outDone, errDone]);
      if (stalled) return FfResult(false, false, -9, stallText(stall));
      if (code == 0 && !cancelled) return const FfResult(true, false, 0, '');
      // 异常退出：给出退出码和最后一行报错
      final tail = errs.isEmpty ? '异常退出（退出码 $code）' : errs.last;
      return FfResult(false, cancelled, code, tail);
    }

    return FfTask._(result(), () async {
      cancelled = true;
      watch.close();
      p.kill();
    });
  }

  /// v1.4-C1：从 ffmpeg -i 的输出里读容器的元数据（title / artist / comment …，只取第一段 Metadata）
  static Map<String, String> tagsOf(String text) {
    final out = <String, String>{};
    var inMeta = false;
    for (final raw in text.split('\n')) {
      final l = raw.trimRight();
      if (l.trim() == 'Metadata:') {
        if (out.isNotEmpty) break;
        inMeta = true;
        continue;
      }
      if (!inMeta) continue;
      final m = RegExp(r'^\s{4,}([A-Za-z_][\w-]*)\s*:\s?(.*)$').firstMatch(l);
      if (m == null) {
        if (out.isNotEmpty) break;
        continue;
      }
      out.putIfAbsent(m[1]!.toLowerCase(), () => m[2]!.trim());
    }
    return out;
  }

  /// v1.4-C1：媒体文件里写的标题、作者、简介链接（下载时 App 自己写进去的），读不到返回空
  static Future<Map<String, String>> tags(String path) async {
    try {
      if (!Plat.desktop) {
        final s = await FFprobeKit.getMediaInformation(path, 15000);
        final t = s.getMediaInformation()?.getTags() ?? const {};
        return {
          for (final e in t.entries) '${e.key}'.toLowerCase(): '${e.value}',
        };
      }
      final exe = await Ff.exe();
      if (exe == null) return const {};
      final r = await Process.run(
        exe,
        ['-hide_banner', '-nostdin', '-i', path],
        stderrEncoding: const Utf8Codec(allowMalformed: true),
      ).timeout(const Duration(seconds: 15));
      return tagsOf('${r.stderr}');
    } catch (_) {
      return const {};
    }
  }

  /// 媒体时长（秒），拿不到返回 null
  static Future<double?> duration(String path) async {
    try {
      if (!Plat.desktop) {
        final s = await FFprobeKit.getMediaInformation(path, 15000);
        return double.tryParse(s.getMediaInformation()?.getDuration() ?? '');
      }
      final exe = await Ff.exe();
      if (exe == null) return null;
      final r = await Process.run(
        exe,
        ['-hide_banner', '-nostdin', '-i', path],
        stderrEncoding: const Utf8Codec(allowMalformed: true),
      ).timeout(const Duration(seconds: 15));
      return durationOf('${r.stderr}');
    } catch (_) {
      return null;
    }
  }
}
