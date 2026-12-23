// v1.4：电脑版（Windows 10 / 11）和手机版共用一套代码，这里统一判断在哪儿跑。
import 'dart:io';

import 'package:flutter/foundation.dart';

class Plat {
  Plat._();

  /// 是不是电脑版。只认 Windows：测试在 Linux 上跑，仍按手机逻辑走；测试里可以手动改
  static bool desktop = !kIsWeb && Platform.isWindows;

  /// 电脑版不带的 AI 工具：自动 / 批量点赞投币、巡检、改巡检名单、发私信、批量 @。
  /// 这些会替账号批量互动，电脑版不做
  static const desktopSkipTools = {
    'like',
    'coin',
    'patrol',
    'manage_ups',
    'dm_send',
    'at_users',
  };

  /// 提示里的手机话换成电脑话：长按 → 右键，手机里 → 电脑里
  static String words(String s) => !desktop
      ? s
      : s
            .replaceAll('长按', '右键')
            .replaceAll('这台手机', '这台电脑')
            .replaceAll('手机里', '电脑里');

  /// Windows 路径统一成正斜杠：代码里到处用 '/' 拼路径、取文件名，Windows 本身也认正斜杠
  static String norm(String p) => p.replaceAll('\\', '/');

  /// 给资源管理器用的反斜杠路径
  static String winPath(String p) => p.replaceAll('/', '\\');
}
