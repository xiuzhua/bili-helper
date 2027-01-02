// 一句一句念。字一边来一边喂（[Speaker.feed]），凑够一句就去合成，合成好了按顺序放。
//
//  - 头一句短一点就开念（逗号也能断），后面按句号断，太短的并到一起，少请求几次
//  - 前一句还在放，后一句就先合成好，中间不断；攒够几秒就先不往下合成，
//    半路喊停也不会白花一大截的钱
//  - 代码块不念，公式、贴纸、颜文字交给 speakable() 换成话或去掉
//
// 一次回答用一个 Speaker：end() 或 stop() 之后再喂的都不要了，所以停了就是真停了。
import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import 'api.dart' show friendly;
import 'talk.dart' show speakable;
import 'voice_out.dart';

/// 喇叭：真机各有各的，测试用假的
abstract class VoiceSink {
  /// 排到后面接着放
  Future<void> play(Uint8List pcm, int rate);
  Future<void> stop();

  /// 还有多少毫秒没放完
  Future<int> left();
}

class Speaker extends ChangeNotifier {
  Speaker(
    this.sink, {
    Future<VoicePcm> Function(String text, {CancelToken? cancel})? make,
    this.onError,
  }) : _make = make ?? _real,
       _enough = make == null ? VoiceOut.enough : 14;

  static Future<VoicePcm> _real(String text, {CancelToken? cancel}) =>
      VoiceOut.pcm(text, cancel: cancel, patient: true);

  final VoiceSink sink;
  final Future<VoicePcm> Function(String text, {CancelToken? cancel}) _make;

  /// 念不出来了。一次回答最多报一次，报了后面的就不念了
  final void Function(String why)? onError;

  /// 一段最多几个字。比哪家的上限都小，长了要等很久才出第一声
  static const cap = 90;

  /// 平时凑到这么多字才去合成
  final int _enough;

  /// 头一句、或者快没声了的时候，有这么多字就行
  static const _few = 4;

  /// 手上攒着这么久的声音，就先不合成后面的
  static const _ahead = Duration(seconds: 8);

  /// 剩这么一点就算快没声了
  static const _low = Duration(milliseconds: 700);

  final _cancel = CancelToken();
  final _over = Completer<void>();

  /// 还没处理的字（可能正卡在代码块里）、能念的字
  String _raw = '', _buf = '';
  bool _code = false;

  /// 在合成的、等着放的，按先后排
  final _jobs = <Future<VoicePcm>>[];
  bool _ended = false, _begun = false, _running = false, _failed = false;
  bool _gone = false, _sounded = false;

  /// 有一段那边不肯念，跳过去了。全跳过了才说
  String _skipped = '';
  Future<void>? _playing;
  DateTime _till = DateTime(0);
  Timer? _tick;

  /// 从去合成第一句到念完（或停了）。中间等模型吐字的空当也算
  bool get busy => _begun && !_over.isCompleted;

  /// 全念完（或停了、出错了）。不会抛错
  Future<void> get done => _over.future;

  /// 边吐字边喂
  void feed(String delta) {
    if (_ended || _over.isCompleted || _failed || delta.isEmpty) return;
    _raw += delta;
    _sift();
    _pump();
  }

  /// 没有更多字了，把剩下的念完
  void end() {
    if (_ended || _over.isCompleted) return;
    _ended = true;
    if (!_code) _buf += _raw;
    _raw = '';
    _pump();
  }

  /// 马上闭嘴：在路上的请求也取消，之后不再出声
  Future<void> stop() async {
    if (_over.isCompleted) return; // 早念完了，别把后来那个的声音停了
    _raw = _buf = '';
    _jobs.clear();
    _cancel.cancel();
    _finish();
    await _mute();
    // 正好有一段在往喇叭里送：等它送完再停一次，不然会漏出来
    final p = _playing;
    if (p != null) {
      await p;
      await _mute();
    }
  }

  Future<void> _mute() async {
    try {
      await sink.stop();
    } catch (_) {
      // 喇叭本来就没开
    }
  }

  @override
  void dispose() {
    _gone = true;
    unawaited(stop());
    super.dispose();
  }

  void _finish() {
    if (_over.isCompleted) return;
    _tick?.cancel();
    _over.complete();
    _tell();
  }

  void _tell() {
    if (!_gone) notifyListeners();
  }

  // ---------------- 断句 ----------------

  /// 把 ``` 围着的代码扔掉。末尾的一两个 ` 先留着，可能是 ``` 的半截
  void _sift() {
    while (true) {
      final i = _raw.indexOf('```');
      if (i < 0) break;
      if (!_code) _buf += '${_raw.substring(0, i)}\n';
      _raw = _raw.substring(i + 3);
      _code = !_code;
    }
    var keep = 0;
    while (keep < 2 &&
        keep < _raw.length &&
        _raw[_raw.length - 1 - keep] == '`') {
      keep++;
    }
    if (!_code) _buf += _raw.substring(0, _raw.length - keep);
    _raw = _raw.substring(_raw.length - keep);
  }

  /// 一句说完的地方，后面跟着的引号、括号算在这句里。小数点、「1. 」不算
  static final _hard = RegExp(r'(?:[。！？!?；;…\n]|(?<!\d)\.(?=\s))+[”’」』）)]*');

  /// 喘口气的地方。英文逗号后面要有空格，不然会切开 1,000 和颜文字
  static final _soft = RegExp(r'[，、：]|[,:](?=\s)');
  static final _word = RegExp(
    r'[\u4e00-\u9fa5\u3040-\u30ff\uac00-\ud7afA-Za-z0-9]',
  );

  /// 念出来有几个字
  static int _len(String s) => _word.allMatches(s).length;

  /// 切在这儿会不会把公式、括号、贴纸标记切成两半
  static bool _whole(String s) {
    int n(String t) => t.allMatches(s).length;
    return n(r'$').isEven &&
        n(r'\(') == n(r'\)') &&
        n(r'\[') == n(r'\]') &&
        n('(') + n('（') <= n(')') + n('）') &&
        n('[') <= n(']');
  }

  /// 切下一段；还不够一句返回 null
  String? _cut() {
    final few = !_begun || _quiet;
    final need = few ? _few : _enough;
    int? at;
    for (final m in _hard.allMatches(_buf)) {
      if (m.end > cap && at != null) break;
      final s = _buf.substring(0, m.end);
      if (_len(s) < need || !_whole(s)) continue;
      at = m.end;
      if (!_begun || m.end > cap) break; // 头一句越短越快出声
    }
    if (at == null && !_begun) {
      for (final m in _soft.allMatches(_buf)) {
        final s = _buf.substring(0, m.end);
        if (_len(s) >= _few + 2 && _whole(s)) {
          at = m.end;
          break;
        }
      }
    }
    // 没有句号，或者一句长得没边：找个逗号，再不行找空格，再不行硬切
    if (at == null && _buf.length > cap || at != null && at > cap) {
      final end = at;
      at = null;
      for (final re in [_soft, RegExp(r'\s')]) {
        for (final m in re.allMatches(_buf)) {
          if (m.end > cap) break;
          final s = _buf.substring(0, m.end);
          if (_len(s) >= _enough && _whole(s)) at = m.end;
        }
        if (at != null) break;
      }
      if (at == null && end != null && end <= cap * 2) at = end;
      // 公式没写完就再等等，等到两倍长还没完就不等了
      if (at == null && (_ended || _buf.length > cap * 2)) {
        at = cap;
        // 别把一个表情切成两半
        if (_buf.codeUnitAt(at - 1) & 0xFC00 == 0xD800) at--;
      }
    }
    if (at == null && _ended && _buf.isNotEmpty) at = _buf.length;
    if (at == null) return null;
    final s = _buf.substring(0, at);
    _buf = _buf.substring(at);
    return s;
  }

  static final _emoji = RegExp(
    r'[\u{1F000}-\u{1FAFF}\u{2600}-\u{27BF}\u{2B00}-\u{2BFF}\u{FE0F}\u{200D}]',
    unicode: true,
  );

  /// 换成能念的。一行一行来：标题、列表后面没有标点，连起来念会糊成一句
  static String say(String s) {
    final block = s.contains(r'$$') || s.contains(r'\[');
    final out = StringBuffer();
    var stop = false;
    for (final l in block ? [s] : s.split('\n')) {
      final t = speakable(
        l.replaceFirst(RegExp(r'^\s*[-*+•·]\s+'), ''),
      ).replaceAll(_emoji, '').trim();
      if (!_word.hasMatch(t)) continue;
      if (stop) out.write('。');
      out.write(t);
      stop = _word.hasMatch(t[t.length - 1]);
    }
    return out.toString();
  }

  // ---------------- 合成、放 ----------------

  int get _leftMs {
    final n = _till.difference(DateTime.now()).inMilliseconds;
    return n < 0 ? 0 : n;
  }

  /// 手上没活，声音也快放完了
  bool get _quiet => _jobs.isEmpty && _leftMs <= _low.inMilliseconds;

  /// 有空位就去合成下一段：正等着放的一段，加上提前合成的一段
  void _pump() {
    if (_over.isCompleted || _failed) return;
    final had = _begun;
    while (_jobs.length < 2) {
      final s = _cut();
      if (s == null) break;
      final t = say(s);
      if (t.isEmpty) continue;
      _begun = true;
      final f = Future.sync(() => _make(t, cancel: _cancel));
      // 前一段还没放完它就可能出错，先接住，轮到它时再报
      f.ignore();
      _jobs.add(f);
    }
    if (!had && _begun) _tell();
    if (_jobs.isNotEmpty) {
      if (!_running) unawaited(_run());
    } else if (!_running && _ended) {
      unawaited(_drain());
    }
    _wake();
  }

  /// 剩下的字不够一句、又没有新的字来：等快没声了再把它念掉
  void _wake() {
    _tick?.cancel();
    if (_over.isCompleted || _ended || !_begun || _buf.isEmpty) return;
    if (_jobs.isNotEmpty || _quiet) return;
    _tick = Timer(
      Duration(milliseconds: _leftMs - _low.inMilliseconds + 20),
      _pump,
    );
  }

  Future<void> _run() async {
    _running = true;
    while (_jobs.isNotEmpty && !_over.isCompleted) {
      try {
        final v = await _jobs.first;
        if (_over.isCompleted) return;
        final p = sink.play(v.pcm, v.rate);
        _playing = p.then((_) {}, onError: (Object _) {});
        await p;
        _playing = null;
        _sounded = true;
        final now = DateTime.now();
        _till = (_till.isAfter(now) ? _till : now).add(
          Duration(milliseconds: v.ms),
        );
      } catch (e) {
        _playing = null;
        if (_over.isCompleted) return;
        // 就这一段念不了：后面的照念，不为一句话整条都不出声
        if (e is VoiceSkip) {
          _skipped = e.message;
          if (_jobs.isNotEmpty) _jobs.removeAt(0);
          _pump();
          continue;
        }
        _fail(e);
        break;
      }
      // 攒着的声音够放一阵了，先不往下合成
      while (true) {
        final n = await _left() - _ahead.inMilliseconds;
        if (_over.isCompleted) return;
        if (n <= 0) break;
        await Future<void>.delayed(Duration(milliseconds: n.clamp(20, 500)));
        if (_over.isCompleted) return;
      }
      if (_jobs.isNotEmpty) _jobs.removeAt(0);
      _pump();
    }
    _running = false;
    if (!_over.isCompleted && (_ended || _failed)) await _drain();
  }

  void _fail(Object e) {
    _failed = true;
    _raw = _buf = '';
    _jobs.clear();
    _cancel.cancel(); // 后面那句也别合成了
    onError?.call(e is StateError ? e.message : friendly(e));
  }

  Future<int> _left() async {
    try {
      return await sink.left();
    } catch (_) {
      return 0;
    }
  }

  bool _draining = false;

  /// 都送进喇叭了，等它放完
  Future<void> _drain() async {
    if (_draining) return;
    if (!_begun) return _finish(); // 一个能念的字都没有
    _draining = true;
    while (!_over.isCompleted) {
      final n = await _left();
      if (n <= 0) break;
      await Future<void>.delayed(Duration(milliseconds: n.clamp(20, 300)));
    }
    if (!_over.isCompleted && !_sounded && !_failed && _skipped.isNotEmpty) {
      onError?.call(_skipped);
    }
    _finish();
  }
}
