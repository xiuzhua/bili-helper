// iPhone 自带的播放器放不了的文件，先换成它能放的再放。画面、声音都尽量原样搬过去，不重新编码。
//  - 视频：mkv / flv / webm 换成 mp4；HEVC 标成 hev1 的改标（见 ios_mp4.dart）
//  - 音频：m4s 换成 m4a；ogg / opus / wma 这些转成 AAC
//  - 实在没法放的（没有硬件解码的 AV1、VP9）说清楚怎么办
// 换好的放在临时目录，同一个文件下次直接用。
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:path_provider/path_provider.dart';

import 'api.dart' show ApiError;
import 'dl_guard.dart';
import 'ff.dart';
import 'ios_mp4.dart';
import 'media.dart' show extOf;
import 'native.dart';

class IosPlayable {
  IosPlayable._();

  static const _videoOk = {'mp4', 'mov', 'm4v', '3gp'};
  static const _audioOk = {
    'mp3',
    'm4a',
    'm4b',
    'aac',
    'flac',
    'wav',
    'caf',
    'aif',
    'aiff',
    ..._videoOk,
  };

  /// 临时目录最多留这么多，多了从最久没用的删起
  static const _maxBytes = 600 * 1048576;

  static bool videoExtOk(String path) => _videoOk.contains(extOf(path));
  static bool audioExtOk(String path) => _audioOk.contains(extOf(path));

  /// 画面不重新编码，声音要不要转成 AAC 看 [aac]
  static List<String> videoArgs(String src, String out, {bool aac = false}) => [
    '-y',
    '-i',
    src,
    '-map',
    '0:v:0',
    '-map',
    '0:a:0?',
    '-c:v',
    'copy',
    ...aac ? ['-c:a', 'aac', '-b:a', '192k'] : ['-c:a', 'copy'],
    '-movflags',
    '+faststart',
    '-f',
    'mp4',
    out,
  ];

  static List<String> audioArgs(String src, String out, {bool aac = false}) => [
    '-y',
    '-i',
    src,
    '-vn',
    '-sn',
    '-dn',
    '-map',
    '0:a:0',
    ...aac ? ['-c:a', 'aac', '-b:a', '192k'] : ['-c:a', 'copy'],
    '-movflags',
    '+faststart',
    '-f',
    'ipod',
    out,
  ];

  static final _busy = <String, Future<String>>{};

  /// 能放的音频：本来就能放的原样返回。[force]：看着能放、实际放不了，也重新装一遍
  static Future<String> audio(String path, {bool force = false}) async {
    if (!force && audioExtOk(path)) return path;
    return _once(path, 'm4a', audioArgs);
  }

  /// 能放的视频。放不了又换不了的抛 [ApiError]，话可以直接给人看
  static Future<String> video(String path, {bool force = false}) async {
    var p = path;
    if (force || !videoExtOk(path)) p = await _once(path, 'mp4', videoArgs);
    await fixHevcTag(p);
    final tag = (await mp4VideoTag(p))?.tag ?? '';
    if (tag.startsWith('vp0')) throw ApiError(-1, _cannot('VP9'));
    if (tag == 'av01' && (await Native.codecs())['av1'] != true) {
      throw ApiError(-1, _cannot('AV1'));
    }
    return p;
  }

  static String _cannot(String what) =>
      '这个视频是 $what 编码，这台 iPhone 放不了。\n可以分享给 VLC 放，或者在下载设置里把编码改成 H.264，再下一次';

  static Future<Directory> _dir() async => Directory(
    '${(await getTemporaryDirectory()).path}/playable',
  ).create(recursive: true);

  static Future<String> _once(
    String src,
    String ext,
    List<String> Function(String, String, {bool aac}) args,
  ) async {
    final st = await File(src).stat();
    final key = sha1
        .convert(
          utf8.encode('$src|${st.size}|${st.modified.millisecondsSinceEpoch}'),
        )
        .toString()
        .substring(0, 24);
    final out = '${(await _dir()).path}/$key.$ext';
    return _busy[out] ??= _make(
      src,
      out,
      args,
    ).whenComplete(() {
      _busy.remove(out);
    });
  }

  static Future<String> _make(
    String src,
    String out,
    List<String> Function(String, String, {bool aac}) args,
  ) async {
    final f = File(out);
    if (await f.exists() && await f.length() > 0) return out;
    await _trim();
    // webm 里的声音 iPhone 都不认，直接转；别的先原样搬，搬不了再转
    final first = const {'webm', 'ogg', 'opus'}.contains(extOf(src));
    for (final aac in first ? const [true] : const [false, true]) {
      if (await run(args(src, '$out.part', aac: aac), '$out.part')) {
        // 原样搬成功了也可能没声：MKV 里的 Opus 能装进 mp4，系统却不一定放得出来
        if (!aac && out.endsWith('.mp4') && await hasOpusMp4('$out.part')) continue;
        await File('$out.part').rename(out);
        return out;
      }
    }
    throw ApiError(-1, '这个文件 iPhone 放不了，换格式也没成功。可以分享给 VLC 试试');
  }

  /// 跑一次 FFmpeg，成品不是空的才算成
  static Future<bool> run(List<String> args, String out) async {
    try {
      final t = await Ff.start(args);
      final r = await t.done;
      final f = File(out);
      if (r.ok && await f.exists() && await f.length() > 0) return true;
      if (await f.exists()) await f.delete();
      DlGuard.warn('换成 iPhone 能放的格式', r.tail);
    } catch (e) {
      DlGuard.warn('换成 iPhone 能放的格式', e);
    }
    return false;
  }

  /// 在线的音轨怎么都放不了时：整个下到临时目录，重新装成普通 m4a。下不了返回 null
  static Future<String?> fetchAudio(
    String name,
    List<String> urls,
    Map<String, String> headers,
  ) async {
    final d = await _dir();
    final out = File('${d.path}/$name.m4a');
    if (await out.exists() && await out.length() > 0) return out.path;
    await _trim();
    final raw = '${d.path}/$name.raw';
    final dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 12),
        receiveTimeout: const Duration(seconds: 30),
      ),
    );
    try {
      for (final u in urls) {
        try {
          await dio.download(u, raw, options: Options(headers: headers));
          if (await run(audioArgs(raw, '${out.path}.part'), '${out.path}.part')) {
            await File('${out.path}.part').rename(out.path);
            return out.path;
          }
        } catch (e) {
          DlGuard.warn('整首下载再放', e);
        }
      }
    } finally {
      dio.close(force: true);
      final f = File(raw);
      if (await f.exists()) await f.delete();
    }
    return null;
  }

  static Future<void> _trim() async {
    try {
      final l = <(File, int, DateTime)>[];
      var total = 0;
      await for (final e in (await _dir()).list()) {
        if (e is! File) continue;
        final s = await e.stat();
        total += s.size;
        l.add((e, s.size, s.modified));
      }
      l.sort((a, b) => a.$3.compareTo(b.$3));
      for (final (f, size, _) in l) {
        if (total <= _maxBytes) break;
        await f.delete();
        total -= size;
      }
    } catch (e) {
      DlGuard.warn('清理换好格式的文件', e);
    }
  }
}
