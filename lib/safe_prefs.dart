// v1.8：系统的设置存储外面包一层。用法和 SharedPreferences 一样，多做三件事：
//  - 存着的类型不对时当没有（以前会抛错，那个页面就打不开了），原件照样留一份
//  - 盖掉一份读不懂的存档之前先留原件（[Keep.beforeWrite]）
//  - 没存上（多半是手机存储满了）时说一声，不让人以为存好了
import 'package:shared_preferences/shared_preferences.dart';

import 'keep.dart';
import 'oops.dart';

class SafePrefs {
  SafePrefs(this.p);
  final SharedPreferences p;

  /// 没存上时调（main 里弹一条提示）
  static void Function()? onSaveFail;

  T? _as<T>(String k) {
    final v = p.get(k);
    if (v is T) return v;
    if (v != null) _wrongType(k, v);
    return null;
  }

  void _wrongType(String k, Object v) {
    if (Keep.names.containsKey(k)) Keep.put(k, '$v');
    Oops.note('存档', '「${Keep.labelOf(k)}」存着的类型不对（${v.runtimeType}），先当没有');
  }

  Object? get(String k) => p.get(k);
  Set<String> getKeys() => p.getKeys();
  bool containsKey(String k) => p.containsKey(k);
  String? getString(String k) => _as<String>(k);
  bool? getBool(String k) => _as<bool>(k);
  int? getInt(String k) => _as<int>(k);

  double? getDouble(String k) {
    final v = p.get(k);
    return v is int ? v.toDouble() : _as<double>(k); // 电脑版把 2.0 存成 2
  }

  List<String>? getStringList(String k) {
    final v = p.get(k);
    if (v == null) return null;
    if (v is List) return [for (final x in v) '$x'];
    _wrongType(k, v);
    return null;
  }

  Future<bool> _done(String k, Future<bool> f) async {
    try {
      if (await f) return true;
      _fail(k);
    } catch (e) {
      _fail(k, e);
    }
    return false;
  }

  void _fail(String k, [Object? e]) {
    if (k == 'logs') return; // 日志本身没存上，再记也是白记
    Oops.note('存档', '「${Keep.labelOf(k)}」没存上，可能是存储空间满了', e);
    onSaveFail?.call();
  }

  Future<bool> setString(String k, String v) {
    Keep.beforeWrite(k, p.get(k));
    return _done(k, p.setString(k, v));
  }

  Future<bool> setStringList(String k, List<String> v) =>
      _done(k, p.setStringList(k, v));
  Future<bool> setBool(String k, bool v) => _done(k, p.setBool(k, v));
  Future<bool> setInt(String k, int v) => _done(k, p.setInt(k, v));
  Future<bool> setDouble(String k, double v) => _done(k, p.setDouble(k, v));
  Future<bool> remove(String k) => _done(k, p.remove(k));
  Future<bool> clear() => _done('', p.clear());
}
