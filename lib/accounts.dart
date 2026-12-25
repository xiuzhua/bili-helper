// v1.3：多账号切换。只能「切换」：把当前账号的登录信息存一份，换成另一个账号的。
// 不会在账号之间做任何事（不会用 A 号给 B 号点赞之类），切换时还会停掉没做完的点赞 / 投币 / 评论任务。
// 登录信息和平时一样加密保存（手机 Keystore / 电脑 DPAPI），不进备份、不进局域网同步。
import 'dart:convert';
import 'dart:io' show Cookie;

import 'api.dart';
import 'batch.dart';
import 'keep.dart';
import 'login_renew.dart';
import 'native.dart';
import 'oops.dart';
import 'store.dart';

/// main 里设置：切完账号让主页重新加载
void Function()? appReboot;

class SavedAccount {
  final int mid;
  final String name;
  final String face;
  final String blob; // 加密后的 Cookie
  const SavedAccount(this.mid, this.name, this.face, this.blob);

  Map<String, dynamic> toJson() => {
    'mid': mid,
    'name': name,
    'face': face,
    'blob': blob,
  };
  static SavedAccount fromJson(Map m) => SavedAccount(
    (m['mid'] as num?)?.toInt() ?? 0,
    '${m['name'] ?? ''}',
    '${m['face'] ?? ''}',
    '${m['blob'] ?? ''}',
  );
}

class Accounts {
  Accounts._();

  static List<SavedAccount> get all =>
      Keep.list('accounts', (j) => SavedAccount.fromJson(j as Map));

  static Future<void> _put(List<SavedAccount> l) =>
      Store.I.setStr('accounts', jsonEncode([for (final a in l) a.toJson()]));

  static Future<String> _enc(String s) async {
    final b64 = base64Encode(utf8.encode(s));
    return await Native.secureOk()
        ? 'e:${await Native.encrypt(b64)}'
        : 'p:$b64';
  }

  static Future<String> _dec(String s) async {
    final b64 = s.startsWith('e:')
        ? await Native.decrypt(s.substring(2))
        : s.substring(2);
    return utf8.decode(base64Decode(b64));
  }

  /// 把当前登录的账号存起来（已存过就更新）。没登录返回 null
  static Future<SavedAccount?> saveCurrent() async {
    final n = await BiliApi.I.nav();
    if (!n.isLogin || n.mid == 0) return null;
    final blob = await _enc(jsonEncode(await BiliApi.I.snapshotCookies()));
    final a = SavedAccount(n.mid, n.uname, n.face, blob);
    await _put([a, ...all.where((x) => x.mid != a.mid)]);
    return a;
  }

  static SavedAccount? _of(int mid) {
    for (final a in all) {
      if (a.mid == mid) return a;
    }
    return null;
  }

  static Future<List<String>> _raw(SavedAccount a) async => [
    for (final e in jsonDecode(await _dec(a.blob)) as List) '$e',
  ];

  static String? _sess(List<String> raw) {
    for (final r in raw) {
      if (r.startsWith('SESSDATA=')) return Cookie.fromSetCookieValue(r).value;
    }
    return null;
  }

  /// 列表里这个账号存着的 SESSDATA；没存过是 null，解不开会抛
  static Future<String?> sessOf(int mid) async {
    final a = _of(mid);
    return a == null ? null : _sess(await _raw(a));
  }

  /// 自动续期以后，把列表里存的那份也换成新的，不然切回来时拿到的是作废的登录。
  /// 只换和 [was] 是同一份的；这个账号另外登的一份不碰
  static Future<void> renewed(int mid, String was, List<Cookie> cs) async {
    final a = _of(mid);
    if (a == null) return;
    final raw = await _raw(a);
    final s = _sess(raw);
    if (s == null || LoginRenew.mark(s) != was) return;
    final names = {for (final c in cs) c.name};
    raw.removeWhere((r) => names.contains(r.split('=').first));
    raw.addAll(cs.map((c) => '$c'));
    final b = SavedAccount(a.mid, a.name, a.face, await _enc(jsonEncode(raw)));
    await _put([for (final x in all) x.mid == mid ? b : x]);
  }

  /// 停掉没做完的「替账号做事」的任务，免得切号后用新账号去做
  static void _stopAccountJobs() {
    for (final j in Batch.I.jobs.toList()) {
      if (!j.finished && !j.kind.isDownload) Batch.I.cancelJob(j);
    }
  }

  /// 切到 a：先存当前的，再换登录信息
  static Future<void> switchTo(SavedAccount a) async {
    _stopAccountJobs();
    await LoginRenew.I.idle();
    try {
      await saveCurrent();
    } catch (e) {
      // v1.8：以前这里不吭声就切走，当前账号没存过的话登录就丢了
      Oops.note('登录', '切换前没存下当前账号', e);
      final mid = await BiliApi.I.localMid();
      if (mid > 0 && !all.any((x) => x.mid == mid)) {
        throw '当前账号没存下来（可能是网络不好），先不切，免得丢了登录。等会儿再试';
      }
    }
    final List<String> raw;
    try {
      raw = await _raw(_of(a.mid) ?? a); // 列表页开着的时候可能刚续过期
    } catch (e) {
      Oops.note('登录', '「${a.name}」存着的登录信息解不开', e);
      throw '「${a.name}」存着的登录信息解不开了，要重新登录';
    }
    await BiliApi.I.restoreCookies(raw);
    await Store.I.addLog('切换到账号「${a.name}」');
    appReboot?.call();
  }

  /// 登录另一个账号：存好当前的，然后退出登录（不清设置），回主页登新的
  static Future<void> addAnother() async {
    _stopAccountJobs();
    await saveCurrent();
    await BiliApi.I.logout(server: false); // 旧账号存着还要切回来，服务器上不能注销
    appReboot?.call();
  }

  static Future<void> remove(int mid) async {
    await _put(all.where((x) => x.mid != mid).toList());
    // 正登着的账号还要接着用，别把它的续期凭证一起删了
    if (await BiliApi.I.localMid() != mid) await LoginRenew.I.forget(mid);
  }
}
