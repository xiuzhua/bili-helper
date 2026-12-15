// v1.4：FFmpeg 统一入口。
//  - 手机：ffmpeg_kit（App 自带）
//  - 电脑：调 ffmpeg.exe（安装包自带在 ffmpeg\ 文件夹；也认系统 PATH 或设置里选的）
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ffmpeg_kit_flutter_new_audio/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_audio/ffprobe_kit.dart';
import 'package:ffmpeg_kit_flutter_new_audio/return_code.dart';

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
    } catch (_) {}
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
      } catch (_) {}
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
    } catch (_) {}
    return null;
  }

  /// 跑一次 FFmpeg。[args] 不含 -hide_banner / -loglevel，这里会加。
  /// [onTime]：转码进度，回调已处理到的输出时间（秒）
  static Future<FfTask> start(
    List<String> args, {
    void Function(double sec)? onTime,
  }) => Plat.desktop ? _startExe(args, onTime) : _startKit(args, onTime);

  static Future<FfTask> _startKit(
    List<String> args,
    void Function(double sec)? onTime,
  ) async {
    final finished = Completer<void>();
    final s = await FFmpegKit.executeWithArgumentsAsync(
      [
        '-hide_banner',
        '-loglevel',
        'error',
        if (onTime != null) '-stats',
        ...args,
      ],
      (_) {
        if (!finished.isCompleted) finished.complete();
      },
      null,
      onTime == null ? null : (st) => onTime(st.getTime() / 1000),
    );
    final id = s.getSessionId();
    var cancelled = false;
    Future<FfResult> result() async {
      await finished.future;
      final rc = await s.getReturnCode();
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
      await FFmpegKit.cancel(id);
    });
  }

  static Future<FfTask> _startExe(
    List<String> args,
    void Function(double sec)? onTime,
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
    final p = await Process.start(exe, [
      '-hide_banner',
      '-nostdin',
      '-loglevel',
      'error',
      if (onTime != null) ...['-nostats', '-progress', 'pipe:1'],
      ...args,
    ]);
    running.add(p);
    unawaited(p.exitCode.then((_) => running.remove(p)));
    var cancelled = false;
    final errs = <String>[];
    final outDone = p.stdout
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .listen((l) {
          final s = progressSec(l);
          if (s != null) onTime?.call(s);
        })
        .asFuture<void>()
        .catchError((_) {});
    final errDone = p.stderr
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .listen((l) {
          if (l.trim().isEmpty) return;
          errs.add(l);
          if (errs.length > 20) errs.removeAt(0);
        })
        .asFuture<void>()
        .catchError((_) {});
    Future<FfResult> result() async {
      final code = await p.exitCode;
      await Future.wait([outDone, errDone]);
      if (code == 0 && !cancelled) return const FfResult(true, false, 0, '');
      return FfResult(false, cancelled, code, errs.isEmpty ? '' : errs.last);
    }

    return FfTask._(result(), () async {
      cancelled = true;
      p.kill();
    });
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
