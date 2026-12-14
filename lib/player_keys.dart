import 'package:flutter/services.dart';

/// v1.4.0：播放器键盘快捷键（电脑版用，手机接了键盘也能用）
enum KeyAct {
  toggle,
  back,
  fwd,
  volUp,
  volDown,
  mute,
  full,
  exitFull,
  faster,
  slower,
}

class PlayerKeys {
  static const seekStep = Duration(seconds: 5);
  static const volStep = 0.1;

  static KeyAct? of(LogicalKeyboardKey k) {
    if (k == LogicalKeyboardKey.space || k == LogicalKeyboardKey.keyK)
      return KeyAct.toggle;
    if (k == LogicalKeyboardKey.arrowLeft || k == LogicalKeyboardKey.keyJ)
      return KeyAct.back;
    if (k == LogicalKeyboardKey.arrowRight || k == LogicalKeyboardKey.keyL)
      return KeyAct.fwd;
    if (k == LogicalKeyboardKey.arrowUp) return KeyAct.volUp;
    if (k == LogicalKeyboardKey.arrowDown) return KeyAct.volDown;
    if (k == LogicalKeyboardKey.keyM) return KeyAct.mute;
    if (k == LogicalKeyboardKey.keyF || k == LogicalKeyboardKey.f11)
      return KeyAct.full;
    if (k == LogicalKeyboardKey.escape) return KeyAct.exitFull;
    if (k == LogicalKeyboardKey.bracketRight) return KeyAct.faster;
    if (k == LogicalKeyboardKey.bracketLeft) return KeyAct.slower;
    return null;
  }

  /// 方向键能长按连发，其它键只认按下那一下
  static bool repeats(KeyAct a) =>
      a == KeyAct.back ||
      a == KeyAct.fwd ||
      a == KeyAct.volUp ||
      a == KeyAct.volDown;

  static Duration seek(Duration now, Duration total, bool fwd) {
    final t = fwd ? now + seekStep : now - seekStep;
    if (t < Duration.zero) return Duration.zero;
    if (total > Duration.zero && t > total) return total;
    return t;
  }

  static double vol(double v, bool up) =>
      (v + (up ? volStep : -volStep)).clamp(0.0, 1.0);

  static const speeds = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 3.0];
  static double speed(double s, bool faster) {
    var i = speeds.indexWhere((x) => x >= s - 0.01);
    if (i < 0) i = speeds.length - 1;
    i = (i + (faster ? 1 : -1)).clamp(0, speeds.length - 1);
    return speeds[i];
  }

  static const help =
      '空格 / K 暂停　← → 快退快进 5 秒　↑ ↓ 音量　M 静音　'
      'F 全屏　Esc 退出全屏　[ ] 调速';
}
