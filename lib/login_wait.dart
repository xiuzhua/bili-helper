// 跳去 B站 App 点确认的那一小会儿，喵载在后台，小米、鸿蒙随时可能把它关掉。
// 所以走之前把手里那张码的钥匙加密存一下：回来时人还在，接着问；人没了，下次打开也认得。
// 码只活三分钟，过了就扔。这把钥匙不是密码，但拿到它的人能领走你点了确认的登录，所以照样加密。
import 'dart:convert';

import 'api.dart';
import 'online.dart';
import 'oops.dart';
import 'secret_box.dart';

class LoginWait {
  LoginWait._();
  static const _box = 'qrwait';

  /// B站 的码活 180 秒
  static const life = Duration(seconds: 180);

  static Future<void> keep(String key, DateTime born) => SecretBox.write(
    _box,
    jsonEncode({'k': key, 'at': born.millisecondsSinceEpoch}),
  );

  static Future<void> drop() => SecretBox.drop(_box);

  /// 打开 App 时看一眼：上次跳走没回来，要是已经点过确认，就把登录领回来。
  /// 返回 true = 领到了。没跳过的话什么也不做、也不联网
  static Future<bool> claim() async {
    final s = await SecretBox.read(_box);
    if (s == null) return false;
    try {
      final j = jsonDecode(s) as Map;
      final born = DateTime.fromMillisecondsSinceEpoch(j['at'] as int);
      final age = DateTime.now().difference(born);
      final ok =
          !age.isNegative &&
          age < life &&
          await BiliApi.I
                  .qrPoll('${j['k']}')
                  .timeout(const Duration(seconds: 6)) ==
              0; // 进主页在等这一句，不多等
      await drop();
      return ok;
    } catch (e) {
      if (isOffline(e)) return false; // 网还没连上：码没过期的话登录页会接着问
      Oops.note('登录', '上次跳去 B站 的登录没接上，再登一次就好', e);
      await drop();
      return false;
    }
  }
}
