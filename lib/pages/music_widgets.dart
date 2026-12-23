// 听歌区的零件：拼图封面、接着听的大卡、快捷三格、歌单卡、页头底色
import 'package:flutter/material.dart';

import '../adapt.dart';
import '../cover_tone.dart';
import '../media.dart';
import '../music.dart';
import '../ui.dart';
import 'music_page.dart' show songCover;
import 'now_widgets.dart';

/// 一串歌里不重样的封面，最多 [n] 张
List<String> coversOf(List<Song> songs, {int n = 4, int skip = 0}) {
  final seen = <String>{};
  final out = <String>[];
  final l = songs.length;
  for (var k = 0; k < l && k < 80 && out.length < n; k++) {
    final c = songs[(k + skip) % l].cover;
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
    return ToneBuilder(
      cover: song.cover,
      builder: (context, tone, _, _) {
        final deep = Tone.of(tone.accent, Brightness.dark);
        return Semantics(
          button: true,
          label: '$label：${song.title}',
          child: Material(
            color: deep.bottom,
            borderRadius: BorderRadius.circular(28),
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
                        cover: song.cover,
                        tone: deep,
                        radius: 0,
                        decode: 520,
                      ),
                    ),
                    // 下面压暗，白字才清楚
                    DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          stops: const [0, 0.42, 0.82, 1],
                          colors: [
                            deep.bottom.withValues(alpha: 0),
                            deep.bottom.withValues(alpha: 0),
                            deep.bottom.withValues(alpha: 0.72),
                            deep.bottom.withValues(alpha: 0.94),
                          ],
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 16, 16, 16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          DecoratedBox(
                            decoration: BoxDecoration(
                              color: deep.bottom.withValues(alpha: 0.72),
                              borderRadius: BorderRadius.circular(99),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(10, 5, 12, 5),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (now)
                                    EqBars(
                                      playing: playing,
                                      color: deep.accent,
                                      size: 12,
                                    )
                                  else
                                    Icon(
                                      Icons.history_rounded,
                                      size: 14,
                                      color: deep.accent,
                                    ),
                                  const SizedBox(width: 6),
                                  Text(
                                    label,
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: deep.on,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const Spacer(),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Expanded(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      song.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: serifStyle(23, color: deep.on),
                                    ),
                                    if (song.artist.isNotEmpty)
                                      Text(
                                        song.artist,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 13,
                                          color: deep.sub,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 12),
                              PlayOrb(
                                playing: playing,
                                onTap: onPlay,
                                size: 56,
                                color: deep.accent,
                                onColor: deep.onAccent,
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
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
    child: MzPress(
      child: MzCard(
        hue: hue,
        onTap: onTap,
        padding: const EdgeInsets.fromLTRB(14, 14, 8, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 26, color: hue.base),
            const SizedBox(height: 14),
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w600,
                color: hue.ink,
              ),
            ),
            const SizedBox(height: 1),
            Text(
              sub,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                color: hue.ink.withValues(alpha: 0.86),
              ),
            ),
          ],
        ),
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
            songCover(song.cover, size: w, height: h, radius: 16),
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
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: glassFill(context),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.all(7),
                              child: Icon(
                                Icons.play_arrow_rounded,
                                size: 22,
                                color: cs.primary,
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
    final cs = Theme.of(context).colorScheme;
    final hue = context.mz.music;
    final c = coversOf(songs, n: 3);
    return Material(
      color: hue.soft,
      borderRadius: BorderRadius.circular(Rd.l),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 8, 14),
          child: Row(
            children: [
              Icon(Icons.favorite_rounded, color: hue.base, size: 30),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '我喜欢',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: cs.onSurface,
                      ),
                    ),
                    Text(
                      '${songs.length} 首',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              SizedBox(
                width: 42 + 26.0 * (c.length - 1).clamp(0, 2),
                height: 40,
                child: Stack(
                  children: [
                    for (var i = c.length - 1; i >= 0; i--)
                      Positioned(
                        left: 26.0 * i,
                        child: Container(
                          padding: EdgeInsets.only(
                            right: i == c.length - 1 ? 0 : 2,
                          ),
                          decoration: BoxDecoration(
                            color: hue.soft,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: songCover(c[i], size: 40, radius: 11),
                        ),
                      ),
                  ],
                ),
              ),
              IconButton(
                tooltip: '播放我喜欢',
                icon: Icon(Icons.play_arrow_rounded, color: cs.onSurface),
                onPressed: onPlay,
              ),
            ],
          ),
        ),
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
    final cs = Theme.of(context).colorScheme;
    final w = MediaQuery.sizeOf(context).width;
    final top = MediaQuery.paddingOf(context).top + kToolbarHeight;
    final size = w < 350 ? 104.0 : (w >= 700 ? 188.0 : 132.0);
    return Stack(
      children: [
        Positioned.fill(
          child: LayoutBuilder(
            builder: (_, b) => ToneWash(cover: toneCover, height: b.maxHeight),
          ),
        ),
        LayoutBuilder(
          builder: (context, box) => Padding(
            padding: EdgeInsets.fromLTRB(
              20 + wideInset(box.maxWidth),
              top + 4,
              20 + wideInset(box.maxWidth),
              14,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    cover(size),
                    const SizedBox(width: 18),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: serifStyle(
                              w >= 700 ? 32 : 26,
                              color: cs.onSurface,
                            ),
                          ),
                          if (note.isNotEmpty) ...[
                            const SizedBox(height: 4),
                            Text(
                              note,
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: cs.onSurface.withValues(alpha: 0.82),
                                fontSize: 13,
                                height: 1.45,
                              ),
                            ),
                          ],
                          const SizedBox(height: 4),
                          Text(
                            meta,
                            style: TextStyle(
                              color: cs.onSurface.withValues(alpha: 0.82),
                              fontSize: 12.5,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: actions,
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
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
