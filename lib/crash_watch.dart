// v1.8：打开 App 时看看上次是不是突然没了，是就记一条，等界面出来再问用户要不要把记录发给作者。
// 记录从三个地方来：
//  1. 安卓层没接住的异常：崩的那一刻 CrashCatcher.kt 写的 native_crash.log
//  2. C++ 库崩了、卡死：安卓 11 起系统会记，打开时去要（鸿蒙 3、4 也算安卓 12）
//  3. 更老的系统、电脑和 iPhone：正用着就没了，又没留下别的记录，那就只能记「突然关掉了」
// 全都只存在本机。发不发、发给谁，都是用户自己在系统的分享里选，App 不连任何服务器。
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

import 'devtools.dart';
import 'ios_home.dart';
import 'native.dart';
import 'oops.dart';
import 'plat.dart';
import 'store.dart';
import 'tombstone.dart';
import 'version.dart';

class CrashWatch {
  CrashWatch._();

  static const _todo = 'crashTodo'; // 还没问过的有几次
  static const _seen = 'crashSeenAt'; // 系统的记录看到什么时候了

  /// 闪退后问不问（设置 → 帮助 → 出错记录 里能关）
  static bool get ask => Store.I.flag('crashAsk', true);
  static Future<void> setAsk(bool v) => Store.I.setFlag('crashAsk', v);

  static bool get shouldAsk => ask && Store.I.integer(_todo) > 0;
  static Future<void> asked() => Store.I.drop(_todo);

  static File? _mark;
  static int _boot = 0;

  // ---------------- 打开时一步一步来 ----------------

  /// main 里每一步都单独兜着：一步出错就记下来接着走。
  /// 以前随便哪一步出错，App 就一直停在白屏，再也打不开
  static Future<void> step(String what, FutureOr<void> Function() f) async {
    try {
      await f();
    } catch (e, s) {
      await CrashLog.record('打开时「$what」没成功：${Oops.text(e)}', s);
      Oops.note('打开', '「$what」没成功，先跳过', e);
    }
  }

  // ---------------- 收上次的记录 ----------------

  /// 收一遍，返回新发现几次。[dir] 测试用
  static Future<int> collect({Directory? dir}) async {
    var n = 0;
    try {
      final d = dir ?? await getApplicationSupportDirectory();
      _boot = await Native.bootAt();
      _mark = File('${d.path}/running.json');
      final last = await _readMark();
      final java = await _fromFile(File('${d.path}/native_crash.log'));
      n += java.length;
      n += await _fromSystem(java, last);
      if (n == 0 && await _vanished(last)) n++;
      if (n > 0) {
        await Store.I.setInteger(_todo, Store.I.integer(_todo) + n);
        Oops.note('闪退', '上次没有正常关掉，记下了 $n 条');
      }
    } catch (e) {
      Oops.note('闪退', '看上次有没有闪退时出错了', e);
    }
    mark(true);
    return n;
  }

  /// 安卓层崩的时候写的；返回每一条的时间
  static Future<List<DateTime>> _fromFile(File f) async {
    if (!await f.exists()) return [];
    final at = <DateTime>[];
    final s = utf8.decode(await f.readAsBytes(), allowMalformed: true);
    for (final part in s.split('␞')) {
      final e = part.trim();
      if (e.isEmpty) continue;
      await CrashLog.add(e);
      final t = RegExp(r'^\[([^\]]+)\]').firstMatch(e)?[1] ?? '';
      at.add(DateTime.tryParse(t) ?? DateTime.now());
    }
    await f.delete(); // 已经打码存进崩溃记录了
    return at;
  }

  /// 问系统要（安卓 11 起）
  static Future<int> _fromSystem(
    List<DateTime> java,
    Map<String, Object?> last,
  ) async {
    final since = Store.I.integer(_seen);
    await Store.I.setInteger(_seen, DateTime.now().millisecondsSinceEpoch);
    if (since == 0) return 0; // 头一次：以前版本的旧账不翻
    var n = 0;
    for (final m in await Native.exits(since)) {
      final at = DateTime.fromMillisecondsSinceEpoch(
        (m['at'] as num?)?.toInt() ?? 0,
      );
      final desc = '${m['desc'] ?? ''}'.trim();
      final raw = m['trace'];
      final trace = raw is Uint8List ? raw : Uint8List(0);
      final String body;
      switch (m['kind']) {
        case 'java':
          // 自己已经记到了更细的
          if (java.any((t) => t.difference(at).inSeconds.abs() < 30)) continue;
          body = '安卓层闪退\n$desc';
        case 'native':
          final t = readTombstone(trace);
          body = '底层（C++）闪退\n${t.isEmpty ? '信号 ${m['status']}  $desc' : t}';
        case 'anr':
          final t = readAnr(utf8.decode(trace, allowMalformed: true));
          body = '卡死，点了没反应\n$desc${t.isEmpty ? '' : '\n$t'}';
        default:
          continue;
      }
      await CrashLog.add('[${_iso(at)}] ${_ver(last)}\n${body.trim()}');
      n++;
    }
    return n;
  }

  /// 正用着就没了、又没有别的记录：老系统（安卓 10 及以下）、电脑和 iPhone 只能看出这个
  static Future<bool> _vanished(Map<String, Object?> last) async {
    if (last['front'] != true) return false;
    final boot = (last['boot'] as num?)?.toInt() ?? 0;
    // 中间重启过手机（没电、关机）：不是喵载的错
    if (_boot > 0 && boot > 0 && (_boot - boot).abs() > 60000) return false;
    // 刚更新、重签过：装的时候系统会把开着的关掉，不算
    if (Plat.ios && IosHome.moved) return false;
    if (!Plat.desktop && !Plat.ios) {
      final sdk = (await Native.device()).sdk;
      if (sdk <= 0 || sdk >= 30) return false; // 新系统有自己的记录，那里没有就是没崩
    }
    final at = DateTime.fromMillisecondsSinceEpoch(
      (last['at'] as num?)?.toInt() ?? 0,
    );
    await CrashLog.add(
      '[${_iso(at)}] ${_ver(last)}\n'
      '用着用着突然关掉了，没留下报错（上面是这次开始用的时间）\n'
      '可能是更底层的库崩了，也可能是内存不够被系统关掉',
    );
    return true;
  }

  static String _iso(DateTime t) => t.toIso8601String().substring(0, 19);
  static String _ver(Map<String, Object?> last) =>
      'v${last['ver'] ?? appVersion}';

  // ---------------- 「正在用」的记号 ----------------

  static Future<Map<String, Object?>> _readMark() async {
    try {
      final f = _mark!;
      if (!await f.exists()) return const {};
      final j = jsonDecode(await f.readAsString());
      return j is Map ? {for (final e in j.entries) '${e.key}': e.value} : {};
    } catch (_) {
      return const {}; // 记号坏了就当没有
    }
  }

  /// 在前台用着 = true；切走、关掉 = false。同步写：下一刻可能就没机会了
  static void mark(bool front) {
    final f = _mark;
    if (f == null) return;
    try {
      f.writeAsStringSync(
        jsonEncode({
          'front': front,
          'at': DateTime.now().millisecondsSinceEpoch,
          'boot': _boot,
          'ver': appVersion,
        }),
      );
    } catch (_) {
      // 写不了顶多是下次看不出来
    }
  }
}
