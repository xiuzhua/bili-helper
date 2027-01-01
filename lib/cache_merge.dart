// v1.4.0：把 B站 App 的缓存合成 mp4。
// 只处理用户自己选的文件夹 / 文件；不碰别的 App 的私有目录，不用任何系统漏洞。
// - 手机 App 缓存：<av号>/c_<cid>/entry.json + <清晰度>/video.m4s、audio.m4s（老版本是 0.blv、1.blv…）
// - 电脑客户端缓存：一个文件夹里 .videoInfo + <cid>-1-30080.m4s 这种，m4s 开头多了 9 个字符 '0'
// 安卓 11 起普通 App 读不了 Android/data，要先用电脑或文件管理器把缓存拷出来再选

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffmpeg_kit_flutter_new_audio/ffmpeg_kit_config.dart';
import 'package:path_provider/path_provider.dart';

import 'api.dart' show toInt;
import 'batch.dart';
import 'danmaku.dart';
import 'dl_rules.dart';
import 'ff.dart';
import 'ios_mp4.dart';
import 'native.dart';
import 'oops.dart';
import 'plat.dart';
import 'store.dart';

/// 一个能读的文件（文件夹里的真实文件，或从系统选择器挑的）
class CacheSrc {
  /// 相对路径，用 / 分隔；从选择器挑的文件都算在同一层
  final String rel;
  final int size;

  /// 本地真实路径（选择器给的 content:// 文件没有）
  final String? path;

  /// content:// 地址（本地文件没有）
  final String? uri;
  final Stream<List<int>> Function() open;

  const CacheSrc({
    required this.rel,
    required this.size,
    this.path,
    this.uri,
    required this.open,
  });

  String get name => rel.split('/').last;
  String get dir {
    final i = rel.lastIndexOf('/');
    return i < 0 ? '' : rel.substring(0, i);
  }

  Future<String> readText() async => utf8.decode(
    await open().fold<List<int>>(<int>[], (a, b) => a..addAll(b)),
    allowMalformed: true,
  );
}

/// 合成一个视频要的东西
class CachePlan {
  final String title; // 文件名用
  final String group; // 子文件夹（合集 / 番剧 / 多 P 视频的标题），空 = 不分
  final int no; // 编号（第几 P / 第几集），0 = 不编号
  final int of; // 一共几个
  final String owner;
  final String bvid;
  final CacheSrc? video;
  final CacheSrc? audio;
  final List<CacheSrc> blv; // 老格式分段
  final CacheSrc? danmaku;

  const CachePlan({
    required this.title,
    this.group = '',
    this.no = 0,
    this.of = 0,
    this.owner = '',
    this.bvid = '',
    this.video,
    this.audio,
    this.blv = const [],
    this.danmaku,
  });

  bool get ok => video != null || blv.isNotEmpty;

  String get fileName {
    final pre = no > 0 ? numberPrefix(no, of) : '';
    return '$pre${cleanName(title.isEmpty ? (bvid.isEmpty ? '缓存视频' : bvid) : title)}.mp4';
  }

  CachePlan withCount(int n) => CachePlan(
    title: title,
    group: group,
    no: no,
    of: n,
    owner: owner,
    bvid: bvid,
    video: video,
    audio: audio,
    blv: blv,
    danmaku: danmaku,
  );
}

/// entry.json / .videoInfo 里读出来的信息
class CacheMeta {
  final String title;
  final String part;
  final int page;
  final String owner;
  final String bvid;
  final String season; // 番剧 / 合集名（电脑版 groupTitle）
  final int epIndex; // 番剧第几集
  final int avid;
  const CacheMeta({
    this.title = '',
    this.part = '',
    this.page = 0,
    this.owner = '',
    this.bvid = '',
    this.season = '',
    this.epIndex = 0,
    this.avid = 0,
  });
}

/// 手机 App 的 entry.json
CacheMeta parseEntryJson(Map<String, dynamic> j) {
  final pd = (j['page_data'] as Map?) ?? const {};
  final ep = (j['ep'] as Map?) ?? const {};
  if (ep.isNotEmpty) {
    final idx = toInt(ep['index']);
    final it = '${ep['index_title'] ?? ''}'.trim();
    return CacheMeta(
      season: '${j['title'] ?? ''}'.trim(),
      title: [if (idx > 0) '第$idx话', if (it.isNotEmpty) it].join(' '),
      epIndex: idx,
      page: idx,
      bvid: '${ep['bvid'] ?? j['bvid'] ?? ''}',
      avid: toInt(ep['av_id'] ?? j['avid']),
      owner: '${j['owner_name'] ?? ''}',
    );
  }
  return CacheMeta(
    title: '${j['title'] ?? ''}'.trim(),
    part: '${pd['part'] ?? ''}'.trim(),
    page: toInt(pd['page']),
    owner: '${j['owner_name'] ?? ''}',
    bvid: '${j['bvid'] ?? ''}',
    avid: toInt(j['avid']),
  );
}

/// 电脑客户端的 .videoInfo / videoInfo.json
CacheMeta parseVideoInfo(Map<String, dynamic> j) {
  final title = '${j['title'] ?? ''}'.trim();
  final group = '${j['groupTitle'] ?? ''}'.trim();
  return CacheMeta(
    title: title,
    season: group == title ? '' : group,
    page: toInt(j['p']),
    owner: '${j['uname'] ?? ''}',
    bvid: '${j['bvid'] ?? ''}',
    avid: toInt(j['aid'] ?? j['avid']),
  );
}

bool _isMeta(String n) =>
    n == 'entry.json' || n == '.videoInfo' || n == 'videoInfo.json';

final _pcM4s = RegExp(r'^(\d+)-\d+-(\d+)\.m4s$');
const _pcAudioIds = {30216, 30232, 30280, 30250, 30251, 30252, 30255};

/// 电脑版 m4s：按文件名里的流 id 认音频，认不出就小的当音频
(CacheSrc?, CacheSrc?) _pairOf(List<CacheSrc> m4s) {
  CacheSrc? v, a;
  for (final f in m4s) {
    if (f.name == 'video.m4s') v = f;
    if (f.name == 'audio.m4s') a = f;
  }
  if (v != null || a != null) return (v, a);
  final vs = <CacheSrc>[], as = <CacheSrc>[];
  for (final f in m4s) {
    final m = _pcM4s.firstMatch(f.name);
    if (m != null && _pcAudioIds.contains(int.parse(m[2]!))) {
      as.add(f);
    } else {
      vs.add(f);
    }
  }
  if (as.isEmpty && vs.length == 2) {
    vs.sort((x, y) => y.size.compareTo(x.size));
    return (vs[0], vs[1]);
  }
  vs.sort((x, y) => y.size.compareTo(x.size));
  as.sort((x, y) => y.size.compareTo(x.size));
  return (vs.isEmpty ? null : vs.first, as.isEmpty ? null : as.first);
}

int _blvNo(String n) => int.tryParse(n.split('.').first) ?? 0;

/// 从一堆文件里认出能合成的视频。[metaOf]：已经读好的 entry.json / .videoInfo 内容（相对路径 → 信息）
List<CachePlan> planCache(List<CacheSrc> files, Map<String, CacheMeta> metaOf) {
  final byDir = <String, List<CacheSrc>>{};
  for (final f in files) {
    byDir.putIfAbsent(f.dir, () => []).add(f);
  }
  final used = <String>{};
  final out = <(CacheMeta?, CachePlan)>[];

  CachePlan mk(
    CacheMeta? m,
    List<CacheSrc> media,
    CacheSrc? dm,
    String fallback,
  ) {
    final m4s = media.where((f) => f.name.endsWith('.m4s')).toList();
    final blv = media.where((f) => f.name.endsWith('.blv')).toList()
      ..sort((a, b) => _blvNo(a.name).compareTo(_blvNo(b.name)));
    final (v, a) = _pairOf(m4s);
    used.addAll(media.map((e) => e.rel));
    return CachePlan(
      title: m == null ? fallback : (m.title.isEmpty ? fallback : m.title),
      owner: m?.owner ?? '',
      bvid: m?.bvid ?? '',
      video: v,
      audio: a,
      blv: v == null ? blv : const [],
      danmaku: dm,
    );
  }

  // 1) 有 entry.json / .videoInfo 的
  final metas = files.where((f) => _isMeta(f.name)).toList()
    ..sort((a, b) => a.rel.compareTo(b.rel));
  for (final mf in metas) {
    final d = mf.dir;
    final m = metaOf[mf.rel];
    final here = byDir[d] ?? const [];
    // 手机版：媒体在下一层（清晰度文件夹）；电脑版 / 选择器挑的：同一层
    var media = here
        .where((f) => f.name.endsWith('.m4s') || f.name.endsWith('.blv'))
        .toList();
    if (media.isEmpty) {
      for (final e in byDir.entries) {
        final sub = e.key;
        if (sub.startsWith('${d.isEmpty ? '' : '$d/'}') &&
            sub != d &&
            !sub.substring(d.isEmpty ? 0 : d.length + 1).contains('/')) {
          final mm = e.value.where(
            (f) => f.name.endsWith('.m4s') || f.name.endsWith('.blv'),
          );
          if (mm.isNotEmpty) {
            media = mm.toList();
            break;
          }
        }
      }
    }
    media = media.where((f) => !used.contains(f.rel)).toList();
    if (media.isEmpty) continue;
    final dms = here.where((f) => f.name.endsWith('.xml')).toList();
    out.add((m, mk(m, media, dms.isEmpty ? null : dms.first, _lastSeg(d))));
  }

  // 2) 没有说明文件的：同一个文件夹里成对的 m4s，或一串 blv
  final dirs = byDir.keys.toList()..sort();
  for (final d in dirs) {
    final rest = byDir[d]!.where((f) => !used.contains(f.rel)).toList();
    final m4s = rest.where((f) => f.name.endsWith('.m4s')).toList();
    final blv = rest.where((f) => f.name.endsWith('.blv')).toList();
    if (m4s.isEmpty && blv.isEmpty) continue;
    // 电脑版文件名带 cid，一个文件夹里可能有好几个视频
    final byCid = <String, List<CacheSrc>>{};
    for (final f in m4s) {
      final c = _pcM4s.firstMatch(f.name)?[1] ?? '';
      byCid.putIfAbsent(c, () => []).add(f);
    }
    if (blv.isNotEmpty) byCid.putIfAbsent('', () => []).addAll(blv);
    for (final e in byCid.entries) {
      final p = mk(
        null,
        e.value,
        null,
        e.key.isEmpty ? _lastSeg(d) : '${_lastSeg(d)} ${e.key}',
      );
      if (p.ok) out.add((null, p));
    }
  }

  // 3) 编号、分组：同一个 av 号有好几 P，或番剧，就放一个文件夹按顺序编号
  final countBy = <String, int>{};
  String keyOf(CacheMeta m) => m.season.isNotEmpty
      ? 's:${m.season}'
      : (m.avid > 0 ? 'a:${m.avid}' : 'b:${m.bvid}');
  for (final (m, _) in out) {
    if (m != null) countBy.update(keyOf(m), (v) => v + 1, ifAbsent: () => 1);
  }
  final plans = <CachePlan>[];
  for (final (m, p) in out) {
    if (!p.ok) continue;
    if (m == null) {
      plans.add(p);
      continue;
    }
    final n = countBy[keyOf(m)] ?? 1;
    if (m.season.isNotEmpty) {
      plans.add(
        CachePlan(
          title: m.title.isEmpty ? p.title : m.title,
          group: m.season,
          no: m.page,
          of: n,
          owner: p.owner,
          bvid: p.bvid,
          video: p.video,
          audio: p.audio,
          blv: p.blv,
          danmaku: p.danmaku,
        ),
      );
    } else if (n > 1 || (m.part.isNotEmpty && m.page > 1)) {
      plans.add(
        CachePlan(
          title: m.part.isEmpty ? 'P${m.page}' : m.part,
          group: m.title,
          no: m.page,
          of: n,
          owner: p.owner,
          bvid: p.bvid,
          video: p.video,
          audio: p.audio,
          blv: p.blv,
          danmaku: p.danmaku,
        ),
      );
    } else {
      plans.add(p);
    }
  }
  return plans;
}

String _lastSeg(String d) => d.isEmpty ? '' : d.split('/').last;

/// 电脑客户端的 m4s 开头多了 9 个 '0'，去掉才是正常文件
bool hasPcHeader(List<int> head) {
  if (head.length < 9) return false;
  for (var i = 0; i < 9; i++) {
    if (head[i] != 0x30) return false;
  }
  return true;
}

/// 边拷边去掉电脑版的 9 字节头（没有就原样）
Stream<List<int>> stripPcHeader(Stream<List<int>> src) async* {
  final head = BytesBuilder(copy: false);
  var decided = false;
  await for (final c in src) {
    if (decided) {
      yield c;
      continue;
    }
    head.add(c);
    if (head.length < 9) continue;
    final b = head.takeBytes();
    decided = true;
    yield hasPcHeader(b) ? Uint8List.sublistView(b, 9) : b;
  }
  if (!decided && head.length > 0) yield head.takeBytes();
}

/// 拼 ffmpeg 参数。[inputs]：已经能直接读的输入（本地路径或 saf: 参数）
List<String> cacheMuxArgs({
  String? video,
  String? audio,
  String? concatList,
  required String out,
  String title = '',
  String artist = '',
  bool hvc1 = false,
}) {
  final a = <String>[];
  if (concatList != null) {
    a.addAll(['-f', 'concat', '-safe', '0', '-i', concatList]);
    a.addAll(['-map', '0:v?', '-map', '0:a?']);
  } else {
    a.addAll(['-i', video!]);
    if (audio != null)
      a.addAll(['-i', audio, '-map', '0:v:0', '-map', '1:a:0']);
  }
  a.addAll(['-c', 'copy']);
  if (hvc1) a.addAll(['-tag:v:0', 'hvc1']); // iPhone 只认这种标法
  if (title.isNotEmpty) a.addAll(['-metadata', 'title=$title']);
  if (artist.isNotEmpty) a.addAll(['-metadata', 'artist=$artist']);
  a.addAll(['-movflags', '+faststart', '-y', out]);
  return a;
}

/// 读文件夹（安卓 7～10 能直接选 B站 的缓存目录；11 起只能选拷出来的）
Future<List<CacheSrc>> scanCacheDir(String root, {int maxDepth = 5}) async {
  final base = Directory(root);
  final out = <CacheSrc>[];
  Future<void> walk(Directory d, String rel, int depth) async {
    if (depth > maxDepth) return;
    List<FileSystemEntity> ls;
    try {
      ls = await d.list(followLinks: false).toList();
    } catch (_) {
      return;
    }
    for (final e in ls) {
      final n = e.path
          .replaceAll('\\', '/')
          .split('/')
          .last; // v1.4：Windows 列出来带反斜杠
      final r = rel.isEmpty ? n : '$rel/$n';
      if (e is Directory) {
        await walk(e, r, depth + 1);
      } else if (e is File && _wanted(n)) {
        try {
          out.add(
            CacheSrc(
              rel: r,
              size: await e.length(),
              path: e.path.replaceAll('\\', '/'),
              open: e.openRead,
            ),
          );
        } catch (_) {}
      }
    }
  }

  await walk(base, '', 0);
  return out;
}

bool _wanted(String n) =>
    _isMeta(n) ||
    n.endsWith('.m4s') ||
    n.endsWith('.blv') ||
    n == 'danmaku.xml' ||
    n.endsWith('.xml');

/// 读说明文件
Future<Map<String, CacheMeta>> readMetas(List<CacheSrc> files) async {
  final m = <String, CacheMeta>{};
  for (final f in files.where((f) => _isMeta(f.name))) {
    try {
      final j = jsonDecode(await f.readText());
      if (j is! Map<String, dynamic>) continue;
      m[f.rel] = f.name == 'entry.json' ? parseEntryJson(j) : parseVideoInfo(j);
    } catch (e) {
      Oops.note('合并缓存', '有一份视频信息读不懂，跳过了', e);
    }
  }
  return m;
}

/// 真正合成。返回成品路径；出错抛 [StateError]（消息给人看）
class CacheMerger {
  bool _stop = false;
  FfTask? _session;

  void cancel() {
    _stop = true;
    _session?.cancel();
  }

  /// 弄成 ffmpeg 能读的：本地且没有 9 字节头就直接用；否则拷到临时目录（顺便去头）
  Future<String> _input(CacheSrc f, String tmp, List<String> tmps) async {
    final head = await f
        .open()
        .take(1)
        .fold<List<int>>(<int>[], (a, b) => a..addAll(b));
    final pc = hasPcHeader(head);
    if (!pc && f.path != null) return f.path!;
    if (!pc && f.uri != null && !Plat.ios) {
      try {
        final s = await FFmpegKitConfig.getSafParameterForRead(f.uri!);
        if (s != null && s.isNotEmpty) return s;
      } catch (_) {}
    }
    final t = '$tmp/${tmps.length}_${f.name}';
    tmps.add(t);
    final sink = File(t).openWrite();
    try {
      await sink.addStream(stripPcHeader(f.open()));
    } finally {
      await sink.close();
    }
    if (_stop) throw StateError('已取消');
    return t;
  }

  /// 上一次 merge 关于弹幕的提示（v1.5.2）：改存别处 / 没存上时不为空，页面上要显示出来
  String lastNote = '';

  Future<String> merge(
    CachePlan p, {
    bool danmaku = true,
    void Function(String)? onMsg,
  }) async {
    _stop = false;
    lastNote = '';
    final st = Store.I;
    var dir = await Batch.destDir(JobKind.video);
    final sub = groupSubdir(group: p.group, on: st.dlGroupDirs);
    if (sub.isNotEmpty) dir = '$dir/$sub';
    if (!await Batch.ensureWritable(dir)) {
      throw StateError(
        '存不进 ${await Batch.prettyDir(dir)}，${Plat.ios ? '看看手机空间是不是满了' : '给一下存储权限'}',
      );
    }
    final name = p.fileName;
    final target = '$dir/$name';
    if (st.dlSkipExist && await File(target).exists()) {
      onMsg?.call('已存在，跳过');
      return target;
    }
    final tmp = '${(await getTemporaryDirectory()).path}/cache_merge';
    await Directory(tmp).create(recursive: true);
    final tmps = <String>[];
    final outTmp = '$tmp/out_${DateTime.now().microsecondsSinceEpoch}.mp4';
    tmps.add(outTmp);
    try {
      onMsg?.call('准备文件…');
      List<String> args;
      if (p.video != null) {
        final v = await _input(p.video!, tmp, tmps);
        final a = p.audio == null ? null : await _input(p.audio!, tmp, tmps);
        args = cacheMuxArgs(
          video: v,
          audio: a,
          out: outTmp,
          title: p.title,
          artist: p.owner,
          hvc1: Plat.ios && await isHevcMp4(v),
        );
      } else {
        final ins = <String>[];
        for (final b in p.blv) {
          ins.add(await _input(b, tmp, tmps));
        }
        final list = '$tmp/list_${DateTime.now().microsecondsSinceEpoch}.txt';
        tmps.add(list);
        await File(list).writeAsString(
          ins.map((e) => "file '${e.replaceAll("'", r"'\''")}'").join('\n'),
        );
        args = cacheMuxArgs(
          concatList: list,
          out: outTmp,
          title: p.title,
          artist: p.owner,
        );
      }
      if (_stop) throw StateError('已取消');
      onMsg?.call('合成中…');
      await _run(args);
      final f = File(outTmp);
      if (!await f.exists() || await f.length() < 1024)
        throw StateError('合成出来是空的，缓存可能没下完');
      if (Plat.ios) await fixHevcTag(outTmp);
      if (await File(target).exists()) await File(target).delete();
      try {
        await f.rename(target);
      } catch (_) {
        await f.copy(target);
      }
      final scan = [target];
      if (danmaku && p.danmaku != null) {
        List<Dm>? dms;
        try {
          dms = parseDmXml(await p.danmaku!.readText());
        } catch (_) {
          lastNote = '弹幕没存上：缓存里的弹幕文件读不了';
        }
        if (dms != null && dms.isNotEmpty) {
          final (saved, note) = await Batch.writeBesideOr(
            target.replaceFirst(RegExp(r'\.mp4$'), '.ass'),
            dmToAss(dms, o: Batch.assOpts(), title: p.title),
            () => Batch.destDir(JobKind.danmaku, beside: false),
          );
          if (saved != null) scan.add(saved);
          lastNote = note;
        }
      }
      await Native.scan(scan);
      return target;
    } finally {
      for (final t in tmps) {
        try {
          final f = File(t);
          if (await f.exists()) await f.delete();
        } catch (_) {}
      }
    }
  }

  Future<void> _run(List<String> args) async {
    final t = await Ff.start(args); // v1.4：手机 ffmpeg_kit / 电脑 ffmpeg.exe
    _session = t;
    if (_stop) await t.cancel();
    final r = await t.done;
    _session = null;
    if (r.ok) return;
    if (r.cancelled || _stop) throw StateError('已取消');
    throw StateError('合成失败：${r.tail.isEmpty ? '文件可能不完整' : r.tail}');
  }
}
