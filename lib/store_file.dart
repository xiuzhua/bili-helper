// v1.8：整个设置文件坏掉时的保护（一份存档坏了归 keep.dart 管）。
//
// 所有设置和记录都在系统的一个设置文件里。电脑版写到一半断电，这个文件会断掉或者变空：
// 断掉的话 App 打不开，变空的话全部从零开始，再一保存就真没了。安卓系统自己有一层保护，少见得多。
//  - 每天第一次打开时，把好好的设置抄一份放在旁边（不抄 Key、密码和切换账号的登录信息）
//  - 打开时发现文件坏了：先把坏的原样留着，再把还读得出来的 + 上次抄的那份合起来接着用
//  - 某一份存档只剩半截时，也从抄的那份里把缺的补回来
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'ios_home.dart';
import 'keep.dart';
import 'oops.dart';
import 'plat.dart';
import 'store.dart';
import 'study_merge.dart';

class StoreFile {
  StoreFile._();

  /// 电脑版：shared_preferences 插件存的文件名和键名前缀
  static const _pcName = 'shared_preferences.json';
  static const _pcPrefix = 'flutter.';

  static const _good = 'settings_good.json';
  static const _older = 'settings_good_old.json';

  /// 坏掉的整份文件放这里
  static const keptDir = 'kept';
  static const _maxKept = 5;

  /// 不抄的：Key、密码、登录信息；日志和留着的原件也不用抄
  static const _skip = {
    ...Keep.secret,
    'aiKey',
    'aiKeyEnc',
    'davPass',
    'davPassEnc',
    'logs',
  };

  /// 这次打开时补过东西（给界面说一声用）；空 = 一切正常
  static String fixed = '';

  /// Store.init 出了什么事，等日志能写了再记
  static final List<String> _pending = [];

  static Future<Directory> _dir() => getApplicationSupportDirectory();

  /// Store.init 之前调：电脑版先看设置文件读不读得懂，坏了就换一份能用的
  static Future<void> before() async {
    fixed = '';
    if (!Plat.desktop) return;
    try {
      final d = await _dir();
      final f = File('${d.path}/$_pcName');
      if (!await f.exists()) return;
      final raw = utf8.decode(await f.readAsBytes(), allowMalformed: true);
      final (got, whole) = Salvage.map(raw);
      if (whole) return;
      final good = await _readGood(d) ?? const {};
      await _keepFile(d, f, 'json');
      final all = <String, Object?>{
        for (final e in good.entries) '$_pcPrefix${e.key}': e.value,
        ...got,
      };
      await _replace(f, jsonEncode(all));
      fixed = '设置文件坏了，已经换成能用的';
      _pending.add(
        '设置文件坏了（读出 ${got.length} 项'
        '${good.isEmpty ? '' : '，用上次抄的 ${good.length} 项补上'}），坏的那份留在 $keptDir 里',
      );
    } catch (e) {
      _pending.add('检查设置文件没成功：${Oops.text(e)}');
    }
  }

  /// Store.init 之后、别的代码往里写之前调
  static Future<void> after() async {
    for (final l in _pending) {
      Oops.note('存档', l);
    }
    _pending.clear();
    if (IosHome.trouble.isNotEmpty) Oops.note('存档', IosHome.trouble);
    try {
      final d = await _dir();
      final good = await _readGood(d);
      if (good == null) return; // 刚装好，或者清空过数据
      if (Store.I.rawAll().isEmpty) {
        // 抄过一份，现在却什么都没有：系统把坏文件当成空的了
        final xml = File(
          '${d.parent.path}/shared_prefs/FlutterSharedPreferences.xml',
        );
        if (!Plat.desktop && await xml.exists() && await xml.length() > 0) {
          await _keepFile(d, xml, 'xml');
        }
        for (final e in good.entries) {
          await _put(e.key, e.value);
        }
        fixed = '设置变成空的了，已经用上次抄的补回来';
        Oops.note('存档', '设置变成空的了，用上次抄的 ${good.length} 项补了回来');
        return;
      }
      await _heal(good);
    } catch (e) {
      Oops.note('存档', '用上次抄的那份补数据没成功', e);
    }
  }

  /// 只剩半截的存档：留原件，再把读得出来的和上次抄的合起来
  static Future<void> _heal(Map<String, Object?> good) async {
    for (final key in Keep.names.keys) {
      if (Keep.secret.contains(key)) continue;
      final raw = Store.I.rawGet(key);
      if (raw is! String || !_cut(raw)) continue;
      final g = good[key];
      final isMap = raw.trimLeft().startsWith('{');
      final Object got = isMap ? Salvage.map(raw).$1 : Salvage.list(raw).$1;
      final n = isMap ? (got as Map).length : (got as List).length;
      Keep.damaged(key, raw, got: n);
      if (g is! String || _cut(g)) continue; // 抄的那份也没有，就靠一条条读
      final mine = jsonEncode(got);
      final Object? merged = studyMergeKeys.contains(key)
          ? mergeStudy(key, mine, g)
          : _union(mine, g);
      if (merged is! String || merged == mine) continue;
      await Store.I.setStr(key, merged);
      fixed = '有存档只剩半截，已经补回来';
      Oops.note('存档', '「${Keep.labelOf(key)}」只剩半截，用上次抄的补上了缺的');
    }
  }

  /// 一眼看出断没断：开头和结尾的括号对不上。不整份解析，省时间
  static bool _cut(String raw) {
    final t = raw.trim();
    if (t.isEmpty || t == 'null') return false;
    return !(t.startsWith('{') && t.endsWith('}') ||
        t.startsWith('[') && t.endsWith(']'));
  }

  /// 两份合起来，[mine] 优先。字典按键合；列表按编号（没有编号就按内容）去重
  static String _union(String mine, String good) {
    final a = jsonDecode(mine), b = jsonDecode(good);
    if (a is Map && b is Map) return jsonEncode({...b, ...a});
    if (a is List && b is List) {
      String id(Object? x) => x is Map
          ? '${x['id'] ?? x['mid'] ?? x['kw'] ?? jsonEncode(x)}'
          : jsonEncode(x);
      final seen = <String>{};
      return jsonEncode([
        for (final x in [...a, ...b])
          if (seen.add(id(x))) x,
      ]);
    }
    return a is List && a.isEmpty || a is Map && a.isEmpty ? good : mine;
  }

  static Future<void> _put(String k, Object? v) async {
    if (v != null) await Store.I.rawSet(k, v);
  }

  /// 读上次抄的那份；坏了就用再上一次的，都没有返回 null
  static Future<Map<String, Object?>?> _readGood(Directory d) async {
    for (final n in const [_good, _older]) {
      final f = File('${d.path}/$n');
      try {
        if (!await f.exists()) continue;
        final j = jsonDecode(await f.readAsString());
        if (j is Map && j.isNotEmpty) {
          return {for (final e in j.entries) '${e.key}': e.value};
        }
      } catch (_) {
        // 这份坏了就看下一份
      }
    }
    return null;
  }

  /// 每天抄一份。App 打开好一会儿、不忙的时候调；[force] 测试用
  static Future<void> snapshot({bool force = false}) async {
    try {
      final d = await _dir();
      final f = File('${d.path}/$_good');
      if (!force && await f.exists()) {
        final age = DateTime.now().difference(await f.lastModified());
        if (age < const Duration(hours: 20)) return;
      }
      final all = {
        for (final e in Store.I.rawAll().entries)
          if (!_skip.contains(e.key) && !e.key.startsWith(Keep.prefix))
            e.key: e.value,
      };
      if (all.isEmpty) return;
      final text = await compute(_encode, all);
      if (await f.exists()) await f.rename('${d.path}/$_older');
      await _replace(f, text);
    } catch (e) {
      Oops.note('存档', '每天抄一份设置没成功', e);
    }
  }

  static String _encode(Map<String, Object> m) => jsonEncode(m);

  /// 先写临时文件再改名，写到一半断电也不会留下半截
  static Future<void> _replace(File f, String text) async {
    final t = File('${f.path}.tmp');
    await t.writeAsString(text, flush: true);
    await t.rename(f.path);
  }

  static Future<void> _keepFile(Directory d, File f, String ext) async {
    final dir = Directory('${d.path}/$keptDir');
    await dir.create(recursive: true);
    await f.copy(
      '${dir.path}/settings-${DateTime.now().millisecondsSinceEpoch}.$ext',
    );
    final l = await files();
    for (final x in l.skip(_maxKept)) {
      await x.delete();
    }
  }

  /// 留着的坏文件，新的在前
  static Future<List<File>> files() async {
    try {
      final dir = Directory('${(await _dir()).path}/$keptDir');
      if (!await dir.exists()) return [];
      final l = await dir.list().where((e) => e is File).cast<File>().toList();
      return l..sort((a, b) => b.path.compareTo(a.path));
    } catch (_) {
      return [];
    }
  }
}
