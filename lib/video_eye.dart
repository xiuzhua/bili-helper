// v1.3：让 AI「看」视频。不下载视频：用 B站 进度条预览图（videoshot 拼图）按时间均匀抽几帧，
// 裁出来拼成带时间点的截图，连同字幕一起发给能看图的模型。
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';

import 'api.dart';

class VideoShot {
  final List<String> images; // 拼图地址
  final int cols, rows, w, h; // 每张拼图几列几行、每格多大
  final List<int> times; // 每一格对应的秒数
  const VideoShot({
    required this.images,
    required this.cols,
    required this.rows,
    required this.w,
    required this.h,
    required this.times,
  });

  int get perSheet => cols * rows;
  bool get ok => images.isNotEmpty && cols > 0 && rows > 0 && w > 0 && h > 0;

  factory VideoShot.parse(Map d) {
    String fix(String u) =>
        u.startsWith('//') ? 'https:$u' : u.replaceFirst('http://', 'https://');
    return VideoShot(
      images: [for (final e in (d['image'] as List?) ?? const []) fix('$e')],
      cols: toInt(d['img_x_len']),
      rows: toInt(d['img_y_len']),
      w: toInt(d['img_x_size']),
      h: toInt(d['img_y_size']),
      times: [for (final e in (d['index'] as List?) ?? const []) toInt(e)],
    );
  }
}

/// 从 [total] 格里均匀挑 [n] 格（去头去尾一点，片头黑屏少）
List<int> pickFrames(int total, int n) {
  if (total <= 0 || n <= 0) return const [];
  if (n >= total) return [for (var i = 0; i < total; i++) i];
  return [
    for (var k = 0; k < n; k++)
      ((k + 0.5) * total / n).floor().clamp(0, total - 1),
  ];
}

/// 拼图里第 [i] 格的位置：(第几张拼图, x, y)
(int sheet, int x, int y) cellOf(VideoShot s, int i) {
  final sheet = i ~/ s.perSheet;
  final k = i % s.perSheet;
  return (sheet, (k % s.cols) * s.w, (k ~/ s.cols) * s.h);
}

String mmss(int sec) {
  final h = sec ~/ 3600, m = (sec % 3600) ~/ 60, s = sec % 60;
  String two(int x) => x.toString().padLeft(2, '0');
  return h > 0 ? '$h:${two(m)}:${two(s)}' : '${two(m)}:${two(s)}';
}

/// 把挑中的几格裁出来，每 4 格拼成一张 2×2 的图并标上时间（省请求里的图片张数）
List<Uint8List> _compose(
  (
    List<Uint8List> sheets,
    List<(int sheet, int x, int y, int sec)> cells,
    int w,
    int h,
  )
  a,
) {
  final (sheets, cells, w, h) = a;
  final decoded = <int, img.Image?>{};
  img.Image? sheetOf(int i) => decoded.putIfAbsent(
    i,
    () => i < sheets.length ? img.decodeImage(sheets[i]) : null,
  );
  final out = <Uint8List>[];
  for (var g = 0; g < cells.length; g += 4) {
    final part = cells.skip(g).take(4).toList();
    final canvas = img.Image(
      width: w * 2,
      height: h * ((part.length + 1) ~/ 2),
    );
    img.fill(canvas, color: img.ColorRgb8(0, 0, 0));
    for (var k = 0; k < part.length; k++) {
      final (si, x, y, sec) = part[k];
      final sh = sheetOf(si);
      if (sh == null) continue;
      final cell = img.copyCrop(sh, x: x, y: y, width: w, height: h);
      final dx = (k % 2) * w, dy = (k ~/ 2) * h;
      img.compositeImage(canvas, cell, dstX: dx, dstY: dy);
      img.fillRect(
        canvas,
        x1: dx,
        y1: dy,
        x2: dx + 44,
        y2: dy + 13,
        color: img.ColorRgb8(0, 0, 0),
      );
      img.drawString(
        canvas,
        mmss(sec),
        font: img.arial14,
        x: dx + 2,
        y: dy,
        color: img.ColorRgb8(255, 255, 255),
      );
    }
    out.add(Uint8List.fromList(img.encodeJpg(canvas, quality: 85)));
  }
  return out;
}

class VideoEye {
  VideoEye._();

  /// 抽 [n] 帧，存成本机图片；返回 (图片路径, 时间点)
  static Future<(List<String>, List<int>)> frames(
    String bvid,
    int cid,
    int n,
  ) async {
    final api = BiliApi.I;
    final d = await api.videoShotRaw(bvid, cid);
    final s = VideoShot.parse(d);
    if (!s.ok) throw ApiError(-1, '这个视频没有预览截图');
    final total = s.times.isNotEmpty
        ? s.times.length
        : s.perSheet * s.images.length;
    final idx = pickFrames(total, n);
    final need = {for (final i in idx) cellOf(s, i).$1};
    final last = need.isEmpty ? -1 : need.reduce((a, b) => a > b ? a : b);
    final sheets = <Uint8List>[];
    for (var i = 0; i <= last && i < s.images.length; i++) {
      if (!need.contains(i)) {
        sheets.add(Uint8List(0)); // 用不到的拼图不下载，占个位
        continue;
      }
      final r = await api.dio.get<List<int>>(
        s.images[i],
        options: Options(
          responseType: ResponseType.bytes,
          headers: {'Referer': 'https://www.bilibili.com/'},
        ),
      );
      sheets.add(Uint8List.fromList(r.data ?? const []));
    }
    final cells = [
      for (final i in idx)
        (
          cellOf(s, i).$1,
          cellOf(s, i).$2,
          cellOf(s, i).$3,
          i < s.times.length ? s.times[i] : 0,
        ),
    ];
    final pics = await compute(_compose, (sheets, cells, s.w, s.h));
    final dir = Directory(
      '${(await getApplicationSupportDirectory()).path}/ai_img',
    );
    await dir.create(recursive: true);
    final paths = <String>[];
    for (var k = 0; k < pics.length; k++) {
      final p =
          '${dir.path}/${bvid}_${DateTime.now().microsecondsSinceEpoch}_$k.jpg';
      await File(p).writeAsBytes(pics[k]);
      paths.add(p);
    }
    return (paths, [for (final c in cells) c.$4]);
  }
}
