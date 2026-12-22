// v1.5：睡前提醒。到点（默认 23:00）提醒放下手机睡觉；在听歌的话顺手开个定时，慢慢变小声停掉。
// App 开着（包括后台在放歌）才提醒得了：安卓不让普通 App 被关掉以后还准点弹东西。
import 'store.dart';
import 'study_focus.dart' show dayKey;

enum BedAction { none, dialog, notify }

class Bedtime {
  static bool get on => Store.I.flag('bedOn', true);
  static Future<void> setOn(bool v) => Store.I.setFlag('bedOn', v);

  /// 几点提醒（从 0 点开始的分钟数），默认 23:00
  static int get at => Store.I.integer('bedAt', 23 * 60).clamp(0, 24 * 60 - 1);
  static Future<void> setAt(int m) => Store.I.setInteger('bedAt', m);

  /// 到点时在听歌、又没开定时：自动开一个多少分钟的定时（0 = 不开）
  static int get autoSleepMin => Store.I.integer('bedAutoSleep', 15);
  static Future<void> setAutoSleepMin(int m) =>
      Store.I.setInteger('bedAutoSleep', m);

  /// 淡出几秒（睡前模式和自动定时都用）
  static int get fadeSec => Store.I.integer('sleepFade', 60).clamp(0, 600);
  static Future<void> setFadeSec(int s) => Store.I.setInteger('sleepFade', s);

  static String hhmm(int m) =>
      '${'${m ~/ 60}'.padLeft(2, '0')}:${'${m % 60}'.padLeft(2, '0')}';

  /// 凌晨 5 点前都算「前一天晚上」，一晚只提醒一次
  static String nightOf(DateTime t) =>
      dayKey(t.hour < 5 ? t.subtract(const Duration(days: 1)) : t);

  /// 现在在不在「该睡了」的时段：提醒时间到第二天早上 5 点
  static bool late(DateTime t, {int? at}) {
    final a = at ?? Bedtime.at;
    final m = t.hour * 60 + t.minute;
    if (a >= 5 * 60) return m >= a || m < 5 * 60;
    return m >= a && m < 5 * 60; // 提醒时间设在凌晨（比如 00:30）
  }

  /// 每分钟看一眼：该不该提醒、怎么提醒（前台弹框 / 后台发通知）。决定提醒了就记下今晚已提醒
  static Future<BedAction> check(
    DateTime now, {
    required bool foreground,
  }) async {
    if (!on || !late(now)) return BedAction.none;
    final n = nightOf(now);
    if (Store.I.str('bedDone', '') == n) return BedAction.none;
    await Store.I.setStr('bedDone', n);
    return foreground ? BedAction.dialog : BedAction.notify;
  }

  static const title = '该睡觉啦';
  static String body(int at) =>
      '${hhmm(at)} 了，放下手机睡觉吧。明天还要上课，睡够了脑子才转得动 (｡•ᴗ•｡)';
}
