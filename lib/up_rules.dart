// v1.3：按 UP 主单独设规则：订阅自动下载时下视频还是只要 MP3、放进哪个文件夹、有新视频要不要弹通知。
// 只影响「下载」，不涉及点赞投币。
import 'dart:convert';

import 'api.dart';
import 'store.dart';

class UpRule {
  final int mid;
  final String name;
  final String kind; // '' = 跟全局设置；'video' / 'mp3'
  final String folder; // '' = 不单独放
  final bool notify; // 订阅到新视频时弹通知
  const UpRule({
    required this.mid,
    required this.name,
    this.kind = '',
    this.folder = '',
    this.notify = true,
  });

  Map<String, dynamic> toJson() => {
    'mid': mid,
    'name': name,
    'kind': kind,
    'folder': folder,
    'notify': notify,
  };
  static UpRule fromJson(Map m) => UpRule(
    mid: (m['mid'] as num?)?.toInt() ?? 0,
    name: '${m['name'] ?? ''}',
    kind: '${m['kind'] ?? ''}',
    folder: '${m['folder'] ?? ''}',
    notify: m['notify'] != false,
  );

  UpRule copyWith({String? kind, String? folder, bool? notify}) => UpRule(
    mid: mid,
    name: name,
    kind: kind ?? this.kind,
    folder: folder ?? this.folder,
    notify: notify ?? this.notify,
  );
}

class UpRules {
  UpRules._();

  static List<UpRule> get all {
    try {
      return [
        for (final m
            in (jsonDecode(Store.I.str('upRules', '[]')) as List)
                .whereType<Map>())
          UpRule.fromJson(m),
      ];
    } catch (_) {
      return [];
    }
  }

  static Future<void> put(UpRule r) =>
      _save([r, ...all.where((x) => !_same(x, r.mid, r.name))]);

  static Future<void> remove(UpRule r) =>
      _save(all.where((x) => !_same(x, r.mid, r.name)).toList());

  static Future<void> _save(List<UpRule> l) =>
      Store.I.setStr('upRules', jsonEncode([for (final r in l) r.toJson()]));

  static bool _same(UpRule r, int mid, String name) =>
      (mid > 0 && r.mid == mid) || (mid <= 0 && r.name.trim() == name.trim());

  static UpRule? of(int mid, String name, [List<UpRule>? list]) {
    for (final r in list ?? _safeAll()) {
      if ((mid > 0 && r.mid == mid) ||
          (r.name.isNotEmpty && r.name.trim() == name.trim()))
        return r;
    }
    return null;
  }

  static List<UpRule> _safeAll() {
    try {
      return all;
    } catch (_) {
      return const [];
    }
  }

  /// 下载时放的子文件夹：规则里写了就用规则的
  static String? folderFor(VideoItem v) {
    final r = of(v.upMid, v.upName);
    return r == null || r.folder.trim().isEmpty ? null : r.folder.trim();
  }
}
