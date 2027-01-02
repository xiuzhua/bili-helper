import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'api.dart';
import 'plat.dart';
import 'batch.dart';
import 'ios_home.dart';
import 'ios_mp4.dart';
import 'local_songs.dart';
import 'media.dart';
import 'native.dart';
import 'net_guard.dart';
import 'pages/audio_page.dart';
import 'pages/player_page.dart';
import 'store.dart';
import 'ui.dart';
import 'catfood.dart';
import 'adapt.dart';

const biliPink = Color(0xFFFB7299);

String httpsImg(String url, String size) {
  if (url.isEmpty) return '';
  final nl = url.indexOf('\n'); // 动态任务：多张图用换行拼在一起，缩略图取第一张
  if (nl > 0) url = url.substring(0, nl);
  final u = url.startsWith('//')
      ? 'https:$url'
      : url.replaceFirst('http:', 'https:');
  return '$u@$size.webp';
}

class Avatar extends StatelessWidget {
  final String face;
  final double r;
  const Avatar(this.face, {super.key, this.r = 20});
  @override
  Widget build(BuildContext context) {
    final url = httpsImg(face, '${(r * 4).round()}w_${(r * 4).round()}h');
    return CircleAvatar(
      radius: r,
      backgroundColor: Theme.of(context).colorScheme.surfaceContainerHighest,
      backgroundImage: url.isEmpty ? null : NetworkImage(url),
      child: url.isEmpty ? Icon(Icons.person, size: r) : null,
    );
  }
}

class Cover extends StatelessWidget {
  final VideoItem v;
  final double? w; // null = 撑满父级宽度
  final double radius;
  const Cover(this.v, {super.key, this.w = 128, this.radius = 12});
  @override
  Widget build(BuildContext context) {
    final url = httpsImg(v.cover, '480w_300h_1c');
    final bg = Theme.of(context).colorScheme.surfaceContainerHighest;
    final img = Stack(
      fit: StackFit.expand,
      children: [
        url.isEmpty
            ? _noCover(context, bg)
            : Image.network(
                url,
                fit: BoxFit.cover,
                cacheWidth: 360, // 限制解码尺寸，老机器省内存
                errorBuilder: (_, _, _) => _noCover(context, bg),
              ),
        if (v.duration.isNotEmpty || v.play.isNotEmpty)
          const Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: 40,
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0x00000000), Color(0xA6000000)],
                ),
              ),
            ),
          ),
        Positioned(
          left: 7,
          right: 7,
          bottom: 4,
          child: LayoutBuilder(
            builder: (context, c) {
              const st = TextStyle(
                color: Colors.white,
                fontSize: 11,
                height: 1.3,
                fontWeight: FontWeight.w600,
                fontFeatures: [FontFeature.tabularFigures()],
              );
              final dur = v.duration.isEmpty
                  ? null
                  : Text(
                      v.duration,
                      style: st,
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.fade,
                    );
              // 封面太窄（任务页 / 列表行的小图，或者字号调大了）就只留时长，播放量太长就省略号
              final showPlay =
                  v.play.isNotEmpty && c.maxWidth >= tallFor(context, 110);
              if (!showPlay) {
                return Align(
                  alignment: Alignment.centerRight,
                  child: dur ?? const SizedBox.shrink(),
                );
              }
              return Row(
                children: [
                  const Icon(
                    Icons.play_arrow_rounded,
                    size: 15,
                    color: Colors.white,
                  ),
                  const SizedBox(width: 2),
                  Expanded(
                    child: Text(
                      playText(v.play),
                      style: st,
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (dur != null) ...[const SizedBox(width: 4), dur],
                ],
              );
            },
          ),
        ),
      ],
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: w == null
          ? AspectRatio(aspectRatio: 16 / 10, child: img)
          : SizedBox(width: w, height: w! * 10 / 16, child: img),
    );
  }
}

/// 没有封面 / 封面没加载出来：浅底 + 猫爪
Widget _noCover(BuildContext context, Color bg) => ColoredBox(
  color: bg,
  child: Icon(
    Icons.pets_rounded,
    size: 22,
    color: Theme.of(context).colorScheme.outline.withValues(alpha: 0.55),
  ),
);

/// 封面角上的勾选圈
class _Check extends StatelessWidget {
  final bool on;
  const _Check(this.on);
  @override
  Widget build(BuildContext context) {
    final z = context.mz;
    return AnimatedScale(
      scale: on ? 1 : 0.88,
      duration: Mo.base,
      curve: Mo.spring,
      child: AnimatedContainer(
        duration: Mo.fast,
        width: 28,
        height: 25,
        decoration: ShapeDecoration(
          shape: SlantBorder(
            radius: 8,
            side: BorderSide(
              color: on ? z.onFur : Colors.white,
              width: on ? 2 : 1.6,
            ),
          ),
          color: on ? z.fur : Colors.black.withValues(alpha: 0.42),
        ),
        // 没选时也留个淡淡的勾，看得出是能勾的
        child: Icon(
          Icons.check_rounded,
          size: 17,
          color: on ? z.onFur : Colors.white.withValues(alpha: 0.55),
        ),
      ),
    );
  }
}

/// [_Check] 外面能点的那一块：比看到的大一圈（48×48），点它只选中，不会播放。
/// [inset] 是勾选圈离右上角多远
class _PickBox extends StatelessWidget {
  final String title;
  final bool on;
  final double inset;
  final VoidCallback onTap;
  const _PickBox(
    this.title, {
    required this.on,
    required this.inset,
    required this.onTap,
  });

  /// 只在电脑上有悬停提示：手机上长按小框还是出那张卡的菜单
  Widget _tip(Widget child) => Plat.desktop
      ? Tooltip(
          message: on ? '不选了' : '选中',
          excludeFromSemantics: true,
          child: child,
        )
      : child;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    checked: on,
    label: '选中：$title',
    child: Material(
      type: MaterialType.transparency,
      child: _tip(
        InkResponse(
          onTap: onTap,
          radius: 24,
          child: SizedBox.square(
            dimension: 48,
            child: Align(
              alignment: Alignment.topRight,
              child: Padding(
                padding: EdgeInsets.only(top: inset, right: inset),
                child: _Check(on),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// 封面左上角的小播放标：说明点一下就能看。勾选时收起来，因为那时点卡片是接着选
class PlayMark extends StatelessWidget {
  final double size;
  const PlayMark(this.size);
  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: Colors.black.withValues(alpha: 0.42),
      ),
      child: Icon(
        Icons.play_arrow_rounded,
        size: size * 0.72,
        color: Colors.white,
      ),
    ),
  );
}

/// 勾着视频时按返回：先把勾的清掉，再按才真的退出去，免得挑了半天一下全没了。
/// 一页里有好几个列表（我的主页）时用 [tab] 说自己是第几个，只有眼前这个算数
class PickBack extends StatelessWidget {
  final bool picking;
  final VoidCallback onClear;
  final int? tab;
  final Widget child;
  const PickBack({
    super.key,
    required this.picking,
    required this.onClear,
    this.tab,
    required this.child,
  });
  @override
  Widget build(BuildContext context) {
    Widget pop(bool on) => PopScope(
      canPop: !on,
      onPopInvokedWithResult: (did, _) {
        if (!did && on) onClear();
      },
      child: child,
    );
    final t = tab == null ? null : DefaultTabController.maybeOf(context);
    if (t == null) return pop(picking);
    return ListenableBuilder(
      listenable: t,
      builder: (_, _) => pop(picking && t.index == tab),
    );
  }
}

/// 读屏念的：点这张卡会怎样
String _tapLabel(bool picking, bool selected) => !picking
    ? '播放'
    : selected
    ? '取消选中'
    : '选中';

/// 双列网格里的一张视频：大封面 + 两行标题 + UP / 时间，字直接写在底上，不再套白卡。
/// 点一下是 [onTap]（在线看），封面右上角的小框是 [onPick]（选中），勾上时封面包一圈毛色。
/// [picking]：已经勾了至少一个，这时点整张卡也是接着勾。[onPick] 不给就没有小框
class VideoCard extends StatelessWidget {
  final VideoItem v;
  final bool selected;
  final bool picking;
  final VoidCallback onTap;
  final VoidCallback? onPick;
  final VoidCallback? onLongPress;
  final bool showUp;
  final String? extra;
  const VideoCard(
    this.v, {
    super.key,
    required this.selected,
    this.picking = false,
    required this.onTap,
    this.onPick,
    this.onLongPress,
    this.showUp = false,
    this.extra,
  });

  bool get _picking => picking && onPick != null;
  VoidCallback get _tap => _picking ? onPick! : onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final meta = [
      if (showUp && v.upName.isNotEmpty) v.upName,
      agoText(v.pubTs),
      ?extra,
    ].where((s) => s.isNotEmpty).join(' · ');
    final z = context.mz;
    final card = MzPress(
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: _tap,
          onSecondaryTap: onLongPress,
          onLongPress: onLongPress,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AnimatedContainer(
                duration: Mo.fast,
                foregroundDecoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(16),
                  border: selected
                      ? Border.all(color: z.fur, width: 3.5)
                      : Border.all(color: z.fur.withValues(alpha: 0), width: 0),
                ),
                child: Stack(
                  children: [
                    Cover(v, w: null, radius: 16),
                    if (!_picking)
                      const Positioned(top: 8, left: 8, child: PlayMark(25)),
                    if (onPick case final pick?)
                      Positioned(
                        top: 0,
                        right: 0,
                        child: _PickBox(
                          v.title,
                          on: selected,
                          inset: 8,
                          onTap: pick,
                        ),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(3, 7, 3, 0),
                child: Text(
                  v.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.5,
                    height: 1.32,
                    fontWeight: FontWeight.w600,
                    color: selected ? cs.primary : null,
                  ),
                ),
              ),
              const Spacer(),
              Padding(
                padding: const EdgeInsets.fromLTRB(3, 0, 3, 6),
                child: Text(
                  meta,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    return Semantics(
      container: true,
      button: true,
      label: _tapLabel(_picking, selected),
      child: card,
    );
  }
}

/// 列表开头的一张大图：封面铺满，标题压在封面上。点、勾、长按和 [VideoCard] 一样
class VideoHero extends StatelessWidget {
  final VideoItem v;
  final bool selected;
  final bool picking;
  final VoidCallback onTap;
  final VoidCallback? onPick;
  final VoidCallback? onLongPress;
  const VideoHero(
    this.v, {
    super.key,
    required this.selected,
    this.picking = false,
    required this.onTap,
    this.onPick,
    this.onLongPress,
  });

  bool get _picking => picking && onPick != null;
  VoidCallback get _tap => _picking ? onPick! : onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    button: true,
    label: _tapLabel(_picking, selected),
    child: LayoutBuilder(
      builder: (context, box) =>
          capText(_card(context, box.maxWidth), max: 1.8),
    ),
  );

  /// 盖在最上面接手指的一层，勾选框也在里面
  Widget _touch() => Material(
    type: MaterialType.transparency,
    child: InkWell(
      onTap: _tap,
      onSecondaryTap: onLongPress,
      onLongPress: onLongPress,
      child: switch (onPick) {
        final pick? => Align(
          alignment: Alignment.topRight,
          child: _PickBox(v.title, on: selected, inset: 12, onTap: pick),
        ),
        null => null,
      },
    ),
  );

  /// [wide]：平板、电脑上封面放左边，标题放右边；手机上标题压在封面上
  Widget _card(BuildContext context, double width) {
    final wide = width > 620;
    final cs = Theme.of(context).colorScheme;
    final z = context.mz;
    return MzPress(
      scale: 0.98,
      child: AnimatedContainer(
        duration: Mo.fast,
        foregroundDecoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          border: selected ? Border.all(color: z.fur, width: 4) : null,
        ),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          boxShadow: z.raised,
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(20),
          child: wide
              ? _wide(context)
              : SizedBox(
                  // 大字时跟着长高，不然标题那块会顶到左上角的播放标
                  height:
                      width * 9.4 / 16 +
                      60 *
                          (MediaQuery.textScalerOf(context).scale(1) - 1).clamp(
                            0.0,
                            1.0,
                          ),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (v.cover.isEmpty)
                        _noCover(context, cs.surfaceContainerHighest)
                      else
                        Image.network(
                          httpsImg(v.cover, '672w_420h_1c'),
                          fit: BoxFit.cover,
                          cacheWidth: 900,
                          errorBuilder: (_, _, _) =>
                              _noCover(context, cs.surfaceContainerHighest),
                        ),
                      // 标题写在一块夜色的斜板上，不靠渐变压暗封面
                      Positioned(
                        left: 0,
                        bottom: 0,
                        child: ConstrainedBox(
                          constraints: BoxConstraints(maxWidth: width * 0.9),
                          child: CustomPaint(
                            painter: const WedgePainter(kNight),
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(16, 9, 30, 11),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    v.title,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: Ty.title(
                                      context,
                                      20,
                                      color: Colors.white,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    [
                                      if (v.upName.isNotEmpty) v.upName,
                                      if (v.play.isNotEmpty)
                                        '${playText(v.play)}播放',
                                      if (v.duration.isNotEmpty) v.duration,
                                    ].join(' · '),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: Color(0xCCFFFFFF),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                      if (!_picking)
                        const Positioned(
                          top: 12,
                          left: 12,
                          child: PlayMark(34),
                        ),
                      _touch(),
                    ],
                  ),
                ),
        ),
      ),
    );
  }

  Widget _wide(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    // 大字时跟着长高
    final h =
        212 +
        90 * (MediaQuery.textScalerOf(context).scale(1) - 1).clamp(0.0, 1.0);
    return SizedBox(
      height: h,
      child: Stack(
        fit: StackFit.expand,
        children: [
          MzCoverAura(v.cover, dim: 0.52),
          Row(
            children: [
              SizedBox(
                width: 212 * 16 / 10,
                height: h,
                child: v.cover.isEmpty
                    ? _noCover(context, cs.surfaceContainerHighest)
                    : Image.network(
                        httpsImg(v.cover, '672w_420h_1c'),
                        fit: BoxFit.cover,
                        cacheWidth: 900,
                        errorBuilder: (_, _, _) =>
                            _noCover(context, cs.surfaceContainerHighest),
                      ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(24, 18, 56, 18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        v.title,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: Ty.title(context, 25, color: Colors.white),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        [
                          if (v.upName.isNotEmpty) v.upName,
                          if (v.play.isNotEmpty) '${playText(v.play)}播放',
                          if (v.duration.isNotEmpty) v.duration,
                        ].join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13.5,
                          color: Color(0xE6FFFFFF),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          if (!_picking)
            const Positioned(top: 12, left: 12, child: PlayMark(34)),
          _touch(),
        ],
      ),
    );
  }
}

/// 视频卡片网格的布局，列数和高度见 [CardGridDelegate]
SliverGridDelegate videoGridDelegate(BuildContext context) =>
    CardGridDelegate(MediaQuery.textScalerOf(context).scale(1));

/// 列表里的一行（选集、分享页用）：圆角白卡 + 左封面 + 标题 + 信息，勾选圈压在封面上。
/// 点、勾和 [VideoCard] 一样
class VideoTile extends StatelessWidget {
  final VideoItem v;
  final bool selected;
  final bool picking;
  final VoidCallback onTap;
  final VoidCallback? onPick;
  final VoidCallback? onLongPress; // 长按：打开选集（合集 / 分P）
  final bool showUp;
  final String? extra;
  const VideoTile(
    this.v, {
    super.key,
    required this.selected,
    this.picking = false,
    required this.onTap,
    this.onPick,
    this.onLongPress,
    this.showUp = false,
    this.extra,
  });

  bool get _picking => picking && onPick != null;
  VoidCallback get _tap => _picking ? onPick! : onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final row = Padding(
      padding: const EdgeInsets.fromLTRB(12, 5, 12, 5),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        decoration: BoxDecoration(
          color: selected
              ? Color.lerp(ticketFill(context), context.mz.fur, 0.14)
              : ticketFill(context),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: selected ? context.mz.fur : glassEdge(context),
            width: selected ? 2 : 1,
          ),
          boxShadow: softShadow(context),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: _tap,
            onSecondaryTap: onLongPress,
            onLongPress: onLongPress,
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Row(
                children: [
                  Stack(
                    children: [
                      Cover(v, w: 124, radius: 12),
                      if (!_picking)
                        const Positioned(top: 6, left: 6, child: PlayMark(23)),
                      if (onPick case final pick?)
                        Positioned(
                          top: 0,
                          right: 0,
                          child: _PickBox(
                            v.title,
                            on: selected,
                            inset: 5,
                            onTap: pick,
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          v.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 14.5,
                            height: 1.3,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          [
                            if (showUp && v.upName.isNotEmpty) v.upName,
                            agoText(v.pubTs),
                            ?extra,
                          ].where((s) => s.isNotEmpty).join(' · '),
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
                ],
              ),
            ),
          ),
        ),
      ),
    );
    return Semantics(
      container: true,
      button: true,
      label: _tapLabel(_picking, selected),
      child: row,
    );
  }
}

/// 没有封面的一行视频（分P、关键词新发现）：点一下看，右边的框选中。规矩和 [VideoCard] 一样
class PickRow extends StatelessWidget {
  final Widget? lead;
  final String title;
  final String sub;
  final bool selected;
  final bool picking;
  final VoidCallback onTap;
  final VoidCallback onPick;
  final VoidCallback? onLongPress;
  const PickRow({
    super.key,
    this.lead,
    required this.title,
    this.sub = '',
    required this.selected,
    required this.picking,
    required this.onTap,
    required this.onPick,
    this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return GestureDetector(
      onSecondaryTap: onLongPress,
      child: ListTile(
        tileColor: selected ? cs.primaryContainer.withValues(alpha: 0.5) : null,
        leading: lead,
        title: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis),
        subtitle: picking && sub.isEmpty
            ? null
            : Row(
                children: [
                  if (!picking)
                    Padding(
                      padding: const EdgeInsets.only(right: 2),
                      child: Icon(
                        Icons.play_arrow_rounded,
                        size: 17,
                        color: cs.primary,
                        semanticLabel: '播放',
                      ),
                    ),
                  Expanded(
                    child: Text(
                      sub,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
        trailing: Semantics(
          container: true,
          label: '选中：$title',
          child: Checkbox(value: selected, onChanged: (_) => onPick()),
        ),
        onTap: picking ? onPick : onTap,
        onLongPress: onLongPress,
      ),
    );
  }
}

/// 列表顶部的一行提示（替代原来的灰条）
class HintBar extends StatelessWidget {
  final String text;
  final List<Widget> actions;
  final bool light; // 压在深色渐变上时用白字
  const HintBar(
    this.text, {
    super.key,
    this.actions = const [],
    this.light = false,
  });
  @override
  Widget build(BuildContext context) {
    final hint = Text(
      text,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 12,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    );
    // 字调得很大时挤不下一行：提示在上，按钮在下
    final tall =
        actions.isNotEmpty &&
        (MediaQuery.textScalerOf(context).scale(10) > 16 || tightText(context));
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 2, 8, 2),
      child: tall
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                hint,
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: actions,
                ),
              ],
            )
          : Row(
              children: [
                Expanded(child: hint),
                ...actions,
              ],
            ),
    );
  }
}

/// 列表末尾：转圈 / 到底啦
Widget listFooter(
  BuildContext context, {
  required bool loading,
  required bool end,
}) => Padding(
  padding: const EdgeInsets.all(16),
  child: Center(
    child: loading
        ? const CatLoading()
        : Text(
            CatFood.say(end ? '到底啦' : '上滑加载更多'),
            style: TextStyle(
              fontSize: 12,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
  ),
);

/// 多选时底部的操作栏：磨砂胶囊，浮在内容上面
class SelectionBar extends StatelessWidget {
  final void Function(JobKind) onAct;
  final VoidCallback onDownload;
  final VoidCallback? onAt;

  /// v1.4-C3：勾的视频拿去学习（一个直接学，几个做成笔记本）
  final VoidCallback? onStudy;
  final int count;
  const SelectionBar({
    super.key,
    required this.onAct,
    required this.onDownload,
    this.onAt,
    this.onStudy,
    this.count = 0,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    Widget item(IconData i, String t, VoidCallback f) => Expanded(
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: f,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(i, size: 22, color: cs.onSurface),
            const SizedBox(height: 2),
            Text(
              t,
              maxLines: 1,
              style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          14 + wideSide(context, 640),
          4,
          14 + wideSide(context, 640),
          10,
        ),
        child: Row(
          children: [
            Expanded(
              child: glassPanel(
                context,
                child: capText(
                  SizedBox(
                    height: 64,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: Row(
                        children: [
                          if (count > 0)
                            Padding(
                              padding: const EdgeInsets.only(
                                left: 10,
                                right: 4,
                              ),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Text(
                                    '$count',
                                    style: Ty.num(22, color: cs.primary),
                                  ),
                                  Text(
                                    '已选',
                                    style: TextStyle(
                                      fontSize: 10,
                                      color: cs.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          if (!Plat.noBulk) ...[
                            item(
                              Icons.thumb_up_alt_outlined,
                              '点赞',
                              () => onAct(JobKind.like),
                            ),
                            item(
                              Icons.monetization_on_outlined,
                              '投币',
                              () => onAct(JobKind.coin),
                            ),
                          ],
                          if (onStudy != null)
                            item(Icons.school_outlined, '学习', onStudy!),
                          if (onAt != null && !Plat.noBulk)
                            item(Icons.alternate_email, '@ 名单', onAt!),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Tooltip(
              message: '下载',
              child: MzPress(
                scale: 0.9,
                onTap: onDownload,
                child: Container(
                  width: 64,
                  height: 64,
                  decoration: ShapeDecoration(
                    shape: const SlantBorder(radius: 18),
                    color: context.mz.fur,
                    shadows: context.mz.floating,
                  ),
                  child: Icon(
                    Icons.download_rounded,
                    size: 30,
                    color: context.mz.onFur,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String agoText(int ts) {
  if (ts <= 0) return '';
  final s = DateTime.now().millisecondsSinceEpoch ~/ 1000 - ts;
  if (s < 3600) return '${(s ~/ 60).clamp(1, 59)} 分钟前';
  if (s < 86400) return '${s ~/ 3600} 小时前';
  if (s < 86400 * 30) return '${s ~/ 86400} 天前';
  final d = DateTime.fromMillisecondsSinceEpoch(ts * 1000);
  return '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}

String playText(String p) {
  final n = int.tryParse(p);
  if (n == null) return p;
  if (n >= 10000) return '${(n / 10000).toStringAsFixed(1)}万';
  return '$n';
}

/// 下载内容的描述（设置里怎么配的）
String dlDesc(JobKind k) {
  final st = Store.I;
  final custom = st.dlDir.isNotEmpty;
  String where(String def) => Plat.ios
      ? '${IosHome.place}/${Batch.album}/${Batch.subName(k)}'
      : custom
      ? '自定义目录'
      : def;
  return switch (k) {
    JobKind.video =>
      '${qnLabel(st.dlQn)} ${st.dlCodec.toUpperCase()} ${st.dlContainer.toUpperCase()}'
          '${videoExtras()}，存到${where(Plat.desktop ? '下载/${Batch.album}' : 'Movies/${Batch.album}（相册能看到）')}',
    JobKind.mp3 =>
      '${st.mp3Kbps}kbps 44.1kHz 立体声，老 MP3 机也能放，存到${where('Music/${Batch.album}')}',
    JobKind.cover => '原图，存到${where('Pictures/${Batch.album}')}',
    JobKind.face => 'UP 头像原图，存到${where('Pictures/${Batch.album}')}',
    JobKind.dynImg => '动态里的全部原图，存到${where('Pictures/${Batch.album}/动态/UP名')}',
    JobKind.subtitle =>
      '${st.subFormats.map((e) => e.toUpperCase()).join(' / ')}，中文优先，存到${where('Documents/${Batch.album}/字幕')}',
    JobKind.danmaku =>
      '${st.dmFormats.map((e) => e.toUpperCase()).join(' / ')}，ASS 能挂到本地播放器，存到'
          '${st.dmBesideVideo ? '视频旁边（同名，播放器自动加载）' : where('Documents/${Batch.album}/弹幕')}',
    _ => '',
  };
}

/// 视频会顺带封进去 / 写出来的东西（给下载说明用）
String videoExtras() {
  final st = Store.I;
  final mkv = st.dlContainer == 'mkv';
  final l = [
    if (st.dlCoverEmbed) '嵌封面',
    if (st.dlChapters) '章节',
    if (mkv && st.mkvSubs) '内封字幕',
    if (mkv && st.mkvDanmaku) '内封弹幕',
    if (st.dlNfo) 'NFO',
  ];
  return l.isEmpty ? '' : '（${l.join('、')}）';
}

/// 每种任务的功能色
Hue kindHue(BuildContext c, JobKind k) => switch (k) {
  JobKind.video => c.mz.find,
  JobKind.mp3 => c.mz.music,
  JobKind.subtitle => c.mz.study,
  JobKind.danmaku => c.mz.ai,
  JobKind.cover || JobKind.dynImg => c.mz.data,
  _ => c.mz.down,
};

/// 下载面板里的一行：点一下勾上，勾上整行变色；[more] 是勾上后才出来的细项
class _KindRow extends StatelessWidget {
  final IconData icon;
  final Hue hue;
  final String title, sub;
  final bool on;
  final VoidCallback onTap;
  final Widget? more;
  const _KindRow({
    required this.icon,
    required this.hue,
    required this.title,
    required this.sub,
    required this.on,
    required this.onTap,
    this.more,
  });

  @override
  Widget build(BuildContext context) {
    final z = context.mz;
    return AnimatedContainer(
      duration: calm(context) ? Duration.zero : Mo.base,
      curve: Mo.out,
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      decoration: BoxDecoration(
        color: on ? hue.soft : Colors.transparent,
        borderRadius: BorderRadius.circular(Rd.l),
        border: Border.all(
          color: on ? hue.base.withValues(alpha: 0.45) : z.edge,
        ),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              checked: on,
              child: InkWell(
                borderRadius: BorderRadius.circular(Rd.l),
                onTap: () {
                  HapticFeedback.selectionClick();
                  onTap();
                },
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 11, 14, 11),
                  child: Row(
                    children: [
                      MzIcon(icon, hue: hue, solid: on, size: 40),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              title,
                              style: Ty.row(
                                context,
                              ).copyWith(fontWeight: FontWeight.w700),
                            ),
                            const SizedBox(height: 2),
                            Text(sub, style: Ty.sub(context)),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      AnimatedContainer(
                        duration: Mo.fast,
                        width: 24,
                        height: 24,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: on ? hue.base : Colors.transparent,
                          border: Border.all(
                            width: 1.6,
                            color: on
                                ? hue.base
                                : Theme.of(context).colorScheme.outline,
                          ),
                        ),
                        child: on
                            ? const Icon(
                                Icons.check_rounded,
                                size: 16,
                                color: Colors.white,
                              )
                            : null,
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (on && more != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                child: more,
              ),
          ],
        ),
      ),
    );
  }
}

/// 选要下载什么（可多选）。返回 null = 取消。只要种类、不挑清晰度时用（比如按 UP 批量下）
Future<Set<JobKind>?> pickDlKinds(
  BuildContext context, {
  bool withFace = false,
}) async {
  final p = await pickDlPlan(context, withFace: withFace, variants: false);
  return p?.kinds;
}

/// 下载面板能挑的清晰度（从高到低）
const dlQnChoices = [126, 125, 120, 116, 112, 80, 64, 32, 16];

/// v1.5：选要下载什么。视频的清晰度、音频的格式点一下换，长按进多选（一次下好几个）。
/// 记住上次勾的种类；底下有「后台下载不限速」「用流量时」两个开关。返回 null = 取消
Future<DlPlan?> pickDlPlan(
  BuildContext context, {
  bool withFace = false,
  bool variants = true,
  Future<DlSizes?>? sizes,
  String sizeNote = '',
}) {
  final st = Store.I;
  final kinds = [
    JobKind.video,
    JobKind.mp3,
    JobKind.subtitle,
    JobKind.danmaku,
    JobKind.cover,
    if (withFace) JobKind.face,
  ];
  final last = {
    for (final n in st.list('dlLastKinds'))
      for (final k in JobKind.values)
        if (k.name == n && kinds.contains(k)) k,
  };
  final sel = last.isEmpty ? <JobKind>{JobKind.video} : last;
  final qns = <int>{dlQnChoices.contains(st.dlQn) ? st.dlQn : 80};
  final fmts = <String>{st.audioFmt};
  var qMulti = false, fMulti = false;
  final battery = Native.batteryIgnored();
  return showModalBottomSheet<DlPlan>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    useSafeArea: Plat.ios, // 别伸到刘海底下，不然抓不到上面那道横条、关不掉
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) {
        final cs = Theme.of(ctx).colorScheme;
        // 点一下：单选换掉；长按：进多选并加上 / 去掉；多选里点一下也是加上 / 去掉
        Widget chips<T>(
          List<T> all,
          Set<T> on,
          String Function(T) name,
          bool multi,
          void Function(bool) setMulti,
        ) => Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [
            for (final x in all)
              GestureDetector(
                onSecondaryTap: () => set(() {
                  if (!multi) {
                    setMulti(true);
                    on.add(x);
                    HapticFeedback.selectionClick();
                  } else if (on.contains(x) && on.length > 1) {
                    on.remove(x);
                  } else {
                    on.add(x);
                  }
                }),
                onLongPress: () => set(() {
                  if (!multi) {
                    setMulti(true);
                    on.add(x);
                    HapticFeedback.selectionClick();
                  } else if (on.contains(x) && on.length > 1) {
                    on.remove(x);
                  } else {
                    on.add(x);
                  }
                }),
                child: FilterChip(
                  label: Text(name(x)),
                  selected: on.contains(x),
                  showCheckmark: multi,
                  onSelected: (_) => set(() {
                    if (!multi) {
                      on
                        ..clear()
                        ..add(x);
                    } else if (on.contains(x)) {
                      if (on.length > 1) on.remove(x);
                    } else {
                      on.add(x);
                    }
                  }),
                ),
              ),
          ],
        );
        Widget hint(bool multi, int n, VoidCallback off) => Row(
          children: [
            Expanded(
              child: Text(
                multi ? '多选中：会分别下 $n 份' : Plat.words('点一下换，长按可以多选'),
                style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
              ),
            ),
            if (multi)
              TextButton(onPressed: () => set(off), child: const Text('退出多选')),
          ],
        );
        final total = DlPlan(
          sel,
          qns: qns.toList(),
          afmts: fmts.toList(),
        ).count;
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('下载哪些？', style: Ty.card(ctx)),
                      const SizedBox(height: 2),
                      Text('可以勾好几种，会记住你这次勾的', style: Ty.sub(ctx)),
                      const SizedBox(height: 12),
                      for (final k in kinds)
                        _KindRow(
                          icon: kindIcon(k),
                          hue: kindHue(ctx, k),
                          title: switch (k) {
                            JobKind.video => '视频',
                            JobKind.mp3 => '只要音频',
                            JobKind.cover => '视频封面',
                            JobKind.face => 'UP 头像',
                            JobKind.subtitle => '字幕（txt / md / srt）',
                            JobKind.danmaku => '弹幕（ass / xml）',
                            _ => k.label,
                          },
                          sub: variants && k == JobKind.video
                              ? '${dlDesc(k).replaceFirst(qnLabel(st.dlQn), '').trim()}（清晰度在下面挑）'
                              : variants && k == JobKind.mp3
                              ? '码率 ${st.mp3Kbps}k；格式在下面挑'
                              : dlDesc(k),
                          on: sel.contains(k),
                          onTap: () => set(
                            () => sel.contains(k) ? sel.remove(k) : sel.add(k),
                          ),
                          more: !variants
                              ? null
                              : k == JobKind.video
                              ? Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    FutureBuilder<DlSizes?>(
                                      future: sizes,
                                      builder: (_, snap) => chips<int>(
                                        dlQnChoices,
                                        qns,
                                        (q) {
                                          final base = q > 80
                                              ? '${qnLabel(q)} ★'
                                              : qnLabel(q);
                                          final b = snap.data?.video[q] ?? 0;
                                          return b > 0
                                              ? '$base · ${sizeText(b)}'
                                              : base;
                                        },
                                        qMulti,
                                        (v) => qMulti = v,
                                      ),
                                    ),
                                    hint(qMulti, qns.length, () {
                                      qMulti = false;
                                      final keep = qns.first;
                                      qns
                                        ..clear()
                                        ..add(keep);
                                    }),
                                  ],
                                )
                              : k == JobKind.mp3
                              ? Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    FutureBuilder<DlSizes?>(
                                      future: sizes,
                                      builder: (_, snap) => chips<String>(
                                        const ['mp3', 'm4a'],
                                        fmts,
                                        (f) {
                                          final d = snap.data;
                                          final b = d == null
                                              ? 0
                                              : (f == 'mp3' ? d.mp3 : d.m4a);
                                          final base = f == 'mp3'
                                              ? 'MP3（转码，哪都能放）'
                                              : 'M4A（不转码，最快）';
                                          return b > 0
                                              ? '$base · ${sizeText(b)}'
                                              : base;
                                        },
                                        fMulti,
                                        (v) => fMulti = v,
                                      ),
                                    ),
                                    hint(fMulti, fmts.length, () {
                                      fMulti = false;
                                      final keep = fmts.first;
                                      fmts
                                        ..clear()
                                        ..add(keep);
                                    }),
                                  ],
                                )
                              : null,
                        ),
                      // v1.6：大小是估的
                      if (variants &&
                          sizes != null &&
                          (sel.contains(JobKind.video) ||
                              sel.contains(JobKind.mp3)))
                        FutureBuilder<DlSizes?>(
                          future: sizes,
                          builder: (_, snap) => Padding(
                            padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                            child: Text(
                              snap.connectionState != ConnectionState.done
                                  ? '正在估每档大概多大…'
                                  : snap.data == null
                                  ? '这个视频估不出大小'
                                  : '大小按 B站 给的码率估算，实际可能差一两成$sizeNote；'
                                        '没标大小的档这个账号拿不到',
                              style: TextStyle(
                                fontSize: 12,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ),
                      if (variants &&
                          sel.contains(JobKind.video) &&
                          qns.any((q) => q > 80))
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                          child: Text(
                            '★ 一般要大会员；拿不到会自动降到能拿到的最高档',
                            style: TextStyle(
                              fontSize: 12,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        ),
                      const Divider(height: 16),
                      // v1.5：后台下载不限速（电池优化）
                      FutureBuilder<bool>(
                        future: battery,
                        builder: (c, snap) => snap.data == false
                            ? ListTile(
                                dense: true,
                                leading: const Icon(
                                  Icons.battery_alert_outlined,
                                ),
                                title: const Text('后台下载不限速'),
                                subtitle: Text(
                                  '未开启：锁屏后可能被系统限速',
                                  style: TextStyle(color: cs.tertiary),
                                ),
                                trailing: TextButton(
                                  onPressed: () => Native.requestBattery(),
                                  child: const Text('去开启'),
                                ),
                              )
                            : const SizedBox.shrink(),
                      ),
                      if (Plat.ios)
                        const ListTile(
                          dense: true,
                          leading: Icon(Icons.info_outline_rounded),
                          title: Text('切出去会停一停'),
                          subtitle: Text('大约半分钟后系统会让喵载停下，回来自己接着下；边放歌边下就不会停'),
                        ),
                      // v1.5：用流量时（电脑没有流量卡）
                      if (!Plat.desktop)
                        ListTile(
                          dense: true,
                          leading: const Icon(
                            Icons.signal_cellular_alt_rounded,
                          ),
                          title: const Text('用手机流量时'),
                          subtitle: Text(NetGuard.label(NetGuard.mode)),
                          trailing: const Icon(Icons.chevron_right_rounded),
                          onTap: () async {
                            await pickNetMode(ctx);
                            set(() {});
                          },
                        ),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: MzButton(
                  '开始下载（$total 种）',
                  icon: Icons.download_rounded,
                  wide: true,
                  height: 52,
                  onTap: sel.isEmpty
                      ? null
                      : () {
                          st.setList('dlLastKinds', [
                            for (final k in sel) k.name,
                          ]);
                          final defQ = qns.length == 1 && qns.first == st.dlQn;
                          final defF =
                              fmts.length == 1 && fmts.first == st.audioFmt;
                          Navigator.pop(
                            ctx,
                            DlPlan(
                              {...sel},
                              qns: !variants || defQ ? const [] : qns.toList(),
                              afmts: !variants || defF
                                  ? const []
                                  : fmts.toList(),
                            ),
                          );
                        },
                ),
              ),
            ],
          ),
        );
      },
    ),
  );
}

/// v1.5：用手机流量时：先问我 / 照常下载 / 只用 Wi-Fi
Future<void> pickNetMode(BuildContext context) async {
  final m = await showModalBottomSheet<NetMode>(
    isScrollControlled: true,
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: SheetScroll(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('用手机流量时', style: Theme.of(ctx).textTheme.titleMedium),
            for (final x in NetMode.values)
              ListTile(
                title: Text(NetGuard.label(x)),
                subtitle: Text(NetGuard.desc(x)),
                trailing: NetGuard.mode == x
                    ? const Icon(Icons.check_rounded)
                    : null,
                onTap: () => Navigator.pop(ctx, x),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    ),
  );
  if (m != null) await NetGuard.setMode(m);
}

IconData kindIcon(JobKind k) => switch (k) {
  JobKind.like => Icons.thumb_up_alt_outlined,
  JobKind.coin => Icons.monetization_on_outlined,
  JobKind.video => Icons.movie_outlined,
  JobKind.mp3 => Icons.music_note_outlined,
  JobKind.cover => Icons.image_outlined,
  JobKind.face => Icons.account_circle_outlined,
  JobKind.comment => Icons.alternate_email,
  JobKind.subtitle => Icons.subtitles_outlined,
  JobKind.dynImg => Icons.photo_library_outlined,
  JobKind.danmaku => Icons.chat_bubble_outline,
};

/// 加入队列前确认一下；投币会先算清楚要花多少币
Future<bool> confirmBatch(
  BuildContext context,
  int count,
  Iterable<JobKind> kinds, {
  String extra = '',
}) async {
  final st = Store.I;
  final ks = kinds.toList();
  final name = ks.map((k) => k.label).join(' + ');
  final lines = <String>[];
  final acts = ks.where((k) => !k.isDownload).toList();
  final dls = ks.where((k) => k.isDownload).toList();
  if (acts.isNotEmpty) {
    lines.add(
      '共 $count 个视频，将逐个${acts.map((k) => k.label).join('、')}，每个间隔约 ${st.batchGapSec} 秒以上。',
    );
  }
  if (ks.contains(JobKind.coin)) {
    final per = st.coinPerVideo >= 2 ? 2 : 1;
    lines.add(
      '每个最多投 $per 个（转载自动降为 1），最多要花 ${count * per} 个硬币；'
      '硬币不够时剩下的会自动跳过。',
    );
    if (st.coinReserve > 0) lines.add('会保留 ${st.coinReserve} 个硬币不动。');
    lines.add('手动批量投币不占「每天自动投币」的额度。');
  }
  if (dls.isNotEmpty) {
    lines.add('共 $count 个，同时下 ${st.dlConcurrency} 个：');
    for (final k in dls) {
      lines.add('· ${k.label}：${dlDesc(k)}');
    }
    if (dls.contains(JobKind.video) && st.dlQn > 80) {
      lines.add('（${qnLabel(st.dlQn)} 一般要大会员，不够格会自动降到能拿到的最高档）');
    }
    lines.add(
      Plat.desktop
          ? '窗口缩到托盘也会继续下；中途退出的话，下次打开在「任务」里点继续就能接着下。'
          : Plat.ios
          ? '切到后台大约半分钟就会停，回来会自己接着下（边放歌边下就不会停）；中途被关掉的话，下次打开在「任务」里点继续。'
          : '切到后台 / 锁屏也会继续下（通知栏会挂一条进度）；中途被杀掉的话，下次打开在「任务」里点继续就能接着下。',
    );
  }
  if (count > 50 && acts.isNotEmpty) {
    lines.add('\n数量比较多，B站 可能会风控；被拦时会自动暂停，过一阵再点继续就行。');
  }
  if (extra.isNotEmpty) lines.add(extra);
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text('批量$name'),
      content: SingleChildScrollView(child: Text(lines.join('\n'))),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('算了'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('开始'),
        ),
      ],
    ),
  );
  return ok == true;
}

/// 选视频 → 选下载内容 → 确认 → 入队。返回入队数，null = 取消
Future<int?> downloadFlow(
  BuildContext context,
  List<VideoItem> vs, {
  String extra = '',
}) async {
  if (vs.isEmpty) return null;
  // v1.6：只下一个视频时，清晰度旁边标上大概多大
  Future<DlSizes?>? sizes;
  var note = '';
  if (vs.length == 1) {
    final v = vs.first;
    if (v.cids.length > 1) note = '（按第 1P 估）';
    sizes = () async {
      var cid = v.cids.isEmpty ? 0 : v.cids.first;
      if (cid == 0) {
        final pages = await BiliApi.I.videoPages(v.aid);
        if (pages.isEmpty) return null;
        cid = pages.first.$1;
      }
      return BiliApi.I.dlSizes(
        v.bvid,
        cid,
        codec: Store.I.dlCodec,
        mp3Kbps: Store.I.mp3Kbps,
      );
    }().catchError((_) => null);
  }
  if (!context.mounted) return null;
  final plan = await pickDlPlan(context, sizes: sizes, sizeNote: note);
  if (plan == null || plan.kinds.isEmpty || !context.mounted) return null;
  final more = [
    if (plan.qns.isNotEmpty && plan.kinds.contains(JobKind.video))
      '视频清晰度：${plan.qns.map(qnLabel).join(' + ')}',
    if (plan.afmts.isNotEmpty && plan.kinds.contains(JobKind.mp3))
      '音频格式：${plan.afmts.map((f) => f.toUpperCase()).join(' + ')}',
    if (extra.isNotEmpty) extra,
  ].join('\n');
  if (!await confirmBatch(context, vs.length, plan.kinds, extra: more)) {
    return null;
  }
  // v1.5：用流量时「先问我」就问一句；不下就先加进去等 Wi-Fi
  final go = await NetGuard.I.beforeAdd();
  final n = Batch.I.addPlan(vs, plan);
  if (!go) {
    NetGuard.I.heldIds = {
      ...NetGuard.I.heldIds,
      ...Batch.I.pauseForNet('用的是流量，等 Wi-Fi'),
    };
  }
  return n;
}

/// 一键下载某 UP 动态里的全部原图：问范围 → 慢慢翻动态 → 确认 → 入队。返回入队数，null = 取消 / 出错
Future<int?> dynImgFlow(BuildContext context, UpInfo up) async {
  final pages = await showModalBottomSheet<int>(
    isScrollControlled: true,
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: SheetScroll(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '下载「${up.name}」动态里的原图',
              style: Theme.of(ctx).textTheme.titleMedium,
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(24, 6, 24, 4),
              child: Text(
                '只挑图文动态（不含转发、视频），每条动态的图片按 日期_动态号_序号 存到 Pictures/B站小助手/动态/UP名。翻页会故意放慢，防止被风控。',
                style: TextStyle(fontSize: 12),
              ),
            ),
            for (final e in const {
              3: '最近 3 页（约 1～2 个月）',
              10: '最近 10 页',
              0: '全部动态（可能要翻很久）',
            }.entries)
              ListTile(
                leading: const Icon(Icons.photo_library_outlined),
                title: Text(e.value),
                onTap: () => Navigator.pop(ctx, e.key),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    ),
  );
  if (pages == null || !context.mounted) return null;
  List<DynPost> ps;
  try {
    ps = await Batch.I.collectDyn(up, maxPages: pages);
  } on ApiError catch (e) {
    if (context.mounted) {
      toast(
        context,
        e.isRiskControl ? '翻动态时被 B站 风控了（${e.code}），过一阵再试' : '获取动态失败：$e',
      );
    }
    return null;
  } catch (e) {
    if (context.mounted) toast(context, friendly(e));
    return null;
  }
  if (!context.mounted) return null;
  if (ps.isEmpty) {
    toast(context, '没找到带图的动态');
    return null;
  }
  final n = ps.fold<int>(0, (a, p) => a + p.pics.length);
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      scrollable: true,
      title: const Text('下载动态原图'),
      content: Text('找到 ${ps.length} 条带图动态，共 $n 张图。全部下载原图？'),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('下载'),
        ),
      ],
    ),
  );
  if (ok != true) return null;
  return Batch.I.addDyn(ps);
}

void toast(BuildContext context, String s, {VoidCallback? goTasks}) {
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: !CatFood.on
          ? Text(s)
          : Row(
              children: [
                CatSticker(CatFood.pickFor(s), size: 40),
                const SizedBox(width: 10),
                Expanded(child: Text(CatFood.say(s))),
              ],
            ),
      duration: const Duration(seconds: 2),
      action: goTasks == null
          ? null
          : SnackBarAction(label: '看进度', onPressed: goTasks),
    ),
  );
}

// ---------------- 下载好的文件：打开 / 分享 / 删除 ----------------

String fileName(String path) => path.split('/').last;

String prettyPath(String path) => Plat.ios
    ? IosHome.pretty(path)
    : path.replaceFirst('/storage/emulated/0', '手机存储');

// ---------------- iPhone：存到相册 ----------------

const _photoExt = {
  'mp4',
  'mov',
  'm4v',
  'jpg',
  'jpeg',
  'png',
  'gif',
  'webp',
  'heic',
};

/// 能不能存进 iPhone 的相册（别的系统上相册本来就看得到下载的东西，用不到）
bool canSaveToPhotos(String path) =>
    Plat.ios && _photoExt.contains(extOf(path));

/// 把 [paths] 里相册收的那些都存进去，存完说一声
Future<void> savePhotos(BuildContext context, List<String> paths) async {
  var ok = 0;
  String? why;
  for (final p in paths.where(canSaveToPhotos)) {
    final video = isVideoPath(p);
    if (video) await fixHevcTag(p); // 标错的 HEVC 相册不收
    final e = await Native.saveToPhotos(p, video: video);
    if (e == null) {
      ok++;
    } else {
      why ??= e;
    }
  }
  if (!context.mounted) return;
  toast(
    context,
    why == null
        ? (ok > 1 ? '$ok 个都存到相册了' : '存到相册了')
        : ok == 0
        ? why
        : '存好 $ok 个，剩下的没存上：$why',
  );
}

/// v1.2.0：视频 / 音频在 App 里放，其它文件交给手机里的 App
Future<void> openFile(
  BuildContext context,
  String path, {
  List<String> siblings = const [],
}) async {
  if (isVideoPath(path)) {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => PlayerPage.file(path)),
    );
    return;
  }
  if (isAudioPath(path)) {
    final list = siblings.where(isAudioPath).toList();
    if (!list.contains(path)) list.insert(0, path);
    try {
      await AudioHub.I.play([
        for (final p in list) AudioEntry.file(p),
      ], start: list.indexOf(path));
      if (context.mounted) openAudioPage(context);
    } catch (e) {
      if (context.mounted) toast(context, '放不了：${friendly(e)}');
    }
    return;
  }
  await openFileExternal(context, path);
}

/// 用手机里的播放器 / 相册 / 音乐打开
Future<void> openFileExternal(BuildContext context, String path) async {
  final err = await Native.open(path);
  if (err != null && context.mounted) toast(context, err);
}

Future<void> shareFiles(BuildContext context, List<String> paths) async {
  if (paths.isEmpty) return;
  final err = await Native.share(paths);
  if (err != null && context.mounted) toast(context, err);
}

/// 确认后删除文件，返回是否删了
Future<bool> deleteFiles(BuildContext context, List<String> paths) async {
  if (paths.isEmpty) return false;
  final theirs = (await LocalSongs.I.keep(paths)).length;
  if (!context.mounted) return false;
  if (theirs > 0) {
    toast(context, '里面有 $theirs 首是你自己存的歌，喵载不删。真要删，去文件管理里删');
    return false;
  }
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      scrollable: true,
      title: const Text('删除文件？'),
      content: Text(
        paths.length == 1
            ? Plat.words('「${fileName(paths.first)}」会从手机里删掉，不能恢复。')
            : Plat.words('这 ${paths.length} 个文件会从手机里删掉，不能恢复。'),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('算了'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: Theme.of(ctx).colorScheme.error,
          ),
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('删除'),
        ),
      ],
    ),
  );
  if (ok != true) return false;
  final n = await Native.delete(paths);
  if (n > 0) await Store.I.removeDlByPaths(paths);
  if (context.mounted) {
    toast(
      context,
      n == paths.length
          ? '已删除'
          : Plat.ios
          ? '删掉 $n 个，${paths.length - n} 个没删掉，过会儿再试'
          : '删掉 $n 个，${paths.length - n} 个删不掉（可能需要「所有文件访问」权限）',
    );
  }
  return n > 0;
}

/// 长按 / 点「更多」弹出的文件菜单
Future<void> fileSheet(
  BuildContext context, {
  required String title,
  required List<String> paths,
  VoidCallback? onDeleted,
}) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    useSafeArea: Plat.ios, // 别伸到刘海底下，不然抓不到上面那道横条、关不掉
    builder: (ctx) {
      final cs = Theme.of(ctx).colorScheme;
      return SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(ctx).size.height * 0.8,
          ),
          child: ListView(
            shrinkWrap: true,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
                child: Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(ctx).textTheme.titleMedium,
                ),
              ),
              if (paths.length == 1) ...[
                if (isVideoPath(paths.first) || isAudioPath(paths.first))
                  ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                    leading: const Icon(Icons.play_circle_outline),
                    title: Text(
                      isVideoPath(paths.first) ? '在 App 里看' : '在 App 里听',
                    ),
                    subtitle: Text(
                      isAudioPath(paths.first) ? '切到后台也接着放' : '不用跳出去',
                    ),
                    onTap: () {
                      Navigator.pop(ctx);
                      openFile(context, paths.first);
                    },
                  ),
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                  leading: const Icon(Icons.open_in_new),
                  title: const Text('用其它 App 打开'),
                  subtitle: Text(
                    Plat.ios
                        ? '先预览，再从右上角分享给别的 App'
                        : Plat.words('用手机里的播放器 / 相册 / 音乐打开'),
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    openFileExternal(context, paths.first);
                  },
                ),
              ] else ...[
                if (paths.where(isAudioPath).length > 1)
                  ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                    leading: const Icon(Icons.playlist_play_rounded),
                    title: Text('连着听全部 ${paths.where(isAudioPath).length} 个'),
                    subtitle: const Text('按顺序放，切到后台也接着放'),
                    onTap: () {
                      Navigator.pop(ctx);
                      final a = paths.where(isAudioPath).toList();
                      openFile(context, a.first, siblings: a);
                    },
                  ),
                for (final p in paths)
                  ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                    leading: const Icon(Icons.play_circle_outline),
                    title: Text(
                      '打开 ${fileName(p)}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onTap: () {
                      Navigator.pop(ctx);
                      openFile(context, p);
                    },
                  ),
              ],
              if (paths.any(canSaveToPhotos))
                ListTile(
                  key: const ValueKey('toPhotos'),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                  leading: const Icon(Icons.add_photo_alternate_outlined),
                  title: Text(
                    paths.where(canSaveToPhotos).length > 1
                        ? '存到相册（${paths.where(canSaveToPhotos).length} 个）'
                        : '存到相册',
                  ),
                  subtitle: const Text('下载的东西在「文件」App 里，相册里要的话再存一份'),
                  onTap: () {
                    Navigator.pop(ctx);
                    savePhotos(context, paths);
                  },
                ),
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                leading: const Icon(Icons.share_outlined),
                title: Text(
                  paths.length > 1 ? '分享全部 ${paths.length} 个文件' : '分享',
                ),
                subtitle: const Text('发给微信 / QQ 好友、蓝牙、存到网盘等'),
                onTap: () {
                  Navigator.pop(ctx);
                  shareFiles(context, paths);
                },
              ),
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                leading: const Icon(Icons.copy_outlined),
                title: const Text('复制文件位置'),
                subtitle: Text(
                  prettyPath(paths.first),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                onTap: () {
                  Navigator.pop(ctx);
                  final l = Plat.ios ? paths.map(prettyPath) : paths;
                  Clipboard.setData(ClipboardData(text: l.join('\n')));
                  toast(
                    context,
                    Plat.ios ? '已复制，在「文件」App 里按这个位置找' : '已复制，可以在「文件管理」里按这个位置找',
                  );
                },
              ),
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                leading: Icon(Icons.delete_outline, color: cs.error),
                title: Text('删除文件', style: TextStyle(color: cs.error)),
                onTap: () async {
                  Navigator.pop(ctx);
                  if (await deleteFiles(context, paths)) onDeleted?.call();
                },
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      );
    },
  );
}
