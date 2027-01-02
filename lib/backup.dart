// v1.3.0：设置备份 / 恢复。导出成一个 JSON 文件，换手机导回去；也可以放到自己的 WebDAV 网盘。
// 备份「设置」（画质、目录、主题、屏蔽词、订阅的 UP 这些）；v1.7.3 起学习数据也在里面，
// 导入时和这台手机上的合并，不覆盖（见 study_merge.dart）。
// 绝不备份登录信息（Cookie 根本不在这里）、AI 和语音朗读的 Key、WebDAV 密码、插件的请求头、歌单、日志和下载记录。
// 思路参考 PiliPlus 的「导入 / 导出设置」和 WebDAV 备份（代码是自己写的）。
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'native.dart';
import 'oops.dart';
import 'plat.dart';
import 'store.dart';
import 'study_merge.dart';
import 'version.dart';

/// 会备份的设置项（只认这张表里的，导入时也只写这些，别的一律不碰）
const backupKeys = <String>{
  // 外观
  'themeMode', 'themeSeed', 'themeStyle', 'pureBlack', 'homeWatch',
  // AI（不含 Key）
  'aiProv',
  'aiBase',
  'aiModel',
  'aiDeploy',
  'aiVer',
  'aiCompress',
  'aiMode',
  'aiModels',
  'aiEffort',
  'aiStream',
  'aiMemOn',
  'aiMemMax',
  'aiMemFull',
  'aiFrames',
  'pollAt',
  'dlByUp',
  'readOnly',
  'notInterested',
  'closeToTray',
  'steinSkipSeen',
  'upRules',
  'kwSubs',
  'renamePattern',
  'pollDays',
  'dfDays',
  'mcpServers',
  // 下载
  'dlQn',
  'dlCodec',
  'dlHiRes',
  'dlAacCompat',
  'dlAllParts',
  'dlAutoCodec',
  'dlChapters',
  'dlConcurrency',
  'dlConns',
  'dlContainer',
  'dlCoverEmbed',
  'dlDir',
  'dlGroupDirs',
  'dlNaming',
  'dlNfo',
  'dlNotify',
  'dlNumber',
  'dlRetry',
  'dlSkipExist',
  'dlSpeedTest',
  'dlSubDirs',
  'audioFmt', 'mp3Fast', 'mp3Kbps', 'mp3KeepRate', 'mp3Mono', 'mp3Parallel',
  'mkvDanmaku',
  'mkvSubs',
  'subFormats',
  'subUseAi',
  'subBilingual',
  'subSecondLang',
  'subAiTranslate',
  // 弹幕
  'dmArea', 'dmBesideVideo', 'dmFontPct', 'dmFormats', 'dmOpacity', 'dmSpeed',
  // 发现页筛选
  'dfBlock', 'dfDur', 'dfMinPlay', 'dfOrder',
  // 自动化
  'autoLike',
  'autoCoin',
  'coinPerDay',
  'coinPerVideo',
  'coinReserve',
  'perUp',
  'maxPerRun',
  'dailyTask',
  'autoGapMin',
  'pollMin',
  'batchGapSec',
  'atGapSec',
  'atTemplate',
  'ups', 'noCoin', 'atLists',
  // 订阅与工具
  'subs', 'subsOn', 'subsKind', 'subsGapH', 'subsBlock', 'clipDetect',
  // 播放
  'pipAuto',
  // 学习（设置）
  'wordDaily', 'planWeekMin', 'studyRemind', 'lessonAskAlways', 'focusLock',
  'focusHideFeed', 'focusHideComments', 'focusHideUps',
  'liveQuizMode', 'liveQuizEvery',
  // 学习（错题、单词、笔记本、网课记录、成绩、计划、打卡），导入时合并
  ...studyMergeKeys,
};

/// 每项设置该是什么类型（b 开关 / i 整数 / d 小数 / s 文字 / l 列表）。
/// 导入时类型对不上就丢掉，免得把数字写进文字设置、读的时候崩
const backupTypes = <String, String>{
  'themeMode': 's',
  'themeSeed': 's',
  'themeStyle': 's',
  'pureBlack': 'b',
  'homeWatch': 'b',
  'aiProv': 's',
  'aiBase': 's',
  'aiModel': 's',
  'aiDeploy': 's',
  'aiVer': 's',
  'aiCompress': 'b',
  'aiMode': 'b',
  'aiModels': 's',
  'aiEffort': 's',
  'aiStream': 'b',
  'aiMemOn': 'b',
  'aiMemMax': 'i',
  'aiMemFull': 'b',
  'aiFrames': 'i',
  'pollAt': 'i',
  'dlByUp': 'b',
  'readOnly': 'b',
  'closeToTray': 'b',
  'steinSkipSeen': 'b',
  'upRules': 's',
  'kwSubs': 's',
  'renamePattern': 's',
  'notInterested': 'l',
  'pollDays': 'i',
  'dfDays': 'i',
  'mcpServers': 's',
  'dlQn': 'i',
  'dlCodec': 's',
  'dlHiRes': 'b',
  'dlAacCompat': 'b',
  'dlAllParts': 'b',
  'dlAutoCodec': 'b',
  'dlChapters': 'b',
  'dlConcurrency': 'i',
  'dlConns': 'i',
  'dlContainer': 's',
  'dlCoverEmbed': 'b',
  'dlDir': 's',
  'dlGroupDirs': 'b',
  'dlNaming': 'i',
  'dlNfo': 'b',
  'dlNotify': 'b',
  'dlNumber': 'b',
  'dlRetry': 'i',
  'dlSkipExist': 'b',
  'dlSpeedTest': 'b',
  'dlSubDirs': 'b',
  'audioFmt': 's',
  'mp3Fast': 'b',
  'mp3Kbps': 'i',
  'mp3KeepRate': 'b',
  'mp3Mono': 'b',
  'mp3Parallel': 'b',
  'mkvDanmaku': 'b',
  'mkvSubs': 'b',
  'subFormats': 'l',
  'subUseAi': 'b',
  'subBilingual': 'b',
  'subSecondLang': 's',
  'subAiTranslate': 'b',
  'dmArea': 'i',
  'dmBesideVideo': 'b',
  'dmFontPct': 'i',
  'dmFormats': 'l',
  'dmOpacity': 'i',
  'dmSpeed': 'i',
  'dfBlock': 's',
  'dfDur': 'i',
  'dfMinPlay': 'i',
  'dfOrder': 's',
  'autoLike': 'b',
  'autoCoin': 'b',
  'coinPerDay': 'i',
  'coinPerVideo': 'i',
  'coinReserve': 'i',
  'perUp': 'i',
  'maxPerRun': 'i',
  'dailyTask': 'b',
  'autoGapMin': 'i',
  'pollMin': 'i',
  'batchGapSec': 'i',
  'atGapSec': 'i',
  'atTemplate': 's',
  'ups': 'l',
  'noCoin': 'l',
  'atLists': 'l',
  'subs': 'l',
  'subsOn': 'b',
  'subsKind': 's',
  'subsGapH': 'i',
  'subsBlock': 'i',
  'clipDetect': 'b',
  'pipAuto': 'b',
  'wordDaily': 'i',
  'planWeekMin': 'i',
  'studyRemind': 'b',
  'lessonAskAlways': 'b',
  'focusLock': 'i',
  'focusHideFeed': 'b',
  'focusHideComments': 'b',
  'focusHideUps': 'b',
  'liveQuizMode': 's',
  'liveQuizEvery': 'i',
  'studyWrong': 's',
  'wrongTopics': 's',
  'wordProg': 's',
  'wordCards': 's',
  'notebooks': 's',
  'lessonLog': 's',
  'planExams': 's',
  'planWeak': 'l',
  'planWeek': 's',
  'gkExams': 's',
  'gkBlocks': 's',
  'gkTicks': 's',
  'focusDays': 's',
  'focusFolders': 's',
  'focusCourseVids': 's',
};

/// 界面折叠状态这类以前缀区分的
bool backupKeep(String k) => backupKeys.contains(k) || k.startsWith('fold_');

/// 这一项应该是什么类型；不认识的返回 null
String? backupTypeOf(String k) =>
    backupTypes[k] ?? (k.startsWith('fold_') ? 'b' : null);

/// v1.4：敏感设置。别人给的备份 / 局域网另一台设备改了这些，可能把 AI Key 引到别的服务器、
/// 自动花硬币、把文件存到奇怪的地方。导入时默认不动，用户在确认框里单独勾了才写
const backupSensitive = <String>{
  'aiProv',
  'aiBase',
  'mcpServers',
  'autoLike',
  'autoCoin',
  'coinPerDay',
  'coinPerVideo',
  'dlDir',
  'readOnly',
};

/// 导入前给用户看的一项改动
class BackupChange {
  final String key;
  final Object? from;
  final Object to;
  const BackupChange(this.key, this.from, this.to);
  bool get sensitive => backupSensitive.contains(key);

  /// 学习数据：导入时合并，不覆盖
  bool get study => studyMergeKeys.contains(key);
}

/// 导入后这一项会变成什么：学习数据是合并后的，设置就是备份里的
Object? _after(String key, Object? mine, Object theirs) =>
    studyMergeKeys.contains(key) ? mergeStudy(key, mine, theirs) : theirs;

/// 备份 [incoming] 和现在的设置 [current] 比，只列出真的会变的
List<BackupChange> backupDiff(
  Map<String, Object> incoming,
  Map<String, Object> current,
) {
  final out = <BackupChange>[];
  for (final e in incoming.entries) {
    final from = current[e.key];
    final to = _after(e.key, from, e.value);
    if (to != null && '$from' != '$to') out.add(BackupChange(e.key, from, to));
  }
  return out
    ..sort((a, b) => (a.sensitive == b.sensitive ? 0 : (a.sensitive ? -1 : 1)));
}

/// 敏感设置的中文名（确认框里用）
String backupLabel(String k) => switch (k) {
  'aiProv' => 'AI 服务商',
  'aiBase' => 'AI 服务地址',
  'mcpServers' => 'AI 插件',
  'autoLike' => '自动点赞',
  'autoCoin' => '自动投币',
  'coinPerDay' => '每天投币上限',
  'coinPerVideo' => '每个视频投几个币',
  'dlDir' => '下载目录',
  'readOnly' => '只读模式',
  _ => k,
};

/// v1.4：插件地址里像 Key 的部分：查询参数（?ak= / ?key=），或者一段很长的随机串（魔搭把 Token 放在路径里）
final _tokenSeg = RegExp(r'^[A-Za-z0-9_\-]{24,}$');

bool mcpUrlSecret(String url) {
  final u = Uri.tryParse(url);
  if (u == null) return false;
  return u.hasQuery || u.pathSegments.any(_tokenSeg.hasMatch);
}

/// 去掉插件地址里的 Key（查询参数和长随机串路径段），备份 / 同步时用
String mcpUrlNoSecret(String url) {
  final u = Uri.tryParse(url);
  if (u == null || !mcpUrlSecret(url)) return url;
  return Uri(
    scheme: u.scheme,
    host: u.host,
    port: u.hasPort ? u.port : null,
    pathSegments: [
      for (final x in u.pathSegments) _tokenSeg.hasMatch(x) ? 'KEY' : x,
    ],
  ).toString();
}

/// 插件配置里的请求头（常有 Token）和地址里的 Key 去掉再备份
String _stripMcpHeaders(String json) {
  try {
    final l = jsonDecode(json) as List;
    return jsonEncode([
      for (final e in l)
        if (e is Map)
          {
            ...e,
            'h': <String, String>{},
            'url': mcpUrlNoSecret('${e['url'] ?? ''}'),
          }
        else
          e,
    ]);
  } catch (_) {
    return '[]';
  }
}

String _typeOf(Object v) => switch (v) {
  bool _ => 'b',
  int _ => 'i',
  double _ => 'd',
  List _ => 'l',
  _ => 's',
};

/// 把现在的设置做成备份（纯函数，方便测试）
Map<String, dynamic> buildBackup(Map<String, Object> raw, {DateTime? at}) {
  final items = <Map<String, dynamic>>[];
  final keys = raw.keys.where(backupKeep).toList()..sort();
  for (final k in keys) {
    var v = raw[k]!;
    if (k == 'mcpServers' && v is String) v = _stripMcpHeaders(v);
    items.add({'k': k, 't': _typeOf(v), 'v': v});
  }
  return {
    'app': 'bili-helper',
    'kind': 'settings',
    'format': 1,
    'version': appVersion,
    'at': (at ?? DateTime.now()).toIso8601String(),
    'items': items,
  };
}

/// 读备份：只留表里认识的设置、类型对得上的值。不认识的文件抛 FormatException
Map<String, Object> parseBackup(String text) {
  final d = jsonDecode(text);
  if (d is! Map || d['app'] != 'bili-helper' || d['kind'] != 'settings') {
    throw const FormatException('这不是 喵载 的设置备份');
  }
  final out = <String, Object>{};
  for (final e in (d['items'] as List?) ?? const []) {
    if (e is! Map) continue;
    final k = '${e['k'] ?? ''}';
    final v = e['v'];
    final want = backupKeep(k) ? backupTypeOf(k) : null;
    if (want == null || v == null || '${e['t']}' != want) continue;
    // 别的设备上的文件夹，iPhone 上没有也选不了；自动点赞投币这版也不带
    if (Plat.ios && const {'dlDir', 'autoLike', 'autoCoin'}.contains(k))
      continue;
    final ok = switch (want) {
      'b' => v is bool,
      'i' => v is int,
      'd' => v is num,
      's' => v is String,
      'l' => v is List,
      _ => false,
    };
    if (!ok) continue;
    out[k] = switch (want) {
      'd' => (v as num).toDouble(),
      'l' => [for (final x in v as List) '$x'],
      _ => v as Object,
    };
    if (k == 'mcpServers' && out[k] is String)
      out[k] = _stripMcpHeaders(out[k] as String);
  }
  return out;
}

class Backup {
  static const fileName = 'bili-helper-backup.json';

  /// 导出成字节（给「保存到文件」/ WebDAV 用）
  static Uint8List exportBytes() => Uint8List.fromList(
    utf8.encode(
      const JsonEncoder.withIndent(' ').convert(buildBackup(Store.I.rawAll())),
    ),
  );

  /// 导入，返回恢复了几项。[sensitive] 为 false 时敏感设置一律跳过；
  /// 换了 AI 服务地址就把本机的 AI Key 删掉，要用户自己重新填，免得 Key 被送到别人的服务器
  static Future<int> importText(String text, {bool sensitive = false}) async {
    final m = parseBackup(text)
      ..removeWhere((k, _) => !sensitive && backupSensitive.contains(k));
    final oldBase = Store.I.str('aiBase').trim();
    final newBase = m['aiBase'];
    if (newBase is String && newBase.trim() != oldBase) {
      await Store.I.drop('aiKey');
      await Store.I.drop('aiKeyEnc');
    }
    readMine(); // v1.8：这台的有读不出来的，先留好原件再合并
    final mine = Store.I.rawAll();
    for (final e in m.entries) {
      final v = _after(e.key, mine[e.key], e.value);
      if (v != null) await Store.I.rawSet(e.key, v);
    }
    await Store.I.addLog('从备份恢复了 ${m.length} 项');
    return m.length;
  }

  // ---------------- WebDAV（可选） ----------------
  static String get davUrl => Store.I.str('davUrl');
  static String get davUser => Store.I.str('davUser');

  /// 密码和 AI Key 一样，优先用系统密钥库加密存；永远不进备份
  static Future<String> davPass() async {
    final enc = Store.I.str('davPassEnc');
    if (enc.isNotEmpty) {
      try {
        return utf8.decode(base64.decode(await Native.decrypt(enc)));
      } catch (e) {
        Oops.note('备份', '存着的 WebDAV 密码解不开了，要重新填', e);
      }
    }
    return Store.I.str('davPass');
  }

  static Future<void> saveDav(String url, String user, String pass) async {
    final st = Store.I;
    await st.setStr('davUrl', url.trim());
    await st.setStr('davUser', user.trim());
    if (pass.isEmpty) return;
    if (await Native.secureOk()) {
      try {
        await st.setStr(
          'davPassEnc',
          await Native.encrypt(base64.encode(utf8.encode(pass))),
        );
        await st.drop('davPass');
        return;
      } catch (e) {
        Oops.note('备份', 'WebDAV 密码加密不了，先按普通方式存', e);
      }
    }
    await st.setStr('davPass', pass);
    await st.drop('davPassEnc');
  }

  /// 备份文件在 WebDAV 上的完整地址
  static String davFileUrl(String base) {
    var b = base.trim();
    while (b.endsWith('/')) {
      b = b.substring(0, b.length - 1);
    }
    return '$b/$fileName';
  }

  static Future<Options> _davOpts() async {
    final auth = base64.encode(utf8.encode('$davUser:${await davPass()}'));
    return Options(
      headers: {'Authorization': 'Basic $auth'},
      validateStatus: (_) => true,
      sendTimeout: const Duration(seconds: 30),
      receiveTimeout: const Duration(seconds: 30),
    );
  }

  static String _davErr(int code) => switch (code) {
    401 || 403 => '账号或密码不对（$code）',
    404 => '没找到（$code）：先确认地址对，或者还没上传过备份',
    409 => '文件夹不存在（409），先在网盘里建好',
    _ => 'WebDAV 返回 $code',
  };

  static Future<void> davUpload() async {
    if (!davUrl.startsWith('http')) throw StateError('先填 WebDAV 地址');
    final bytes = exportBytes();
    final o = await _davOpts();
    final r = await Dio().put<dynamic>(
      davFileUrl(davUrl),
      data: Stream.fromIterable([bytes]),
      options: o.copyWith(
        contentType: 'application/json',
        headers: {...?o.headers, Headers.contentLengthHeader: bytes.length},
      ),
    );
    final c = r.statusCode ?? 0;
    if (c < 200 || c >= 300) throw StateError(_davErr(c));
  }

  /// v1.4：只下载，导入交给确认框（要先给用户看改了什么）
  static Future<String> davFetch() async {
    if (!davUrl.startsWith('http')) throw StateError('先填 WebDAV 地址');
    final r = await Dio().get<String>(
      davFileUrl(davUrl),
      options: (await _davOpts()).copyWith(responseType: ResponseType.plain),
    );
    final c = r.statusCode ?? 0;
    if (c < 200 || c >= 300) throw StateError(_davErr(c));
    return r.data ?? '';
  }
}
