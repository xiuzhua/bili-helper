// v1.4：电脑版（Windows 10 / 11）和手机版共用一套代码，这里统一判断在哪儿跑。
import 'dart:io';

import 'package:flutter/foundation.dart';

class Plat {
  Plat._();

  /// 是不是电脑版。只认 Windows：测试在 Linux 上跑，仍按手机逻辑走；测试里可以手动改
  static bool desktop = !kIsWeb && Platform.isWindows;

  /// 是不是 iPhone / iPad。测试里可以手动改。[desktop] 和 [ios] 都是 false 就是安卓
  static bool ios = !kIsWeb && Platform.isIOS;

  /// 替账号批量互动的那几样（见 [desktopSkipTools]）只有安卓版有，电脑版、iPhone 版都不带
  static bool get noBulk => desktop || ios;

  /// 电脑版、iPhone 版不带的 AI 工具：自动 / 批量点赞投币、巡检、改巡检名单、发私信、批量 @。
  /// 这些会替账号批量互动，新做的版本都不做
  static const desktopSkipTools = {
    'like',
    'coin',
    'patrol',
    'manage_ups',
    'dm_send',
    'at_users',
  };

  /// 这台设备上不给 AI 的工具。iPhone 上还少两样：成批发评论（任务队列不收，
  /// 点了确认也发不出去）、看 @ 名单（没有地方建名单）。回复单条评论照样能用
  static bool skips(String tool) =>
      noBulk && desktopSkipTools.contains(tool) ||
      ios && (tool == 'comment' || tool == 'at_lists');

  /// 提示里的手机话换成电脑话：长按 → 右键，手机里 → 电脑里；iPhone 上只换指名道姓的那句
  static String words(String s) => !desktop
      ? (ios
            ? s
                  .replaceAll(RegExp('这台手机(?=[一-龥])'), '这台 iPhone ')
                  .replaceAll('这台手机', '这台 iPhone')
            : s)
      : s
            .replaceAll('长按', '右键')
            .replaceAll('这台手机', '这台电脑')
            .replaceAll('手机里', '电脑里');

  /// 文件写不进去时说的话。iPhone 没有存储权限这回事，写不进多半是满了
  static String get cantSave => ios ? '没存上，看看手机空间是不是满了' : '没有存储权限，没存上';

  /// Windows 路径统一成正斜杠：代码里到处用 '/' 拼路径、取文件名，Windows 本身也认正斜杠
  static String norm(String p) => p.replaceAll('\\', '/');

  /// 给资源管理器用的反斜杠路径
  static String winPath(String p) => p.replaceAll('/', '\\');
}
