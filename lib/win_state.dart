// 电脑版：记住窗口多大、在哪、是不是铺满，下次照原样打开。
// 存在存档文件夹里的 window.json：丢了坏了就按默认大小开，所以不进 Keep、不进备份（换台电脑屏幕就不一样了）
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show Offset, Rect, Size;

import 'package:path_provider/path_provider.dart';
import 'package:screen_retriever/screen_retriever.dart';
import 'package:window_manager/window_manager.dart';

class WinState {
  final Rect? rect;
  final bool max;
  const WinState(this.rect, this.max);

  static const none = WinState(null, false);
  static const want = Size(1180, 760);

  Map<String, Object> toJson() => {
    if (rect case final r?) ...{
      'x': r.left,
      'y': r.top,
      'w': r.width,
      'h': r.height,
    },
    'max': max,
  };

  /// 读不懂就当没存过
  static WinState parse(String s) {
    try {
      final m = jsonDecode(s);
      if (m is! Map) return none;
      final v = [
        for (final k in ['x', 'y', 'w', 'h'])
          m[k] is num ? (m[k] as num).toDouble() : double.nan,
      ];
      final ok = v.every((e) => e.isFinite) && v[2] >= 200 && v[3] >= 200;
      return WinState(
        ok ? Rect.fromLTWH(v[0], v[1], v[2], v[3]) : null,
        m['max'] == true,
      );
    } catch (_) {
      return none;
    }
  }

  /// 窗口该放哪。[screens] 是每块屏幕去掉任务栏以后的范围，第一块是主屏。
  ///  - 上次那块屏幕还在：原样放回去，超出屏幕的收进来
  ///  - 屏幕拔掉了、标题栏跑到屏幕外面了：回主屏正中间
  ///  - 小笔记本（1366×768 放大到 125% 只剩 1092×574）：默认大小也缩到放得下
  static Rect fit(Rect? saved, List<Rect> screens) {
    if (screens.isEmpty) return saved ?? (Offset.zero & want);
    if (saved != null) {
      for (final s in screens) {
        // 标题栏至少露出 120 宽才够得着去拖
        final bar = Rect.fromLTWH(saved.left, saved.top, saved.width, 32);
        final seen = bar.intersect(s);
        if (seen.width < 120 || seen.height < 16) continue;
        final w = math.min(saved.width, s.width);
        final h = math.min(saved.height, s.height);
        return Rect.fromLTWH(
          saved.left.clamp(s.left - w + 120, s.right - 120),
          saved.top.clamp(s.top, s.bottom - 32),
          w,
          h,
        );
      }
    }
    final s = screens.first;
    final w = math.min((saved ?? (Offset.zero & want)).width, s.width * 0.94);
    final h = math.min((saved ?? (Offset.zero & want)).height, s.height * 0.94);
    return Rect.fromCenter(center: s.center, width: w, height: h);
  }

  static Future<List<Rect>> screens() async {
    try {
      final first = await screenRetriever.getPrimaryDisplay();
      final all = await screenRetriever.getAllDisplays();
      Rect area(Display d) =>
          (d.visiblePosition ?? Offset.zero) & (d.visibleSize ?? d.size);
      final a = area(first);
      return [
        a,
        for (final d in all)
          if (area(d) != a) area(d),
      ].where((r) => r.width > 100 && r.height > 100).toList();
    } catch (_) {
      return const [];
    }
  }

  static Future<File> _file() async =>
      File('${(await getApplicationSupportDirectory()).path}/window.json');

  static Future<WinState> load() async {
    try {
      return parse(await (await _file()).readAsString());
    } catch (_) {
      return none; // 第一次打开，还没有这个文件
    }
  }

  static Future<void> save(WinState s) async {
    try {
      await (await _file()).writeAsString(jsonEncode(s.toJson()));
    } catch (_) {
      // 没记住就算了，下次按上一回的开
    }
  }
}

/// 盯着窗口，拖完、拉完、铺满时记一笔
class WinWatch with WindowListener {
  WinWatch._();
  static final I = WinWatch._();

  WinState now = WinState.none;

  /// 小窗播放、铺满全屏的时候别记，那不是平时的大小
  bool paused = false;
  Timer? _t;

  void start(WinState s) {
    now = s;
    windowManager.addListener(this);
  }

  void _later() {
    _t?.cancel();
    _t = Timer(const Duration(milliseconds: 500), keep);
  }

  /// 马上记一笔。关窗口前也叫一次：靠边吸附（Win+方向键）系统不会说「挪完了」
  Future<void> keep() async {
    _t?.cancel();
    if (paused) return;
    try {
      if (await windowManager.isMinimized() ||
          await windowManager.isFullScreen()) {
        return;
      }
      final max = await windowManager.isMaximized();
      final b = max ? now.rect : await windowManager.getBounds();
      now = WinState(b, max);
      await WinState.save(now);
    } catch (_) {}
  }

  @override
  void onWindowResized() => _later();
  @override
  void onWindowMoved() => _later();
  @override
  void onWindowMaximize() => _later();
  @override
  void onWindowUnmaximize() => _later();
}
