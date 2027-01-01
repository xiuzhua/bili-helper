// v1.5：检查更新。全走 GitHub 镜像：先读最新 Release 里的 latest.json（版本、更新说明、APK 名字和 SHA-256），
// 有新版就提示；下载 APK 后核对 SHA-256，再打开系统安装界面（安卓不让偷偷装，最后那下「安装」要自己点）。
// 镜像是第三方的：每个镜像挨个试，一个不通换下一个；镜像列表能在设置里改。
// iPhone 版：苹果不许 App 自己装 ipa，所以不自动查、也不下载，只在更新页里告诉人去哪下、怎么装。
// 不发任何用户信息：请求里没有 Cookie、账号、设备号，只有一个固定的 User-Agent。
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:path_provider/path_provider.dart';

import 'plat.dart';
import 'store.dart';
import 'study_focus.dart' show dayKey;
import 'version.dart';

class UpdateInfo {
  final String tag;
  final String version;
  final String notes;
  final String apk;
  final String sha256;

  /// 电脑版压缩包、安装包的名字（可能没有）
  final String win, setup;

  /// iPhone 版的 ipa（可能没有：安卓出了新版，iPhone 版不一定同一天出）
  final String ipa;
  const UpdateInfo({
    required this.tag,
    required this.version,
    this.notes = '',
    this.apk = '',
    this.sha256 = '',
    this.win = '',
    this.setup = '',
    this.ipa = '',
  });

  static UpdateInfo? fromJson(Object? j) {
    if (j is! Map) return null;
    final tag = '${j['tag'] ?? ''}'.trim();
    var ver = '${j['version'] ?? ''}'.trim();
    if (ver.isEmpty && tag.startsWith('v')) ver = tag.substring(1);
    if (tag.isEmpty || Updater.parse(ver) == null) return null;
    final sha = '${j['sha256'] ?? ''}'.trim().toLowerCase();
    String safe(String s) => RegExp(r'^[A-Za-z0-9._\-]+$').hasMatch(s) ? s : '';
    return UpdateInfo(
      tag: RegExp(r'^v?[0-9A-Za-z._\-]+$').hasMatch(tag) ? tag : '',
      version: ver,
      notes: '${j['notes'] ?? ''}',
      apk: safe('${j['apk'] ?? ''}'),
      sha256: RegExp(r'^[0-9a-f]{64}$').hasMatch(sha) ? sha : '',
      win: safe('${j['win'] ?? ''}'),
      setup: safe('${j['setup'] ?? ''}'),
      ipa: safe('${j['ipa'] ?? ''}'),
    );
  }
}

class Updater {
  Updater._();
  static final Updater I = Updater._();

  static const repo = 'xiuzhua/bili-helper';

  /// 仓库主页。换了仓库的话，android_src/MainActivity.kt 的 openLink 也要跟着改
  static const repoUrl = 'https://github.com/$repo';

  /// 放安装包的那一页，iPhone 版从这里下 ipa
  static const releasesUrl = '$repoUrl/releases';

  /// 默认的镜像（前缀 + 完整的 GitHub 地址）。都是常见的公共 GitHub 加速站，哪个不通就换下一个
  static const defaultMirrors = [
    'https://ghfast.top/',
    'https://gh-proxy.com/',
    'https://ghproxy.net/',
  ];

  static List<String> get mirrors {
    final l = Store.I.list('updMirrors');
    final ok = [
      for (final m in l)
        if (okMirror(m)) m.endsWith('/') ? m : '$m/',
    ];
    return ok.isEmpty ? defaultMirrors : ok;
  }

  static Future<void> setMirrors(List<String> l) =>
      Store.I.setList('updMirrors', [
        for (final m in l.map((e) => e.trim()))
          if (okMirror(m)) m,
      ]);

  /// 只认 https 开头、没有空格的地址
  static bool okMirror(String m) =>
      RegExp(r'^https://[A-Za-z0-9.\-]+(:\d+)?(/[^\s]*)?$').hasMatch(m.trim());

  static bool get auto => Store.I.flag('updAuto', true);
  static Future<void> setAuto(bool v) => Store.I.setFlag('updAuto', v);

  /// 点过「跳过这个版本」的
  static String get skipped => Store.I.str('updSkip', '');
  static Future<void> skip(String v) => Store.I.setStr('updSkip', v);

  static String latestJson(String mirror) =>
      '${mirror}https://github.com/$repo/releases/latest/download/latest.json';

  static String assetUrl(String mirror, String tag, String name) =>
      '${mirror}https://github.com/$repo/releases/download/$tag/$name';

  /// 「1.5.0」→ [1, 5, 0]；看不懂返回 null
  static List<int>? parse(String v) {
    final m = RegExp(r'^v?(\d+)\.(\d+)(?:\.(\d+))?').firstMatch(v.trim());
    if (m == null) return null;
    return [
      int.parse(m.group(1)!),
      int.parse(m.group(2)!),
      int.parse(m.group(3) ?? '0'),
    ];
  }

  /// [a] 比 [b] 新
  static bool newer(String a, String b) {
    final x = parse(a), y = parse(b);
    if (x == null || y == null) return false;
    for (var i = 0; i < 3; i++) {
      if (x[i] != y[i]) return x[i] > y[i];
    }
    return false;
  }

  Dio _dio() => Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 20),
      headers: {'User-Agent': 'MiaoLoad-Updater'},
      responseType: ResponseType.plain,
    ),
  );

  /// 测试里换成假的：给地址，返回文字（失败就抛）
  Future<String> Function(String url)? fetchText;

  Future<String> _get(String url) async {
    final f = fetchText;
    if (f != null) return f(url);
    final r = await _dio().get<String>(url);
    return r.data ?? '';
  }

  /// 去看最新版。返回 (最新版信息, 最后一个错误)；最新版为 null = 没查到
  Future<(UpdateInfo?, String)> latest() async {
    var err = '';
    for (final m in mirrors) {
      try {
        final t = await _get(latestJson(m));
        final i = t.indexOf('{');
        if (i < 0) throw const FormatException('不是 JSON');
        final info = UpdateInfo.fromJson(_decode(t.substring(i)));
        if (info == null || info.tag.isEmpty) {
          throw const FormatException('格式不对');
        }
        await Store.I.setStr('updVia', m);
        return (info, '');
      } catch (e) {
        err = '${Uri.tryParse(m)?.host ?? m}：${_short(e)}';
      }
    }
    return (null, err);
  }

  /// 有没有比现在新的版本（[force] = 跳过过的也算）
  Future<(UpdateInfo?, String)> check({bool force = false}) async {
    final (info, err) = await latest();
    await Store.I.setStr('updLastCheck', dayKey(DateTime.now()));
    if (info == null) return (null, err);
    if (!newer(info.version, appVersion)) return (null, '');
    if (!force && skipped == info.version) return (null, '');
    return (info, '');
  }

  /// 打开 App 时：一天最多自动看一次。iPhone 上装不了，弹出来也没用，不自动看
  bool dueToday({DateTime? now}) =>
      !Plat.ios &&
      auto && Store.I.str('updLastCheck', '') != dayKey(now ?? DateTime.now());

  /// 下载 APK 到缓存目录，核对 SHA-256。镜像挨个试；核对不上的删掉换下一个
  Future<String> downloadApk(
    UpdateInfo info, {
    void Function(double p)? onProgress,
    CancelToken? cancel,
  }) async {
    if (Plat.ios) throw StateError('iPhone 装不了安卓的安装包');
    if (info.apk.isEmpty) throw StateError('这个版本没有安卓安装包');
    if (info.sha256.isEmpty) throw StateError('这个版本没给校验值，为了安全不下载');
    final dir = Directory('${(await getTemporaryDirectory()).path}/update');
    await dir.create(recursive: true);
    final path = '${dir.path}/${info.apk}';
    // 以前下过、校验也对，就直接用
    if (await File(path).exists() && await sha256Of(path) == info.sha256) {
      return path;
    }
    var err = '';
    for (final m in mirrors) {
      try {
        await _dio().download(
          assetUrl(m, info.tag, info.apk),
          path,
          cancelToken: cancel,
          onReceiveProgress: (a, b) {
            if (b > 0) onProgress?.call(a / b);
          },
        );
        final got = await sha256Of(path);
        if (got == info.sha256) return path;
        await File(path).delete();
        err = '${Uri.tryParse(m)?.host ?? m}：下下来的文件和校验值对不上，已删掉';
      } catch (e) {
        if (cancel?.isCancelled ?? false) rethrow;
        err = '${Uri.tryParse(m)?.host ?? m}：${_short(e)}';
      }
    }
    throw StateError('下载没成功（$err）');
  }

  static Future<String> sha256Of(String path) async =>
      (await sha256.bind(File(path).openRead()).first).toString();

  /// 是用安装包装的，还是压缩包解开就用的（旁边有没有卸载程序）
  static bool get installed => File(
    '${File(Platform.resolvedExecutable).parent.path}/uninstall.exe',
  ).existsSync();

  /// 电脑版：用浏览器打开的镜像下载地址。装的给安装包，解压的给压缩包
  String? winUrl(UpdateInfo info, {bool? setup}) {
    if (!Plat.desktop) return null;
    final name = (setup ?? installed) && info.setup.isNotEmpty
        ? info.setup
        : info.win;
    if (name.isEmpty) return null;
    return assetUrl(Store.I.str('updVia', mirrors.first), info.tag, name);
  }

  static Object? _decode(String s) {
    try {
      return jsonDecode(s);
    } catch (_) {
      return null;
    }
  }

  static String _short(Object e) {
    if (e is DioException) {
      final c = e.response?.statusCode;
      return c != null ? 'HTTP $c' : (e.message ?? e.type.name);
    }
    final t = '$e';
    return t.length > 80 ? t.substring(0, 80) : t;
  }
}
