// iPhone 上读剪贴板，系统每次都会弹「允许粘贴吗」。所以打开喵载时先不读，只问系统两件
// 不弹框的事：剪贴板换过没有、里面像不像链接。都对上了，喵载自己先问一句，点了才真的去读
import 'native.dart';
import 'store.dart';

class ClipPeek {
  ClipPeek._();

  /// 上次看到剪贴板是第几版（系统给的数，复制一次就变）。存着，不然每次打开都问同一个
  static const key = 'clipCount';

  /// 值不值得问一句。同一份剪贴板只问一次
  static Future<bool> worth({
    Future<int> Function() count = Native.clipCount,
    Future<bool> Function() hint = Native.clipHint,
  }) async {
    final n = await count();
    if (n <= 0 || n == Store.I.integer(key, -1)) return false;
    await Store.I.setInteger(key, n);
    return hint();
  }

  /// 离开喵载时记一下现在是第几版：在喵载里自己复制的，回来就不再问
  static Future<void> mark({
    Future<int> Function() count = Native.clipCount,
  }) async {
    final n = await count();
    if (n > 0) await Store.I.setInteger(key, n);
  }
}
