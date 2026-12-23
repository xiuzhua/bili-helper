// 从封面里取颜色：正在听、歌单头图、迷你播放条都靠它上色。
// 图只解码成几十像素的小图，在 Dart 里糊好、压好明暗再放大铺底。
// 画的时候就是贴一张不透明的小图，没有实时模糊，老手机也不费电。
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'media.dart' show httpsUrl;
import 'song_meta.dart';

/// 封面 → 图片。本机文件直接读；网上的先用本机缓存；都没有返回 null
ImageProvider? coverProvider(String c) {
  if (c.isEmpty) return null;
  if (c.startsWith('http') || c.startsWith('//')) {
    final local = CoverCache.cachedSync(c);
    if (local != null) return FileImage(File(local));
    return NetworkImage(CoverCache.small(httpsUrl(c)));
  }
  return File(c).existsSync() ? FileImage(File(c)) : null;
}

/// 大封面用的清楚一点的图。本机存的是 480 宽的缩略图，铺满手机会糊；
/// 不是 B站 图床的、本机图片的返回 null，照 [coverProvider] 的用
ImageProvider? coverBig(String c) {
  if (!c.startsWith('http') && !c.startsWith('//')) return null;
  final u = httpsUrl(c);
  if (!(Uri.tryParse(u)?.host ?? '').endsWith('hdslb.com') || u.contains('@'))
    return null;
  return NetworkImage('$u@1080w.jpg');
}

/// 亮度（0 黑 ～ 1 白），算对比度用
double lumOf(Color c) => c.computeLuminance();

double contrastOf(Color a, Color b) {
  final x = lumOf(a), y = lumOf(b);
  return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
}

/// 一套从封面来的颜色。底色的亮暗有上下限，字和按钮按这个限度挑，保证看得清
@immutable
class Tone {
  final Brightness brightness;

  /// 底图上半截、下半截的大致颜色
  final Color top, bottom;

  /// 主要文字、次要文字
  final Color on, sub;

  /// 按钮、进度条
  final Color accent, onAccent;
  const Tone({
    required this.brightness,
    required this.top,
    required this.bottom,
    required this.on,
    required this.sub,
    required this.accent,
    required this.onAccent,
  });

  /// 底图最亮（深色）/ 最暗（浅色）能到多少
  static const darkMax = 0.10, lightMin = 0.70;

  bool get dark => brightness == Brightness.dark;
  Color get track => on.withValues(alpha: dark ? 0.20 : 0.16);
  Color get chip => on.withValues(alpha: dark ? 0.10 : 0.07);

  factory Tone.of(Color seed, Brightness b, {bool black = false}) {
    final h = HSLColor.fromColor(seed);
    final s = h.saturation;
    // 黑白灰的封面就老老实实用灰的，别硬加颜色
    final vivid = s < 0.08 ? s : math.max(s, 0.18);
    Color hsl(double sat, double l) => HSLColor.fromAHSL(
      1,
      h.hue,
      sat.clamp(0.0, 1.0),
      l.clamp(0.0, 1.0),
    ).toColor();
    // 一点点调亮 / 调暗，直到够清楚
    Color until(
      double sat,
      double from,
      double step,
      bool Function(double) ok,
    ) {
      var l = from;
      for (var i = 0; i < 40 && l > 0.02 && l < 0.98; i++) {
        final c = hsl(sat, l);
        if (ok(lumOf(c))) return c;
        l += step;
      }
      return hsl(sat, l);
    }

    if (b == Brightness.dark) {
      return Tone(
        brightness: b,
        top: hsl(math.min(s, 0.5), black ? 0.10 : 0.20),
        bottom: black ? Colors.black : hsl(math.min(s, 0.36), 0.075),
        on: hsl(math.min(s, 0.35), 0.96),
        sub: until(math.min(s, 0.24), 0.80, 0.01, (y) => y >= 0.63),
        accent: until(math.min(vivid, 0.86), 0.66, 0.01, (y) => y >= 0.48),
        onAccent: hsl(math.min(s, 0.6), 0.10),
      );
    }
    return Tone(
      brightness: b,
      top: hsl(math.min(s, 0.6), 0.86),
      bottom: hsl(math.min(s, 0.42), 0.955),
      on: hsl(math.min(s, 0.42), 0.11),
      sub: until(math.min(s, 0.24), 0.40, -0.01, (y) => y <= 0.112),
      accent: until(math.min(vivid, 0.74), 0.44, -0.01, (y) => y <= 0.115),
      onAccent: Colors.white,
    );
  }

  /// 换上这套颜色的主题：里面的按钮、菜单、底部弹窗都跟着变
  ThemeData theme(ThemeData base) {
    final cs = base.colorScheme;
    final sheet = dark
        ? Color.lerp(bottom, top, 0.42)!
        : Color.lerp(bottom, Colors.white, 0.35)!;
    final hi = Color.alphaBlend(chip, sheet);
    final scheme = cs.copyWith(
      primary: accent,
      onPrimary: onAccent,
      secondary: accent,
      onSecondary: onAccent,
      secondaryContainer: hi,
      onSecondaryContainer: on,
      surface: bottom,
      onSurface: on,
      onSurfaceVariant: sub,
      surfaceContainerLowest: sheet,
      surfaceContainerLow: sheet,
      surfaceContainer: sheet,
      surfaceContainerHigh: hi,
      surfaceContainerHighest: hi,
      outline: sub,
      outlineVariant: track,
    );
    return base.copyWith(
      colorScheme: scheme,
      scaffoldBackgroundColor: bottom,
      iconTheme: base.iconTheme.copyWith(color: on),
      textTheme: base.textTheme.apply(bodyColor: on, displayColor: on),
      listTileTheme: base.listTileTheme.copyWith(iconColor: on, textColor: on),
      dividerColor: track,
      splashColor: on.withValues(alpha: 0.08),
      highlightColor: on.withValues(alpha: 0.05),
      bottomSheetTheme: base.bottomSheetTheme.copyWith(
        backgroundColor: sheet,
        modalBackgroundColor: sheet,
        dragHandleColor: sub,
      ),
      popupMenuTheme: base.popupMenuTheme.copyWith(
        color: hi,
        textStyle: base.textTheme.bodyLarge?.copyWith(color: on, fontSize: 15),
        labelTextStyle: WidgetStatePropertyAll(
          base.textTheme.bodyLarge?.copyWith(color: on, fontSize: 15),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(foregroundColor: accent),
      ),
      progressIndicatorTheme: base.progressIndicatorTheme.copyWith(
        color: accent,
        linearTrackColor: track,
      ),
    );
  }

  @override
  bool operator ==(Object o) =>
      o is Tone &&
      o.brightness == brightness &&
      o.top == top &&
      o.bottom == bottom &&
      o.accent == accent;
  @override
  int get hashCode => Object.hash(brightness, top, bottom, accent);
}

/// 一张封面读出来的东西：主色、宽高比、糊好的小图
class CoverInk {
  static const w = 36, h = 64;
  final Color seed;
  final double aspect;
  final Float32List _px; // w * h * 3，已经糊过，0～1
  CoverInk._(this.seed, this.aspect, this._px);

  final _made = <String, Future<ui.Image>>{};
  final _done = <String, ui.Image>{};

  static String _key(Brightness b, bool black, Color? fade) =>
      '${b.name}|$black|${fade?.toARGB32() ?? 0}';

  /// 铺满整页的底图。[fade] = 往下渐变成哪个颜色；不写就用 [Tone.bottom]
  ui.Image? backdropNow(Brightness b, {bool black = false, Color? fade}) =>
      _done[_key(b, black, fade)];

  Future<ui.Image> backdrop(Brightness b, {bool black = false, Color? fade}) {
    final k = _key(b, black, fade);
    return _made[k] ??= _compose(b, black, fade).then((im) => _done[k] = im);
  }

  Future<ui.Image> _compose(Brightness b, bool black, Color? fade) {
    final dark = b == Brightness.dark;
    final end = fade ?? Tone.of(seed, b, black: black).bottom;
    final out = Uint8List(w * h * 4);
    var i = 0, o = 0;
    for (var y = 0; y < h; y++) {
      final t = y / (h - 1);
      // 上面是封面的颜色，过了一半慢慢沉进底色
      final raw = fade == null ? (t - 0.30) / 0.62 : t / 0.96;
      final k = raw.clamp(0.0, 1.0);
      final mix = k * k * (3 - 2 * k);
      for (var x = 0; x < w; x++) {
        var c = _tame(_px[i], _px[i + 1], _px[i + 2], dark, black);
        c = Color.lerp(c, end, fade == null ? mix : 0.16 + 0.84 * mix)!;
        out[o] = (c.r * 255).round();
        out[o + 1] = (c.g * 255).round();
        out[o + 2] = (c.b * 255).round();
        out[o + 3] = 255;
        i += 3;
        o += 4;
      }
    }
    final done = Completer<ui.Image>();
    ui.decodeImageFromPixels(out, w, h, ui.PixelFormat.rgba8888, done.complete);
    return done.future;
  }

  /// 把颜色压进「上面写字看得清」的亮度范围
  static Color _tame(double r, double g, double b, bool dark, bool black) {
    final hsl = HSLColor.fromColor(
      Color.from(alpha: 1, red: r, green: g, blue: b),
    );
    final l = hsl.lightness;
    final want = dark
        ? (black ? 0.02 + 0.20 * l : 0.10 + 0.28 * l)
        : 0.76 + 0.17 * l;
    var c = hsl
        .withLightness(want)
        .withSaturation(
          (hsl.saturation * (dark ? 0.96 : 0.9)).clamp(0.0, dark ? 0.72 : 0.86),
        )
        .toColor();
    var y = lumOf(c);
    for (var n = 0; n < 24; n++) {
      if (dark ? y <= Tone.darkMax : y >= Tone.lightMin) break;
      c = Color.lerp(c, dark ? Colors.black : Colors.white, 0.10)!;
      y = lumOf(c);
    }
    return c;
  }

  /// 没有封面：用主题色变几个相近的颜色出来
  factory CoverInk.plain(Color seed) {
    final hsl = HSLColor.fromColor(seed);
    final a = hsl.toColor();
    final b = hsl.withHue((hsl.hue + 28) % 360).toColor();
    final c = hsl
        .withHue((hsl.hue + 332) % 360)
        .withLightness((hsl.lightness * 0.7).clamp(0.0, 1.0))
        .toColor();
    final px = Float32List(w * h * 3);
    var o = 0;
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final u = x / w, v = y / h;
        final m = Color.lerp(
          Color.lerp(a, b, u)!,
          c,
          (v * 1.2).clamp(0.0, 1.0),
        )!;
        px[o++] = m.r;
        px[o++] = m.g;
        px[o++] = m.b;
      }
    }
    return CoverInk._(seed, 1.6, px);
  }

  /// [rgba] 是 [iw]×[ih] 的小图
  factory CoverInk.fromPixels(Uint8List rgba, int iw, int ih, double aspect) {
    // 主色：按色相分 24 档，又艳又不太亮不太暗的算得多
    final wt = List.filled(24, 0.0),
        hr = List.filled(24, 0.0),
        hg = List.filled(24, 0.0),
        hb = List.filled(24, 0.0);
    var ar = 0.0, ag = 0.0, ab = 0.0, colorful = 0.0;
    final n = iw * ih;
    for (var i = 0; i < n; i++) {
      final r = rgba[i * 4] / 255,
          g = rgba[i * 4 + 1] / 255,
          b = rgba[i * 4 + 2] / 255;
      ar += r;
      ag += g;
      ab += b;
      final mx = math.max(r, math.max(g, b)), mn = math.min(r, math.min(g, b));
      final d = mx - mn;
      if (d < 0.06) continue;
      final l = (mx + mn) / 2;
      double h;
      if (mx == r) {
        h = ((g - b) / d) % 6;
      } else if (mx == g) {
        h = (b - r) / d + 2;
      } else {
        h = (r - g) / d + 4;
      }
      final bin = (h * 4).floor() % 24;
      final k = d * (1 - (2 * l - 1).abs() * 0.8);
      wt[bin] += k;
      hr[bin] += r * k;
      hg[bin] += g * k;
      hb[bin] += b * k;
      colorful += k;
    }
    var best = 0;
    var top = -1.0;
    for (var i = 0; i < 24; i++) {
      final v = wt[i] + 0.5 * (wt[(i + 1) % 24] + wt[(i + 23) % 24]);
      if (v > top) {
        top = v;
        best = i;
      }
    }
    final avg = Color.from(alpha: 1, red: ar / n, green: ag / n, blue: ab / n);
    final seed = colorful / n < 0.02 || wt[best] <= 0
        ? HSLColor.fromColor(avg)
              .withSaturation(
                math.min(HSLColor.fromColor(avg).saturation, 0.12),
              )
              .toColor()
        : Color.from(
            alpha: 1,
            red: hr[best] / wt[best],
            green: hg[best] / wt[best],
            blue: hb[best] / wt[best],
          );
    // 缩放到 36×64（中间裁一条竖的），再糊三遍
    var px = Float32List(w * h * 3);
    final crop = math.min(iw.toDouble(), ih * 0.9), x0 = (iw - crop) / 2;
    var o = 0;
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final sx = (x0 + x / (w - 1) * (crop - 1)).round().clamp(0, iw - 1);
        final sy = (y / (h - 1) * (ih - 1)).round().clamp(0, ih - 1);
        final s = (sy * iw + sx) * 4;
        px[o++] = rgba[s] / 255;
        px[o++] = rgba[s + 1] / 255;
        px[o++] = rgba[s + 2] / 255;
      }
    }
    for (var k = 0; k < 3; k++) {
      px = _box(px, 6, true);
      px = _box(px, 8, false);
    }
    return CoverInk._(seed, aspect, px);
  }

  static Float32List _box(Float32List a, int r, bool across) {
    final out = Float32List(a.length);
    final len = across ? w : h, lines = across ? h : w;
    int at(int line, int i) => (across ? line * w + i : i * w + line) * 3;
    for (var ln = 0; ln < lines; ln++) {
      for (var c = 0; c < 3; c++) {
        var sum = 0.0;
        for (var i = -r; i <= r; i++) {
          sum += a[at(ln, i.clamp(0, len - 1)) + c];
        }
        for (var i = 0; i < len; i++) {
          out[at(ln, i) + c] = sum / (2 * r + 1);
          sum +=
              a[at(ln, math.min(i + r + 1, len - 1)) + c] -
              a[at(ln, math.max(i - r, 0)) + c];
        }
      }
    }
    return out;
  }

  // ---------------- 缓存 ----------------

  static final _cache = <String, CoverInk>{};
  static final _busy = <String, Future<CoverInk?>>{};

  static CoverInk? peek(String cover) => _cache[cover];

  static Future<CoverInk?> load(String cover) {
    final hit = _cache.remove(cover);
    if (hit != null) {
      _cache[cover] = hit; // 挪到最后，算最近用过
      return Future.value(hit);
    }
    final p = coverProvider(cover);
    if (p == null) return Future.value(null);
    return _busy[cover] ??= _read(p).then((ink) {
      _busy.remove(cover);
      if (ink != null) {
        _cache[cover] = ink;
        while (_cache.length > 48) {
          _cache.remove(_cache.keys.first);
        }
      }
      return ink;
    });
  }

  static Future<CoverInk?> _read(ImageProvider p) {
    final done = Completer<CoverInk?>();
    final st = ResizeImage(p, width: 72).resolve(ImageConfiguration.empty);
    late ImageStreamListener l;
    l = ImageStreamListener(
      (info, _) async {
        st.removeListener(l);
        try {
          final im = info.image;
          final d = await im.toByteData(format: ui.ImageByteFormat.rawRgba);
          final iw = im.width, ih = im.height;
          info.dispose();
          if (!done.isCompleted) {
            done.complete(
              d == null
                  ? null
                  : CoverInk.fromPixels(
                      d.buffer.asUint8List(),
                      iw,
                      ih,
                      iw / ih,
                    ),
            );
          }
        } catch (_) {
          if (!done.isCompleted) done.complete(null);
        }
      },
      onError: (_, _) {
        st.removeListener(l);
        if (!done.isCompleted) done.complete(null);
      },
    );
    st.addListener(l);
    return done.future;
  }
}

/// 读封面的颜色，读好了重画。没读好之前先用上一首的，免得闪
class ToneBuilder extends StatefulWidget {
  final String cover;

  /// 底图往下渐变成哪个颜色（页头用）；空 = 渐变成封面的深 / 浅底色
  final Color? fade;
  final Widget Function(
    BuildContext context,
    Tone tone,
    ui.Image? backdrop,
    double aspect,
  )
  builder;
  const ToneBuilder({
    super.key,
    required this.cover,
    this.fade,
    required this.builder,
  });
  @override
  State<ToneBuilder> createState() => _ToneBuilderState();
}

class _ToneBuilderState extends State<ToneBuilder> {
  CoverInk? _ink;
  ui.Image? _image;
  String _k = '';
  int _seq = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _load();
  }

  @override
  void didUpdateWidget(ToneBuilder old) {
    super.didUpdateWidget(old);
    _load();
  }

  (Brightness, bool) get _mode {
    final th = Theme.of(context);
    return (
      th.brightness,
      th.brightness == Brightness.dark &&
          th.scaffoldBackgroundColor.computeLuminance() < 0.002,
    );
  }

  void _load() {
    final (b, black) = _mode;
    final seed = Theme.of(context).colorScheme.primary;
    final k =
        '${widget.cover}|${b.name}|$black|${widget.fade?.toARGB32()}|${widget.cover.isEmpty ? seed.toARGB32() : 0}';
    if (k == _k) return;
    _k = k;
    final my = ++_seq;
    final now = CoverInk.peek(widget.cover);
    if (now != null) {
      final im = now.backdropNow(b, black: black, fade: widget.fade);
      if (im != null) {
        _ink = now;
        _image = im;
        return;
      }
    }
    () async {
      final ink = await CoverInk.load(widget.cover) ?? CoverInk.plain(seed);
      final im = await ink.backdrop(b, black: black, fade: widget.fade);
      if (!mounted || my != _seq) return;
      setState(() {
        _ink = ink;
        _image = im;
      });
    }();
  }

  @override
  Widget build(BuildContext context) {
    final (b, black) = _mode;
    final ink = _ink ?? CoverInk.peek(widget.cover);
    final seed = ink?.seed ?? Theme.of(context).colorScheme.primary;
    return widget.builder(
      context,
      Tone.of(seed, b, black: black),
      _image,
      ink?.aspect ?? 1.6,
    );
  }
}

/// 把底图铺满。换歌时淡过去
class ToneBackdrop extends StatelessWidget {
  final ui.Image? image;
  final Color color;
  const ToneBackdrop({super.key, required this.image, required this.color});

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
    return RepaintBoundary(
      child: ColoredBox(
        color: color,
        child: AnimatedSwitcher(
          duration: Duration(milliseconds: still ? 0 : 620),
          layoutBuilder: (cur, prev) =>
              Stack(fit: StackFit.expand, children: [...prev, ?cur]),
          child: image == null
              ? const SizedBox.expand()
              : RawImage(
                  key: ObjectKey(image),
                  image: image,
                  fit: BoxFit.fill,
                  width: double.infinity,
                  height: double.infinity,
                  filterQuality: FilterQuality.medium,
                ),
        ),
      ),
    );
  }
}
