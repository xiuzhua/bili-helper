// iPhone 自带的播放器挑 HEVC 的写法：画面标成 hev1 的放不了（黑屏或者直接打不开），标成 hvc1 才行。
// 两种写法里的画面数据是一样的，B站 给的是 hev1，合并时让 FFmpeg 改标成 hvc1；
// 以前下好的、别处拷来的，直接把文件里那 4 个字母改掉就能放，不用重新合。
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// 画面是什么编码，和这 4 个字母在文件第几个字节
typedef Mp4Tag = ({String tag, int at});

const _videoTags = {
  'avc1',
  'avc3',
  'hev1',
  'hvc1',
  'dvh1',
  'dvhe',
  'av01',
  'vp09',
  'vp08',
  'mp4v',
};
const _inside = {'moov', 'trak', 'mdia', 'minf', 'stbl'};

/// 顺着盒子找到画面那条轨（m4s、mp4、mov 都行）。认不出返回 null
Future<Mp4Tag?> mp4VideoTag(String path) => _find(path, _videoTags);

/// 装在 mp4 里的 Opus 声音，不少 iPhone 放出来没声
Future<bool> hasOpusMp4(String path) async =>
    await _find(path, const {'Opus'}) != null;

Future<Mp4Tag?> _find(String path, Set<String> tags) async {
  RandomAccessFile? f;
  try {
    f = await File(path).open();
    return await _walk(f, 0, await f.length(), 0, tags);
  } catch (_) {
    return null;
  } finally {
    await f?.close();
  }
}

Future<Mp4Tag?> _walk(
  RandomAccessFile f,
  int from,
  int to,
  int depth,
  Set<String> tags,
) async {
  var p = from;
  for (var n = 0; n < 5000 && p + 8 <= to; n++) {
    await f.setPosition(p);
    final h = await f.read(16);
    if (h.length < 8) return null;
    final d = ByteData.sublistView(h);
    var size = d.getUint32(0), head = 8;
    final type = latin1.decode(Uint8List.sublistView(h, 4, 8));
    if (size == 1) {
      if (h.length < 16) return null;
      size = d.getUint64(8);
      head = 16;
    } else if (size == 0) {
      size = to - p; // 一直到文件尾
    }
    if (size < head) return null; // 不是这种文件
    if (type == 'stsd') {
      // 版本 4 字节、条数 4 字节，然后第一条：大小 4 字节、编码 4 字母
      final at = p + head + 12;
      if (at + 4 > to) return null;
      await f.setPosition(at);
      final tag = latin1.decode(await f.read(4));
      return tags.contains(tag) ? (tag: tag, at: at) : null;
    }
    if (_inside.contains(type) && depth < 8) {
      final end = p + size;
      final r = await _walk(f, p + head, end > to ? to : end, depth + 1, tags);
      if (r != null) return r;
    }
    p += size;
  }
  return null;
}

/// 画面是不是 HEVC（B站 的 m4s、mp4 都认）
Future<bool> isHevcMp4(String path) async {
  final t = (await mp4VideoTag(path))?.tag;
  return t == 'hev1' || t == 'hvc1';
}

const _better = {'hev1': 'hvc1', 'dvhe': 'dvh1'};

/// hev1 改标成 hvc1，改了返回 true。只写 4 个字节，不动别的
Future<bool> fixHevcTag(String path) async {
  final t = await mp4VideoTag(path);
  final to = _better[t?.tag];
  if (t == null || to == null) return false;
  RandomAccessFile? f;
  try {
    f = await File(path).open(mode: FileMode.append); // 不会截断，能随意定位
    await f.setPosition(t.at);
    await f.writeFrom(latin1.encode(to));
    await f.flush();
    return true;
  } catch (_) {
    return false;
  } finally {
    await f?.close();
  }
}
