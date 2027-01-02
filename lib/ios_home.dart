// iPhone 版：App 的文件夹在哪，和「换了地方」以后怎么办。
//
// 喵载的东西都在自己的小文件夹里：…/Containers/Data/Application/<一串编号>/Documents、/Library。
// 每次更新、重签（免费签名一星期就要来一次），系统都会换一串编号，里面的文件原样搬过去，
// 但是以前存下来的完整路径（下载记录、歌单封面、字体、歌词、聊天里的图…）就全都对不上了。
//
// 所以一打开先看编号变了没有：变了就把存着的旧编号统统换成现在的。
//  - 只换那一串编号，前后长度一样，别的一个字不动
//  - 设置和旁边的 json / txt 都要换；文件先写临时的再改名，写到一半断掉也不会坏
//  - 全换完了才记下「换好了」：中途被关掉，下次打开从头再来一遍，换过的不受影响
//  - 没变的时候只读一个很小的文件，不耽误打开
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class IosHome {
  IosHome._();

  /// 给人看的位置：「文件」App 里那个文件夹叫「喵载」
  static const place = '「文件」App/喵载';

  /// 存下载文件的根目录（…/Documents）。[fix] 里记下来，换成给人看的位置时用
  static String docs = '';

  /// 这次打开时编号变了（刚更新或者重签过）
  static bool moved = false;

  /// 换的时候出了什么事，等日志能写了再记（见 StoreFile.after）
  static String trouble = '';

  static const _box = '/Containers/Data/Application/';
  static const _uuid =
      '[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}';
  static final _re = RegExp('($_box)($_uuid)');
  static final _docsRe = RegExp('^.*$_box$_uuid/Documents');

  /// 记着上次的编号
  static const markName = 'ios_root.txt';

  /// 这些文件夹里只有图片、声音、缓存，里面没有路径，不用翻
  static const _skipDirs = {
    'audio_cache',
    'covers',
    'playlist_covers',
    'local_covers',
    'fonts',
    'ai_img',
    'ai_cache',
    'dl_parts',
    'login_box',
    'kept', // 留着的坏文件：一个字都不改
  };
  static const _exts = {'json', 'txt', 'log'};
  static const _maxSize = 64 * 1048576;

  /// 路径里的那串编号；不是 iPhone 上的路径就是 null
  static String? idOf(String path) => _re.firstMatch(path)?[2];

  /// 把 [s] 里的旧编号都换成 [id]
  static String swap(String s, String id) => s.contains(_box)
      ? s.replaceAllMapped(_re, (m) => m[2] == id ? m[0]! : '${m[1]}$id')
      : s;

  /// main 里最先调：在 StoreFile.before() 和 Store.I.init() 前面。不会抛错
  static Future<void> fix() async {
    moved = false;
    trouble = '';
    try {
      docs = (await getApplicationDocumentsDirectory()).path;
      final sup = await getApplicationSupportDirectory();
      final id = idOf(sup.path);
      if (id == null) return;
      final mark = File('${sup.path}/$markName');
      final old = await mark.exists()
          ? latin1.decode(await mark.readAsBytes()).trim()
          : '';
      if (old == id) return;
      moved = old.isNotEmpty;
      final a = await fixPrefs(await SharedPreferences.getInstance(), id);
      final b = await fixFiles(sup, id);
      if (a && b) {
        await _write(mark, utf8.encode(id));
      } else {
        trouble = '喵载的文件夹换了地方，有的旧路径没改成，下次打开再试';
      }
    } catch (e) {
      trouble = '改旧路径时出错了，下次打开再试：$e';
    }
  }

  /// 设置里的。全都写进去了才返回 true
  static Future<bool> fixPrefs(SharedPreferences p, String id) async {
    var ok = true;
    for (final k in p.getKeys().toList()) {
      if (k.startsWith('kept.')) continue; // 留着的原件不改
      final v = p.get(k);
      if (v is String) {
        final n = swap(v, id);
        if (n != v && !await p.setString(k, n)) ok = false;
      } else if (v is List) {
        final l = [for (final x in v) '$x'];
        final n = [for (final x in l) swap(x, id)];
        var same = true;
        for (var i = 0; i < l.length; i++) {
          if (l[i] != n[i]) same = false;
        }
        if (!same && !await p.setStringList(k, n)) ok = false;
      }
    }
    return ok;
  }

  /// 旁边那些小文件里的
  static Future<bool> fixFiles(Directory dir, String id) async {
    var ok = true;
    Future<void> walk(Directory d, int depth) async {
      await for (final e in d.list(followLinks: false)) {
        final name = e.path.split('/').last;
        if (e is Directory) {
          if (depth < 4 && !_skipDirs.contains(name)) await walk(e, depth + 1);
          continue;
        }
        if (e is! File || name == markName) continue;
        if (!_exts.contains(name.split('.').last.toLowerCase())) continue;
        try {
          if (await e.length() > _maxSize) continue;
          final n = swapBytes(await e.readAsBytes(), id);
          if (n != null) await _write(e, n);
        } catch (_) {
          ok = false; // 这个没改成，别的接着改
        }
      }
    }

    if (await dir.exists()) await walk(dir, 0);
    return ok;
  }

  /// 不管里面是什么编码，只动那串编号。没有要改的返回 null
  static Uint8List? swapBytes(Uint8List b, String id) {
    final s = latin1.decode(b);
    final n = swap(s, id);
    return n == s ? null : latin1.encode(n);
  }

  static Future<void> _write(File f, List<int> bytes) async {
    final t = File('${f.path}.move');
    await t.writeAsBytes(bytes, flush: true);
    await t.rename(f.path);
  }

  /// 一长串路径 → 「文件」App/喵载/…
  static String pretty(String p) => docs.isNotEmpty && p.startsWith('$docs/')
      ? '$place${p.substring(docs.length)}'
      : p == docs && docs.isNotEmpty
      ? place
      : p.replaceFirst(_docsRe, place);
}
