// 外观：主题风格 / 自选色 / 亮暗 / 纯黑
// 思路参考 PiliPlus（壁纸取色 + 种子色）和 Catppuccin 配色；形状、字体、动画各风格共用。
// 整个项目都还用 material.dart（Flutter 3.47 起标了弃用），等统一迁到 material_ui 再一起换
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../plat.dart';
import '../theme.dart';
import '../theme_ctl.dart';
import '../adapt.dart';
import '../ui.dart';
import 'study_kit.dart';

class ThemePage extends StatefulWidget {
  const ThemePage({super.key});
  @override
  State<ThemePage> createState() => _ThemePageState();
}

class _ThemePageState extends State<ThemePage> {
  final t = ThemeCtl.I;

  @override
  void initState() {
    super.initState();
    t.addListener(_changed);
    // 每次打开都重新取一次壁纸色（可能刚换过壁纸），顺便知道这台手机支不支持
    if (!Plat.ios) t.refreshWallpaper();
  }

  @override
  void dispose() {
    t.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  void _set(ThemePrefs p) => t.update(p);

  String _wallpaperNote() {
    if (!t.wallpaperChecked) return '正在读取壁纸颜色…';
    return switch (t.wallpaperSource) {
      'system' => '已用系统取色（安卓 12+）',
      'wallpaper' => '已从壁纸算出主色',
      _ => '这台手机拿不到壁纸颜色（需要安卓 8.1 以上），先用下面的自选色',
    };
  }

  Widget _title(BuildContext context, String t) => Padding(
    padding: const EdgeInsets.fromLTRB(6, 18, 6, 9),
    child: Text(
      t,
      style: TextStyle(
        color: Theme.of(context).colorScheme.onSurfaceVariant,
        fontSize: 13,
        fontWeight: FontWeight.w600,
      ),
    ),
  );

  Widget _style(AppStyle s) {
    final p = t.prefs;
    final q = p.copyWith(style: s);
    return _StyleCard(
      key: ValueKey('style-${s.name}'),
      style: s,
      light: lookOf(q, Brightness.light, wallpaper: t.wallpaper),
      dark: lookOf(q, Brightness.dark, wallpaper: t.wallpaper),
      on: p.style == s,
      note: s == AppStyle.wallpaper && p.style == s ? _wallpaperNote() : s.desc,
      onTap: () => _set(q),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = t.prefs;
    final showSeed =
        p.style == AppStyle.custom || p.style == AppStyle.wallpaper;
    const modes = [ThemeMode.system, ThemeMode.light, ThemeMode.dark];
    final all = [
      for (final s in AppStyle.values)
        if (ThemeCtl.fit(s) == s) s, // iPhone 读不到壁纸，不给选
    ];
    return Scaffold(
      appBar: HueBar((z) => z.data, title: const Text('外观')),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: ListView(
            padding: padSafe(
              context,
              const EdgeInsets.fromLTRB(Sp.page, 0, Sp.page, 28),
            ),
            children: [
              _title(context, '主题风格（左边亮色，右边暗色）'),
              for (var i = 0; i < all.length; i += 2)
                Padding(
                  padding: EdgeInsets.only(top: i == 0 ? 0 : 10),
                  child: IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(child: _style(all[i])),
                        const SizedBox(width: 10),
                        Expanded(
                          child: i + 1 < all.length
                              ? _style(all[i + 1])
                              : const SizedBox.shrink(),
                        ),
                      ],
                    ),
                  ),
                ),
              // 选的风格要用到颜色时，色板就在下面展开
              AnimatedSize(
                duration: calmMs(context, 220),
                curve: Curves.easeOutCubic,
                alignment: Alignment.topCenter,
                child: showSeed
                    ? _seedCard(context, p)
                    : const SizedBox(width: double.infinity),
              ),
              _title(context, '明暗'),
              MzCard(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
                child: Column(
                  children: [
                    MzSeg(
                      labels: [for (final m in modes) themeModeLabel(m)],
                      icons: const [
                        Icons.brightness_auto_rounded,
                        Icons.light_mode_rounded,
                        Icons.dark_mode_rounded,
                      ],
                      index: modes.indexOf(p.mode),
                      onTap: (i) => _set(p.copyWith(mode: modes[i])),
                    ),
                    const SizedBox(height: 4),
                    SwitchListTile(
                      key: const ValueKey('pureBlack'),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                      title: Text('纯黑背景', style: Ty.row(context)),
                      subtitle: Text(
                        '深色时背景全黑，OLED 屏更省电；所有风格都能用',
                        style: Ty.sub(context),
                      ),
                      value: p.pureBlack,
                      onChanged: (v) => _set(p.copyWith(pureBlack: v)),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 16, 6, 0),
                child: Text(
                  'Catppuccin 配色来自 github.com/catppuccin（MIT 许可）。',
                  style: Ty.sub(context),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _seedCard(BuildContext context, ThemePrefs p) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _title(context, p.style == AppStyle.wallpaper ? '备用色（拿不到壁纸颜色时用）' : '自选色'),
      MzCard(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 10,
              runSpacing: 12,
              children: [
                for (final (name, c) in kSeedPresets)
                  _Swatch(
                    name: name,
                    color: c,
                    selected: p.seed.toARGB32() == c.toARGB32(),
                    onTap: () => _set(p.copyWith(seed: c)),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Text('色相', style: Ty.sub(context)),
                Expanded(child: _hue(context, p)),
              ],
            ),
          ],
        ),
      ),
    ],
  );

  /// 彩虹条上拖着选
  Widget _hue(BuildContext context, ThemePrefs p) => Stack(
    alignment: Alignment.center,
    children: [
      Container(
        height: 12,
        margin: const EdgeInsets.symmetric(horizontal: 22),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(6),
          gradient: LinearGradient(
            colors: [
              for (var h = 0; h <= 360; h += 45)
                HSVColor.fromAHSV(1, h % 360, 0.62, 0.94).toColor(),
            ],
          ),
        ),
      ),
      SliderTheme(
        data: SliderTheme.of(context).copyWith(
          activeTrackColor: Colors.transparent,
          inactiveTrackColor: Colors.transparent,
          thumbColor: p.seed,
          trackHeight: 12,
        ),
        child: Slider(
          value: HSVColor.fromColor(p.seed).hue.clamp(0, 359),
          max: 359,
          onChanged: (h) => _set(
            p.copyWith(seed: HSVColor.fromAHSV(1, h, 0.72, 0.92).toColor()),
          ),
        ),
      ),
    ],
  );
}

/// 一种风格的小样：左半边是亮色的 App，右半边是暗色的，颜色都是真的
class _StyleCard extends StatelessWidget {
  final AppStyle style;
  final Look light, dark;
  final bool on;
  final String note;
  final VoidCallback onTap;
  const _StyleCard({
    super.key,
    required this.style,
    required this.light,
    required this.dark,
    required this.on,
    required this.note,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      selected: on,
      child: MzPress(
        scale: 0.98,
        child: AnimatedContainer(
          duration: calmMs(context, 200),
          decoration: BoxDecoration(
            color: context.mz.card,
            borderRadius: BorderRadius.circular(Rd.l),
            border: Border.all(
              color: on ? cs.primary : context.mz.edge,
              width: 2,
            ),
          ),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              borderRadius: BorderRadius.circular(Rd.l),
              onTap: onTap,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  ClipRRect(
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(Rd.l - 2),
                    ),
                    child: SizedBox(
                      height: 66,
                      child: ExcludeSemantics(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(child: _Mini(light)),
                            Expanded(child: _Mini(dark)),
                          ],
                        ),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 10, 10),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(style.label, style: Ty.row(context)),
                              const SizedBox(height: 1),
                              Text(
                                note,
                                maxLines: 3,
                                overflow: TextOverflow.ellipsis,
                                style: Ty.sub(context).copyWith(fontSize: 11.5),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 6),
                        Icon(
                          on
                              ? Icons.check_circle_rounded
                              : Icons.radio_button_unchecked_rounded,
                          size: 20,
                          color: on ? cs.primary : cs.outlineVariant,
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
  }
}

/// 缩小的一屏：标题、一张带进度的卡、一颗按钮
class _Mini extends StatelessWidget {
  final Look l;
  const _Mini(this.l);

  @override
  Widget build(BuildContext context) {
    Widget line(double w, Color c, [double h = 4]) => FractionallySizedBox(
      widthFactor: w,
      child: Container(
        height: h,
        decoration: BoxDecoration(
          color: c,
          borderRadius: BorderRadius.circular(h),
        ),
      ),
    );
    // 页头那块颜色：亮色是整块，暗色是夜底上的条纹
    final dark = l.bg.computeLuminance() < 0.2;
    final fur = l.tints.fur ?? l.accent;
    final slab = dark ? l.card : fur;
    final on = dark ? l.text : MzColors.readable(fur);
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: const [0.46, 0.46],
          colors: [slab, l.bg],
        ),
      ),
      child: CustomPaint(
        painter: _MiniStripes(
          dark ? fur : l.tints.stripe ?? Color.lerp(fur, Colors.black, 0.14)!,
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(9, 10, 9, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              line(0.5, on, 6),
              const SizedBox(height: 8),
              Expanded(
                child: Container(
                  padding: const EdgeInsets.fromLTRB(7, 7, 7, 0),
                  decoration: BoxDecoration(
                    color: l.card,
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(9),
                    ),
                    border: Border.all(color: l.line),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 22,
                        height: 20,
                        decoration: ShapeDecoration(
                          shape: const SlantBorder(radius: 6),
                          color: l.tints.fur ?? l.accent,
                        ),
                      ),
                      const SizedBox(width: 7),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            line(1, l.text.withValues(alpha: 0.8)),
                            const SizedBox(height: 5),
                            line(0.65, l.sub.withValues(alpha: 0.6)),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MiniStripes extends CustomPainter {
  final Color c;
  const _MiniStripes(this.c);
  @override
  void paint(Canvas canvas, Size s) {
    final r = Rect.fromLTWH(0, 0, s.width, s.height * 0.46);
    canvas.save();
    canvas.clipRect(r);
    TabbyPainter(c, reach: 0.42, count: 3, width: 9).paint(canvas, r.size);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_MiniStripes o) => o.c != c;
}

class _Swatch extends StatelessWidget {
  final String name;
  final Color color;
  final bool selected;
  final VoidCallback onTap;
  const _Swatch({
    required this.name,
    required this.color,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: name,
      child: GestureDetector(
        onTap: onTap,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: color,
                shape: BoxShape.circle,
                border: Border.all(
                  color: selected
                      ? Theme.of(context).colorScheme.onSurface
                      : Colors.transparent,
                  width: 2.5,
                ),
              ),
              child: selected
                  ? const Icon(Icons.check, color: Colors.white, size: 20)
                  : null,
            ),
            const SizedBox(height: 4),
            Text(name, style: const TextStyle(fontSize: 11)),
          ],
        ),
      ),
    );
  }
}
