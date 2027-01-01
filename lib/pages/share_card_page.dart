import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:path_provider/path_provider.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../api.dart';
import '../batch.dart';
import '../media.dart';
import '../native.dart';
import '../plat.dart';
import '../ui.dart';
import '../widgets.dart';
import '../adapt.dart';

/// 视频的网页地址（分享卡片的二维码 / 文字用）
String videoLink(VideoItem v) => v.isEpisode
    ? v.webUrl
    : v.bvid.isNotEmpty
    ? 'https://b23.tv/${v.bvid}'
    : 'https://www.bilibili.com/video/av${v.aid}';

/// v1.2.0：分享卡片 —— 把视频做成一张带封面、标题、UP 和二维码的图片，发给好友或存相册
class ShareCardPage extends StatefulWidget {
  final VideoItem video;
  const ShareCardPage({super.key, required this.video});
  @override
  State<ShareCardPage> createState() => _ShareCardPageState();
}

class _ShareCardPageState extends State<ShareCardPage> {
  final _key = GlobalKey();
  bool _ready = false;
  bool _busy = false;
  bool _dark = false;
  bool _qr = true;

  VideoItem get v => widget.video;
  String get _cover => httpsUrl(BiliApi.rawImg(v.cover));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_ready || v.cover.isEmpty) {
      _ready = true;
      return;
    }
    // 封面先下好，不然截图时可能还是空白
    precacheImage(NetworkImage(_cover), context).whenComplete(() {
      if (mounted) setState(() => _ready = true);
    });
  }

  Future<File?> _render() async {
    final b = _key.currentContext?.findRenderObject() as RenderRepaintBoundary?;
    if (b == null) return null;
    final img = await b.toImage(pixelRatio: 3);
    final data = await img.toByteData(format: ui.ImageByteFormat.png);
    img.dispose();
    if (data == null) return null;
    final dir = await getTemporaryDirectory();
    final f = File(
      '${dir.path}/share_card_${v.bvid.isEmpty ? v.aid : v.bvid.replaceAll(':', '_')}.png',
    );
    await f.writeAsBytes(data.buffer.asUint8List());
    return f;
  }

  Future<void> _go(bool save) async {
    setState(() => _busy = true);
    try {
      final f = await _render();
      if (f == null) throw Exception('没画出来');
      if (save && Plat.ios) {
        final e = await Native.saveToPhotos(f.path);
        if (mounted) toast(context, e ?? '存到相册了');
      } else if (save) {
        final dir = '${await Batch.destDir(JobKind.cover)}/分享卡片';
        await Directory(dir).create(recursive: true);
        final out = File('$dir/${Batch.safeName(v.title, maxLen: 40)}.png');
        await f.copy(out.path);
        await Native.scan([out.path]);
        if (mounted) toast(context, '已存到相册（${prettyPath(out.parent.path)}）');
      } else {
        final err = await Native.share([f.path]);
        if (err != null && mounted) toast(context, err);
      }
    } catch (e) {
      if (mounted) toast(context, '没弄成：$e');
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: HueBar((z) => z.music, title: const Text('分享卡片')),
      body: ListView(
        padding: padWide(context, const EdgeInsets.fromLTRB(20, 8, 20, 24)),
        children: [
          Center(
            child: RepaintBoundary(
              key: _key,
              child: ShareCard(video: v, cover: _cover, dark: _dark, qr: _qr),
            ),
          ),
          const SizedBox(height: 12),
          SwitchListTile(
            title: const Text('深色卡片'),
            value: _dark,
            onChanged: (x) => setState(() => _dark = x),
          ),
          SwitchListTile(
            title: const Text('带二维码'),
            subtitle: const Text('扫一下就能打开这个视频'),
            value: _qr,
            onChanged: (x) => setState(() => _qr = x),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  icon: const Icon(Icons.share_outlined),
                  label: const Text('分享图片'),
                  onPressed: !_ready || _busy ? null : () => _go(false),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.save_alt_rounded),
                  label: const Text('存到相册'),
                  onPressed: !_ready || _busy ? null : () => _go(true),
                ),
              ),
            ],
          ),
          if (!_ready)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(
                '封面加载中…',
                textAlign: TextAlign.center,
                style: TextStyle(color: cs.onSurfaceVariant),
              ),
            ),
        ],
      ),
    );
  }
}

/// 卡片本身（也给测试用）
class ShareCard extends StatelessWidget {
  final VideoItem video;
  final String cover;
  final bool dark;
  final bool qr;
  const ShareCard({
    super.key,
    required this.video,
    this.cover = '',
    this.dark = false,
    this.qr = true,
  });

  @override
  Widget build(BuildContext context) {
    final bg = dark ? const Color(0xFF1F1E1B) : const Color(0xFFFAF8F3);
    final fg = dark ? const Color(0xFFF2EFE8) : const Color(0xFF2B2A27);
    final sub = dark ? const Color(0xFFB5B0A6) : const Color(0xFF6E6A62);
    final meta = [
      if (video.upName.isNotEmpty) 'UP ${video.upName}',
      if (video.duration.isNotEmpty) video.duration,
      if (video.play.isNotEmpty) '${video.play} 播放',
    ].join(' · ');
    return Container(
      width: 320,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(18),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          AspectRatio(
            aspectRatio: 16 / 10,
            child: cover.isEmpty
                ? Container(color: sub.withValues(alpha: 0.2))
                : Image.network(
                    cover,
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) =>
                        Container(color: sub.withValues(alpha: 0.2)),
                  ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 14, 18, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  video.title,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: Ty.title(context, 18, color: fg, height: 1.35),
                ),
                if (meta.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(meta, style: TextStyle(fontSize: 12, color: sub)),
                ],
                const SizedBox(height: 12),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: Text(
                        '${videoLink(video)}\n来自 喵载',
                        style: TextStyle(fontSize: 11, color: sub, height: 1.5),
                      ),
                    ),
                    if (qr)
                      Container(
                        padding: const EdgeInsets.all(4),
                        color: Colors.white,
                        child: QrImageView(
                          data: videoLink(video),
                          size: 72,
                          padding: EdgeInsets.zero,
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
