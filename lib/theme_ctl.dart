// 主题设置：读写本地设置、取壁纸主色，变了就通知 MaterialApp 重建。
import 'dart:async';

// 整个项目都还用 material.dart（Flutter 3.47 起标了弃用），等统一迁到 material_ui 再一起换
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'native.dart';
import 'plat.dart';
import 'store.dart';
import 'theme.dart';
import 'ui.dart' show appTheme;

class ThemeCtl extends ChangeNotifier with WidgetsBindingObserver {
  ThemeCtl._();
  static final I = ThemeCtl._();

  ThemePrefs _prefs = const ThemePrefs();
  ThemePrefs get prefs => _prefs;

  /// 系统壁纸主色；null = 还没取 / 系统不支持（安卓 8.0 及以下、部分定制系统）
  Color? wallpaper;

  /// system = 安卓 12+ 系统取色；wallpaper = 安卓 8.1 ~ 11 从壁纸算的
  String wallpaperSource = '';

  /// 取过一次壁纸色了（用来区分「还在取」和「拿不到」）
  bool wallpaperChecked = false;

  bool _observing = false;

  /// App 启动时调一次（Store 初始化之后）
  Future<void> load() async {
    final st = Store.I;
    // v1.8 新前端：第一次打开时，从没换过风格的（存的是老默认「暖纸」或什么都没存）换成「橘猫」。
    // 只做一次；换过壁纸取色 / 自选色 / Catppuccin 的不动，想换回暖纸在外观里点一下就行
    if (!st.flag('miaoSkin')) {
      await st.setFlag('miaoSkin', true);
      final old = st.str('themeStyle');
      if (old.isEmpty || old == AppStyle.warm.name) {
        await st.setStr('themeStyle', AppStyle.miao.name);
      }
    }
    _prefs = ThemePrefs(
      style: fit(AppStyle.parse(st.str('themeStyle'))),
      mode: parseThemeMode(st.str('themeMode')),
      pureBlack: st.flag('pureBlack'),
      seed: _parseSeed(st.str('themeSeed')),
    );
    if (!_observing) {
      WidgetsBinding.instance.addObserver(this);
      _observing = true;
    }
    if (_prefs.style == AppStyle.wallpaper) {
      // 首帧前等一小会儿，免得先闪一下自选色；拿不到也不卡启动
      await refreshWallpaper().timeout(
        const Duration(milliseconds: 800),
        onTimeout: () {},
      );
    }
  }

  /// iPhone 读不到壁纸：从安卓备份里带来的「壁纸取色」换成自选色，颜色和安卓上拿不到壁纸时一样
  static AppStyle fit(AppStyle s) =>
      Plat.ios && s == AppStyle.wallpaper ? AppStyle.custom : s;

  Future<void> update(ThemePrefs p) async {
    if (Plat.ios) p = p.copyWith(style: fit(p.style));
    if (p == _prefs) return;
    _prefs = p;
    notifyListeners();
    final st = Store.I;
    await st.setStr('themeStyle', p.style.name);
    await st.setStr('themeMode', p.mode.name);
    await st.setFlag('pureBlack', p.pureBlack);
    await st.setStr('themeSeed', p.seed.toARGB32().toRadixString(16));
    if (p.style == AppStyle.wallpaper) await refreshWallpaper();
  }

  Future<void> refreshWallpaper() async {
    final r = await Native.wallpaperColor();
    final c = r == null ? null : Color(r.color);
    final changed = !wallpaperChecked || c?.toARGB32() != wallpaper?.toARGB32();
    wallpaper = c;
    wallpaperSource = r?.source ?? '';
    wallpaperChecked = true;
    if (changed) notifyListeners();
  }

  /// 换了壁纸回到 App 时跟着变
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        _prefs.style == AppStyle.wallpaper) {
      unawaited(refreshWallpaper());
    }
  }

  /// v1.2.0：换了字体之类、主题参数没变但要重画
  void refresh() => notifyListeners();

  ThemeData theme(Brightness b) =>
      appTheme(b, prefs: _prefs, wallpaper: wallpaper);

  static Color _parseSeed(String s) {
    final v = int.tryParse(s, radix: 16);
    return v == null ? kBiliPink : Color(v);
  }
}
