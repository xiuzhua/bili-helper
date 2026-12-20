import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:bili_helper/api.dart';
import 'package:bili_helper/batch.dart';
import 'package:bili_helper/clip.dart';

/// 手写一个 sidx 盒子（version 0）
Uint8List sidxV0(int timescale, int ept, int firstOff, List<(int, int)> refs) {
  final size = 32 + 12 * refs.length;
  final b = ByteData(size);
  var p = 0;
  b.setUint32(p, size);
  p += 4;
  for (final c in 'sidx'.codeUnits) {
    b.setUint8(p++, c);
  }
  p += 4; // version 0 + flags
  b.setUint32(p, 1); // reference_ID
  p += 4;
  b.setUint32(p, timescale);
  p += 4;
  b.setUint32(p, ept);
  b.setUint32(p + 4, firstOff);
  p += 8;
  p += 2;
  b.setUint16(p, refs.length);
  p += 2;
  for (final (sz, dur) in refs) {
    b.setUint32(p, sz);
    b.setUint32(p + 4, dur);
    b.setUint32(p + 8, 0x90000000); // starts_with_SAP
    p += 12;
  }
  return b.buffer.asUint8List();
}

void main() {
  test('SegBase 认两种写法', () {
    final a = SegBase.of({
      'segment_base': {'initialization': '0-777', 'index_range': '778-997'},
    })!;
    expect((a.initEnd, a.indexStart, a.indexEnd), (777, 778, 997));
    final b = SegBase.of({
      'SegmentBase': {'Initialization': '0-99', 'indexRange': '100-219'},
    })!;
    expect(b.indexEnd, 219);
    expect(SegBase.of({'segment_base': {'initialization': '0-99'}}), isNull);
    expect(SegBase.of({'segment_base': {'initialization': '0-99', 'index_range': '50-60'}}), isNull);
    expect(SegBase.of(null), isNull);
  });

  test('parseSidx 算出每片的字节和时间', () {
    final box = sidxV0(1000, 0, 0, [(500, 2000), (600, 2000), (700, 1500)]);
    final refs = parseSidx(box, 1000);
    expect(refs.length, 3);
    expect(refs[0].offset, 1000 + box.length);
    expect(refs[1].offset, 1000 + box.length + 500);
    expect(refs[2].start, 4.0);
    expect(refs[2].end, 5.5);
    expect(() => parseSidx(Uint8List(40), 0), throwsFormatException);
  });

  test('clipRange 从前一个分片开头起，到盖住结尾的分片为止', () {
    final refs = [
      for (var i = 0; i < 10; i++) SidxRef(100 + i * 50, 50, i * 2.0, 2),
    ];
    final r = clipRange(refs, 5, 9)!;
    expect(r.$1, 100 + 2 * 50); // 4 秒那片
    expect(r.$2, 100 + 5 * 50 - 1); // 8～10 秒那片的最后一个字节
    expect(r.$3, 4.0);
    expect(clipRange(refs, 9, 5), isNull);
    final all = clipRange(refs, 0, 99)!;
    expect((all.$1, all.$2), (100, 100 + 10 * 50 - 1));
  });

  test('时间格式', () {
    expect(parseClock('12:30'), 750);
    expect(parseClock('1:02:03'), 3723);
    expect(parseClock('45'), 45);
    expect(parseClock('a:b'), isNull);
    expect(parseClock('1:2:3:4'), isNull);
    expect(clockOf(750), '12:30');
    expect(clockOf(3723), '1:02:03');
    expect(clipTag(750, 900), ' [12m30s-15m00s]');
    expect(clipTag(3723, 3800), ' [1h02m03s-1h03m20s]');
  });

  test('clipArgs 按下下来的那几片的开头算 -ss', () {
    final a = clipArgs(video: 'v', audio: 'a', vStart: 4, aStart: 6, from: 5, to: 9, out: 'o.mp4');
    expect(a.sublist(0, 7), ['-y', '-ss', '1.000', '-to', '5.000', '-i', 'v']);
    expect(a.sublist(7, 12), ['-ss', '0.000', '-to', '3.000', '-i']);
    expect(a, containsAllInOrder(['-c', 'copy', 'o.mp4']));
    final noA = clipArgs(video: 'v', vStart: 0, from: 1, to: 2, out: 'o');
    expect(noA.contains('1:a:0'), isFalse);
  });

  test('AI 挑的片段：认格式、扔掉坏的、按时间排', () {
    final l = parseClipIdeas(
      '[05:10-07:00] 例题二｜完整讲了一道题\n'
      '1. [00:30～02:00] 动量定理｜定义和公式\n'
      '[03:00-02:00] 倒过来的\n'
      '随便说一句\n'
      '[09:00-12:00] 超出的部分截到结尾｜\n'
      '[20:00-21:00] 整个超出',
      duration: 600,
    );
    expect(l.map((c) => c.title), ['动量定理', '例题二', '超出的部分截到结尾']);
    expect(l.first.from, 30);
    expect(l.first.why, '定义和公式');
    expect(l.last.to, 600);
  });

  test('片段任务：文件名带时间，和整个视频的任务分开，能存能恢复', () {
    final v = VideoItem(aid: 1, bvid: 'BV1', title: 't', upName: '', upMid: 0, pubTs: 0);
    final whole = Job(v, JobKind.video);
    final c = Job(v, JobKind.video, clipFrom: 750, clipTo: 900);
    expect(c.isClip, isTrue);
    expect(whole.isClip, isFalse);
    expect(c.nameTag, ' [12m30s-15m00s]');
    expect(c.key == whole.key, isFalse);
    expect(c.partPrefix == whole.partPrefix, isFalse);
    expect(whole.key, 'video|1|');
    final m = c.toJson();
    expect((m['cf'], m['ct']), (750.0, 900.0));
    expect(whole.toJson().containsKey('cf'), isFalse);
    final q = Job(v, JobKind.video, qn: 64, tagName: true, clipFrom: 0, clipTo: 30);
    expect(q.nameTag, ' [720P] [0m00s-0m30s]');
    expect(Job(v, JobKind.mp3, clipFrom: 1, clipTo: 2).isClip, isFalse);
  });

  test('clipProblem', () {
    expect(clipProblem(size: 0, want: 10), isNotNull);
    expect(clipProblem(size: 9, outSec: 3, want: 10), isNotNull);
    expect(clipProblem(size: 9, outSec: 11, want: 10), isNull);
    expect(clipProblem(size: 9, outSec: 1, want: 3), isNull);
  });

  // 真的剪一次：用 FFmpeg 做一个和 B站 一样「初始化段 + 一个 sidx + 分片」的文件，
  // 只取要的那几片拼起来，再按 clipArgs 剪。没装 FFmpeg 就跳过
  final hasFf = () {
    try {
      return Process.runSync('ffmpeg', ['-version']).exitCode == 0 &&
          Process.runSync('ffprobe', ['-version']).exitCode == 0;
    } catch (_) {
      return false;
    }
  }();

  test('只下几片也能剪出要的那段', () async {
    final dir = await Directory.systemTemp.createTemp('clip');
    try {
      const mov = '+frag_keyframe+empty_moov+default_base_moof+global_sidx';
      final gen = await Process.run('ffmpeg', [
        '-loglevel', 'error', '-y',
        '-f', 'lavfi', '-i', 'testsrc=size=160x120:rate=25:duration=30',
        '-f', 'lavfi', '-i', 'sine=frequency=440:duration=30',
        '-map', '0:v', '-c:v', 'libx264', '-g', '50', '-keyint_min', '50', '-sc_threshold', '0',
        '-movflags', mov, '${dir.path}/v.mp4',
        '-map', '1:a', '-c:a', 'aac', '-frag_duration', '2000000',
        '-movflags', mov, '${dir.path}/a.m4a',
      ]);
      expect(gen.exitCode, 0, reason: '${gen.stderr}');

      Future<(String, double, int)> cut(String name) async {
        final bytes = await File('${dir.path}/$name').readAsBytes();
        final d = ByteData.sublistView(bytes);
        var p = 0, sidxAt = -1, sidxSize = 0;
        while (p + 8 <= bytes.length) {
          final sz = d.getUint32(p);
          if (String.fromCharCodes(bytes.sublist(p + 4, p + 8)) == 'sidx') {
            sidxAt = p;
            sidxSize = sz;
            break;
          }
          p += sz;
        }
        expect(sidxAt, greaterThan(0));
        final seg = SegBase.of({
          'segment_base': {
            'initialization': '0-${sidxAt - 1}',
            'index_range': '$sidxAt-${sidxAt + sidxSize - 1}',
          },
        })!;
        final refs = parseSidx(
          Uint8List.sublistView(bytes, seg.indexStart, seg.indexEnd + 1),
          seg.indexStart,
        );
        final (a, b, start) = clipRange(refs, 12.5, 20)!;
        final out = File('${dir.path}/part_$name');
        await out.writeAsBytes([
          ...bytes.sublist(0, seg.initEnd + 1),
          ...bytes.sublist(a, b + 1),
        ]);
        return (out.path, start, b - a + 1);
      }

      final (v, vs, vBytes) = await cut('v.mp4');
      final (au, aStart, _) = await cut('a.m4a');
      expect(vBytes, lessThan(await File('${dir.path}/v.mp4').length() / 2));
      final out = '${dir.path}/clip.mp4';
      final r = await Process.run('ffmpeg', [
        '-loglevel', 'error',
        ...clipArgs(video: v, audio: au, vStart: vs, aStart: aStart, from: 12.5, to: 20, out: out),
      ]);
      expect(r.exitCode, 0, reason: '${r.stderr}');
      final pr = await Process.run('ffprobe', [
        '-v', 'error', '-show_entries', 'format=duration', '-of', 'csv=p=0', out,
      ]);
      final sec = double.parse('${pr.stdout}'.trim());
      // 开头对齐到 12 秒的关键帧，所以是 7.5～8.5 秒左右
      expect(sec, inInclusiveRange(7.0, 9.0));
      final streams = await Process.run('ffprobe', [
        '-v', 'error', '-show_entries', 'stream=codec_type', '-of', 'csv=p=0', out,
      ]);
      expect('${streams.stdout}', contains('video'));
      expect('${streams.stdout}', contains('audio'));
      expect(clipProblem(size: await File(out).length(), outSec: sec, want: 7.5), isNull);
    } finally {
      await dir.delete(recursive: true);
    }
  }, skip: hasFf ? false : '没装 FFmpeg');
}
