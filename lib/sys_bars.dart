// 手机上下两条系统栏（状态栏、导航条）。各代安卓认的东西不一样，都收在这里：
//   安卓 7～7.1（24、25）：导航条的颜色和按钮颜色都改不了，系统自己是黑底白键
//   安卓 8～9（26～28）：能改底色和按钮深浅，但不认「全面铺开」（edgeToEdge），叫了没有任何反应
//   安卓 10 起（29+，鸿蒙 2～4 报的也是 29 和 31）：内容铺到导航条下面，导航条透明
//   安卓 15 起（35+）：系统强制铺开，底色设了也不算
// 做法参考 Namida（只借思路）：安卓 10 以下退出全屏要用 manual，不能用 edgeToEdge。
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'native.dart';

abstract final class SysBars {
  /// 安卓版本号。0 = 不是安卓，或者还没读到
  static int sdk = 0;
  static bool get edge => sdk >= 29;

  /// 启动时叫一次
  static Future<void> init() async {
    if (!Platform.isAndroid) return;
    sdk = (await Native.device()).sdk;
    await show();
    if (sdk > 0 && sdk <= 25) await _oldCerts();
  }

  /// 安卓 7.0 自带的根证书里没有 ISRG Root X1，用 Let's Encrypt 证书的网站（不少 AI 接口、
  /// 下载镜像）全都连不上。补上这一张公开的根证书，系统自己带的照旧有效
  static Future<void> _oldCerts() async {
    try {
      final pem = await rootBundle.load('assets/certs/isrg-root-x1.pem');
      SecurityContext.defaultContext.setTrustedCertificatesBytes(
        pem.buffer.asUint8List(),
      );
    } catch (_) {
      // 系统里已经有这一张就会报重复，不用管
    }
  }

  /// 把两条系统栏放回来（退出全屏时用）
  static Future<void> show() => sdk > 0 && sdk < 29
      ? SystemChrome.setEnabledSystemUIMode(
          SystemUiMode.manual,
          overlays: SystemUiOverlay.values,
        )
      : SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);

  /// 栏的颜色。[darkTop] / [darkBottom]：上面、下面压着的是不是深色；[nav]：导航条底色（安卓 8～9 用）
  static SystemUiOverlayStyle style({
    required bool darkTop,
    required bool darkBottom,
    required Color nav,
  }) => SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: darkTop ? Brightness.light : Brightness.dark,
    statusBarBrightness: darkTop ? Brightness.dark : Brightness.light,
    systemStatusBarContrastEnforced: false,
    systemNavigationBarColor: edge ? Colors.transparent : nav,
    systemNavigationBarDividerColor: Colors.transparent,
    // 浅色底要深色按钮，不然三个键白底白字看不见
    systemNavigationBarIconBrightness: darkBottom
        ? Brightness.light
        : Brightness.dark,
    systemNavigationBarContrastEnforced: false,
  );
}
