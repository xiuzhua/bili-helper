// v1.4-B：下载系统的几道保护，都是纯 Dart，方便单独测试。
//  - 剩余空间：下载前、合并前先看够不够；写到一半满了单独提示，不自动重试
//  - 合并后检查：成品是空文件，或者比原视频短一截，就当合并失败
//  - 看门狗：FFmpeg 很久没有任何输出就当卡住了
//  - 下载相关的报错不再悄悄吞掉：写一行日志（日志本身会打码）
import 'dart:async';
import 'dart:io';

import 'oops.dart';
import 'plat.dart';

/// 空间不够。不值得自动重试：再试也还是满的
class NoSpace implements Exception {
  final String message;
  NoSpace(this.message);
  @override
  String toString() => message;
}

class DlGuard {
  DlGuard._();

  /// 合并 / 封装时临时文件和系统要用的余量
  static const reserve = 64 * 1048576;

  /// 还要下 [bytes] 字节时需要的空间：多留 10%，再加固定余量
  static int need(int bytes) => (bytes * 1.1).ceil() + reserve;

  static String mb(int b) => b >= 1073741824
      ? '${(b / 1073741824).toStringAsFixed(1)} GB'
      : '${(b / 1048576).toStringAsFixed(0)} MB';

  /// 剩余空间够不够。[free] 为 null = 查不到，不拦。返回 null = 够
  static String? spaceProblem({required int need, required int? free}) {
    if (free == null || free < 0 || free >= need) return null;
    return '存储空间不够：还需要 ${mb(need)}，只剩 ${mb(free)}，还差 ${mb(need - free)}。清理一下空间再点「重试」';
  }

  /// 写盘报错是不是「磁盘满了」。认 FileSystemException，也认 dio 包着的
  static bool isNoSpace(Object? e) {
    if (e == null) return false;
    if (e is NoSpace) return true;
    if (e is FileSystemException) {
      final c = e.osError?.errorCode;
      // 28：Linux / 安卓 ENOSPC；112、39：Windows 磁盘满
      if (c == 28 || c == 112 || c == 39) return true;
      final t = '${e.osError?.message ?? ''} ${e.message}'.toLowerCase();
      return t.contains('no space left') ||
          t.contains('not enough space') ||
          t.contains('disk full') ||
          t.contains('磁盘空间不足');
    }
    try {
      // DioException.error（不在这里 import dio，免得纯工具类依赖网络库）
      final inner = (e as dynamic).error;
      if (inner != null && !identical(inner, e)) return isNoSpace(inner);
    } catch (_) {}
    return false;
  }

  static NoSpace noSpaceMidway() =>
      NoSpace('存储空间写满了，下载停了。清理一下空间再点「重试」，已下好的部分会接着用');

  /// 合并出来的文件对不对：空文件、或比原视频短 10% 以上（再宽限 2 秒）就算坏的。
  /// 时长查不到就只看大小。返回 null = 没问题
  static String? mergedProblem({
    required int size,
    double? outSec,
    double? srcSec,
  }) {
    if (size <= 0) return '合并出的文件是空的';
    if (outSec == null || srcSec == null || srcSec < 5) return null;
    if (outSec < srcSec * 0.9 - 2) {
      return '合并出的文件不完整（${outSec.round()} 秒，原视频 ${srcSec.round()} 秒）';
    }
    return null;
  }

  // ---------------- 日志 ----------------

  /// 由 App 接到 Store.addLog（会打码）；测试里可以换成收集器
  static void Function(String line)? sink;

  /// 下载相关的「可以忽略但要留痕」的错误
  static void warn(String where, Object e) {
    final line = '[下载] $where：${Oops.text(e)}';
    try {
      sink?.call(line);
    } catch (_) {}
  }
}

/// FFmpeg 看门狗：[limit] 这么久没有任何动静（进度 / 输出）就调 [onStall]，只调一次。
/// 默认 10 分钟：合并大文件最后「把索引挪到文件头」那一步本身就可能一两分钟没输出
class StallWatch {
  StallWatch(this.limit, this.onStall) {
    _arm();
  }
  static const defaultLimit = Duration(minutes: 10);
  final Duration limit;
  final void Function() onStall;
  Timer? _t;
  bool fired = false;
  bool _closed = false;

  void _arm() {
    _t?.cancel();
    final at = DateTime.now();
    _t = Timer(limit, () {
      if (_closed) return;
      // iPhone 切出去会整个停住，停着的时间也走表：比说好的晚太多就是刚醒过来，从头再等
      if (Plat.ios &&
          DateTime.now().difference(at) > limit + const Duration(seconds: 3)) {
        return _arm();
      }
      fired = true;
      _closed = true;
      onStall();
    });
  }

  /// 有动静了
  void beat() {
    if (!_closed) _arm();
  }

  void close() {
    _closed = true;
    _t?.cancel();
  }
}
