// 「AI 对话」里把回答念出来。填了文字转语音模型（设置 → AI 助手 → 语音朗读）就用它，
// 没填用手机自带的朗读，电脑上没有自带的。跟「实时语音通话」没关系，不用那种模型。
//
// 声音从哪儿出：
//  - 安卓：走陪刷那条通道，原生那边的 AudioTrack 一段接一段放，中间不断（悬浮窗不用开着）
//  - 电脑：Windows 自带的 waveOut
//  - iPhone：存成一段段临时的 wav，用 video_player 放，放完就删
// just_audio 整个 App 只许有一个播放器，那是放歌的，不拿它念。
import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:video_player/video_player.dart';

import 'ai.dart';
import 'media.dart';
import 'native.dart';
import 'oops.dart';
import 'plat.dart';
import 'speaker.dart';
import 'store.dart';
import 'talk.dart' show Talk;
import 'talk_host.dart' show TalkCtl;
import 'talk_voice.dart' show wavOf;
import 'voice_out.dart';
import 'win_ear.dart';

// ----------------------------- 喇叭 -----------------------------

/// 能直接收裸声音的喇叭（安卓、电脑、陪刷窗口）。
///
/// 剩多久信原生报的，但不许比算出来的多太多：安卓 12 起，短得不够垫满缓冲的一小段
/// 会一直不响，原生那边就永远说「还没放完」，不拦着会一直卡在「在说」
class PcmSink extends VoiceSink {
  PcmSink({
    required Future<void> Function(Uint8List pcm, int rate) play,
    required Future<void> Function() stop,
    required Future<int> Function() left,
  }) : _play = play,
       _stop = stop,
       _left = left;

  final Future<void> Function(Uint8List, int) _play;
  final Future<void> Function() _stop;
  final Future<int> Function() _left;

  static const slack = Duration(milliseconds: 600);
  DateTime _end = DateTime(0);
  int _rate = 0;

  @override
  Future<void> play(Uint8List pcm, int rate) async {
    SongHush.touch();
    // 念到一半换了一家，采样率会变。喇叭换采样率要重开，还没放完的就没了：
    // 前面的没放完时，新的跟着前面的走
    if (_rate > 0 && rate != _rate && _end.isAfter(DateTime.now())) {
      pcm = reRate(pcm, rate, _rate);
      rate = _rate;
    }
    _rate = rate;
    await _play(pcm, rate);
    final now = DateTime.now();
    _end = (_end.isAfter(now) ? _end : now).add(
      Duration(milliseconds: VoicePcm(pcm, rate).ms),
    );
  }

  @override
  Future<void> stop() {
    _end = DateTime(0);
    return _stop();
  }

  @override
  Future<int> left() async {
    final cap = _end.add(slack).difference(DateTime.now()).inMilliseconds;
    if (cap <= 0) return 0;
    final n = await _left();
    return n < cap ? n : cap;
  }
}

class _Clip {
  _Clip(this.file, this.ms);
  final File file;
  final int ms;
  late final ctl = VideoPlayerController.file(file);
  Future<void>? _ready;
  Future<void> ready() => _ready ??= ctl.initialize();
  final over = Completer<void>();
  DateTime? at;

  Future<void> drop() async {
    if (!over.isCompleted) over.complete();
    try {
      // 还没备好就放掉会报错，等它备好
      if (_ready != null) {
        try {
          await _ready;
          await ctl.pause();
        } catch (_) {
          // 本来就打不开
        }
        await ctl.dispose();
      }
      if (await file.exists()) await file.delete();
    } catch (_) {
      // 放在临时文件夹里，删不掉系统也会清
    }
  }
}

/// 一段段临时文件接着放（iPhone）。正放着一段时，后一段先备好，中间几乎听不出停顿
class FileSink extends VoiceSink {
  final _q = <_Clip>[];
  int _gen = 0, _n = 0;
  bool _on = false;
  Future<void> _line = Future.value();

  @override
  Future<void> play(Uint8List pcm, int rate) {
    SongHush.touch();
    final g = _gen;
    final f = _line.then((_) => _add(pcm, rate, g));
    _line = f.catchError((Object _) {});
    return f;
  }

  Future<void> _add(Uint8List pcm, int rate, int g) async {
    if (g != _gen || pcm.isEmpty) return;
    final dir = await getTemporaryDirectory();
    final f = File(
      '${dir.path}/mz_say_${DateTime.now().microsecondsSinceEpoch}_${_n++}.wav',
    );
    await f.writeAsBytes(wavOf(pcm, rate));
    final c = _Clip(f, VoicePcm(pcm, rate).ms);
    if (g != _gen) return c.drop();
    _q.add(c);
    if (_q.length > 2) return; // 再后面的轮到了再备，不一下子开一堆播放器
    try {
      await c.ready();
    } catch (e) {
      _q.remove(c);
      unawaited(c.drop());
      if (g != _gen) return;
      Oops.note('念出来', '这段声音放不出来', e);
      throw StateError('声音做好了，但是${Plat.words('这台手机')}放不出来');
    }
    if (g == _gen && !_on) unawaited(_run(g));
  }

  Future<void> _run(int g) async {
    _on = true;
    while (g == _gen && _q.isNotEmpty) {
      final c = _q.first;
      void look() {
        final v = c.ctl.value;
        if ((v.isCompleted || v.hasError) && !c.over.isCompleted) {
          c.over.complete();
        }
      }

      try {
        await c.ready();
        if (g != _gen) return;
        if (_q.length > 1) unawaited(_q[1].ready().catchError((Object _) {}));
        c.ctl.addListener(look);
        c.at = DateTime.now();
        await c.ctl.play();
        // 播放器没报「放完了」也不能一直等
        await c.over.future.timeout(
          Duration(milliseconds: c.ms + 1500),
          onTimeout: () {},
        );
      } catch (e) {
        if (g == _gen) Oops.note('念出来', '有一段没放出来', e);
      }
      if (g != _gen) return;
      _q.remove(c);
      unawaited(c.drop());
    }
    if (g == _gen) _on = false;
  }

  @override
  Future<void> stop() async {
    _gen++;
    _on = false;
    final l = [..._q];
    _q.clear();
    await Future.wait([for (final c in l) c.drop()]);
  }

  @override
  Future<int> left() async {
    var n = 0;
    for (final c in _q) {
      final at = c.at;
      final past = at == null
          ? 0
          : DateTime.now().difference(at).inMilliseconds;
      n += (c.ms - past).clamp(100, c.ms < 100 ? 100 : c.ms);
    }
    return n;
  }
}

/// 这台机器的喇叭
VoiceSink mouthHere() {
  if (Plat.ios) return FileSink();
  if (Plat.desktop) {
    final w = WinMouth();
    return PcmSink(
      play: (p, r) async => w.play(p, r),
      stop: () async => w.stop(),
      left: () async => w.left,
    );
  }
  const c = TalkCtl.ch;
  return PcmSink(
    play: (p, r) => c.invokeMethod('play', {'pcm': p, 'rate': r}),
    stop: () => c.invokeMethod('playStop'),
    left: () async => await c.invokeMethod<int>('playLeft') ?? 0,
  );
}

// ----------------------------- 歌先停一下 -----------------------------

/// 念话的时候让歌先停，念完接着放。用户自己停的歌不去动它
class SongHush {
  SongHush._();
  static int _n = 0;
  static bool _mine = false;
  static Timer? _t;

  /// 两句中间、等它接着听你说的那一下，歌别冒出来
  static const rest = Duration(milliseconds: 1200);

  @visibleForTesting
  static bool Function() playing = _playing;
  @visibleForTesting
  static Future<void> Function() pause = _pause;
  @visibleForTesting
  static Future<void> Function() resume = _resume;

  static bool _playing() => AudioHub.I.active && AudioHub.I.player.playing;
  static Future<void> _pause() => AudioHub.I.player.pause();
  static Future<void> _resume() async {
    if (AudioHub.I.active) await AudioHub.I.player.play();
  }

  /// 有人真的要歌停：刚才是我们停的也不接着放了
  static void drop() {
    _t?.cancel();
    _t = null;
    _mine = false;
  }

  static void hold() {
    AudioHub.onHalt = drop;
    _n++;
    _t?.cancel();
    _t = null;
    _take();
  }

  /// 又要出声了。让 AI 放首歌，歌会在它说话中间才响起来，这时也得停一下；
  /// 已经停过一次、用户又自己点开的，就不跟他抢
  static void touch() {
    if (_n > 0) _take();
  }

  static void _take() {
    if (_mine || !playing()) return;
    _mine = true;
    unawaited(pause().catchError((Object _) {}));
  }

  static void release() {
    if (_n > 0) _n--;
    if (_n > 0 || !_mine) return;
    _t?.cancel();
    _t = Timer(rest, () {
      _t = null;
      _mine = false;
      if (!playing()) unawaited(resume().catchError((Object _) {}));
    });
  }
}

/// 跟着 [s] 走：它在念就让歌停着，念完放手
class SongTie {
  SongTie(this.s) {
    s.addListener(_look);
    _look();
  }
  final Speaker s;
  bool _held = false;

  void _look() => _set(s.busy);

  void _set(bool v) {
    if (v == _held) return;
    _held = v;
    v ? SongHush.hold() : SongHush.release();
  }

  void cut() {
    s.removeListener(_look);
    _set(false);
  }
}

// ----------------------------- 手机自带的朗读 -----------------------------

/// 手机自带的朗读念一句，拿到裸声音：和语音模型走同一条路，停得住、知道什么时候念完
Future<VoicePcm> sysPcm(String text, {CancelToken? cancel}) async {
  final dir = await getTemporaryDirectory();
  final f = File(
    '${dir.path}/mz_sys_${DateTime.now().microsecondsSinceEpoch}.wav',
  );
  try {
    if (!await Native.ttsToFile(text, f.path, rate: 1.05)) {
      throw StateError(
        '${Plat.ios ? '系统' : '手机'}自带的朗读没念出来。可以在 设置 → AI 助手 → 语音朗读 里填一个语音模型',
      );
    }
    final p = wavPcm(await f.readAsBytes());
    if (p == null) throw StateError('手机自带的朗读给的声音认不出来，填一个语音模型就不用它了');
    return p;
  } finally {
    try {
      if (await f.exists()) await f.delete();
    } catch (_) {
      // 临时文件夹，系统会清
    }
  }
}

// ----------------------------- 念 -----------------------------

class Aloud extends ChangeNotifier {
  Aloud._();
  static final I = Aloud._();

  static const key = 'aiSay';

  /// 喇叭；测试里换成假的
  VoiceSink Function() sink = mouthHere;

  /// 换成假的合成（测试）
  @visibleForTesting
  Future<VoicePcm> Function(String text, {CancelToken? cancel})? make;

  /// 没念出来：[why] 直接给人看
  void Function(String why)? onFail;

  /// 回一句念一句
  bool get auto => Store.I.flag(key, false);
  Future<void> setAuto(bool v) async {
    if (!v) stop();
    await Store.I.setFlag(key, v);
    notifyListeners();
  }

  int _gen = 0;

  /// 上一个正在收尾。安卓上大家共用一个喇叭，等它收完再开，不然会把新的也停了
  Future<void>? _closing;
  Speaker? _sp;
  SongTie? _song;
  Object? _what;

  /// 正在念（或者正准备念）
  bool get on => _what != null;

  /// 正在念的是不是这条
  bool reading(Object m) => identical(_what, m);

  /// 现在能用什么念：true = 手机自带的 / false = 填的语音模型 / null = 都没有
  static Future<bool?> pick() async {
    if (VoiceOut.ready) return false;
    final (ok, zh) = await Native.ttsStatus();
    return ok && zh ? true : null;
  }

  /// 念这一条。返回 false = 还没有能念的，该带人去填
  Future<bool> say(Object what, String text) async {
    stop();
    final g = _gen;
    _what = what;
    notifyListeners();
    final sys = await pick();
    if (g != _gen) return true;
    if (sys == null) {
      stop();
      return false;
    }
    await _clear();
    if (g != _gen) return true;
    _open(sys)
      ..feed(text)
      ..end();
    return true;
  }

  /// 出声之前：上一个收完尾，陪刷那边正说着、听着的也停下
  Future<void> _clear() async {
    final c = _closing;
    if (c != null) await c;
    await Talk.I.makeWay();
  }

  Speaker _open(bool sys) {
    final out = sink();
    final s = _sp = Speaker(
      out,
      make: make ?? (sys ? sysPcm : null),
      onError: (w) => onFail?.call(w),
    );
    _song = SongTie(s);
    unawaited(
      s.done.whenComplete(() {
        if (!identical(_sp, s)) return;
        // 念完了，喇叭也放掉：空开着费电
        unawaited(out.stop().catchError((Object _) {}));
        stop();
      }),
    );
    return s;
  }

  /// 马上闭嘴
  void stop() {
    _gen++;
    final s = _sp;
    final had = on;
    _unfollow();
    _song?.cut();
    _song = null;
    _sp = null;
    _what = null;
    if (s != null) {
      // 喇叭卡住了也别拖着后面的不让念
      late final Future<void> f;
      f = s
          .stop()
          .catchError((Object _) {})
          .timeout(const Duration(seconds: 1), onTimeout: () {})
          .whenComplete(() {
            if (identical(_closing, f)) _closing = null;
          });
      _closing = f;
    }
    if (had) notifyListeners();
  }

  // ---------------- 边吐字边念 ----------------

  AiChat? _chat;
  AiRun? _run;
  int _at = 0;
  String _fed = '';

  /// 这条已经断过句了
  bool _cut = false;

  /// 念过的几条。中途压缩上下文会在前面插一行，位置会挪，靠它不念第二遍
  final _read = Set<AiMsg>.identity();

  /// 跟着这一轮念：从现在起它说的每一段，写到哪儿念到哪儿，中间去用工具也接着等
  Future<void> follow(AiChat c, AiRun r) async {
    stop();
    final g = _gen;
    _chat = c;
    _run = r;
    _at = c.msgs.length;
    _fed = '';
    _cut = false;
    _read.clear();
    _what = r;
    notifyListeners();
    final sys = await pick();
    if (g != _gen) return;
    if (sys == null) return stop();
    await _clear();
    if (g != _gen) return;
    _open(sys);
    AiAgent.I.addListener(_pump);
    _pump();
  }

  /// 跟着念的是不是这一轮
  bool following(AiRun r) => identical(_run, r);

  void _unfollow() {
    AiAgent.I.removeListener(_pump);
    _chat = null;
    _run = null;
  }

  void _pump() {
    final c = _chat, r = _run, s = _sp;
    if (c == null || r == null || s == null) return;
    final going = identical(AiAgent.I.runs[c], r);
    AiMsg? last;
    while (_at < c.msgs.length) {
      final m = c.msgs[_at];
      if (_read.contains(m)) {
        _at++;
        continue;
      }
      if (m.role == 'assistant') {
        if (m.text.trim().isNotEmpty) last = m;
        // 写完时整条会换成定稿，开头对得上就接着念后面的
        if (m.text.length > _fed.length && m.text.startsWith(_fed)) {
          s.feed(m.text.substring(_fed.length));
          _fed = m.text;
        }
        // 说完这句就去用工具了：最后半句没标点也别压着，先念
        if (m.calls.isNotEmpty && _fed.isNotEmpty && !_cut) {
          _cut = true;
          s.feed('\n');
        }
      }
      if (_at == c.msgs.length - 1 && going) return; // 这条还在写
      if (_fed.isNotEmpty && !_cut) s.feed('\n');
      _fed = '';
      _cut = false;
      _read.add(m);
      _at++;
    }
    if (going) return;
    last ??= c.msgs.lastWhere(
      (m) => m.role == 'assistant' && m.text.isNotEmpty,
      orElse: () => c.msgs.last,
    );
    _unfollow();
    _what = last; // 那条下面的钮变成「停」
    s.end();
    notifyListeners();
  }
}
