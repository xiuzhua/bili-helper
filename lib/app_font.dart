// v1.2.0：自定义字体。用户从手机里选一个 .ttf / .otf，复制到 App 私有目录，整个 App 都换成它。
// 字体文件只在用户自己的手机上，不打包进 App、不进代码库（有些字体不允许再分发）。
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'store.dart';
import 'theme_ctl.dart';

class AppFont {
  AppFont._();

  /// 当前生效的字体家族名；空 = 默认字体（西文 Noto Serif + 中文思源宋体，都是 OFL 开源字体）
  static String family = '';
  static int _seq = 0;

  /// 启动时把上次选的字体载进来；文件没了就退回默认
  static Future<void> load() async {
    final p = Store.I.fontPath;
    if (p.isEmpty) return;
    try {
      await _register(p);
    } catch (e) {
      family = '';
      Store.I.fontPath = '';
      await Store.I.addLog('自定义字体载入失败，已换回默认：$e');
    }
  }

  /// 看头几个字节是不是字体文件（TrueType / OpenType / 字体集合）
  static bool looksLikeFont(Uint8List b) {
    if (b.length < 12) return false;
    final tag = String.fromCharCodes(b.sublist(0, 4));
    return tag == 'OTTO' ||
        tag == 'true' ||
        tag == 'ttcf' ||
        (b[0] == 0 && b[1] == 1 && b[2] == 0 && b[3] == 0);
  }

  static Future<void> _register(String path) async {
    final bytes = await File(path).readAsBytes();
    if (!looksLikeFont(bytes)) throw const FormatException('不是 TTF / OTF 字体文件');
    // 同一个家族名不能重复注册，每次换个名字
    final fam = 'UserFont${++_seq}';
    final l = FontLoader(fam)
      ..addFont(Future.value(ByteData.sublistView(bytes)));
    await l.load();
    family = fam;
  }

  /// 换成用户选的字体：存进私有目录 → 载入 → 刷新主题。返回字体文件名
  static Future<String> install(Uint8List bytes, String name) async {
    if (!looksLikeFont(bytes)) throw const FormatException('不是 TTF / OTF 字体文件');
    final dir = Directory(
      '${(await getApplicationSupportDirectory()).path}/fonts',
    );
    await dir.create(recursive: true);
    final ext = name.toLowerCase().endsWith('.otf') ? 'otf' : 'ttf';
    final dst =
        '${dir.path}/custom_${DateTime.now().millisecondsSinceEpoch}.$ext';
    await File(dst).writeAsBytes(bytes);
    try {
      await _register(dst);
    } catch (_) {
      await _rm(dst);
      rethrow;
    }
    final old = Store.I.fontPath;
    Store.I.fontPath = dst;
    Store.I.fontName = name;
    if (old.isNotEmpty && old != dst) await _rm(old);
    ThemeCtl.I.refresh();
    return name;
  }

  static Future<void> _rm(String p) async {
    try {
      await File(p).delete();
    } catch (_) {}
  }

  /// 换回默认字体（删掉复制进来的文件）
  static Future<void> reset() async {
    final old = Store.I.fontPath;
    Store.I.fontPath = '';
    Store.I.fontName = '';
    family = '';
    if (old.isNotEmpty) await _rm(old);
    ThemeCtl.I.refresh();
  }
}
