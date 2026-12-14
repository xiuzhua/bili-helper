import 'package:bili_helper/batch.dart';
import 'package:bili_helper/main.dart';
import 'package:bili_helper/player_keys.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('快捷键映射', () {
    expect(PlayerKeys.of(LogicalKeyboardKey.space), KeyAct.toggle);
    expect(PlayerKeys.of(LogicalKeyboardKey.arrowLeft), KeyAct.back);
    expect(PlayerKeys.of(LogicalKeyboardKey.arrowRight), KeyAct.fwd);
    expect(PlayerKeys.of(LogicalKeyboardKey.arrowUp), KeyAct.volUp);
    expect(PlayerKeys.of(LogicalKeyboardKey.keyF), KeyAct.full);
    expect(PlayerKeys.of(LogicalKeyboardKey.f11), KeyAct.full);
    expect(PlayerKeys.of(LogicalKeyboardKey.escape), KeyAct.exitFull);
    expect(PlayerKeys.of(LogicalKeyboardKey.keyQ), isNull);
    expect(PlayerKeys.repeats(KeyAct.fwd), isTrue);
    expect(PlayerKeys.repeats(KeyAct.toggle), isFalse);
  });

  test('快进快退不越界', () {
    const total = Duration(seconds: 20);
    expect(
      PlayerKeys.seek(const Duration(seconds: 2), total, false),
      Duration.zero,
    );
    expect(PlayerKeys.seek(const Duration(seconds: 18), total, true), total);
    expect(
      PlayerKeys.seek(const Duration(seconds: 10), total, true),
      const Duration(seconds: 15),
    );
  });

  test('音量和倍速', () {
    expect(PlayerKeys.vol(0.95, true), 1.0);
    expect(PlayerKeys.vol(0.05, false), 0.0);
    expect(PlayerKeys.speed(1.0, true), 1.25);
    expect(PlayerKeys.speed(0.5, false), 0.5);
    expect(PlayerKeys.speed(3.0, true), 3.0);
  });

  test('鼠标侧键', () {
    expect(isBackButton(kBackMouseButton), isTrue);
    expect(isBackButton(kPrimaryMouseButton), isFalse);
  });

  test('撞名加编号', () {
    final taken = {'/d/a.mp4', '/d/a (2).mp4'};
    expect(Batch.uniquePath('/d', 'a.mp4', taken.contains), '/d/a (3).mp4');
    expect(Batch.uniquePath('/d', 'b.mp4', taken.contains), '/d/b.mp4');
    expect(
      Batch.uniquePath('/d', 'noext', {'/d/noext'}.contains),
      '/d/noext (2)',
    );
  });
}
