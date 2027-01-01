// 摄像头：手机用 Flutter 官方的 camera，电脑版由 camera_desktop 接上，用法一样。
// 三边给的画面不一样：安卓是横着的 YUV，要自己转正；电脑、iPhone 是正的 BGRA。
// iPhone 那边是插件让系统把每一帧转好了才给（看过 camera_avfoundation 的源码，没上真机试过），
// 前摄的画面还左右翻过，预览和给出来的一样翻
// 只拿画面流，不拍照、不录像、不开麦克风，画面看完就扔，哪里都不存
import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../plat.dart';
import 'hand_frame.dart';

/// 一个能选的摄像头
class CamChoice {
  final String id, name;
  final bool front;
  const CamChoice(this.id, this.name, {this.front = true});
}

/// 测试里换成假的
abstract class HandCam {
  Future<List<CamChoice>> list();

  /// 打开。[id] 空 = 自己挑（手机用前摄）。画面来了就调 [onFrame]，[onLost] 摄像头断了
  Future<void> open(
    String id,
    void Function(HandFrame f) onFrame,
    void Function(String why) onLost,
  );
  Future<void> close();

  /// 试手势那页看的画面；没开着是 null
  Widget? preview();

  /// 预览的宽高比
  double get aspect;

  /// 预览是左右翻过来的，但给出去的画面没翻
  bool get flipped;
}

class RealCam implements HandCam {
  CameraController? _c;
  List<CameraDescription>? _all;

  Future<List<CameraDescription>> _cams() async =>
      _all ??= await availableCameras();

  @override
  Future<List<CamChoice>> list() async {
    final l = await _cams();
    final n = <CameraLensDirection, int>{};
    return [
      for (final c in l)
        CamChoice(
          c.name,
          _name(c, n.update(c.lensDirection, (v) => v + 1, ifAbsent: () => 1)),
          front: c.lensDirection == CameraLensDirection.front,
        ),
    ];
  }

  static String _name(CameraDescription c, int k) {
    // 电脑上名字后面带着一串设备编号，去掉
    if (Plat.desktop) {
      return c.name.replaceFirst(RegExp(r'\s*[(<].*$'), '').trim();
    }
    final s = c.lensDirection == CameraLensDirection.front
        ? '前摄像头'
        : c.lensDirection == CameraLensDirection.back
        ? '后摄像头'
        : '外接摄像头';
    return k > 1 ? '$s $k' : s;
  }

  @override
  Future<void> open(
    String id,
    void Function(HandFrame f) onFrame,
    void Function(String why) onLost,
  ) async {
    await close();
    final all = await _cams();
    if (all.isEmpty) {
      _all = null; // 插上摄像头以后再试能认到
      throw CameraException('none', '没找到摄像头');
    }
    final d = all.firstWhere(
      (c) => c.name == id,
      orElse: () => all.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.front,
        orElse: () => all.first,
      ),
    );
    final c = _c = CameraController(
      d,
      // 720p：再小，两三米外的手就只剩几个点了
      ResolutionPreset.high,
      enableAudio: false,
      // 一秒 15 张够用，比 30 张省电，暗的时候画面也亮一点
      fps: 15,
      imageFormatGroup: Platform.isAndroid ? ImageFormatGroup.yuv420 : null,
    );
    try {
      await c.initialize();
      if (!identical(_c, c)) return; // 开到一半又关了
      c.addListener(() {
        final v = c.value;
        if (v.hasError && identical(_c, c)) {
          onLost(v.errorDescription ?? '摄像头断开了');
        }
      });
      await c.startImageStream((i) {
        if (!identical(_c, c)) return;
        final f = frameOf(i, d, c.value.deviceOrientation);
        if (f != null) onFrame(f);
      });
    } catch (_) {
      if (identical(_c, c)) _c = null;
      try {
        await c.dispose();
      } catch (_) {}
      rethrow;
    }
  }

  static HandFrame? frameOf(
    CameraImage i,
    CameraDescription d,
    DeviceOrientation o,
  ) {
    final turn = turnOf(
      phone: Platform.isAndroid,
      front: d.lensDirection == CameraLensDirection.front,
      sensor: d.sensorOrientation,
      hold: o,
    );
    final p = i.planes;
    if (p.isEmpty) return null;
    if (p.length >= 3) {
      return HandFrame(
        rawW: i.width,
        rawH: i.height,
        pix: FramePix.yuv,
        a: p[0].bytes,
        rowA: p[0].bytesPerRow,
        u: p[1].bytes,
        v: p[2].bytes,
        rowUv: p[1].bytesPerRow,
        step: p[1].bytesPerPixel ?? 1,
        turn: turn,
      );
    }
    if (p.length == 2) {
      final uv = p[1].bytes;
      return HandFrame(
        rawW: i.width,
        rawH: i.height,
        pix: FramePix.yuv,
        a: p[0].bytes,
        rowA: p[0].bytesPerRow,
        u: uv,
        v: Uint8List.sublistView(uv, 1),
        rowUv: p[1].bytesPerRow,
        step: 2,
        turn: turn,
      );
    }
    return HandFrame(
      rawW: i.width,
      rawH: i.height,
      pix: FramePix.bgra,
      a: p[0].bytes,
      rowA: p[0].bytesPerRow,
      turn: turn,
    );
  }

  /// 画面要顺时针转几个 90° 才正。电脑、iPhone 给的本来就是正的，[phone] 是 false。
  /// [sensor] 传感器装歪了多少度，[hold] 手机现在怎么拿着
  static int turnOf({
    required bool phone,
    required bool front,
    required int sensor,
    required DeviceOrientation hold,
  }) {
    if (!phone) return 0;
    final h = switch (hold) {
      DeviceOrientation.portraitUp => 0,
      DeviceOrientation.landscapeLeft => 90,
      DeviceOrientation.portraitDown => 180,
      DeviceOrientation.landscapeRight => 270,
    };
    final t = front ? sensor + h : sensor - h;
    return ((t % 360 + 360) % 360) ~/ 90;
  }

  @override
  Future<void> close() async {
    final c = _c;
    _c = null;
    if (c == null) return;
    try {
      if (c.value.isStreamingImages) await c.stopImageStream();
    } catch (_) {}
    try {
      await c.dispose();
    } catch (_) {}
  }

  @override
  Widget? preview() {
    final c = _c;
    if (c == null || !c.value.isInitialized) return null;
    // CameraPreview 默认当成竖着拿的手机，电脑上会压扁
    return Plat.desktop
        ? AspectRatio(aspectRatio: aspect, child: c.buildPreview())
        : CameraPreview(c);
  }

  @override
  double get aspect {
    final c = _c;
    if (c == null || !c.value.isInitialized) return 3 / 4;
    final a = c.value.aspectRatio;
    if (Plat.desktop) return a;
    final o = c.value.deviceOrientation;
    final side =
        o == DeviceOrientation.landscapeLeft ||
        o == DeviceOrientation.landscapeRight;
    return side ? a : 1 / a;
  }

  @override
  bool get flipped =>
      !Plat.desktop &&
      !Plat.ios &&
      _c?.description.lensDirection == CameraLensDirection.front;
}
