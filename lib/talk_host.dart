// 陪刷在这台机器上怎么落地：
//  - 安卓：FloatService 的悬浮窗（另一个引擎画，见 float_main.dart），麦克风、截屏都在 Kotlin 那边
//  - 电脑：置顶小窗，截屏和麦克风直接用 Windows 自带的接口（win_eye.dart、win_ear.dart）
//
// 聊天、联网、存记录、写长记忆只在主引擎这边做：两个引擎同时碰存档会互相盖掉。
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'ai.dart';
import 'bigfish.dart';
import 'catfood.dart';
import 'memory.dart';
import 'oops.dart';
import 'pages/talk_panel.dart' show TalkFeed;
import 'plat.dart';
import 'secret_screen.dart';
import 'talk.dart';
import 'talk_cfg.dart';
import 'talk_skin.dart';
import 'talk_watch.dart';
import 'theme_ctl.dart';
import 'win.dart';
import 'win_ear.dart';
import 'win_eye.dart';

/// 这台手机现在是什么情况
class FloatState {
  final int sdk;
  final String brand;

  /// 悬浮窗权限 / 麦克风权限 / 正开着 / 有没有自带的听写 / 装没装 B站
  final bool overlay, mic, on, hear, bili;

  /// 「使用情况访问」：自动看屏靠它知道现在是不是在 B站
  final bool usage;
  const FloatState({
    this.sdk = 0,
    this.brand = '',
    this.overlay = false,
    this.mic = false,
    this.on = false,
    this.hear = false,
    this.bili = false,
    this.usage = false,
  });
  factory FloatState.of(Map m) => FloatState(
    sdk: (m['sdk'] as num?)?.toInt() ?? 0,
    brand: '${m['brand'] ?? ''}',
    overlay: m['overlay'] == true,
    mic: m['mic'] == true,
    on: m['on'] == true,
    hear: m['hear'] == true,
    bili: m['bili'] == true,
    usage: m['usage'] == true,
  );

  /// 会悄悄拦「后台弹出界面」的那几家
  bool get blocksPopup => RegExp(
    'xiaomi|redmi|poco|vivo|iqoo|oppo|realme|oneplus|huawei|honor|meizu',
  ).hasMatch(brand);
}

class TalkCtl {
  TalkCtl._();

  /// 这台机器能不能陪刷。iPhone 不让一个 App 浮在别的 App 上面，也不让它看别的 App 的屏幕，
  /// 所以 iPhone 版没有这个功能：入口都藏起来，那条通道也不碰
  static bool get can => !Plat.ios;
  static const cant = 'iPhone 不让 App 浮在别的 App 上面，这里没有陪刷悬浮窗';
  static const ch = MethodChannel('bili_helper/float');

  /// 电脑上的面板看这个
  static final feed = TalkFeed();

  /// 开没开着，设置页、入口跟着变
  static final on = ValueNotifier(false);

  /// 从下拉开关点进来的：开好就退到后面去（main 里接上）
  static Future<void> Function()? onTile;

  static _Droid? _droid;

  /// main() 里调一次
  static Future<void> init() async {
    await TalkCfg.load();
    if (!can) return;
    final t = Talk.I;
    t.skin = TalkSkin.pack;
    t.memory = AiMemory.I.prompt;
    t.onKeep = AiAgent.I.keepChat;
    t.onLearn = (chat, me, ai) => AiMemory.I.feed(MemTurn.of(chat, me, ai));
    t.onClose = close;
    // 换了配色、看板娘、模型，悬浮窗马上跟着变
    void again() {
      if (t.on) t.refresh();
    }

    ThemeCtl.I.addListener(again);
    CatFood.mode.addListener(again);
    BigFish.mode.addListener(again);
    if (Plat.desktop) return;
    ch.setMethodCallHandler(_onNative);
    try {
      if (await ch.invokeMethod<bool>('takeStart') == true)
        await onTile?.call();
    } catch (_) {
      // 测试里、别的平台没有这个通道
    }
  }

  static Future<dynamic> _onNative(MethodCall c) async {
    final d = _droid;
    switch (c.method) {
      case 'act':
        final m = c.arguments as Map;
        await Talk.I.act('${m['a']}', m['arg']);
      case 'pcm':
        d?.onPcm?.call(c.arguments as Uint8List);
      case 'half':
        d?.onHalf?.call('${c.arguments}');
      case 'level':
        d?.onLevel?.call((c.arguments as num).toDouble());
      case 'micDead':
        Talk.I.micLost();
      case 'seen':
        final m = c.arguments as Map;
        d?.onSeen?.call(
          WatchSeen(
            m['sig'] as Uint8List?,
            away: m['away'] == true,
            black: m['black'] == true,
          ),
        );
      case 'watchEnd':
        d?.watchEnd('${c.arguments}');
      case 'closed':
        // 通知栏点了关掉，或者被系统收了
        _droid = null;
        on.value = false;
        if (Talk.I.on) await Talk.I.stop();
      case 'start':
        // 冷启动时 init 可能已经取过了，别开两遍
        if (await ch.invokeMethod<bool>('takeStart') == true) {
          await onTile?.call();
        }
    }
  }

  static Future<FloatState> state() async {
    if (!can) return const FloatState();
    if (Plat.desktop) {
      return FloatState(on: on.value, overlay: true, mic: true, usage: true);
    }
    try {
      return FloatState.of(await ch.invokeMethod<Map>('state') ?? const {});
    } catch (_) {
      return const FloatState();
    }
  }

  static Future<void> overlayPage() => _go('overlay');
  static Future<void> popupPage() => _go('popup');
  static Future<void> usagePage() => _go('usage');
  static Future<bool> askMic() async =>
      can && (await ch.invokeMethod<bool>('askMic') ?? false);
  static Future<bool> openBili() async =>
      can && (await ch.invokeMethod<bool>('bili') ?? false);

  /// 主界面退到后面，露出原来在看的东西
  static Future<void> back() => _go('back');

  static Future<void> _go(String m) async {
    if (can) await ch.invokeMethod<void>(m);
  }

  /// 开。返回空串 = 开好了，别的 = 为什么没开
  static Future<String> open() async {
    if (!can) return cant;
    if (on.value) return '';
    if (Plat.desktop) {
      if (!await Win.talkEnter()) return '小窗没缩成，再点一次试试';
      Talk.I.start(_Desk());
      on.value = true;
      return '';
    }
    final h = _droid = _Droid();
    try {
      final why =
          await ch.invokeMethod<String>('open', {
            'vm': jsonEncode(Talk.I.vm().toJson()),
          }) ??
          '';
      if (why.isNotEmpty) {
        _droid = null;
        return why;
      }
    } catch (e) {
      _droid = null;
      Oops.note('陪刷', '悬浮窗没开起来', e);
      return Oops.text(e);
    }
    Talk.I.start(h);
    on.value = true;
    return '';
  }

  static Future<void> close() async {
    if (!on.value && !Talk.I.on) return;
    if (Plat.desktop) {
      await Talk.I.stop();
      on.value = false;
      await Win.miniExit();
      return;
    }
    await Talk.I.stop();
    _droid = null;
    on.value = false;
    try {
      await ch.invokeMethod('close');
    } catch (_) {}
  }
}

/// Kotlin 那边的错误换成说得出口的话
Future<T> _say<T>(Future<T> Function() f) async {
  try {
    return await f();
  } on PlatformException catch (e) {
    throw TalkFail(e.message ?? '没成功', quiet: e.code == 'no');
  } on MissingPluginException {
    throw const TalkFail('这个版本里没有悬浮窗');
  }
}

class _Droid extends TalkHost {
  static const _c = TalkCtl.ch;
  void Function(Uint8List)? onPcm;
  void Function(String)? onHalf;
  void Function(double)? onLevel;

  @override
  Future<TalkShot> look(int side, {int max = 0}) => _say(() async {
    final m = (await _c.invokeMethod<Map>('look', {'side': side, 'max': max}))!;
    return TalkShot(
      m['jpg'] as Uint8List,
      m['w'] as int,
      m['h'] as int,
      black: m['black'] == true,
    );
  });

  @override
  Future<void> unlook() => _c.invokeMethod('unlook');

  void Function(WatchSeen)? onSeen;
  void Function(String)? _onEnd;

  @override
  bool get canWatch => true;

  @override
  Future<void> watchOn({
    required int side,
    required bool only,
    required void Function(WatchSeen s) onSeen,
    required void Function(String why) onEnd,
  }) async {
    await _say(
      () => _c.invokeMethod('watchOn', {
        'side': side,
        'only': only,
        'cols': WatchBrain.cols,
        'rows': WatchBrain.rows,
      }),
    );
    this.onSeen = onSeen;
    _onEnd = onEnd;
  }

  void watchEnd(String why) {
    final f = _onEnd;
    onSeen = _onEnd = null;
    f?.call(why);
  }

  @override
  Future<void> watchKeep() => _c.invokeMethod('watchKeep');

  @override
  Future<List<TalkShot>> watchTake(int max) => _say(() async {
    final l = await _c.invokeMethod<List>('watchTake', max) ?? const [];
    return [
      for (final m in l.cast<Map>())
        TalkShot(m['jpg'] as Uint8List, m['w'] as int, m['h'] as int),
    ];
  });

  @override
  Future<void> watchOff() {
    onSeen = _onEnd = null;
    return _c.invokeMethod('watchOff');
  }

  @override
  Future<void> micOpen(
    int rate, {
    bool echo = false,
    bool hush = true,
    required void Function(Uint8List pcm) onPcm,
  }) {
    this.onPcm = onPcm;
    return _say(
      () => _c.invokeMethod('micOpen', {
        'rate': rate,
        'echo': echo,
        'hush': hush,
      }),
    );
  }

  @override
  Future<void> micClose() {
    onPcm = null;
    return _c.invokeMethod('micClose');
  }

  @override
  Future<bool> canHear() async =>
      await _c.invokeMethod<bool>('canHear') ?? false;

  @override
  Future<String> hear(
    void Function(String half) onHalf,
    void Function(double v) onLevel,
  ) {
    this.onHalf = onHalf;
    this.onLevel = onLevel;
    return _say(
      () async =>
          await _c.invokeMethod<String>('hear', {'hush': TalkCfg.hush}) ?? '',
    ).whenComplete(() => this.onHalf = this.onLevel = null);
  }

  @override
  Future<void> hearStop({bool cancel = false}) =>
      _c.invokeMethod('hearStop', cancel);

  @override
  Future<void> play(Uint8List pcm, int rate) =>
      _c.invokeMethod('play', {'pcm': pcm, 'rate': rate});
  @override
  Future<void> playStop() => _c.invokeMethod('playStop');
  @override
  Future<int> playLeft() async => await _c.invokeMethod<int>('playLeft') ?? 0;

  @override
  Future<void> say(String text) => _c.invokeMethod('say', text);
  @override
  Future<void> sayStop() => _c.invokeMethod('sayStop');
  @override
  Future<bool> saying() async => await _c.invokeMethod<bool>('saying') ?? false;
  @override
  bool get canSay => true;
  @override
  bool get canFree => true;

  void _tell(String m, Object? a) => unawaited(
    _c.invokeMethod<void>(m, a).catchError((Object _) {
      // 窗口刚好关了
    }),
  );

  @override
  void show(TalkVm vm) => _tell('show', jsonEncode(vm.toJson()));
  @override
  void tail(int id, String text) => _tell('tail', {'i': id, 't': text});
  @override
  void lite(double level, String draft) =>
      _tell('lite', {'v': level, 'd': draft});
}

class _Desk extends TalkHost {
  final _ear = WinEar();
  final _mouth = WinMouth();

  @override
  Future<TalkShot> look(int side, {int max = 0}) async {
    // 自己先隐身，拍完马上回来
    await Win.ghost(true);
    try {
      await Future<void>.delayed(const Duration(milliseconds: 150));
      final s = await WinEye.grab(side, max);
      TalkCtl.feed.blink();
      return s;
    } finally {
      await Win.ghost(false);
    }
  }

  // ---- 自动看屏：不隐身（一秒闪一次受不了），把自己那块涂灰 ----
  Timer? _tick;
  WinFrame? _now;
  final _kept = <WinFrame>[];

  @override
  bool get canWatch => true;

  @override
  Future<void> watchOn({
    required int side,
    required bool only,
    required void Function(WatchSeen s) onSeen,
    required void Function(String why) onEnd,
  }) async {
    await watchOff();
    WinEye.remember();
    var bad = 0, inBili = !only;
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      try {
        // 电脑上系统不会替我们涂黑：密码页开着就一张都不截，手上那几张也扔掉
        if (SecretScreen.on.value) {
          _now = null;
          _kept.clear();
          return onSeen(const WatchSeen(null, away: true));
        }
        if (only) {
          final w = WinEye.front();
          // 正点着自己的小窗：按刚才那个窗口算
          if (!w.own) inBili = WinEye.isBili(w.title);
          if (!inBili) return onSeen(const WatchSeen(null, away: true));
        }
        final f = WinEye.frame(side);
        bad = 0;
        if (f.black) {
          _now = null;
          return onSeen(WatchSeen(Uint8List(0), black: true));
        }
        _now = f;
        onSeen(WatchSeen(f.sig(WatchBrain.cols, WatchBrain.rows)));
      } catch (e) {
        if (++bad < 5) return;
        _tick?.cancel();
        onEnd('看不到屏幕了（锁屏、管理员窗口弹出来时会这样），自动看先停了');
      }
    });
  }

  @override
  Future<void> watchKeep() async {
    final f = _now;
    if (f == null) return;
    _kept.add(f);
    if (_kept.length > 2) _kept.removeAt(0);
  }

  @override
  Future<List<TalkShot>> watchTake(int max) async {
    final f = _now;
    if (f == null) return const [];
    final old = [..._kept];
    _kept.clear();
    return [
      for (final (i, x) in [...old, f].indexed)
        TalkShot(
          await compute(WinEye.pack, (x.bgra, x.w, x.h, max, i < old.length)),
          x.w,
          x.h,
        ),
    ];
  }

  @override
  Future<void> watchOff() async {
    _tick?.cancel();
    _tick = null;
    _now = null;
    _kept.clear();
  }

  @override
  Future<void> micOpen(
    int rate, {
    bool echo = false,
    bool hush = true,
    required void Function(Uint8List pcm) onPcm,
  }) async => _ear.open(rate, onPcm);

  @override
  Future<void> micClose() async => _ear.close();
  @override
  Future<void> play(Uint8List pcm, int rate) async => _mouth.play(pcm, rate);
  @override
  Future<void> playStop() async => _mouth.stop();
  @override
  Future<int> playLeft() async => _mouth.left;

  @override
  void show(TalkVm vm) => TalkCtl.feed.set(vm);
  @override
  void tail(int id, String text) => TalkCtl.feed.tail(id, text);
  @override
  void lite(double level, String draft) => TalkCtl.feed.lite(level, draft);
}
