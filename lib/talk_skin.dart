// 悬浮窗和主界面长得一样：把「外观」里选的东西装成一份能传过去的 JSON，那头再照着搭主题。
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_font.dart';
import 'bigfish.dart';
import 'catfood.dart';
import 'store.dart';
import 'talk.dart';
import 'theme_ctl.dart';
import 'ui.dart';

class TalkSkin {
  TalkSkin._();

  static Map<String, Object?> pack() {
    final t = ThemeCtl.I, p = t.prefs;
    return {
      'style': p.style.name,
      'mode': p.mode.name,
      'black': p.pureBlack,
      'seed': p.seed.toARGB32(),
      'wall': t.wallpaper?.toARGB32(),
      'font': AppFont.family.isEmpty ? '' : Store.I.fontPath,
    };
  }

  static ThemeMode modeOf(Map<String, Object?> m) =>
      ThemeMode.values.asNameMap()['${m['mode']}'] ?? ThemeMode.system;

  static ThemeData theme(Map<String, Object?> m, Brightness b) => appTheme(
    b,
    prefs: ThemePrefs(
      style: AppStyle.parse('${m['style'] ?? ''}'),
      mode: modeOf(m),
      pureBlack: m['black'] == true,
      seed: m['seed'] is int ? Color(m['seed']! as int) : kBiliPink,
    ),
    wallpaper: m['wall'] is int ? Color(m['wall']! as int) : null,
  );

  /// 看板娘跟着主界面走（悬浮窗那头读不到设置，照传过来的摆）
  static void mascot(TalkVm v) {
    if (CatFood.mode.value != (v.cat && !v.fish)) {
      CatFood.mode.value = v.cat && !v.fish;
    }
    if (BigFish.mode.value != v.fish) BigFish.mode.value = v.fish;
  }

  static String _font = '';

  /// 自选字体在悬浮窗里也要用上。返回 true = 换了，要重画
  static Future<bool> font(Map<String, Object?> m) async {
    final p = '${m['font'] ?? ''}';
    if (p == _font) return false;
    _font = p;
    if (p.isEmpty) {
      AppFont.family = '';
      return true;
    }
    try {
      final b = await File(p).readAsBytes();
      final fam = 'TalkFont${b.length}';
      await (FontLoader(
        fam,
      )..addFont(Future.value(ByteData.sublistView(b)))).load();
      AppFont.family = fam;
      return true;
    } catch (_) {
      return false; // 用默认字体
    }
  }
}
