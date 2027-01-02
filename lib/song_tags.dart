// 读音乐文件自己写的歌名、歌手、专辑、时长、封面。只读用得上的那几段，不整份读进来；文件一个字节都不改。
// 认得：MP3（ID3v2.2 / 2.3 / 2.4、v1）、M4A、FLAC、OGG / Opus、WAV、WMA。按文件开头认格式，不看扩展名。
// 老文件常见的毛病也管：国标码写进了「西文」栏（显示成 ÖÜ½ÜÂ×）、UTF-16、最后一个字被切成半个。
// 读不懂、写坏了的当没写，绝不抛错。全是同步读，要放在别的线程里用（见 local_scan.dart）。
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'gbk.dart';

class SongTags {
  String title = '', artist = '', album = '';

  /// 多少秒，0 = 看不出来
  int seconds = 0;

  /// 文件里带的封面（要 picture: true 才读）
  Uint8List? picture;
  bool _front = false;

  void _text(String key, String v) {
    final s = cleanTag(v);
    if (s.isEmpty) return;
    switch (key) {
      case 'title' when title.isEmpty:
        title = s;
      case 'artist' when artist.isEmpty:
        artist = s;
      case 'album' when album.isEmpty:
        album = s;
    }
  }

  /// 有好几张时要「正面」那张
  void _pic(Uint8List b, {bool front = false}) {
    if (pictureExt(b) == null || picture != null && (_front || !front)) return;
    picture = Uint8List.fromList(b);
    _front = front;
  }
}

/// 认出是什么图片，不是图片返回 null
String? pictureExt(List<int> b) {
  if (b.length < 16) return null;
  if (b[0] == 0xFF && b[1] == 0xD8) return 'jpg';
  if (b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47) return 'png';
  if (b[0] == 0x52 && b[1] == 0x49 && b[8] == 0x57 && b[9] == 0x45) return 'webp';
  return null;
}

/// 读 [path] 的标签。读不了就是一份空的
SongTags readSongTags(String path, {bool picture = false}) {
  final t = SongTags();
  RandomAccessFile? f;
  try {
    f = File(path).openSync();
    _read(_Src.file(f), t, picture);
  } catch (_) {
    // 坏文件、半截文件：读到多少算多少
  } finally {
    try {
      f?.closeSync();
    } catch (_) {}
  }
  return t;
}

/// 去掉占位的怪字符、多余的空白，太长的截掉
String cleanTag(String s) {
  final t = fixMojibake(s)
      .replaceAll(RegExp(r'[\u0000-\u001F\u007F\uFEFF\uFFFD]+'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  return t.length > 200 ? t.substring(0, 200) : t;
}

/// 「ÖÜ½ÜÂ×」→「周杰伦」：国标码（或 UTF-8）的字节被当成西文字母存了进去。本来就是西文的不动
String fixMojibake(String s) {
  var high = false;
  for (final c in s.codeUnits) {
    if (c > 0xFF) return s;
    if (c >= 0x80) high = true;
  }
  return high ? _guess(s.codeUnits) : s;
}

/// 没写清编码的一段字
String _guess(List<int> b, {bool cut = false}) {
  try {
    return utf8.decode(b);
  } catch (_) {
    return Gbk.guess(b, cut: cut) ?? latin1.decode(b);
  }
}

/// 一次最多读这么大的封面
const _picMax = 12 * 1048576;

/// 要读的东西：一个文件，或者已经在手里的一段
class _Src {
  _Src.file(RandomAccessFile f) : _f = f, _mem = _none, length = f.lengthSync();
  _Src.mem(this._mem) : _f = null, length = _mem.length;
  final RandomAccessFile? _f;
  final Uint8List _mem;
  final int length;

  static final _none = Uint8List(0);
  static const _win = 8192; // 小块的读攒成一次
  Uint8List _buf = _none;
  int _at = 0;

  /// 从 [off] 起 [n] 个字节；到头了就少给，调用的人自己看长度
  Uint8List at(int off, int n) {
    if (off < 0 || n <= 0 || off >= length) return _none;
    n = min(n, length - off);
    final f = _f;
    if (f == null) return Uint8List.sublistView(_mem, off, off + n);
    if (off < _at || off + n > _at + _buf.length) {
      f.setPositionSync(off);
      _buf = f.readSync(max(n, _win));
      _at = off;
    }
    final s = off - _at;
    return Uint8List.sublistView(_buf, s, min(s + n, _buf.length));
  }

  String ascii(int off, int n) => latin1.decode(at(off, n));
}

/// 大端 / 小端的数。不够长返回 0
int _be(Uint8List b, int o, int n) {
  if (o < 0 || o + n > b.length) return 0;
  var v = 0;
  for (var i = 0; i < n; i++) {
    v = v << 8 | b[o + i];
  }
  return v;
}

int _le(Uint8List b, int o, int n) {
  if (o < 0 || o + n > b.length) return 0;
  var v = 0;
  for (var i = n - 1; i >= 0; i--) {
    v = v << 8 | b[o + i];
  }
  return v;
}

/// 每个字节只用 7 位的数（ID3 的长度）
int _syn(Uint8List b, int o) => o + 4 > b.length
    ? 0
    : (b[o] & 0x7F) << 21 |
          (b[o + 1] & 0x7F) << 14 |
          (b[o + 2] & 0x7F) << 7 |
          (b[o + 3] & 0x7F);

void _read(_Src s, SongTags t, bool pic) {
  var o = 0;
  // 有的文件前面叠了两份 ID3
  for (var i = 0; i < 3; i++) {
    final n = _id3(s, o, t, pic);
    if (n == 0) break;
    o += n;
  }
  final h = s.at(o, 12);
  if (h.length < 12) return;
  final m = latin1.decode(h);
  if (m.startsWith('fLaC')) {
    _flac(s, o, t, pic);
  } else if (m.startsWith('OggS')) {
    _ogg(s, o, t, pic);
  } else if (m.startsWith('RIFF') && m.endsWith('WAVE')) {
    _wav(s, o, t, pic);
  } else if (m.substring(4, 8) == 'ftyp') {
    _mp4(s, t, pic);
  } else if (_le(h, 0, 4) == 0x75B22630) {
    _asf(s, t);
  } else {
    _id3v1(s, t);
    final v1 = s.ascii(s.length - 128, 3) == 'TAG';
    t.seconds = _mpegSeconds(s, o, v1 ? s.length - 128 : s.length);
  }
}

// ------------------------- MP3 -------------------------

/// 读 [at] 处的 ID3v2，返回整块多长；没有返回 0
int _id3(_Src s, int at, SongTags t, bool pic) {
  final h = s.at(at, 10);
  if (h.length < 10 || h[0] != 0x49 || h[1] != 0x44 || h[2] != 0x33) return 0;
  final ver = h[3], flags = h[5];
  final size = _syn(h, 6);
  final total = 10 + size + (ver == 4 && flags & 0x10 != 0 ? 10 : 0);
  if (ver < 2 || ver > 4) return total;
  var b = s;
  var o = at + 10;
  var end = min(o + size, s.length);
  if (flags & 0x80 != 0 && ver < 4) {
    // 整块做过「去同步」：先还原再拆
    b = _Src.mem(_unsync(s.at(o, min(end - o, pic ? _picMax : 1 << 20))));
    o = 0;
    end = b.length;
  }
  if (flags & 0x40 != 0) {
    if (ver == 2) return total; // 压缩过的，没人这么存
    final x = b.at(o, 4);
    o += ver == 3 ? 4 + _be(x, 0, 4) : _syn(x, 0);
  }
  final idLen = ver == 2 ? 3 : 4, head = ver == 2 ? 6 : 10;
  String albumArtist = '';
  for (var k = 0; k < 500 && o + head <= end; k++) {
    final f = b.at(o, head);
    if (f.length < head || !_frameId(f, idLen)) break;
    final id = latin1.decode(f.sublist(0, idLen));
    final n = switch (ver) {
      2 => _be(f, 3, 3),
      3 => _be(f, 4, 4),
      _ => _frame4(b, o, end, f),
    };
    var p = o + head, len = min(n, end - o - head);
    o += head + n;
    var unsync = false;
    if (ver == 3) {
      if (f[9] & 0xC0 != 0) continue; // 压缩、加密过的
      if (f[9] & 0x20 != 0) (p, len) = (p + 1, len - 1);
    } else if (ver == 4) {
      if (f[9] & 0x0C != 0) continue;
      if (f[9] & 0x40 != 0) (p, len) = (p + 1, len - 1);
      if (f[9] & 0x01 != 0) (p, len) = (p + 4, len - 4);
      unsync = f[9] & 0x02 != 0 || flags & 0x80 != 0;
    }
    if (len < 2) continue;
    Uint8List data(int most) {
      final d = b.at(p, min(len, most));
      return unsync ? _unsync(d) : d;
    }

    switch (id) {
      case 'TIT2' || 'TT2':
        t._text('title', _id3Text(data(4096)).split('\u0000').first);
      case 'TPE1' || 'TP1':
        t._text('artist', _join(_id3Text(data(4096)).split('\u0000')));
      case 'TPE2' || 'TP2':
        albumArtist = _join(_id3Text(data(4096)).split('\u0000'));
      case 'TALB' || 'TAL':
        t._text('album', _id3Text(data(4096)).split('\u0000').first);
      case 'APIC' || 'PIC':
        if (pic && len <= _picMax) _apic(data(_picMax), ver == 2, t);
    }
  }
  t._text('artist', albumArtist);
  return total;
}

String _join(List<String> l) =>
    {for (final x in l) cleanTag(x)}.where((x) => x.isNotEmpty).join('/');

bool _frameId(Uint8List f, int n) {
  for (var i = 0; i < n; i++) {
    final c = f[i];
    if (!(c >= 0x41 && c <= 0x5A || c >= 0x30 && c <= 0x39)) return false;
  }
  return true;
}

/// v2.4 的长度该是 7 位一截的，但有的软件（老 iTunes）照普通数字写。看下一块接不接得上
int _frame4(_Src b, int o, int end, Uint8List f) {
  final syn = _syn(f, 4), plain = _be(f, 4, 4);
  if (syn == plain) return syn;
  bool fits(int n) {
    final next = o + 10 + n;
    if (next == end) return true;
    if (next > end) return false;
    final x = b.at(next, 4);
    return x.length < 4 || x[0] == 0 || _frameId(x, 4);
  }

  return !fits(syn) && fits(plain) ? plain : syn;
}

/// 还原「去同步」：FF 00 → FF
Uint8List _unsync(Uint8List b) {
  final out = Uint8List(b.length);
  var n = 0;
  for (var i = 0; i < b.length; i++) {
    out[n++] = b[i];
    if (b[i] == 0xFF && i + 1 < b.length && b[i + 1] == 0) i++;
  }
  return Uint8List.sublistView(out, 0, n);
}

/// 第一个字节说编码，后面是字（可能有好几段，用 0 隔开）
String _id3Text(Uint8List d) {
  if (d.length < 2) return '';
  final b = Uint8List.sublistView(d, 1);
  switch (d[0]) {
    case 1:
      return Gbk.utf16(b);
    case 2:
      return Gbk.utf16(b, big: true);
    default:
      // 0 说是西文、3 说是 UTF-8，写的时候未必当真。只看第一个 0 前面的也不够：可能有好几个歌手
      final parts = <String>[];
      var from = 0;
      for (var i = 0; i <= b.length; i++) {
        if (i < b.length && b[i] != 0) continue;
        if (i > from) parts.add(_guess(b.sublist(from, i)));
        from = i + 1;
      }
      return parts.join('\u0000');
  }
}

/// 封面块：编码、图片类型、第几种图、说明，后面才是图
void _apic(Uint8List d, bool old, SongTags t) {
  if (d.length < 20) return;
  var o = 1;
  if (old) {
    o += 3;
  } else {
    while (o < d.length && d[o] != 0) {
      o++;
    }
    o++;
  }
  if (o >= d.length) return;
  final front = d[o++] == 3;
  if (d[0] == 1 || d[0] == 2) {
    while (o + 1 < d.length && (d[o] != 0 || d[o + 1] != 0)) {
      o += 2;
    }
    o += 2;
  } else {
    while (o < d.length && d[o] != 0) {
      o++;
    }
    o++;
  }
  if (o < d.length) t._pic(Uint8List.sublistView(d, o), front: front);
}

/// 最老的标签：文件最后 128 个字节，每栏 30 个
void _id3v1(_Src s, SongTags t) {
  final d = s.at(s.length - 128, 128);
  if (d.length < 128 || latin1.decode(d.sublist(0, 3)) != 'TAG') return;
  String field(int o) {
    final z = d.indexOf(0, o);
    final full = z < 0 || z >= o + 30;
    return _guess(d.sublist(o, full ? o + 30 : z), cut: full);
  }

  t
    .._text('title', field(3))
    .._text('artist', field(33))
    .._text('album', field(63));
}

const _rate1 = [
  [0, 32, 64, 96, 128, 160, 192, 224, 256, 288, 320, 352, 384, 416, 448],
  [0, 32, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 384],
  [0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320],
];
const _rate2 = [
  [0, 32, 48, 56, 64, 80, 96, 112, 128, 144, 160, 176, 192, 224, 256],
  [0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160],
  [0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160],
];
const _hz = [44100, 48000, 32000];

/// 一帧 MP3 的头：(一帧多少字节, 一帧多少个采样, 采样率, 比特率 k, 是不是 MPEG1, 单声道)
(int, int, int, int, bool, bool)? _frame(Uint8List b, int i) {
  if (i + 4 > b.length || b[i] != 0xFF || b[i + 1] & 0xE0 != 0xE0) return null;
  final v = b[i + 1] >> 3 & 3, l = b[i + 1] >> 1 & 3;
  final br = b[i + 2] >> 4, sr = b[i + 2] >> 2 & 3, pad = b[i + 2] >> 1 & 1;
  if (v == 1 || l == 0 || br == 0 || br == 15 || sr == 3) return null;
  final layer = 4 - l, one = v == 3;
  final kbps = (one ? _rate1 : _rate2)[layer - 1][br];
  final hz = _hz[sr] ~/ (one ? 1 : (v == 2 ? 2 : 4));
  final spf = layer == 1 ? 384 : (layer == 3 && !one ? 576 : 1152);
  final len = layer == 1
      ? (12000 * kbps ~/ hz + pad) * 4
      : spf ~/ 8 * 1000 * kbps ~/ hz + pad;
  return (len, spf, hz, kbps, one, b[i + 3] >> 6 == 3);
}

int _mpegSeconds(_Src s, int from, int end) {
  final b = s.at(from, 65536);
  for (var i = 0; i + 4 <= b.length; i++) {
    if (b[i] != 0xFF) continue;
    final f = _frame(b, i);
    if (f == null) {
      final a = _adts(b, i, end - from);
      if (a > 0) return a;
      continue;
    }
    final (len, spf, hz, kbps, one, mono) = f;
    // 碰巧长得像的不算：下一帧也要对得上
    if (i + len + 4 <= b.length && _frame(b, i + len)?.$3 != hz) continue;
    final x = i + 4 + (one ? (mono ? 17 : 32) : (mono ? 9 : 17));
    var frames = 0;
    if (x + 12 <= b.length) {
      final tag = latin1.decode(b.sublist(x, x + 4));
      if ((tag == 'Xing' || tag == 'Info') && b[x + 7] & 1 != 0) {
        frames = _be(b, x + 8, 4);
      }
    }
    if (i + 54 <= b.length && latin1.decode(b.sublist(i + 36, i + 40)) == 'VBRI') {
      frames = _be(b, i + 50, 4);
    }
    return frames > 0
        ? (frames * spf / hz).round()
        : ((end - from - i) / (kbps * 125)).round();
  }
  return 0;
}

/// 裸的 AAC：一帧一帧数，按平均大小估全长。不是就返回 0
int _adts(Uint8List b, int i, int all) {
  const hz = [
    96000, 88200, 64000, 48000, 44100, 32000, 24000, //
    22050, 16000, 12000, 11025, 8000, 7350,
  ];
  final from = i;
  var n = 0, rate = 0;
  while (i + 7 <= b.length && b[i] == 0xFF && b[i + 1] & 0xF6 == 0xF0) {
    final sr = b[i + 2] >> 2 & 15;
    final len = (b[i + 3] & 3) << 11 | b[i + 4] << 3 | b[i + 5] >> 5;
    if (sr >= hz.length || len < 7) break;
    rate = hz[sr];
    i += len;
    n++;
  }
  return n < 3 ? 0 : ((all - from) / ((i - from) / n) * 1024 / rate).round();
}

// ------------------------- FLAC / OGG -------------------------

void _flac(_Src s, int off, SongTags t, bool pic) {
  var o = off + 4;
  for (var k = 0; k < 128; k++) {
    final h = s.at(o, 4);
    if (h.length < 4) return;
    final n = _be(h, 1, 3);
    o += 4;
    switch (h[0] & 0x7F) {
      case 0:
        final d = s.at(o, 18);
        if (d.length < 18) return;
        final hz = _be(d, 10, 3) >> 4;
        final all = (d[13] & 15) * 4294967296 + _be(d, 14, 4);
        if (hz > 0) t.seconds = (all / hz).round();
      case 4:
        _comments(s.at(o, min(n, 1 << 20)), t, pic);
      case 6:
        if (pic && n <= _picMax) _flacPic(s.at(o, n), t);
    }
    if (h[0] & 0x80 != 0) return;
    o += n;
  }
}

void _flacPic(Uint8List d, SongTags t) {
  if (d.length < 32) return;
  var o = 4;
  o += 4 + _be(d, o, 4); // 图片类型
  o += 4 + _be(d, o, 4); // 说明
  o += 16; // 宽、高、色深、颜色数
  final n = _be(d, o, 4);
  o += 4;
  if (o < 0 || o >= d.length || n <= 0) return;
  t._pic(
    Uint8List.sublistView(d, o, min(o + n, d.length)),
    front: _be(d, 0, 4) == 3,
  );
}

/// 「TITLE=晴天」这样一条条的
void _comments(Uint8List d, SongTags t, bool pic) {
  var o = 4 + _le(d, 0, 4);
  final count = min(_le(d, o, 4), 1000);
  o += 4;
  final artists = <String>[], band = <String>[];
  for (var k = 0; k < count && o + 4 <= d.length; k++) {
    final n = _le(d, o, 4);
    o += 4;
    if (n > d.length - o) break;
    final item = Uint8List.sublistView(d, o, o + n);
    o += n;
    final eq = item.indexOf(0x3D);
    if (eq <= 0 || eq > 40) continue;
    final key = latin1.decode(item.sublist(0, eq)).toUpperCase();
    String value() => _guess(item.sublist(eq + 1, min(n, eq + 4096)));
    switch (key) {
      case 'TITLE':
        t._text('title', value());
      case 'ALBUM':
        t._text('album', value());
      case 'ARTIST':
        artists.add(value());
      case 'ALBUMARTIST' || 'ALBUM ARTIST':
        band.add(value());
      case 'METADATA_BLOCK_PICTURE' when pic:
        try {
          _flacPic(base64.decode(latin1.decode(item.sublist(eq + 1)).trim()), t);
        } catch (_) {
          // 图坏了就当没有
        }
    }
  }
  t
    .._text('artist', _join(artists))
    .._text('artist', _join(band));
}

/// 前两个包：第一个说格式，第二个是标签（可能跨好几页）
void _ogg(_Src s, int off, SongTags t, bool pic) {
  final packs = <Uint8List>[];
  final cur = BytesBuilder();
  var o = off;
  int? serial;
  for (var left = pic ? _picMax * 2 : 1 << 20; left > 0 && packs.length < 2; ) {
    final h = s.at(o, 27);
    if (h.length < 27 || latin1.decode(h.sublist(0, 4)) != 'OggS') break;
    final table = Uint8List.fromList(s.at(o + 27, h[26]));
    var p = o + 27 + h[26];
    final body = table.fold(0, (a, b) => a + b);
    o = p + body;
    left -= 27 + h[26] + body;
    final id = _le(h, 14, 4);
    serial ??= id;
    if (id != serial) continue; // 混在一起的另一路
    var run = 0;
    for (final seg in table) {
      run += seg;
      if (seg == 255) continue;
      cur.add(s.at(p, run));
      packs.add(cur.takeBytes());
      p += run;
      run = 0;
      if (packs.length == 2) break;
    }
    if (packs.length < 2) cur.add(s.at(p, run));
  }
  if (packs.length == 1) packs.add(cur.takeBytes()); // 封面太大没读完，前面的字还能用
  if (packs.length < 2 || packs[0].length < 16) return;
  final opus = latin1.decode(packs[0].sublist(0, 8)) == 'OpusHead';
  final skip = opus ? 8 : 7; // OpusTags / \x03vorbis
  if (packs[1].length > skip) {
    _comments(Uint8List.sublistView(packs[1], skip), t, pic);
  }
  final hz = opus ? 48000 : _le(packs[0], 12, 4);
  final tail = s.at(max(0, s.length - 65536), 65536);
  for (var i = tail.length - 27; i >= 0 && hz > 0; i--) {
    if (tail[i] != 0x4F || tail[i + 1] != 0x67 || tail[i + 2] != 0x67) continue;
    if (tail[i + 3] != 0x53 || _le(tail, i + 14, 4) != serial) continue;
    final n = _le(tail, i + 6, 8);
    if (n <= 0) continue;
    t.seconds = ((n - (opus ? _le(packs[0], 10, 2) : 0)) / hz).round();
    break;
  }
}

// ------------------------- M4A -------------------------

/// 一层盒子：(名字, 内容从哪, 到哪)
Iterable<(String, int, int)> _boxes(_Src s, int from, int to) sync* {
  var o = from;
  for (var k = 0; k < 4000 && o + 8 <= to; k++) {
    final h = s.at(o, 16);
    if (h.length < 8) return;
    var size = _be(h, 0, 4), head = 8;
    if (size == 1) (size, head) = (_be(h, 8, 8), 16);
    if (size == 0) size = to - o; // 一直到最后
    if (size < head) return;
    yield (latin1.decode(h.sublist(4, 8)), o + head, min(o + size, to));
    o += size;
  }
}

void _mp4(_Src s, SongTags t, bool pic) {
  (int, int)? find(int a, int b, String name) {
    for (final (n, x, y) in _boxes(s, a, b)) {
      if (n == name) return (x, y);
    }
    return null;
  }

  final moov = find(0, s.length, 'moov');
  if (moov == null) return;
  final mvhd = find(moov.$1, moov.$2, 'mvhd');
  if (mvhd != null) {
    final d = s.at(mvhd.$1, 32);
    final long = d.isNotEmpty && d[0] == 1;
    final unit = _be(d, long ? 20 : 12, 4);
    final all = long ? _be(d, 24, 8) : _be(d, 16, 4);
    if (unit > 0 && all > 0 && all != 0xFFFFFFFF) {
      t.seconds = (all / unit).round();
    }
  }
  final udta = find(moov.$1, moov.$2, 'udta');
  final meta = udta == null
      ? find(moov.$1, moov.$2, 'meta')
      : find(udta.$1, udta.$2, 'meta');
  if (meta == null) return;
  // 大多数在内容前面还有 4 个字节的版本号，苹果老格式没有
  final skip = s.ascii(meta.$1 + 4, 4) == 'hdlr' ? 0 : 4;
  final ilst = find(meta.$1 + skip, meta.$2, 'ilst');
  if (ilst == null) return;
  String text(int a, int b) {
    final d = find(a, b, 'data');
    if (d == null || d.$2 - d.$1 <= 8) return '';
    final v = s.at(d.$1 + 8, min(d.$2 - d.$1 - 8, 4096));
    return _be(s.at(d.$1, 4), 0, 4) == 2 ? Gbk.utf16(v, big: true) : _guess(v);
  }

  var band = '';
  for (final (n, a, b) in _boxes(s, ilst.$1, ilst.$2)) {
    switch (n) {
      case '\u00A9nam':
        t._text('title', text(a, b));
      case '\u00A9ART':
        t._text('artist', text(a, b));
      case '\u00A9alb':
        t._text('album', text(a, b));
      case 'aART':
        band = text(a, b);
      case 'covr' when pic:
        final d = find(a, b, 'data');
        if (d != null && d.$2 - d.$1 - 8 <= _picMax) {
          t._pic(s.at(d.$1 + 8, d.$2 - d.$1 - 8), front: true);
        }
    }
  }
  t._text('artist', band);
}

// ------------------------- WAV / WMA -------------------------

void _wav(_Src s, int off, SongTags t, bool pic) {
  var o = off + 12, rate = 0;
  for (var k = 0; k < 200; k++) {
    final h = s.at(o, 8);
    if (h.length < 8) return;
    final id = latin1.decode(h.sublist(0, 4));
    final n = _le(h, 4, 4), at = o + 8;
    switch (id) {
      case 'fmt ':
        rate = _le(s.at(at, 16), 8, 4);
      case 'data':
        // 有的录音软件没回头补长度
        final real = min(n == 0 ? s.length : n, s.length - at);
        if (rate > 0) t.seconds = (real / rate).round();
        if (n == 0) return;
      case 'id3 ' || 'ID3 ':
        _id3(s, at, t, pic);
      case 'LIST' when s.ascii(at, 4) == 'INFO':
        var p = at + 4;
        while (p + 8 <= at + n) {
          final x = s.at(p, 8);
          if (x.length < 8) break;
          final m = _le(x, 4, 4);
          final key = switch (latin1.decode(x.sublist(0, 4))) {
            'INAM' => 'title',
            'IART' => 'artist',
            'IPRD' => 'album',
            _ => '',
          };
          if (key.isNotEmpty) {
            final v = s.at(p + 8, min(m, 4096));
            final z = v.indexOf(0);
            t._text(key, _guess(z < 0 ? v : v.sublist(0, z)));
          }
          p += 8 + m + (m & 1);
        }
    }
    o = at + n + (n & 1);
  }
}

void _asf(_Src s, SongTags t) {
  final end = min(_le(s.at(16, 8), 0, 8), s.length);
  var o = 30;
  for (var k = 0; k < 200 && o + 24 <= end; k++) {
    final h = s.at(o, 24);
    if (h.length < 24) return;
    final n = _le(h, 16, 8);
    if (n < 24) return;
    switch (_le(h, 0, 4)) {
      case 0x8CABDCA1: // 文件信息：放多久（100 纳秒一格），减掉开头的缓冲
        final d = s.at(o + 64, 24);
        t.seconds = max(0, (_le(d, 0, 8) / 1e7 - _le(d, 16, 8) / 1000).round());
      case 0x75B22633: // 歌名、作者…五栏，先是五个长度
        final d = s.at(o + 24, min(n - 24, 1 << 16));
        final a = _le(d, 0, 2), b = _le(d, 2, 2);
        if (10 + a + b > d.length) break;
        t
          .._text('title', Gbk.utf16(d.sublist(10, 10 + a)))
          .._text('artist', Gbk.utf16(d.sublist(10 + a, 10 + a + b)));
      case 0xD2D0A440: // 别的栏：名字长度、名字、类型、内容长度、内容
        final d = s.at(o + 24, min(n - 24, 1 << 18));
        var p = 2;
        for (var i = _le(d, 0, 2); i > 0 && p + 2 <= d.length; i--) {
          final nl = _le(d, p, 2), v = p + 2 + nl + 4;
          final vl = _le(d, p + 2 + nl + 2, 2);
          if (v + vl > d.length) break;
          final name = cleanTag(Gbk.utf16(d.sublist(p + 2, p + 2 + nl)));
          if (name == 'WM/AlbumTitle') {
            t._text('album', Gbk.utf16(d.sublist(v, v + vl)));
          }
          p = v + vl;
        }
    }
    o += n;
  }
}
