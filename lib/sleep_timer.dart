// v1.3.0：定时关闭。听音频、看视频都管用：到点自动暂停，或者「播完这一个再停」。
// 思路参考 BBPlayer / PiliPlus 的定时关闭（代码是自己写的）。
import 'dart:async';

import 'package:flutter/foundation.dart';

enum SleepMode { off, timer, endOfItem }

class SleepTimer extends ChangeNotifier {
  SleepTimer({Duration tick = const Duration(seconds: 1)}) : _tickEvery = tick;
  static final SleepTimer I = SleepTimer();

  final Duration _tickEvery;
  SleepMode _mode = SleepMode.off;
  DateTime? _endAt;
  Timer? _timer;

  /// 到点要停的东西（音频播放器、视频页各自登记一个）
  final Map<String, Future<void> Function()> _stoppers = {};

  SleepMode get mode => _mode;
  bool get active => _mode != SleepMode.off;

  /// 还剩多久（只有按时间关时有）
  Duration get left {
    final e = _endAt;
    if (_mode != SleepMode.timer || e == null) return Duration.zero;
    final d = e.difference(DateTime.now());
    return d.isNegative ? Duration.zero : d;
  }

  void register(String key, Future<void> Function() stop) =>
      _stoppers[key] = stop;
  void unregister(String key) => _stoppers.remove(key);

  /// [minutes] 分钟后全部暂停
  void startTimer(Duration after) {
    cancel(notify: false);
    _mode = SleepMode.timer;
    _endAt = DateTime.now().add(after);
    _timer = Timer.periodic(_tickEvery, (_) {
      if (left == Duration.zero) {
        fire();
      } else {
        notifyListeners();
      }
    });
    notifyListeners();
  }

  /// 播完当前这一个就停（播放器换到下一首 / 视频播完时调 [itemEnded]）
  void startEndOfItem() {
    cancel(notify: false);
    _mode = SleepMode.endOfItem;
    notifyListeners();
  }

  /// 播放器告诉我们「这一个播完了」
  Future<void> itemEnded() async {
    if (_mode == SleepMode.endOfItem) await fire();
  }

  /// 时间到：所有登记的播放器都暂停
  Future<void> fire() async {
    cancel(notify: false);
    for (final s in _stoppers.values.toList()) {
      try {
        await s();
      } catch (_) {}
    }
    notifyListeners();
  }

  void cancel({bool notify = true}) {
    _timer?.cancel();
    _timer = null;
    _endAt = null;
    _mode = SleepMode.off;
    if (notify) notifyListeners();
  }

  /// 「还剩 12:34」/「播完这一个就停」
  String get label => switch (_mode) {
    SleepMode.off => '',
    SleepMode.endOfItem => '播完这一个就停',
    SleepMode.timer => '${_mmss(left)} 后停',
  };

  static String _mmss(Duration d) {
    final s = d.inSeconds;
    String two(int x) => x.toString().padLeft(2, '0');
    if (s >= 3600) return '${s ~/ 3600}:${two(s % 3600 ~/ 60)}:${two(s % 60)}';
    return '${two(s ~/ 60)}:${two(s % 60)}';
  }
}
