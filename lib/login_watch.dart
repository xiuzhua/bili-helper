// v1.4.0：登录体检。登录真的快到期 / 已经掉了时才提醒，免得下载悄悄掉到 480P。
// B站 隔一个月左右会说「该换一份新的 Cookie 了」，那不是快过期：以前一收到就叫人重新扫码，是喵载弄错了。
// 现在收到这句话就自己去续（login_renew.dart），续不成也不吭声，离真正到期还远着呢。

import 'package:flutter/foundation.dart';

import 'api.dart';
import 'dl_rules.dart';
import 'login_renew.dart';
import 'store.dart';

class LoginWatch extends ChangeNotifier {
  LoginWatch._();
  static final LoginWatch I = LoginWatch._();

  /// 两次体检至少隔多久（打开 / 切回 App 时查）
  static const gap = Duration(hours: 6);

  /// 点了「知道了」，同一件事一天之内不再说（关掉重开也算数）
  static const quiet = Duration(hours: 24);
  static const _hideAt = 'loginHideAt', _hideWhat = 'loginHideWhat';

  LoginHealth? health;
  String? _warning;
  bool _lowQuality = false; // 下载时撞见过「只给 480P」，还没弄清是不是登录掉了
  DateTime? _last;
  Future<void>? _going;

  /// 要显示的提醒；null = 不用提醒
  String? get warning {
    final (what, text) = _say;
    if (text == null) return null;
    final at = Store.I.integer(_hideAt);
    final gone = DateTime.now().millisecondsSinceEpoch - at;
    final hushed =
        Store.I.str(_hideWhat) == what &&
        gone >= 0 &&
        gone < quiet.inMilliseconds;
    return hushed ? null : text;
  }

  /// (哪一类, 怎么说)。从「快到期」变成「已经掉了」是另一件事，要重新说
  (String, String?) get _say {
    if (_warning != null) {
      return (health?.loggedIn == false ? 'out' : 'soon', _warning);
    }
    if (_lowQuality) {
      return ('low', '刚才的下载只拿到 480P：登录可能过期了，重新登录后点「重试失败」或「删掉重下」');
    }
    return ('', null);
  }

  /// 体检一次（[force] = 不管隔了多久都查）。正在查的话就等那一次
  Future<void> check({bool force = false}) {
    final g = _going;
    if (g != null) return g;
    final now = DateTime.now();
    if (!force && _last != null && now.difference(_last!) < gap) {
      return Future.value();
    }
    return _going = _check(now).whenComplete(() => _going = null);
  }

  Future<void> _check(DateTime now) async {
    try {
      await LoginRenew.I.settle();
      var h = await BiliApi.I.loginHealth();
      if (h.asked && h.loggedIn && h.needRefresh) {
        if (await LoginRenew.I.run() == Renew.done) {
          h = await BiliApi.I.loginHealth();
          await LoginRenew.say(h.expires);
        }
      }
      health = h;
      if (h.asked) {
        _last = now; // 没问到的不算，网好了马上再查
        if (h.loggedIn) _lowQuality = false; // B站 说登着，那次画质低就不是登录的事
      }
      final w = loginWarning(h, now);
      if (w != _warning) {
        _warning = w;
        if (w != null) await Store.I.addLog('⚠ $w');
      }
      notifyListeners();
    } catch (_) {
      // 网络不好就下次再查
    }
  }

  /// 下载时发现画质被降到 480P，像是登录掉了：马上体检一次，问清楚了再说话
  Future<void> lowQualitySeen() async {
    if (_lowQuality) return;
    // 刚问过，B站 说登着：一批视频都只给 480P 时不用每个都去问
    final at = _last;
    if (health?.loggedIn == true &&
        at != null &&
        DateTime.now().difference(at) < const Duration(minutes: 5)) {
      return;
    }
    _lowQuality = true;
    // 下载在等这一句，最多等十来秒
    await check(
      force: true,
    ).timeout(const Duration(seconds: 12), onTimeout: () {});
    notifyListeners();
  }

  /// 重新登录之后：清掉提醒，重新体检
  Future<void> relogged() async {
    _lowQuality = false;
    _warning = null;
    await Store.I.setStr(_hideWhat, '');
    notifyListeners();
    await check(force: true);
  }

  Future<void> hide() async {
    await Store.I.setStr(_hideWhat, _say.$1);
    await Store.I.setInteger(_hideAt, DateTime.now().millisecondsSinceEpoch);
    notifyListeners();
  }

  @visibleForTesting
  void reset() {
    health = null;
    _warning = null;
    _lowQuality = false;
    _last = null;
  }
}
