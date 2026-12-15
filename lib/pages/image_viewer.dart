// v1.4：对话里的图片（AI 看视频时附的截图、你发的图）点开全屏看。
// 双指放大 / 双击放大，左右滑切换，右上角存到相册。
import 'dart:io';

import 'package:flutter/material.dart';

import '../batch.dart';
import '../native.dart';

Future<void> openImages(BuildContext context, List<String> paths, int start) =>
    Navigator.push(
      context,
      PageRouteBuilder(
        opaque: false,
        barrierColor: Colors.black,
        pageBuilder: (_, _, _) => ImageViewer(paths: paths, start: start),
        transitionsBuilder: (_, a, _, child) =>
            FadeTransition(opacity: a, child: child),
      ),
    );

class ImageViewer extends StatefulWidget {
  final List<String> paths;
  final int start;
  const ImageViewer({super.key, required this.paths, this.start = 0});

  @override
  State<ImageViewer> createState() => _ImageViewerState();
}

class _ImageViewerState extends State<ImageViewer> {
  late final PageController _pc = PageController(initialPage: widget.start);
  late int _i = widget.start;
  final _zoom = <int, TransformationController>{};
  bool _zoomed = false;

  TransformationController _tc(int i) =>
      _zoom[i] ??= TransformationController();

  @override
  void dispose() {
    _pc.dispose();
    for (final c in _zoom.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _toggleZoom(int i, TapDownDetails? d) {
    final c = _tc(i);
    if (c.value.getMaxScaleOnAxis() > 1.01) {
      c.value = Matrix4.identity();
    } else {
      final p = d?.localPosition ?? Offset.zero;
      c.value = Matrix4.identity()
        ..translateByDouble(-p.dx, -p.dy, 0, 1)
        ..scaleByDouble(2.5, 2.5, 1, 1);
    }
    setState(() => _zoomed = c.value.getMaxScaleOnAxis() > 1.01);
  }

  Future<void> _save() async {
    final msg = ScaffoldMessenger.of(context);
    try {
      final dir = await Batch.destDir(JobKind.cover);
      await Directory(dir).create(recursive: true);
      final to = '$dir/AI截图_${DateTime.now().millisecondsSinceEpoch}.jpg';
      await File(widget.paths[_i]).copy(to);
      await Native.scan([to]);
      msg.showSnackBar(SnackBar(content: Text('存好了：$to')));
    } catch (e) {
      msg.showSnackBar(SnackBar(content: Text('没存上：$e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final n = widget.paths.length;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: Colors.white,
        title: n > 1 ? Text('${_i + 1} / $n') : null,
        actions: [
          IconButton(
            key: const ValueKey('imgSave'),
            tooltip: '存到相册',
            icon: const Icon(Icons.download_rounded),
            onPressed: _save,
          ),
        ],
      ),
      extendBodyBehindAppBar: true,
      body: PageView.builder(
        controller: _pc,
        // 放大时不让左右滑，免得拖图片时翻页
        physics: _zoomed ? const NeverScrollableScrollPhysics() : null,
        itemCount: n,
        onPageChanged: (i) => setState(() {
          _i = i;
          _zoomed = false;
        }),
        itemBuilder: (_, i) {
          TapDownDetails? down;
          return GestureDetector(
            onDoubleTapDown: (d) => down = d,
            onDoubleTap: () => _toggleZoom(i, down),
            onTap: _zoomed ? null : () => Navigator.pop(context),
            child: InteractiveViewer(
              transformationController: _tc(i),
              minScale: 1,
              maxScale: 6,
              onInteractionEnd: (_) => setState(
                () => _zoomed = _tc(i).value.getMaxScaleOnAxis() > 1.01,
              ),
              child: Center(
                child: Image.file(
                  File(widget.paths[i]),
                  fit: BoxFit.contain,
                  errorBuilder: (_, _, _) => const Icon(
                    Icons.broken_image_outlined,
                    color: Colors.white54,
                    size: 64,
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
