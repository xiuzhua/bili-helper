// 隔空手势的总开关（开发者选项 → 隔空手势，默认关）。
//
// 什么时候开摄像头：开关开着、喵载在眼前、而且正在放歌或放视频。
// 暂停以后再等两分钟，好让人握拳接着放；还没动静就关掉。退到后台马上关。
// 关着的时候什么都不做：不加载模型、不要权限、不碰摄像头。
import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:permission_handler/permission_handler.dart';

import '../desk_shell.dart';
import '../media.dart';
import '../native.dart';
import '../oops.dart';
import '../plat.dart';
import '../player_keys.dart';
import '../store.dart';
import 'gesture_judge.dart';
import 'hand_cam.dart';
import 'hand_frame.dart';
import 'hand_net.dart';
import 'hand_worker.dart';

/// 摄像头现在怎么样
enum CamState { off, opening, on, noPermission, failed }

/// 手势管的东西：放、停、下一首、音量。真的那份在 [LivePlayer]
abstract class PlayerHands {
  bool get playing;

  /// 停着，但有东西能接着放
  bool get paused;

  /// 做完了返回要显示的话；没东西可做返回 null
  Future<String?> doIt(GestureAct a);
}

/// 正在看视频就管视频，不然管听歌（和电脑版的播放键一样）
class LivePlayer implements PlayerHands {
  @override
  bool get playing {
    final v = DeskMedia.nowVideo;
    if (v != null) return v.value.isPlaying;
    return AudioHub.I.active && AudioHub.I.player.playing;
  }

  @override
  bool get paused =>
      !playing && (DeskMedia.nowVideo != null || AudioHub.I.active);

  @override
  Future<String?> doIt(GestureAct a) async {
    final v = DeskMedia.nowVideo;
    final hub = AudioHub.I;
    if (v == null && !hub.active) return null;
    switch (a) {
      case GestureAct.pause:
        if (!playing) return null;
        await (v != null ? v.pause() : hub.player.pause());
        return '暂停了';
      case GestureAct.play:
        if (playing) return null;
        // 听歌的 play() 要等整首放完才回来，不能等
        unawaited(v != null ? v.play() : hub.player.play());
        return '接着放';
      case GestureAct.next:
        if (v != null) {
          final next = DeskMedia.nextVideo;
          if (next == null) return '没有下一个了';
          next();
          return '下一集';
        }
        if (!hub.player.hasNext) return '已经是最后一首';
        await hub.player.seekToNext();
        return '下一首';
      case GestureAct.louder || GestureAct.softer:
        final up = a == GestureAct.louder;
        // 安卓上调系统的媒体音量，和按音量键一样；电脑、iPhone 上调喵载自己的
        final pct = await Native.volumeStep(up);
        if (pct != null) return '音量 $pct%';
        final now = v != null ? v.value.volume : hub.player.volume;
        final to = PlayerKeys.vol(now, up);
        await (v != null ? v.setVolume(to) : hub.player.setVolume(to));
        return '音量 ${(to * 100).round()}%';
    }
  }
}

class GestureCtl extends ChangeNotifier with WidgetsBindingObserver {
  GestureCtl({
    HandCam Function()? cam,
    HandFinder Function()? finder,
    PlayerHands? player,
    Future<bool> Function(bool ask)? permit,
    DateTime Function()? now,
  }) : _makeCam = cam ?? RealCam.new,
       _makeFinder = finder ?? HandWorker.new,
       _player = player ?? LivePlayer(),
       _permit = permit ?? _askSystem,
       _now = now ?? DateTime.now;

  static final I = GestureCtl();

  static const key = 'gestureOn', camKey = 'gestureCam';

  final HandCam Function() _makeCam;
  final HandFinder Function() _makeFinder;
  final PlayerHands _player;
  final Future<bool> Function(bool ask) _permit;
  final DateTime Function() _now;
  final judge = GestureJudge();

  /// 开关。开发者选项关了，它也跟着不管用：摄像头不能在找不到开关的时候开着
  bool get enabled => Store.I.devMode && Store.I.flag(key);

  /// 停了以后再看多久
  static const linger = Duration(minutes: 2);

  /// 这么久没看到手，就看得慢一点，省电
  static const idle = Duration(seconds: 20);

  CamState state = CamState.off;

  /// 打不开时为什么
  String why = '';

  /// 刚看到的一眼（试手势那页要画）
  HandLook? last;

  /// 刚做完的一件事，过一会儿自己没掉
  final said = ValueNotifier<String>('');

  HandCam? _cam;
  HandFinder? _finder;
  Timer? _tick, _sayT;
  bool _front = true, _watching = false, _busy = false;
  int _pages = 0; // 试手势的页面开着几个
  int _gen = 0;
  DateTime _keep = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _retry = DateTime.fromMillisecondsSinceEpoch(0);
  final _clock = Stopwatch();
  int _lastFrame = 0, _lastHand = 0, _fails = 0;

  HandCam? get cam => _cam;
  bool get testing => _pages > 0;

  static Future<bool> _askSystem(bool ask) async {
    // 电脑的摄像头权限在系统设置里管
    if (!Platform.isAndroid && !Platform.isIOS) return true;
    if (await Permission.camera.isGranted) return true;
    return ask && await Permission.camera.request().isGranted;
  }

  /// main() 里调。没开就什么都不做
  void start() {
    if (enabled) _watch();
  }

  /// 拨开关。开的时候才向系统要摄像头权限；没给就不开
  Future<bool> turn(bool on) async {
    if (on && !await ask()) return false;
    await Store.I.setFlag(key, on);
    _fails = 0;
    _retry = DateTime.fromMillisecondsSinceEpoch(0);
    if (on) {
      _watch();
      _look();
    } else if (_pages == 0) {
      _unwatch();
      await _shut();
    }
    notifyListeners();
    return true;
  }

  /// 要摄像头权限。没给就把状态记下来，页面上好提示去哪开
  Future<bool> ask() async {
    final ok = await _permit(true);
    if (!ok) _set(CamState.noPermission);
    return ok;
  }

  /// 有哪些摄像头。没开过的时候也能问
  Future<List<CamChoice>> cams() => (_cam ?? _makeCam()).list();

  /// 换摄像头
  Future<void> pick(String id) async {
    await Store.I.setStr(camKey, id);
    _fails = 0;
    _retry = DateTime.fromMillisecondsSinceEpoch(0);
    await _shut();
    _look();
  }

  /// 试手势的页面开着：没在放东西也开摄像头，但只看不做
  void enter() {
    _pages++;
    _fails = 0;
    _retry = DateTime.fromMillisecondsSinceEpoch(0);
    _watch();
    _look();
  }

  void leave() {
    if (_pages > 0) _pages--;
    judge.reset();
    if (_pages == 0 && !enabled) {
      _unwatch();
      unawaited(_shut());
    } else {
      _look();
    }
  }

  void _watch() {
    if (_watching) return;
    _watching = true;
    _front = switch (WidgetsBinding.instance.lifecycleState) {
      null || AppLifecycleState.resumed => true,
      _ => false,
    };
    WidgetsBinding.instance.addObserver(this);
    _tick = Timer.periodic(const Duration(seconds: 1), (_) => _look());
  }

  void _unwatch() {
    if (!_watching) return;
    _watching = false;
    WidgetsBinding.instance.removeObserver(this);
    _tick?.cancel();
    _tick = null;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    // 电脑上点到别的窗口是 inactive，喵载还看得见，歌也还放着，接着认；
    // 手机上 inactive 是弹了系统框、切到最近任务，先停
    _front =
        s == AppLifecycleState.resumed ||
        (Plat.desktop && s == AppLifecycleState.inactive);
    _look();
  }

  /// 现在该不该开着摄像头
  bool get _want {
    if (!_front) return false;
    if (_pages > 0) return true;
    if (!enabled) return false;
    final now = _now();
    if (_player.playing) {
      _keep = now.add(linger);
      return true;
    }
    return _player.paused && now.isBefore(_keep);
  }

  void _look() {
    if (!_want) {
      if (_cam != null) unawaited(_shut());
      if (!_front) return;
      if (state == CamState.failed && _pages == 0) _set(CamState.off);
      return;
    }
    if (_cam != null) {
      // 那个线程没了，或者摄像头开着却好久没来画面：重开
      final dead =
          state == CamState.on &&
          (!(_finder?.alive ?? false) ||
              _clock.elapsedMilliseconds - _lastFrame > 8000);
      if (dead) {
        unawaited(_shut().then((_) => _fail('摄像头没画面了')));
      }
      return;
    }
    if (_now().isBefore(_retry)) return;
    unawaited(_open());
  }

  void _set(CamState s, [String w = '']) {
    if (state == s && why == w) return;
    state = s;
    why = w;
    notifyListeners();
  }

  Future<void> _open() async {
    final my = ++_gen;
    final cam = _cam = _makeCam();
    final eye = _finder = _makeFinder();
    _set(CamState.opening);
    bool stale() => my != _gen;
    try {
      // 不在这里弹框要权限：只有人自己拨开关、点按钮时才要
      if (!await _permit(false)) {
        if (stale()) return;
        await _shut();
        _retry = _now().add(const Duration(seconds: 3));
        _set(CamState.noPermission);
        return;
      }
      await eye.open();
      if (stale()) return;
      _clock
        ..reset()
        ..start();
      _lastFrame = _lastHand = 0;
      judge.reset();
      await cam.open(Store.I.str(camKey), (f) => _frame(my, f), (w) {
        if (!stale()) unawaited(_shut().then((_) => _fail(w)));
      });
      if (stale()) {
        await cam.close();
        return;
      }
      _lastFrame = _clock.elapsedMilliseconds;
      _set(CamState.on);
    } catch (e) {
      if (stale()) return;
      Oops.note('隔空手势', '摄像头没打开', e);
      await _shut();
      _fail(plain(e));
    }
  }

  void _fail(String w) {
    // 越试越慢：被别的 App 占着时，不会一直抢
    _fails++;
    final wait = Duration(seconds: _fails > 5 ? 60 : 3 * _fails);
    _retry = _now().add(wait);
    _set(CamState.failed, w);
  }

  /// 摄像头的英文报错换成人话
  static String plain(Object e) {
    final s = '$e'.toLowerCase();
    if (s.contains('没找到')) return '没找到摄像头';
    if (s.contains('denied') ||
        s.contains('permission') ||
        s.contains('restricted')) {
      return Plat.desktop ? '系统没让喵载用摄像头' : '没有摄像头权限';
    }
    if (s.contains('in use') || s.contains('inuse') || s.contains('busy')) {
      return '摄像头正被别的程序用着';
    }
    if (e is TimeoutException) return '等了太久没反应';
    return '打不开摄像头';
  }

  Future<void> _shut() async {
    _gen++;
    final c = _cam, f = _finder;
    _cam = null;
    _finder = null;
    _busy = false;
    last = null;
    judge.reset();
    if (state != CamState.off) _set(CamState.off);
    await c?.close();
    await f?.close();
  }

  Future<void> _frame(int my, HandFrame f) async {
    if (my != _gen) return;
    final now = _clock.elapsedMilliseconds;
    // 好一会儿没看到手，一秒看四次就够
    final gap = now - _lastHand > idle.inMilliseconds ? 250 : 90;
    if (_busy || now - _lastFrame < gap) return;
    _busy = true;
    _lastFrame = now;
    HandLook? r;
    try {
      r = await _finder?.look(f);
    } catch (e) {
      Oops.note('隔空手势', '这一帧没认成', e);
    }
    if (my != _gen) return;
    _busy = false;
    if (r == null) return;
    last = r;
    final h = r.hand;
    if (h != null) _lastHand = now;
    final a = judge.feed(
      now,
      h == null ? null : Glance(h.sign, h.score, h.sure, h.x, h.y, h.size),
    );
    notifyListeners();
    if (a != null) await _act(a);
  }

  Future<void> _act(GestureAct a) async {
    if (_pages > 0) return say('认到了：${a.label}');
    try {
      final t = await _player.doIt(a);
      if (t != null) say(t);
    } catch (e) {
      Oops.note('隔空手势', '${a.label}没做成', e);
      say('${a.label}没做成');
    }
  }

  void say(String t) {
    said.value = t;
    _sayT?.cancel();
    _sayT = Timer(const Duration(milliseconds: 1600), () => said.value = '');
  }

  @visibleForTesting
  Future<void> stopForTest() async {
    _pages = 0;
    _unwatch();
    _sayT?.cancel();
    await _shut();
  }
}

/// 手势的中文名和做什么，页面上列出来用
const signInfo = <Sign, (String, String)>{
  Sign.palm: ('张开手掌', '暂停'),
  Sign.fist: ('握拳', '接着放'),
  Sign.victory: ('比耶', '下一首'),
  Sign.up: ('大拇指朝上', '大声一点'),
  Sign.down: ('大拇指朝下', '小声一点'),
};
