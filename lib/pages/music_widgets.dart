// 听歌区的零件：拼图封面、接着听的大卡、快捷三格、歌单卡、页头底色
import 'dart:async';

import 'package:flutter/material.dart';

import '../adapt.dart';
import '../cover_tone.dart';
import '../local_songs.dart';
import '../media.dart';
import '../music.dart';
import '../ui.dart';
import 'music_page.dart' show songCover;
import 'now_widgets.dart';

/// 现在就有的封面。扫进来的本地歌，封面在歌文件里头，取出来过的才有
String artOf(Song s) {
  if (s.cover.isNotEmpty || !s.local) return s.cover;
  final c = LocalSongs.I.coverNow(s);
  return c.isNotEmpty ? c : LocalSongs.I.info(s.path)?.cover ?? '';
}

/// 一首歌的封面：本地歌没有现成的，就去歌文件里取一次
class SongArt extends StatefulWidget {
  final Song song;
  final double width, height, radius;
  const SongArt(
    this.song, {
    super.key,
    required this.width,
    required this.height,
    required this.radius,
  });
  @override
  State<SongArt> createState() => _SongArtState();
}

class _SongArtState extends State<SongArt> {
  late String _c = artOf(widget.song);
  Timer? _t;

  @override
  void initState() {
    super.initState();
    _find();
  }

  @override
  void didUpdateWidget(SongArt old) {
    super.didUpdateWidget(old);
    if (old.song.id == widget.song.id && old.song.cover == widget.song.cover) {
      return;
    }
    _c = artOf(widget.song);
    _find();
  }

  void _find() {
    _t?.cancel();
    final s = widget.song;
    // 只有扫进来的才值得去文件里翻；快速划过去的那些不取，停下来看到的才取
    if (_c.isNotEmpty || !s.local || LocalSongs.I.info(s.path) == null) return;
    _t = Timer(const Duration(milliseconds: 200), () async {
      final c = await LocalSongs.I.coverOf(s);
      if (mounted && c.isNotEmpty && widget.song.id == s.id) {
        setState(() => _c = c);
      }
    });
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => songCover(
    _c,
    size: widget.width,
    height: widget.height,
    radius: widget.radius,
  );
}

/// 多选时行尾的勾。null = 只勾了里面的一部分
class PickMark extends StatelessWidget {
  final bool? on;
  const PickMark(this.on, {super.key});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Semantics(
      checked: on ?? false,
      mixed: on == null,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Icon(
          switch (on) {
            true => Icons.check_circle_rounded,
            false => Icons.circle_outlined,
            null => Icons.remove_circle_rounded,
          },
          color: on == false ? cs.outline : cs.primary,
        ),
      ),
    );
  }
}

/// 一串歌里不重样的封面，最多 [n] 张
List<String> coversOf(List<Song> songs, {int n = 4, int skip = 0}) {
  final seen = <String>{};
  final out = <String>[];
  final l = songs.length;
  for (var k = 0; k < l && k < 80 && out.length < n; k++) {
    final c = artOf(songs[(k + skip) % l]);
    if (c.isNotEmpty && seen.add(c)) out.add(c);
  }
  return out;
}

/// 歌单、合集的封面：自己挑过就用那张；不然用里面的歌拼。
/// 一张铺满，两三张一大带小，四张以上田字格
class MixCover extends StatelessWidget {
  final String own;
  final List<Song> songs;
  final double size;
  final double radius;

  /// 从第几首开始挑封面。几个合集歌差不多时，错开就不会长一个样
  final int skip;
  const MixCover({
    super.key,
    this.own = '',
    required this.songs,
    required this.size,
    this.radius = 18,
    this.skip = 0,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final c = own.isNotEmpty ? [own] : coversOf(songs, skip: skip);
    Widget pic(String u, double w, double h) =>
        songCover(u, size: w, height: h, radius: 0);
    const g = 2.0;
    final Widget body;
    if (c.isEmpty) {
      body = ColoredBox(
        color: cs.surfaceContainerHighest,
        child: Center(
          child: Icon(
            Icons.music_note_rounded,
            size: size * 0.36,
            color: cs.onSurfaceVariant,
          ),
        ),
      );
    } else if (c.length == 1) {
      body = pic(c[0], size, size);
    } else if (c.length < 4) {
      final big = (size - g) * 0.64, small = size - g - big;
      body = Row(
        children: [
          pic(c[0], big, size),
          const SizedBox(width: g),
          Column(
            children: [
              pic(c[1], small, c.length == 2 ? size : (size - g) / 2),
              if (c.length > 2) ...[
                const SizedBox(height: g),
                pic(c[2], small, (size - g) / 2),
              ],
            ],
          ),
        ],
      );
    } else {
      final h = (size - g) / 2;
      body = Column(
        children: [
          Row(
            children: [
              pic(c[0], h, h),
              const SizedBox(width: g),
              pic(c[1], h, h),
            ],
          ),
          const SizedBox(height: g),
          Row(
            children: [
              pic(c[2], h, h),
              const SizedBox(width: g),
              pic(c[3], h, h),
            ],
          ),
        ],
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: SizedBox.square(
        dimension: size,
        child: ColoredBox(
          color: Theme.of(context).scaffoldBackgroundColor,
          child: body,
        ),
      ),
    );
  }
}

/// 页头那片颜色：从封面来，往下化进页面底色里
class ToneWash extends StatelessWidget {
  final String cover;
  final double height;
  const ToneWash({super.key, required this.cover, required this.height});

  @override
  Widget build(BuildContext context) {
    final bg = Theme.of(context).scaffoldBackgroundColor;
    return SizedBox(
      height: height,
      width: double.infinity,
      child: ToneBuilder(
        cover: cover,
        fade: bg,
        builder: (context, tone, image, _) =>
            ToneBackdrop(image: image, color: bg),
      ),
    );
  }
}

/// 首页最上面的大卡：正在放 / 上次听到的那首，封面铺满
class ContinueCard extends StatelessWidget {
  final Song song;
  final String label;
  final bool now, playing;
  final VoidCallback onOpen, onPlay;
  const ContinueCard({
    super.key,
    required this.song,
    required this.label,
    required this.now,
    required this.playing,
    required this.onOpen,
    required this.onPlay,
  });

  @override
  Widget build(BuildContext context) {
    final h = tallFor(context, 196).clamp(196.0, 252.0);
    final z = context.mz;
    return ToneBuilder(
      cover: artOf(song),
      builder: (context, tone, _, _) {
        final deep = Tone.of(tone.accent, Brightness.dark);
        return Semantics(
          button: true,
          label: '$label：${song.title}',
          child: MzPress(
            scale: 0.985,
            child: Material(
              color: kNight,
              borderRadius: BorderRadius.circular(22),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: onOpen,
                child: SizedBox(
                  height: h,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      ExcludeSemantics(
                        child: NowCover(
                          cover: artOf(song),
                          tone: deep,
                          radius: 0,
                          decode: 520,
                        ),
                      ),
                      // 歌名写在夜色的斜板上，不用渐变压暗封面
                      Positioned(
                        left: 0,
                        bottom: 0,
                        right: 92,
                        child: Align(
                          alignment: Alignment.bottomLeft,
                          child: CustomPaint(
                            painter: const WedgePainter(kNight),
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(
                                18,
                                10,
                                34,
                                13,
                              ),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (now) ...[
                                        EqBars(
                                          playing: playing,
                                          color: z.fur,
                                          size: 13,
                                        ),
                                        const SizedBox(width: 6),
                                      ],
                                      Text(
                                        label,
                                        style: Ty.title(
                                          context,
                                          14,
                                          color: z.fur,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    song.title,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: Ty.title(
                                      context,
                                      21,
                                      color: Colors.white,
                                    ).copyWith(height: 1.18),
                                  ),
                                  if (song.artist.isNotEmpty)
                                    Text(
                                      song.artist,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 12.5,
                                        height: 1.5,
                                        color: Color(0xCCFFFFFF),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        right: 16,
                        bottom: 16,
                        child: PlayOrb(
                          playing: playing,
                          onTap: onPlay,
                          size: 54,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// 快捷三格里的一格
class QuickTile extends StatelessWidget {
  final IconData icon;
  final String title, sub;
  final Hue hue;
  final VoidCallback? onTap;
  const QuickTile({
    super.key,
    required this.icon,
    required this.title,
    required this.sub,
    required this.hue,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) => Opacity(
    opacity: onTap == null ? 0.45 : 1,
    child: MzBlock(
      hue: hue,
      radius: 18,
      reach: 0.36,
      count: 3,
      onTap: onTap,
      padding: const EdgeInsets.fromLTRB(13, 12, 8, 11),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 25, color: hue.on),
          const SizedBox(height: 16),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              title,
              maxLines: 1,
              style: Ty.title(context, 17.5, color: hue.on),
            ),
          ),
          const SizedBox(height: 1),
          Text(
            sub,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11.5,
              color: hue.on.withValues(alpha: 0.85),
            ),
          ),
        ],
      ),
    ),
  );
}

/// 最近听过的一首：B站 封面本来就是横的，照原样放
class RecentCard extends StatelessWidget {
  final Song song;
  final VoidCallback onTap, onMenu;
  const RecentCard({
    super.key,
    required this.song,
    required this.onTap,
    required this.onMenu,
  });
  static const w = 152.0, h = 95.0;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SizedBox(
      width: w,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        onSecondaryTap: onMenu,
        onLongPress: onMenu,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SongArt(song, width: w, height: h, radius: 16),
            const SizedBox(height: 8),
            Text(
              song.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 14, color: cs.onSurface),
            ),
            if (song.artist.isNotEmpty)
              Text(
                song.artist,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
              ),
          ],
        ),
      ),
    );
  }
}

/// 歌单、合集的一张卡：拼图封面 + 右下角播放 + 名字
class ShelfCard extends StatelessWidget {
  final String title, sub;
  final Widget Function(double size) cover;
  final double width;
  final VoidCallback onTap;
  final VoidCallback? onPlay, onMenu;
  const ShelfCard({
    super.key,
    required this.title,
    required this.sub,
    required this.cover,
    required this.width,
    required this.onTap,
    this.onPlay,
    this.onMenu,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SizedBox(
      width: width,
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        onSecondaryTap: onMenu,
        onLongPress: onMenu,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Stack(
              children: [
                cover(width),
                if (onPlay != null)
                  Positioned(
                    right: 2,
                    bottom: 2,
                    child: Tooltip(
                      message: '播放「$title」',
                      child: InkResponse(
                        radius: 26,
                        onTap: onPlay,
                        child: Padding(
                          padding: const EdgeInsets.all(6),
                          child: DecoratedBox(
                            decoration: ShapeDecoration(
                              shape: const SlantBorder(radius: 11),
                              color: context.mz.fur,
                            ),
                            child: Padding(
                              padding: const EdgeInsets.all(7),
                              child: Icon(
                                Icons.play_arrow_rounded,
                                size: 23,
                                color: context.mz.onFur,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14.5,
                          color: cs.onSurface,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      Text(
                        sub,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                if (onMenu != null)
                  InkResponse(
                    radius: 22,
                    onTap: onMenu,
                    child: Tooltip(
                      message: '管理「$title」',
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(8, 4, 2, 12),
                        child: Icon(
                          Icons.more_vert_rounded,
                          size: 19,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// 「我喜欢」：一条横的，心形加最近喜欢的几张封面
class LikedCard extends StatelessWidget {
  final List<Song> songs;
  final VoidCallback onTap, onPlay;
  const LikedCard({
    super.key,
    required this.songs,
    required this.onTap,
    required this.onPlay,
  });

  @override
  Widget build(BuildContext context) {
    final hue = context.mz.music;
    final c = coversOf(songs, n: 3);
    return MzBlock(
      hue: hue,
      radius: 20,
      reach: 0.5,
      onTap: onTap,
      padding: const EdgeInsets.fromLTRB(16, 12, 10, 12),
      child: Row(
        children: [
          Icon(Icons.favorite_rounded, color: hue.on, size: 30),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('我喜欢', style: Ty.title(context, 21, color: hue.on)),
                Text(
                  '${songs.length} 首',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: hue.on.withValues(alpha: 0.85),
                  ),
                ),
              ],
            ),
          ),
          SizedBox(
            width: 50 + 28.0 * (c.length - 1).clamp(0, 2),
            height: 42,
            child: Stack(
              children: [
                for (var i = c.length - 1; i >= 0; i--)
                  Positioned(
                    left: 28.0 * i,
                    child: ClipPath(
                      clipper: const ShapeBorderClipper(
                        shape: SlantBorder(radius: 9),
                      ),
                      child: Container(
                        color: hue.vivid,
                        padding: EdgeInsets.only(
                          right: i == c.length - 1 ? 0 : 3,
                        ),
                        child: songCover(c[i], size: 48, height: 42, radius: 0),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          IconButton(
            tooltip: '播放我喜欢',
            icon: Icon(Icons.play_arrow_rounded, color: hue.on, size: 28),
            onPressed: onPlay,
          ),
        ],
      ),
    );
  }
}

/// 电脑大窗口：一行别拉得太长，两边空出来
double wideInset(double w) => w > 1080 ? (w - 1080) / 2 : 0;

/// 歌单页、合集页共用的页头：封面、名字、说明、一排按钮
class ListHeader extends StatelessWidget {
  final String title, note, meta;
  final Widget Function(double size) cover;
  final String toneCover;
  final List<Widget> actions;
  const ListHeader({
    super.key,
    required this.title,
    required this.note,
    required this.meta,
    required this.cover,
    required this.toneCover,
    required this.actions,
  });

  @override
  Widget build(BuildContext context) {
    final hue = context.mz.music;
    final on = headTone(context, hue).on;
    final w = MediaQuery.sizeOf(context).width;
    final size = w < 350 ? 96.0 : (w >= 700 ? 176.0 : 124.0);
    final sub = TextStyle(
      color: on.withValues(alpha: 0.84),
      fontSize: 13,
      height: 1.45,
    );
    return LayoutBuilder(
      builder: (context, box) {
        final gap = 18 + wideInset(box.maxWidth);
        return MzHead(
          hue: hue,
          bite: 26,
          padding: EdgeInsets.fromLTRB(gap, kToolbarHeight + 2, gap, 16),
          over: Padding(
            padding: EdgeInsets.fromLTRB(gap, 0, gap, 12),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: actions,
            ),
          ),
          child: Row(
            children: [
              // 封面后面错开一块夜色
              CustomPaint(
                painter: _Plate(kNight.withValues(alpha: 0.85)),
                child: cover(size),
              ),
              const SizedBox(width: 22),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: Ty.title(context, w >= 700 ? 40 : 30, color: on),
                    ),
                    if (note.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        note,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: sub,
                      ),
                    ],
                    const SizedBox(height: 3),
                    Text(meta, style: sub),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _Plate extends CustomPainter {
  final Color c;
  const _Plate(this.c);
  @override
  void paint(Canvas canvas, Size s) => canvas.drawRRect(
    RRect.fromRectAndRadius(const Offset(8, 8) & s, const Radius.circular(18)),
    Paint()..color = c,
  );
  @override
  bool shouldRepaint(_Plate o) => o.c != c;
}

/// 列表里标出「就是这首在放」
class NowTiles extends StatelessWidget {
  final Widget Function(BuildContext context, String nowId, bool playing)
  builder;
  const NowTiles({super.key, required this.builder});
  @override
  Widget build(BuildContext context) => NowBuilder(
    builder: (context, AudioEntry? cur, playing) =>
        builder(context, cur == null ? '' : Music.idOf(cur), playing),
  );
}
