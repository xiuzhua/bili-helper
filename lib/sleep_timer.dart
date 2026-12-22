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

  /// v1.5：调音量的（最后几十秒慢慢变小声，不是一下掐断）
  final Map<String, Future<void> Function(double)> _volumes = {};

  /// v1.5：最后多久开始变小声；0 = 不淡出
  Duration _fade = Duration.zero;
  Duration get fade => _fade;
  double _vol = 1;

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
  void unregister(String key) {
    _stoppers.remove(key);
    _volumes.remove(key);
  }

  /// v1.5：登记音量（0～1），淡出时用
  void registerVolume(String key, Future<void> Function(double) set) =>
      _volumes[key] = set;

  /// 现在该是多大声（淡出时从 1 慢慢降到 0.05）
  double volumeAt(Duration left) {
    if (_mode != SleepMode.timer || _fade <= Duration.zero) return 1;
    if (left >= _fade) return 1;
    final v = left.inMilliseconds / _fade.inMilliseconds;
    return v.clamp(0.05, 1.0);
  }

  Future<void> _setVol(double v) async {
    if ((v - _vol).abs() < 0.02) return;
    _vol = v;
    for (final s in _volumes.values.toList()) {
      try {
        await s(v);
      } catch (_) {}
    }
  }

  /// [after] 之后全部暂停；[fade] = 最后多久开始慢慢变小声（v1.5）
  void startTimer(Duration after, {Duration fade = Duration.zero}) {
    cancel(notify: false);
    _mode = SleepMode.timer;
    _endAt = DateTime.now().add(after);
    _fade = fade > after ? after : fade;
    _timer = Timer.periodic(_tickEvery, (_) {
      final l = left;
      if (l == Duration.zero) {
        fire();
      } else {
        if (_fade > Duration.zero) _setVol(volumeAt(l));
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
    // 先停（这时还是小声），再把状态和音量还原，下次放歌不会是小声
    _timer?.cancel();
    _timer = null;
    for (final s in _stoppers.values.toList()) {
      try {
        await s();
      } catch (_) {}
    }
    cancel(notify: false);
    await _setVol(1);
    notifyListeners();
    onFired?.call();
  }

  /// v1.5：定时到点、已经停了（睡前模式接一句「晚安」）
  void Function()? onFired;

  void cancel({bool notify = true}) {
    _timer?.cancel();
    _timer = null;
    _endAt = null;
    _mode = SleepMode.off;
    _fade = Duration.zero;
    if (_vol != 1) _setVol(1);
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
