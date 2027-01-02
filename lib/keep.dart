// v1.8：存档读不出来时先留原件，绝不拿空的盖掉。
//
// 以前每一份存档（单词进度、错题、歌单、AI 记忆…）读坏了都当成空的，下一次保存就把旧的整份盖掉。
// 现在统一走这里读：
//  1. 一条一条读，坏的那条跳过，别的照常；整份断了、中间坏了也把还完整的条目捡出来（[Salvage]）
//  2. 只要有一条没读出来，就把原件一个字不动地另存一份（键名 kept.xxx.时间），再写日志
//  3. 原件和存档在同一个设置文件里：系统每次都是整个文件一起写，所以不会出现
//     「旧的已经盖掉、原件却没存上」的情况
// 原件不进备份、不进局域网同步、不会上传；「清空全部数据」会一起删掉。
import 'dart:convert';

import 'oops.dart';
import 'store.dart';

/// 从断了一截、中间坏了的 JSON 里把还完整的条目捡出来
class Salvage {
  Salvage._();

  /// 返回 (条目, 整份是不是好的)
  static (List<Object?>, bool) list(String raw) {
    try {
      final j = jsonDecode(raw);
      return j is List ? (j, true) : (const [], false);
    } catch (_) {
      final t = raw.trimLeft();
      if (!t.startsWith('[')) return (const [], false);
      return ([for (final m in _members(t, map: false)) m.value], false);
    }
  }

  static (Map<String, Object?>, bool) map(String raw) {
    try {
      final j = jsonDecode(raw);
      if (j is! Map) return (const {}, false);
      return ({for (final e in j.entries) '${e.key}': e.value}, true);
    } catch (_) {
      final t = raw.trimLeft();
      if (!t.startsWith('{')) return (const {}, false);
      return ({for (final m in _members(t, map: true)) m.key: m.value}, false);
    }
  }

  static const _quote = 0x22, _slash = 0x5C, _comma = 0x2C;

  /// 从 [i] 开始找这一条在哪结束：最外层的逗号、收尾的括号，或者到头了
  static int _end(String s, int i) {
    var depth = 0;
    var str = false;
    for (; i < s.length; i++) {
      final c = s.codeUnitAt(i);
      if (str) {
        if (c == _slash) {
          i++;
        } else if (c == _quote) {
          str = false;
        }
        continue;
      }
      switch (c) {
        case _quote:
          str = true;
        case 0x5B || 0x7B: // [ {
          depth++;
        case 0x5D || 0x7D: // ] }
          if (depth == 0) return i;
          depth--;
        case _comma:
          if (depth == 0) return i;
      }
    }
    return s.length;
  }

  static List<MapEntry<String, Object?>> _members(
    String s, {
    required bool map,
  }) {
    final out = <MapEntry<String, Object?>>[];
    final next = map ? ',"' : ',{'; // 坏了一条以后，从下一个像样的开头接着读
    var i = 1;
    var left = s.length * 20 + 10000; // 最多来回看这么多字，坏得再离谱也不会卡住
    int? lost; // 从第几条开始，不能确定是不是最外层的了
    while (i < s.length && left > 0) {
      final e = _end(s, i);
      left -= e - i + 1;
      final piece = s.substring(i, e).trim();
      final atEnd = e >= s.length;
      var ok = piece.isEmpty;
      // 断在最后的数字可能只剩一半（123 → 12），不能要
      if (!ok && (!atEnd || RegExp(r'[}\]"]$').hasMatch(piece))) {
        try {
          final j = jsonDecode(map ? '{$piece}' : '[$piece]');
          if (map) {
            for (final x in (j as Map).entries) {
              out.add(MapEntry('${x.key}', x.value));
            }
          } else {
            for (final x in j as List) {
              out.add(MapEntry('', x));
            }
          }
          ok = true;
        } catch (_) {
          // 这一条坏了，下面往后找
        }
      }
      if (ok && atEnd) break;
      if (ok && s.codeUnitAt(e) == _comma) {
        i = e + 1;
        continue;
      }
      if (ok && s.substring(e + 1).trim().isEmpty) break; // 收尾的括号正好在最后
      // 这条坏了，或者碰到了坏掉那条肚子里的括号：从下一个像样的开头接着读
      lost ??= out.length;
      final n = s.indexOf(next, ok ? e : i);
      if (n < 0) break;
      i = n + 1;
    }
    if (lost == null) return out;
    // 对不上以后捡到的，可能是坏掉那条肚子里的小东西：只要和好的那些长得一样的
    final sure = out.take(lost).toList();
    final Object? like;
    if (sure.isNotEmpty) {
      like = sure.first.value;
    } else {
      // 头一条就坏了：看它开头的第一个键叫什么
      final m = RegExp(
        map
            ? r'^\{\s*"[^"]*"\s*:\s*\{\s*"([^"]*)"\s*:'
            : r'^\[\s*\{\s*"([^"]*)"\s*:',
      ).firstMatch(s);
      if (m == null) return sure;
      like = {m[1]!: null};
    }
    return [...sure, ...out.skip(lost).where((x) => _alike(x.value, like))];
  }

  /// 是不是同一种东西：类型一样；是字典的话，第一个键也一样
  static bool _alike(Object? a, Object? b) => switch ((a, b)) {
    (Map x, Map y) =>
      x.isEmpty || y.isEmpty
          ? x.isEmpty == y.isEmpty
          : x.keys.first == y.keys.first,
    (List _, List _) || (num _, num _) || (String _, String _) => true,
    _ => false,
  };
}

/// 留着的一份原件
class KeptItem {
  /// 在设置里的键名
  final String id;

  /// 是哪一份存档
  final String key;
  final DateTime at;
  final String raw;
  const KeptItem(this.id, this.key, this.at, this.raw);

  String get label => Keep.labelOf(key);

  /// 里面有登录信息或 Key：不给导出，只能删
  bool get secret => Keep.secret.contains(key);
}

class Keep {
  Keep._();

  static const prefix = 'kept.';

  /// 同一份存档最多留几份原件，再多就扔掉内容最少的那份
  static const maxPer = 5;

  /// 要护着的存档：键 → 给人看的名字
  static const names = <String, String>{
    'wordProg': '单词进度',
    'wordCards': '自己加的单词',
    'wordToday': '今天的单词',
    'studyWrong': '错题本',
    'wrongTopics': '错题考点',
    'notebooks': '学习笔记本',
    'lessonLog': '网课记录',
    'planExams': '考试成绩',
    'planWeek': '周计划',
    'gkExams': '考试倒计时',
    'gkBlocks': '每日打卡项',
    'gkTicks': '打卡记录',
    'focusDays': '专注时长',
    'focusFolders': '网课收藏夹',
    'focusCourseVids': '整理好的网课',
    'aiMemory': 'AI 记忆',
    'aiMemHist': 'AI 记忆的旧版本',
    'aiMemQueue': '还没写进记忆的聊天',
    'aiMemMeta': 'AI 记忆的进度',
    'aiChats': 'AI 对话',
    'aiUsage': 'AI 用量',
    'aiDay': '隔天推荐的日子',
    'talkCfg': '陪刷设置',
    'talkKeys': '陪刷单独填的 Key',
    'voiceCfg': '语音朗读设置',
    'voiceKeys': '语音朗读的 Key',
    'talkUse': '陪刷用量',
    'talkAuto': '自动看屏用量',
    'mcpServers': 'AI 插件',
    'mcpSecrets': 'AI 插件的 Key',
    'musicLiked': '喜欢的歌',
    'playlists': '歌单',
    'musicPlays': '听歌次数',
    'musicLast': '听歌时间',
    'lrcMap': '导入的歌词',
    'kwSubs': '关键词订阅',
    'kwFound': '关键词新发现',
    'upRules': 'UP 主下载规则',
    'subs': '订阅的 UP',
    'ups': '关注巡检的 UP',
    'atLists': '@ 名单',
    'dlHist': '下载记录',
    'pendingJobs': '没下完的下载',
    'usageDays': '每天用量',
    'iosBgHint': '后台下载说过一声',
    'clipCount': '剪贴板看到第几版',
    'castHosts': '投过的电视',
    'accounts': '切换账号列表',
  };

  /// 里面有登录信息 / Key 的
  static const secret = {
    'accounts',
    'mcpSecrets',
    'mcpServers',
    'talkKeys',
    'voiceKeys',
  };

  static String labelOf(String key) => names[key] ?? key;

  static final Set<(String, int, int)> _told = {};
  static final Set<String> _checked = {};

  /// 换了一份存储时从头算（Store.init 里调）
  static void reset() {
    _told.clear();
    _checked.clear();
  }

  /// 一条里面嵌着的小条（歌单里的歌、笔记本里的视频）丢了几个
  static int _inner = 0;

  /// 读嵌在一条里面的列表：坏的小条跳过，外面那份照样会留原件
  static List<T> inner<T>(Object? l, T? Function(Object? j) f) {
    if (l is! List) {
      if (l != null) _inner++;
      return [];
    }
    final out = <T>[];
    for (final j in l) {
      T? v;
      try {
        v = f(j);
      } catch (_) {
        // 下面按坏的算
      }
      v == null ? _inner++ : out.add(v);
    }
    return out;
  }

  // ---------------- 读 ----------------

  /// 读一份 JSON 列表。[f] 返回 null 或抛错都算这条坏了
  static List<T> list<T>(
    String key,
    T? Function(Object? j) f, {
    List<T>? ifEmpty,
  }) {
    final raw = Store.I.str(key);
    if (raw.isEmpty) return ifEmpty ?? [];
    final (items, whole) = Salvage.list(raw);
    final out = <T>[];
    var bad = 0;
    final before = _inner;
    for (final j in items) {
      T? v;
      try {
        v = f(j);
      } catch (_) {
        // 下面按坏的算
      }
      v == null ? bad++ : out.add(v);
    }
    bad += _inner - before;
    if (!whole || bad > 0) damaged(key, raw, got: out.length, bad: bad);
    return out;
  }

  /// 读一份 JSON 字典
  static Map<String, T> map<T>(String key, T? Function(Object? v) f) {
    final raw = Store.I.str(key);
    if (raw.isEmpty) return {};
    final (items, whole) = Salvage.map(raw);
    final out = <String, T>{};
    var bad = 0;
    for (final e in items.entries) {
      T? v;
      try {
        v = f(e.value);
      } catch (_) {
        // 下面按坏的算
      }
      v == null ? bad++ : out[e.key] = v;
    }
    if (!whole || bad > 0) damaged(key, raw, got: out.length, bad: bad);
    return out;
  }

  /// 读一份单个的 JSON
  static T? one<T>(String key, T? Function(Object? j) f) {
    final raw = Store.I.str(key);
    if (raw.isEmpty || raw == 'null') return null;
    final before = _inner;
    T? v;
    try {
      v = f(jsonDecode(raw));
    } catch (_) {
      // 下面按坏的算
    }
    final bad = (v == null ? 1 : 0) + _inner - before;
    if (bad > 0) damaged(key, raw, got: v == null ? 0 : 1, bad: bad);
    return v;
  }

  /// 读「一串字符串、每个都是一条 JSON」的存档
  static List<T> strings<T>(String key, T? Function(Object? j) f) {
    final l = Store.I.list(key);
    final out = <T>[];
    var bad = 0;
    for (final s in l) {
      T? v;
      try {
        v = f(jsonDecode(s));
      } catch (_) {
        // 下面按坏的算
      }
      v == null ? bad++ : out.add(v);
    }
    if (bad > 0) damaged(key, jsonEncode(l), got: out.length, bad: bad);
    return out;
  }

  // ---------------- 留原件 ----------------

  /// 有东西读不出来：留原件、写日志。同一份内容只处理一次（界面会反复读）
  static void damaged(String key, String raw, {required int got, int bad = 0}) {
    if (!_told.add((key, raw.length, raw.hashCode))) return;
    if (!put(key, raw)) return;
    Oops.note(
      '存档',
      '「${labelOf(key)}」${bad > 0 ? '有 $bad 条' : '有一截'}读不出来，'
          '读出了 $got 条。原件留好了，没有被盖掉',
    );
  }

  /// 原样留一份。已经留过一模一样的就不重复，返回是不是新留的
  static bool put(String key, String raw) {
    if (raw.isEmpty) return false;
    final have = [
      for (final k in all)
        if (k.key == key) k,
    ];
    if (have.any((k) => k.raw == raw)) return false;
    if (have.length >= maxPer) {
      // 留内容多的：越短的那份能救回来的越少
      have.sort((a, b) => a.raw.length.compareTo(b.raw.length));
      if (have.first.raw.length >= raw.length) return false;
      Store.I.drop(have.first.id);
    }
    var ms = DateTime.now().millisecondsSinceEpoch;
    while (Store.I.has('$prefix$key.$ms')) {
      ms++;
    }
    Store.I.setStr('$prefix$key.$ms', raw);
    return true;
  }

  /// 最后一道保险：要盖掉一份存档之前，看看旧的是不是根本读不懂（每份每次打开只看一次）
  static void beforeWrite(String key, Object? old) {
    if (!names.containsKey(key) || !_checked.add(key)) return;
    if (old is! String || old.isEmpty || key == 'mcpSecrets') return;
    // 加密过的 Key 本来就不是 JSON，不是坏了
    if (secret.contains(key) && RegExp('^[ep]:').hasMatch(old)) return;
    try {
      jsonDecode(old);
    } catch (_) {
      damaged(key, old, got: 0);
    }
  }

  /// 留着的全部原件，新的在前
  static List<KeptItem> get all {
    final out = <KeptItem>[];
    for (final id in Store.I.keysWith(prefix)) {
      final dot = id.lastIndexOf('.');
      final ms = int.tryParse(id.substring(dot + 1));
      if (ms == null || dot <= prefix.length) continue;
      out.add(
        KeptItem(
          id,
          id.substring(prefix.length, dot),
          DateTime.fromMillisecondsSinceEpoch(ms),
          Store.I.str(id),
        ),
      );
    }
    return out..sort((a, b) => b.at.compareTo(a.at));
  }

  static Future<void> remove(String id) => Store.I.drop(id);
}
