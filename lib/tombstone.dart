// v1.8：读安卓 12 起系统给的「C++ 崩溃记录」（tombstone，protobuf 格式），只挑出查原因要用的几样：
// 什么信号、中止时说了什么、崩的那个线程停在哪几个库的哪个函数。
// 字段编号照 AOSP 的 system/core/debuggerd/proto/tombstone.proto（Apache 2.0），解析是自己写的，不引入 protobuf 库。
// 里面还有内存内容和系统日志，那些一律不读。
import 'dart:convert';
import 'dart:typed_data';

/// protobuf 的一层：字段编号 → 值（整数或一段字节），按出现的先后
class _Pb {
  _Pb(this.b);
  final Uint8List b;
  var _i = 0;

  int _varint() {
    var r = 0;
    for (var shift = 0; shift < 64; shift += 7) {
      final x = b[_i++];
      r |= (x & 0x7F) << shift;
      if (x & 0x80 == 0) return r;
    }
    throw const FormatException('整数太长');
  }

  /// 挨个字段往外给；断了一截时给到能读的地方为止
  Iterable<(int, Object)> fields() sync* {
    _i = 0;
    while (_i < b.length) {
      final (int, Object) f;
      try {
        final tag = _varint();
        final no = tag >> 3;
        switch (tag & 7) {
          case 0:
            f = (no, _varint());
          case 1:
            _i += 8;
            continue;
          case 5:
            _i += 4;
            continue;
          case 2:
            final n = _varint();
            if (n < 0 || _i + n > b.length) return;
            f = (no, Uint8List.sublistView(b, _i, _i + n));
            _i += n;
          default:
            return;
        }
      } catch (_) {
        return;
      }
      yield f;
    }
  }
}

String _s(Object v) =>
    v is Uint8List ? utf8.decode(v, allowMalformed: true) : '$v';

/// 整理成几行字；看不懂返回空
String readTombstone(Uint8List data, {int maxFrames = 24}) {
  var tid = -1;
  var signal = '', abort = '';
  final causes = <String>[];
  final threads = <int, Uint8List>{};
  for (final (no, v) in _Pb(data).fields()) {
    if (no == 6 && v is int) tid = v;
    if (no == 14) abort = _s(v);
    if (v is! Uint8List) continue;
    if (no == 10) signal = _signal(v);
    if (no == 15) {
      for (final (n, x) in _Pb(v).fields()) {
        if (n == 1) causes.add(_s(x));
      }
    }
    if (no == 16) {
      var id = -1;
      Uint8List? t;
      for (final (n, x) in _Pb(v).fields()) {
        if (n == 1 && x is int) id = x;
        if (n == 2 && x is Uint8List) t = x;
      }
      if (t != null) threads[id] = t;
    }
  }
  if (signal.isEmpty && threads.isEmpty) return '';
  final out = <String>[
    if (signal.isNotEmpty) signal,
    if (abort.isNotEmpty) '中止原因：$abort',
    for (final c in causes) '系统猜测：$c',
  ];
  final t = threads[tid];
  if (t == null) return out.join('\n');
  var name = '';
  final frames = <String>[];
  for (final (no, v) in _Pb(t).fields()) {
    if (no == 2) name = _s(v);
    if (no != 4 || v is! Uint8List || frames.length >= maxFrames) continue;
    var pc = 0, off = 0;
    var fn = '', file = '';
    for (final (n, x) in _Pb(v).fields()) {
      if (n == 1 && x is int) pc = x;
      if (n == 4) fn = _s(x);
      if (n == 5 && x is int) off = x;
      if (n == 6) file = _s(x);
    }
    // 只留文件名：路径里是一长串安装目录，没用
    final lib = file.split('/').last;
    frames.add(
      '#${'${frames.length}'.padLeft(2, '0')} pc ${pc.toRadixString(16).padLeft(8, '0')}  $lib${fn.isEmpty ? '' : ' ($fn+$off)'}',
    );
  }
  if (name.isNotEmpty) out.add('线程 $name');
  return [...out, ...frames].join('\n');
}

String _signal(Uint8List b) {
  var no = 0, addr = 0;
  var name = '', code = '';
  var hasAddr = false;
  for (final (n, v) in _Pb(b).fields()) {
    if (n == 1 && v is int) no = v;
    if (n == 2) name = _s(v);
    if (n == 4) code = _s(v);
    if (n == 8 && v is int) hasAddr = v != 0;
    if (n == 9 && v is int) addr = v;
  }
  return '信号 $no${name.isEmpty ? '' : '（$name）'}'
      '${code.isEmpty ? '' : '，$code'}'
      '${hasAddr ? '，地址 0x${addr.toRadixString(16)}' : ''}';
}

/// 卡死记录是一大段文字：只要主线程那一节
String readAnr(String text, {int maxLines = 30}) {
  final i = text.indexOf('"main" ');
  if (i < 0) return '';
  final part = text.substring(i);
  final end = part.indexOf('\n\n');
  return (end < 0 ? part : part.substring(0, end))
      .split('\n')
      // 「| sysTid=…」那几行是调度信息，没用
      .where((l) => !l.trimLeft().startsWith('|'))
      .take(maxLines)
      .join('\n');
}
