// 外观：主题风格 / 自选色 / 亮暗 / 纯黑
// 思路参考 PiliPlus（壁纸取色 + 种子色）和 Catppuccin 配色；形状、字体、动画各风格共用。
// 整个项目都还用 material.dart（Flutter 3.47 起标了弃用），等统一迁到 material_ui 再一起换
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../theme.dart';
import '../theme_ctl.dart';
import '../adapt.dart';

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
    t.refreshWallpaper();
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

  Widget _section(BuildContext context, String title, List<Widget> children) =>
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
              child: Text(
                title,
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                  fontSize: 13,
                ),
              ),
            ),
            Card(
              margin: EdgeInsets.zero,
              clipBehavior: Clip.antiAlias,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(18),
                side: BorderSide(
                  color: Theme.of(context).colorScheme.outlineVariant,
                ),
              ),
              child: Column(children: children),
            ),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final p = t.prefs;
    final b = Theme.of(context).brightness;
    final cs = Theme.of(context).colorScheme;
    final showSeed =
        p.style == AppStyle.custom || p.style == AppStyle.wallpaper;
    return Scaffold(
      appBar: AppBar(title: const Text('外观')),
      body: ListView(
        padding: padSafe(context, const EdgeInsets.only(bottom: 24)),
        children: [
          _section(context, '主题风格', [
            for (final s in AppStyle.values)
              ListTile(
                key: ValueKey('style-${s.name}'),
                leading: _Preview(
                  look: lookOf(p.copyWith(style: s), b, wallpaper: t.wallpaper),
                ),
                title: Text(s.label),
                subtitle: Text(
                  s == AppStyle.wallpaper && p.style == s
                      ? _wallpaperNote()
                      : s.desc,
                ),
                trailing: p.style == s
                    ? Icon(Icons.check_circle, color: cs.primary)
                    : const Icon(Icons.radio_button_unchecked),
                onTap: () => _set(p.copyWith(style: s)),
              ),
          ]),
          if (showSeed)
            _section(
              context,
              p.style == AppStyle.wallpaper ? '备用色（拿不到壁纸颜色时用）' : '自选色',
              [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
                  child: Wrap(
                    spacing: 12,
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
                ),
                ListTile(
                  title: const Text('色相'),
                  subtitle: Slider(
                    value: HSVColor.fromColor(p.seed).hue,
                    max: 359,
                    activeColor: p.seed,
                    onChanged: (h) => _set(
                      p.copyWith(
                        seed: HSVColor.fromAHSV(1, h, 0.72, 0.92).toColor(),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          _section(context, '明暗', [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 14, 12, 8),
              child: SizedBox(
                width: double.infinity,
                child: SegmentedButton<ThemeMode>(
                  showSelectedIcon: false,
                  segments: [
                    for (final m in const [
                      ThemeMode.system,
                      ThemeMode.light,
                      ThemeMode.dark,
                    ])
                      ButtonSegment(value: m, label: Text(themeModeLabel(m))),
                  ],
                  selected: {p.mode},
                  onSelectionChanged: (v) => _set(p.copyWith(mode: v.first)),
                ),
              ),
            ),
            SwitchListTile(
              key: const ValueKey('pureBlack'),
              secondary: const Icon(Icons.contrast),
              title: const Text('纯黑背景'),
              subtitle: const Text('深色时背景全黑，OLED 屏更省电；所有风格都能用'),
              value: p.pureBlack,
              onChanged: (v) => _set(p.copyWith(pureBlack: v)),
            ),
          ]),
          const Padding(
            padding: EdgeInsets.fromLTRB(24, 12, 24, 0),
            child: Text(
              'Catppuccin 配色来自 github.com/catppuccin（MIT 许可）。',
              style: TextStyle(fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }
}

/// 风格小样：底色 + 卡片 + 强调色 + 两个装饰色
class _Preview extends StatelessWidget {
  final Look look;
  const _Preview({required this.look});

  @override
  Widget build(BuildContext context) {
    final l = look;
    Widget dot(Color c) => Container(
      width: 9,
      height: 9,
      margin: const EdgeInsets.only(right: 2),
      decoration: BoxDecoration(color: c, shape: BoxShape.circle),
    );
    return Container(
      width: 56,
      height: 40,
      padding: const EdgeInsets.all(5),
      decoration: BoxDecoration(
        color: l.bg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: l.line),
      ),
      child: Container(
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: l.card,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Row(
          children: [dot(l.accent), dot(l.tints.peach), dot(l.tints.mint)],
        ),
      ),
    );
  }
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
