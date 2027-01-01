// 屏幕上有密码、验证码的时候，不许别的东西截屏、录屏——也包括喵载自己的识屏陪聊：
// 不然打开「看屏幕」以后，验证码会跟着画面一起发给 AI。
// 安卓用系统的 FLAG_SECURE，截出来是黑的；电脑没有这一层，自动看屏幕的地方要先看一眼 [on]。
// iPhone 也没有：系统不许 App 拦截屏，界面上不能说「截不了」。好在 iPhone 版没有识屏陪聊。
import 'package:flutter/foundation.dart';

import 'native.dart';

class SecretScreen {
  SecretScreen._();
  static int _n = 0;

  /// 现在屏幕上有不能给别人看的东西
  static final on = ValueNotifier<bool>(false);

  static void hold() => _set(_n + 1);
  static void release() => _set(_n - 1);

  static void _set(int n) {
    _n = n < 0 ? 0 : n;
    if (on.value == _n > 0) return;
    on.value = _n > 0;
    Native.secureScreen(on.value);
  }
}
