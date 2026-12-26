// 主题风格：橘猫（默认）/ 奶杏 / 暖纸 / 壁纸取色 / 自选色 / Catppuccin，外加 亮色·暗色·跟随系统 和 纯黑背景。
//
// 这里只放纯配色逻辑（不碰存储、不碰原生），测试里可以直接用；
// 读写设置和取壁纸颜色在 ThemeCtl 里，App 启动时 load 一次。
// 整个项目都还用 material.dart（Flutter 3.47 起标了弃用），等统一迁到 material_ui 再一起换
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

/// B站粉，自选色的默认值
const kBiliPink = Color(0xFFFB7299);

/// 自选色的候选（种子色，整套配色由 Material 3 自动生成）
const kSeedPresets = <(String, Color)>[
  ('B站粉', kBiliPink),
  ('天蓝', Color(0xFF00AEEC)),
  ('薄荷', Color(0xFF2BB673)),
  ('柠檬', Color(0xFFF4B400)),
  ('橘子', Color(0xFFFF7A3D)),
  ('葡萄', Color(0xFF7E57C2)),
  ('石墨', Color(0xFF607D8B)),
  ('樱桃', Color(0xFFE53935)),
];

enum AppStyle {
  miao('橘猫', '毛色、条纹、肉垫粉、猫眼绿，喵载自己的样子'),
  apricot('奶杏', '奶杏底 + 橘粉渐变，上一版橘猫的样子'),
  warm('暖纸', '羊皮纸底 + 陶土橘，原来的样子'),
  wallpaper('壁纸取色', '跟着手机壁纸变色；系统不支持时用自选色'),
  custom('自选色', '挑一个颜色，整套配色自动生成'),
  catppuccin('Catppuccin', '奶油浅色 Latte / 紫灰深色 Mocha');

  final String label;
  final String desc;
  const AppStyle(this.label, this.desc);

  static AppStyle parse(String s) => AppStyle.values.firstWhere(
    (e) => e.name == s,
    orElse: () => AppStyle.warm,
  );
}

ThemeMode parseThemeMode(String s) => ThemeMode.values.firstWhere(
  (e) => e.name == s,
  orElse: () => ThemeMode.system,
);

String themeModeLabel(ThemeMode m) => switch (m) {
  ThemeMode.system => '跟随系统',
  ThemeMode.light => '亮色',
  ThemeMode.dark => '暗色',
};

@immutable
class ThemePrefs {
  final AppStyle style;
  final ThemeMode mode;

  /// 深色模式下背景用纯黑（OLED 屏更省电）；只影响深色
  final bool pureBlack;

  /// 自选色（壁纸取色拿不到时也用它）
  final Color seed;

  const ThemePrefs({
    this.style = AppStyle.warm,
    this.mode = ThemeMode.system,
    this.pureBlack = false,
    this.seed = kBiliPink,
  });

  ThemePrefs copyWith({
    AppStyle? style,
    ThemeMode? mode,
    bool? pureBlack,
    Color? seed,
  }) => ThemePrefs(
    style: style ?? this.style,
    mode: mode ?? this.mode,
    pureBlack: pureBlack ?? this.pureBlack,
    seed: seed ?? this.seed,
  );

  @override
  bool operator ==(Object o) =>
      o is ThemePrefs &&
      o.style == style &&
      o.mode == mode &&
      o.pureBlack == pureBlack &&
      o.seed.toARGB32() == seed.toARGB32();

  @override
  int get hashCode => Object.hash(style, mode, pureBlack, seed.toARGB32());
}

/// 页面里用到的装饰色（票根底色、小图标、渐变卡片……）。
/// 字段名沿用老的 Pal 名字，页面改动最小；暖纸风格下数值和原来完全一样。
/// 「强调色」几个（terracotta / indigo / plum / slate ...）亮暗模式都用中间调，上面压白字也清楚；
/// 「浅底色」几个（peach / lavender / mint ...）页面在深色下会自己压暗。
@immutable
class Tints extends ThemeExtension<Tints> {
  final Color terracotta, indigo, indigoLight, plum, slate, graphite, needle;
  final Color peach, lavender, mint, lemon, sky, rose;

  /// 卡片底（亮 / 暗）
  final Color cream, surfDark;

  /// 首页底部抽屉的底色、首页「巡检」横条左半边的底色
  final Color sheet, band;

  /// 主渐变的两头（进度条、圆环这类装饰）；没给就从 indigoLight / plum 算
  final Color? candyA, candyB;

  /// 上面要压白字的那条渐变（主按钮、选中项）；没给就从 indigo / plum 算
  final Color? deepA, deepB;

  /// 橘猫专用的一套：毛色、条纹、肚皮。没给就从强调色算
  final Color? fur, stripe, belly;

  /// 标题用衬线体（暖纸、奶杏）；其余风格标题用得意黑
  final bool serifTitle;

  const Tints({
    this.fur,
    this.stripe,
    this.belly,
    this.serifTitle = false,
    this.candyA,
    this.candyB,
    this.deepA,
    this.deepB,
    required this.terracotta,
    required this.indigo,
    required this.indigoLight,
    required this.plum,
    required this.slate,
    required this.graphite,
    required this.needle,
    required this.peach,
    required this.lavender,
    required this.mint,
    required this.lemon,
    required this.sky,
    required this.rose,
    required this.cream,
    required this.surfDark,
    required this.sheet,
    required this.band,
  });

  static const warmLight = Tints(
    serifTitle: true,
    terracotta: Color(0xFFC96442),
    indigo: Color(0xFFC96442),
    indigoLight: Color(0xFFD97757),
    plum: Color(0xFF8A5A44),
    slate: Color(0xFF5E5D59),
    graphite: Color(0xFF3D3D3A),
    needle: Color(0xFFC96442),
    peach: Color(0xFFF2DED3),
    lavender: Color(0xFFE8E6DC),
    mint: Color(0xFFE4E4D3),
    lemon: Color(0xFFF0E8D2),
    sky: Color(0xFFE7E4DC),
    rose: Color(0xFFF1DDD3),
    cream: Color(0xFFFAF9F5),
    surfDark: Color(0xFF30302E),
    sheet: Color(0xFFFAF9F5),
    band: Color(0xFFE8E6DC),
  );

  static final warmDark = warmLight.copyWith(
    sheet: const Color(0xFF1E1E21),
    band: const Color(0xFF2C2E4A),
  );

  static Tints of(BuildContext c) =>
      Theme.of(c).extension<Tints>() ??
      (Theme.of(c).brightness == Brightness.dark ? warmDark : warmLight);

  @override
  Tints copyWith({
    Color? terracotta,
    Color? indigo,
    Color? indigoLight,
    Color? plum,
    Color? slate,
    Color? graphite,
    Color? needle,
    Color? peach,
    Color? lavender,
    Color? mint,
    Color? lemon,
    Color? sky,
    Color? rose,
    Color? cream,
    Color? surfDark,
    Color? sheet,
    Color? band,
    Color? candyA,
    Color? candyB,
  }) => Tints(
    fur: fur,
    stripe: stripe,
    belly: belly,
    serifTitle: serifTitle,
    candyA: candyA ?? this.candyA,
    candyB: candyB ?? this.candyB,
    deepA: deepA,
    deepB: deepB,
    terracotta: terracotta ?? this.terracotta,
    indigo: indigo ?? this.indigo,
    indigoLight: indigoLight ?? this.indigoLight,
    plum: plum ?? this.plum,
    slate: slate ?? this.slate,
    graphite: graphite ?? this.graphite,
    needle: needle ?? this.needle,
    peach: peach ?? this.peach,
    lavender: lavender ?? this.lavender,
    mint: mint ?? this.mint,
    lemon: lemon ?? this.lemon,
    sky: sky ?? this.sky,
    rose: rose ?? this.rose,
    cream: cream ?? this.cream,
    surfDark: surfDark ?? this.surfDark,
    sheet: sheet ?? this.sheet,
    band: band ?? this.band,
  );

  @override
  Tints lerp(Tints? o, double t) {
    if (o == null) return this;
    Color l(Color a, Color b) => Color.lerp(a, b, t)!;
    return Tints(
      fur: Color.lerp(fur, o.fur, t),
      stripe: Color.lerp(stripe, o.stripe, t),
      belly: Color.lerp(belly, o.belly, t),
      serifTitle: t < 0.5 ? serifTitle : o.serifTitle,
      candyA: Color.lerp(candyA, o.candyA, t),
      candyB: Color.lerp(candyB, o.candyB, t),
      deepA: Color.lerp(deepA, o.deepA, t),
      deepB: Color.lerp(deepB, o.deepB, t),
      terracotta: l(terracotta, o.terracotta),
      indigo: l(indigo, o.indigo),
      indigoLight: l(indigoLight, o.indigoLight),
      plum: l(plum, o.plum),
      slate: l(slate, o.slate),
      graphite: l(graphite, o.graphite),
      needle: l(needle, o.needle),
      peach: l(peach, o.peach),
      lavender: l(lavender, o.lavender),
      mint: l(mint, o.mint),
      lemon: l(lemon, o.lemon),
      sky: l(sky, o.sky),
      rose: l(rose, o.rose),
      cream: l(cream, o.cream),
      surfDark: l(surfDark, o.surfDark),
      sheet: l(sheet, o.sheet),
      band: l(band, o.band),
    );
  }
}

extension TintsX on BuildContext {
  Tints get tint => Tints.of(this);
}

/// 一套风格在某个明暗下的全部颜色；ui.dart 的 appTheme 只认这个
class Look {
  final Brightness brightness;
  final Color bg,
      card,
      side,
      line,
      text,
      sub,
      hint,
      focus,
      accent,
      onAccent,
      snackBg,
      snackFg;
  final ColorScheme scheme;
  final Tints tints;

  const Look({
    required this.brightness,
    required this.bg,
    required this.card,
    required this.side,
    required this.line,
    required this.text,
    required this.sub,
    required this.hint,
    required this.focus,
    required this.accent,
    required this.onAccent,
    required this.snackBg,
    required this.snackFg,
    required this.scheme,
    required this.tints,
  });

  bool get dark => brightness == Brightness.dark;
}

/// 按设置算出颜色。[wallpaper] 是从系统拿到的壁纸主色，拿不到就是 null（这时退回自选色）
Look lookOf(ThemePrefs p, Brightness b, {Color? wallpaper}) {
  final look = switch (p.style) {
    AppStyle.miao => _miao(b),
    AppStyle.apricot => _apricot(b),
    AppStyle.warm => _warm(b),
    AppStyle.wallpaper => _seeded(wallpaper ?? p.seed, b),
    AppStyle.custom => _seeded(p.seed, b),
    AppStyle.catppuccin => _catppuccin(b),
  };
  return b == Brightness.dark && p.pureBlack ? _black(look) : look;
}

// ---------------- 橘猫（默认）：每个颜色都从一只橘色虎斑猫身上取 ----------------
//
// 毛色橘、条纹深橘、肉垫粉、猫眼绿、肚皮奶油，加上猫夜里走路的那种蓝黑。
// 底色故意偏一点冷，橘色才跳得出来；橘底上压的是蓝黑字，不是白字（白字压橘色看不清）。

/// 夜墨：正文、橘底上的字
const kNight = Color(0xFF17182B);

const _miaoLight = Tints(
  terracotta: Color(0xFFC85000),
  indigo: Color(0xFFC85000),
  indigoLight: Color(0xFFF07A12),
  plum: Color(0xFFC2305A),
  slate: Color(0xFF5D5F7A),
  graphite: Color(0xFF2B2D52),
  needle: Color(0xFFE86A00),
  peach: Color(0xFFFFE3C7),
  lavender: Color(0xFFE3E5FB),
  mint: Color(0xFFE0F3C9),
  lemon: Color(0xFFFFEDC9),
  sky: Color(0xFFDFE4FA),
  rose: Color(0xFFFFDFE6),
  cream: Color(0xFFFFFFFF),
  surfDark: Color(0xFF1B1D31),
  sheet: Color(0xFFFFFFFF),
  band: Color(0xFFFFE3C7),
  candyA: Color(0xFFFF8A1F),
  candyB: Color(0xFFFF8A1F),
  deepA: Color(0xFFFF8A1F),
  deepB: Color(0xFFFF8A1F),
  fur: Color(0xFFFF8A1F),
  stripe: Color(0xFFE86A00),
  belly: Color(0xFFFFE9CF),
);

Look _miao(Brightness b) {
  final dark = b == Brightness.dark;
  final t = dark
      ? _miaoLight.copyWith(
          sheet: const Color(0xFF1B1D31),
          band: const Color(0xFF2A2C49),
        )
      : _miaoLight;
  final bg = dark ? const Color(0xFF101120) : const Color(0xFFF1F2F8);
  final card = dark ? t.surfDark : t.cream;
  final line = dark ? const Color(0xFF2E3150) : const Color(0xFFDDDFEB);
  final text = dark ? const Color(0xFFF2F3FB) : kNight;
  final sub = dark ? const Color(0xFFA9ACC8) : const Color(0xFF5D5F7A);
  final accent = dark ? const Color(0xFFFF9A3D) : const Color(0xFFC85000);
  final onAccent = dark ? kNight : Colors.white;
  final scheme =
      ColorScheme.fromSeed(
        seedColor: const Color(0xFFFF8A1F),
        brightness: b,
      ).copyWith(
        primary: accent,
        onPrimary: onAccent,
        primaryContainer: dark ? const Color(0xFF4A2C12) : t.peach,
        onPrimaryContainer: dark
            ? const Color(0xFFFFDDBB)
            : const Color(0xFF7A3000),
        secondary: sub,
        secondaryContainer: dark
            ? const Color(0xFF2A2C49)
            : const Color(0xFFE6E8F3),
        onSecondaryContainer: text,
        tertiary: dark ? const Color(0xFFFF9DB4) : const Color(0xFFC2305A),
        tertiaryContainer: dark ? const Color(0xFF4A2234) : t.rose,
        onTertiaryContainer: dark
            ? const Color(0xFFFFD9E2)
            : const Color(0xFF7E1537),
        surface: bg,
        onSurface: text,
        onSurfaceVariant: sub,
        surfaceContainerLowest: card,
        surfaceContainerLow: card,
        surfaceContainer: dark
            ? const Color(0xFF16182A)
            : const Color(0xFFE9EBF4),
        surfaceContainerHigh: dark
            ? const Color(0xFF26294A)
            : const Color(0xFFE2E4F0),
        surfaceContainerHighest: dark
            ? const Color(0xFF30335A)
            : const Color(0xFFD8DBEA),
        outline: dark ? const Color(0xFF7C80A6) : const Color(0xFF8B8EA8),
        outlineVariant: line,
        error: dark ? const Color(0xFFFF8A80) : const Color(0xFFC4281F),
        onError: dark ? const Color(0xFF3B0906) : Colors.white,
        errorContainer: dark
            ? const Color(0xFF4F1F24)
            : const Color(0xFFFFDEDB),
        onErrorContainer: dark
            ? const Color(0xFFFFDAD6)
            : const Color(0xFF7A1C1C),
        inverseSurface: dark ? const Color(0xFFF2F3FB) : kNight,
        onInverseSurface: dark ? kNight : const Color(0xFFF2F3FB),
        surfaceTint: Colors.transparent,
      );
  return Look(
    brightness: b,
    bg: bg,
    card: card,
    side: dark ? const Color(0xFF0B0C17) : const Color(0xFFE7E9F3),
    line: line,
    text: text,
    sub: sub,
    hint: dark ? const Color(0xFF8D90B0) : const Color(0xFF777A95),
    focus: dark ? const Color(0xFFFF9A3D) : const Color(0xFFFF8A1F),
    accent: accent,
    onAccent: onAccent,
    snackBg: scheme.inverseSurface,
    snackFg: scheme.onInverseSurface,
    scheme: scheme,
    tints: t,
  );
}

// ---------------- 奶杏：上一版橘猫的样子，数值一个没改 ----------------

const _apricotLight = Tints(
  serifTitle: true,
  terracotta: Color(0xFFE4572E),
  indigo: Color(0xFFE4572E),
  indigoLight: Color(0xFFF58A4B),
  plum: Color(0xFFB8376B),
  slate: Color(0xFF6E5C80),
  graphite: Color(0xFF3A2A24),
  needle: Color(0xFFE4572E),
  peach: Color(0xFFFFE1CD),
  lavender: Color(0xFFECE5F8),
  mint: Color(0xFFD9F0E3),
  lemon: Color(0xFFFFEDC2),
  sky: Color(0xFFDCE9FB),
  rose: Color(0xFFFFDCE6),
  cream: Color(0xFFFFFFFF),
  surfDark: Color(0xFF261C18),
  sheet: Color(0xFFFFFFFF),
  band: Color(0xFFFFEADB),
  candyA: Color(0xFFFFA04C),
  candyB: Color(0xFFFF5F8F),
  deepA: Color(0xFFEE6A2B),
  deepB: Color(0xFFDD3F78),
);

Look _apricot(Brightness b) {
  final dark = b == Brightness.dark;
  final t = dark
      ? _apricotLight.copyWith(
          sheet: const Color(0xFF201714),
          band: const Color(0xFF3C2A21),
        )
      : _apricotLight;
  final bg = dark ? const Color(0xFF171110) : const Color(0xFFFCF5ED);
  final card = dark ? t.surfDark : t.cream;
  final line = dark ? const Color(0xFF3B2D27) : const Color(0xFFF0E2D5);
  final text = dark ? const Color(0xFFFAEEE6) : const Color(0xFF2B1A13);
  final sub = dark ? const Color(0xFFC0AA9E) : const Color(0xFF7B6457);
  final accent = dark ? const Color(0xFFFF8E5E) : const Color(0xFFE4572E);
  final onAccent = dark ? const Color(0xFF2C1006) : Colors.white;
  final scheme =
      ColorScheme.fromSeed(
        seedColor: const Color(0xFFE4572E),
        brightness: b,
      ).copyWith(
        primary: accent,
        onPrimary: onAccent,
        primaryContainer: dark ? const Color(0xFF4F2A1B) : t.peach,
        onPrimaryContainer: dark
            ? const Color(0xFFFFD9C4)
            : const Color(0xFF9A3412),
        secondary: sub,
        secondaryContainer: dark
            ? const Color(0xFF3C2A21)
            : const Color(0xFFFFE9DA),
        onSecondaryContainer: text,
        tertiary: dark ? const Color(0xFFFF8FB3) : const Color(0xFFC93A72),
        tertiaryContainer: dark ? const Color(0xFF4C2230) : t.rose,
        onTertiaryContainer: dark
            ? const Color(0xFFFFD9E4)
            : const Color(0xFF8E1F4B),
        surface: bg,
        onSurface: text,
        onSurfaceVariant: sub,
        surfaceContainerLowest: card,
        surfaceContainerLow: card,
        surfaceContainer: dark
            ? const Color(0xFF211815)
            : const Color(0xFFF8EEE4),
        surfaceContainerHigh: dark
            ? const Color(0xFF30241F)
            : const Color(0xFFF5E9DD),
        surfaceContainerHighest: dark
            ? const Color(0xFF3A2C26)
            : const Color(0xFFF1E3D6),
        outline: dark ? const Color(0xFF8D776B) : const Color(0xFFA58F82),
        outlineVariant: line,
        error: dark ? const Color(0xFFFF8A80) : const Color(0xFFC62F2F),
        onError: dark ? const Color(0xFF3B0906) : Colors.white,
        errorContainer: dark
            ? const Color(0xFF4F1F1C)
            : const Color(0xFFFFDFDB),
        onErrorContainer: dark
            ? const Color(0xFFFFDAD6)
            : const Color(0xFF7A1C1C),
        inverseSurface: dark
            ? const Color(0xFFFAEEE6)
            : const Color(0xFF2B1A13),
        onInverseSurface: dark
            ? const Color(0xFF2B1A13)
            : const Color(0xFFFAEEE6),
        surfaceTint: Colors.transparent,
      );
  return Look(
    brightness: b,
    bg: bg,
    card: card,
    side: dark ? const Color(0xFF130E0C) : const Color(0xFFF8ECE0),
    line: line,
    text: text,
    sub: sub,
    hint: dark ? const Color(0xFF9A8478) : const Color(0xFF9C8577),
    focus: dark ? const Color(0xFF8D6652) : const Color(0xFFEBA37F),
    accent: accent,
    onAccent: onAccent,
    snackBg: scheme.inverseSurface,
    snackFg: scheme.onInverseSurface,
    scheme: scheme,
    tints: t,
  );
}

// ---------------- 暖纸（原来的 Claude 风，数值一个没改） ----------------

Look _warm(Brightness b) {
  final dark = b == Brightness.dark;
  const t = Tints.warmLight;
  final bg = dark ? const Color(0xFF262624) : const Color(0xFFF5F4ED);
  final card = dark ? t.surfDark : t.cream;
  final line = dark ? const Color(0xFF3D3D3A) : const Color(0xFFE8E6DC);
  final text = dark ? const Color(0xFFF0EEE6) : const Color(0xFF141413);
  final sub = dark ? const Color(0xFFB0AEA5) : const Color(0xFF5E5D59);
  final accent = dark ? const Color(0xFFD97757) : const Color(0xFFC96442);
  final scheme =
      ColorScheme.fromSeed(
        seedColor: const Color(0xFFC96442),
        brightness: b,
      ).copyWith(
        primary: accent,
        onPrimary: Colors.white,
        primaryContainer: dark ? const Color(0xFF4A3028) : t.peach,
        onPrimaryContainer: dark ? t.peach : const Color(0xFF9A4632),
        secondary: sub,
        secondaryContainer: dark ? const Color(0xFF3A3936) : t.lavender,
        onSecondaryContainer: text,
        surface: bg,
        onSurface: text,
        onSurfaceVariant: sub,
        surfaceContainerLowest: card,
        surfaceContainerLow: card,
        surfaceContainer: dark
            ? const Color(0xFF2B2B29)
            : const Color(0xFFF0EEE6),
        surfaceContainerHigh: dark ? const Color(0xFF353533) : t.lavender,
        surfaceContainerHighest: dark
            ? const Color(0xFF3A3A37)
            : const Color(0xFFE3E0D5),
        outline: dark ? const Color(0xFF6B6A65) : const Color(0xFF87867F),
        outlineVariant: line,
        error: const Color(0xFFB53333),
        surfaceTint: Colors.transparent,
      );
  return Look(
    brightness: b,
    bg: bg,
    card: card,
    side: dark ? const Color(0xFF1F1E1D) : const Color(0xFFEFEDE4),
    line: line,
    text: text,
    sub: sub,
    hint: dark ? const Color(0xFF8A8983) : const Color(0xFF87867F),
    focus: dark ? const Color(0xFF6B6A65) : const Color(0xFFC2C0B6),
    accent: accent,
    onAccent: Colors.white,
    snackBg: dark ? const Color(0xFFF0EEE6) : const Color(0xFF30302E),
    snackFg: dark ? const Color(0xFF141413) : const Color(0xFFF0EEE6),
    scheme: scheme,
    tints: dark ? Tints.warmDark : Tints.warmLight,
  );
}

// ---------------- 种子色（壁纸取色 / 自选色）：Material 3 自动配色 ----------------

/// 把颜色压深到能压白字（对比度 3.2 以上），色相不变
Color _forWhite(Color c) {
  var h = HSLColor.fromColor(c);
  while (h.lightness > 0.05 &&
      1.05 / (h.toColor().computeLuminance() + 0.05) < 3.2) {
    h = h.withLightness(h.lightness - 0.02);
  }
  return h.toColor();
}

Color _turn(Color c, double deg) {
  final h = HSLColor.fromColor(c);
  return h.withHue((h.hue + deg) % 360).toColor();
}

Look _seeded(Color seed, Brightness b) {
  final dark = b == Brightness.dark;
  final s = ColorScheme.fromSeed(seedColor: seed, brightness: b);
  // 装饰色取亮色方案的中间调，亮暗模式一致，压白字也清楚（和暖纸的做法一样）
  final l = dark ? ColorScheme.fromSeed(seedColor: seed) : s;
  final card = dark ? s.surfaceContainer : s.surfaceContainerLowest;
  final lightCard = l.surfaceContainerLowest;
  final darkCard = dark
      ? card
      : ColorScheme.fromSeed(
          seedColor: seed,
          brightness: Brightness.dark,
        ).surfaceContainer;
  final tints = Tints(
    terracotta: l.primary,
    indigo: l.primary,
    indigoLight: Color.lerp(l.primary, Colors.white, 0.22)!,
    plum: l.tertiary,
    slate: l.secondary,
    graphite: Color.lerp(l.onSurfaceVariant, Colors.black, 0.25)!,
    needle: l.primary,
    peach: l.primaryContainer,
    lavender: l.secondaryContainer,
    mint: l.tertiaryContainer,
    lemon: Color.lerp(l.tertiaryContainer, const Color(0xFFFFE9A8), 0.55)!,
    sky: l.surfaceContainerHighest,
    rose: l.errorContainer,
    cream: lightCard,
    surfDark: darkCard,
    sheet: card,
    band: dark ? s.secondaryContainer : l.secondaryContainer,
    // M3 会把种子色调灰；渐变直接用种子色本人，挑粉色就是粉色
    candyA: _turn(seed, 22),
    candyB: seed,
    deepA: _forWhite(_turn(seed, 22)),
    deepB: _forWhite(_turn(seed, -8)),
  );
  return Look(
    brightness: b,
    bg: s.surface,
    card: card,
    side: dark ? s.surfaceContainerLowest : s.surfaceContainer,
    line: s.outlineVariant,
    text: s.onSurface,
    sub: s.onSurfaceVariant,
    hint: s.outline,
    focus: s.outline,
    accent: s.primary,
    onAccent: s.onPrimary,
    snackBg: s.inverseSurface,
    snackFg: s.onInverseSurface,
    scheme: s.copyWith(
      surfaceContainerLowest: card,
      surfaceContainerLow: card,
      surfaceTint: Colors.transparent,
    ),
    tints: tints,
  );
}

// ---------------- Catppuccin（配色来自 github.com/catppuccin/palette，MIT 许可） ----------------

class _Ctp {
  final Color rosewater,
      pink,
      mauve,
      red,
      maroon,
      peach,
      yellow,
      green,
      teal,
      sky,
      blue,
      lavender;
  final Color text,
      subtext1,
      subtext0,
      overlay2,
      overlay1,
      overlay0,
      surface2,
      surface1,
      surface0;
  final Color base, mantle, crust;
  const _Ctp({
    required this.rosewater,
    required this.pink,
    required this.mauve,
    required this.red,
    required this.maroon,
    required this.peach,
    required this.yellow,
    required this.green,
    required this.teal,
    required this.sky,
    required this.blue,
    required this.lavender,
    required this.text,
    required this.subtext1,
    required this.subtext0,
    required this.overlay2,
    required this.overlay1,
    required this.overlay0,
    required this.surface2,
    required this.surface1,
    required this.surface0,
    required this.base,
    required this.mantle,
    required this.crust,
  });
}

const _latte = _Ctp(
  rosewater: Color(0xFFDC8A78),
  pink: Color(0xFFEA76CB),
  mauve: Color(0xFF8839EF),
  red: Color(0xFFD20F39),
  maroon: Color(0xFFE64553),
  peach: Color(0xFFFE640B),
  yellow: Color(0xFFDF8E1D),
  green: Color(0xFF40A02B),
  teal: Color(0xFF179299),
  sky: Color(0xFF04A5E5),
  blue: Color(0xFF1E66F5),
  lavender: Color(0xFF7287FD),
  text: Color(0xFF4C4F69),
  subtext1: Color(0xFF5C5F77),
  subtext0: Color(0xFF6C6F85),
  overlay2: Color(0xFF7C7F93),
  overlay1: Color(0xFF8C8FA1),
  overlay0: Color(0xFF9CA0B0),
  surface2: Color(0xFFACB0BE),
  surface1: Color(0xFFBCC0CC),
  surface0: Color(0xFFCCD0DA),
  base: Color(0xFFEFF1F5),
  mantle: Color(0xFFE6E9EF),
  crust: Color(0xFFDCE0E8),
);

const _mocha = _Ctp(
  rosewater: Color(0xFFF5E0DC),
  pink: Color(0xFFF5C2E7),
  mauve: Color(0xFFCBA6F7),
  red: Color(0xFFF38BA8),
  maroon: Color(0xFFEBA0AC),
  peach: Color(0xFFFAB387),
  yellow: Color(0xFFF9E2AF),
  green: Color(0xFFA6E3A1),
  teal: Color(0xFF94E2D5),
  sky: Color(0xFF89DCEB),
  blue: Color(0xFF89B4FA),
  lavender: Color(0xFFB4BEFE),
  text: Color(0xFFCDD6F4),
  subtext1: Color(0xFFBAC2DE),
  subtext0: Color(0xFFA6ADC8),
  overlay2: Color(0xFF9399B2),
  overlay1: Color(0xFF7F849C),
  overlay0: Color(0xFF6C7086),
  surface2: Color(0xFF585B70),
  surface1: Color(0xFF45475A),
  surface0: Color(0xFF313244),
  base: Color(0xFF1E1E2E),
  mantle: Color(0xFF181825),
  crust: Color(0xFF11111B),
);

Look _catppuccin(Brightness b) {
  final dark = b == Brightness.dark;
  final c = dark ? _mocha : _latte;
  // 亮色：mantle 当底、base 当卡片（卡片比底亮一点，和暖纸一样）；深色：base 当底、surface0 当卡片
  final bg = dark ? c.base : c.mantle;
  final card = dark ? c.surface0 : c.base;
  final side = dark ? c.mantle : c.crust;
  final line = dark ? c.surface1 : c.surface0;
  final onAccent = dark ? c.crust : c.base;
  final scheme = ColorScheme.fromSeed(seedColor: c.mauve, brightness: b)
      .copyWith(
        primary: c.mauve,
        onPrimary: onAccent,
        primaryContainer: Color.lerp(bg, c.mauve, dark ? 0.28 : 0.18),
        onPrimaryContainer: c.text,
        secondary: c.lavender,
        onSecondary: onAccent,
        secondaryContainer: dark ? c.surface1 : c.surface0,
        onSecondaryContainer: c.text,
        tertiary: c.pink,
        onTertiary: onAccent,
        tertiaryContainer: Color.lerp(bg, c.pink, dark ? 0.28 : 0.2),
        onTertiaryContainer: c.text,
        error: c.red,
        onError: onAccent,
        errorContainer: Color.lerp(bg, c.red, dark ? 0.28 : 0.16),
        onErrorContainer: c.text,
        surface: bg,
        onSurface: c.text,
        onSurfaceVariant: c.subtext0,
        surfaceContainerLowest: card,
        surfaceContainerLow: card,
        surfaceContainer: side,
        surfaceContainerHigh: dark ? c.surface1 : c.surface0,
        surfaceContainerHighest: dark ? c.surface2 : c.surface1,
        outline: c.overlay0,
        outlineVariant: line,
        inverseSurface: c.text,
        onInverseSurface: c.base,
        inversePrimary: dark ? _latte.mauve : _mocha.mauve,
        surfaceTint: Colors.transparent,
      );
  // 强调色用 Latte 的（亮暗一致、压白字清楚），浅底色用 Mocha 的粉彩
  final tints = Tints(
    terracotta: _latte.mauve,
    indigo: _latte.mauve,
    indigoLight: _latte.lavender,
    plum: _latte.maroon,
    slate: _latte.overlay2,
    graphite: _latte.text,
    needle: _latte.mauve,
    peach: _mocha.peach,
    lavender: _mocha.lavender,
    mint: _mocha.green,
    lemon: _mocha.yellow,
    sky: _mocha.sky,
    rose: _mocha.red,
    cream: _latte.base,
    surfDark: _mocha.surface0,
    sheet: card,
    band: dark ? c.surface1 : _mocha.lavender,
  );
  return Look(
    brightness: b,
    bg: bg,
    card: card,
    side: side,
    line: line,
    text: c.text,
    sub: c.subtext0,
    hint: c.overlay1,
    focus: c.overlay2,
    accent: c.mauve,
    onAccent: onAccent,
    snackBg: c.text,
    snackFg: c.base,
    scheme: scheme,
    tints: tints,
  );
}

// ---------------- 纯黑：在任何风格的深色上把底压成黑 ----------------

Look _black(Look l) {
  Color dim(Color c, double keep) => Color.lerp(Colors.black, c, keep)!;
  final card = dim(l.card, 0.5);
  final s = l.scheme;
  return Look(
    brightness: l.brightness,
    bg: Colors.black,
    card: card,
    side: Colors.black,
    line: dim(l.line, 0.75),
    text: l.text,
    sub: l.sub,
    hint: l.hint,
    focus: l.focus,
    accent: l.accent,
    onAccent: l.onAccent,
    snackBg: l.snackBg,
    snackFg: l.snackFg,
    scheme: s.copyWith(
      surface: Colors.black,
      surfaceDim: Colors.black,
      surfaceContainerLowest: card,
      surfaceContainerLow: card,
      surfaceContainer: dim(s.surfaceContainer, 0.55),
      surfaceContainerHigh: dim(s.surfaceContainerHigh, 0.65),
      surfaceContainerHighest: dim(s.surfaceContainerHighest, 0.75),
      outlineVariant: dim(l.line, 0.75),
    ),
    tints: l.tints.copyWith(
      surfDark: card,
      sheet: card,
      band: dim(l.tints.band, 0.6),
    ),
  );
}
