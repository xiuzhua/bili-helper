// v1.4.0：登录体检。登录快过期 / 已经掉了时提醒重新扫码，免得下载悄悄掉到 480P。
// 只读 B站 的两个接口（nav、cookie/info），不自动刷新、不改登录信息。

import 'package:flutter/foundation.dart';

import 'api.dart';
import 'dl_rules.dart';
import 'store.dart';

class LoginWatch extends ChangeNotifier {
  LoginWatch._();
  static final LoginWatch I = LoginWatch._();

  /// 两次体检至少隔多久（打开 / 切回 App 时查）
  static const gap = Duration(hours: 6);

  LoginHealth? health;
  String? _warning;
  bool _lowQuality = false; // 下载时撞见过「只给 480P」
  bool _hidden = false; // 用户点了「知道了」，这次运行不再显示
  DateTime? _last;
  bool _busy = false;

  /// 要显示的提醒；null = 不用提醒
  String? get warning {
    if (_hidden) return null;
    if (_warning != null) return _warning;
    if (_lowQuality) return '刚才的下载只拿到 480P：登录可能过期了，重新扫码后点「重试失败」或「删掉重下」';
    return null;
  }

  /// 体检一次（[force] = 不管隔了多久都查）
  Future<void> check({bool force = false}) async {
    if (_busy) return;
    final now = DateTime.now();
    if (!force && _last != null && now.difference(_last!) < gap) return;
    _busy = true;
    try {
      final h = await BiliApi.I.loginHealth();
      health = h;
      if (h.asked) _last = now; // 没问到的不算，网好了马上再查
      final w = loginWarning(h, now);
      if (w != _warning) {
        _warning = w;
        if (w != null) await Store.I.addLog('⚠ $w');
      }
      notifyListeners();
    } catch (_) {
      // 网络不好就下次再查
    } finally {
      _busy = false;
    }
  }

  /// 下载时发现画质被降到 480P，像是登录掉了：亮提醒，并马上体检一次
  void lowQualitySeen() {
    if (_lowQuality) return;
    _lowQuality = true;
    _hidden = false;
    notifyListeners();
    check(force: true);
  }

  /// 重新扫码登录之后：清掉提醒，重新体检
  Future<void> relogged() async {
    _lowQuality = false;
    _warning = null;
    _hidden = false;
    notifyListeners();
    await check(force: true);
  }

  void hide() {
    _hidden = true;
    notifyListeners();
  }
}
