// B站接口封装
// 接口地址与参数均对照以下来源核对（2026-12-10）：
//   - guohuiyuan/biligo v1.0.0（秀猪 B站后台在用的 Go 库）
//   - bggRGjQaUbCoE/PiliPlus main 分支 lib/http/api.dart
//   - PiliPlus lib/http/video.dart / download.dart（DASH 高清取流、推荐、搜索、评论）
import 'dart:convert';
import 'dart:io' show Cookie, Directory, FileSystemException, ZLibDecoder;
import 'dart:math';
import 'dart:typed_data';

import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:dio_cookie_manager/dio_cookie_manager.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:path_provider/path_provider.dart';

import 'dl_guard.dart';
import 'danmaku.dart';
import 'dl_meta.dart';
import 'login_renew.dart';
import 'native.dart';
import 'online.dart';
import 'oops.dart';
import 'pgc.dart';
import 'secure_cookie.dart';
import 'store.dart';
import 'usage.dart';
import 'clip.dart';
import 'wbi.dart';

/// v1.4：B站 偶尔回 code 0 但 data 是 null / 不是对象（风控、接口改版）。
/// 以前硬转换直接崩，现在报一个看得懂的错
Map<String, dynamic> dataOf(Map d) {
  final v = d['data'];
  if (v is Map) return v.cast<String, dynamic>();
  throw ApiError(-1, 'B站 这次没返回内容，稍后再试');
}

class ApiError implements Exception {
  final int code;
  final String message;
  ApiError(this.code, this.message);

  /// -412 / -352 为风控拦截，遇到应立即停手
  bool get isRiskControl => code == -412 || code == -352;

  @override
  String toString() => '[$code] $message';
}

int toInt(dynamic v) => v is int ? v : int.tryParse('$v') ?? 0;

class UpInfo {
  final int mid;
  final String name;
  final String face;
  UpInfo({required this.mid, required this.name, required this.face});

  Map<String, dynamic> toJson() => {'mid': mid, 'name': name, 'face': face};
  factory UpInfo.fromJson(Map<String, dynamic> j) => UpInfo(
    mid: toInt(j['mid']),
    name: '${j['name'] ?? ''}',
    face: '${j['face'] ?? ''}',
  );
}

class VideoItem {
  final int aid;
  final String bvid;
  final String title;
  final int upMid;
  final String upName;
  final int pubTs;
  final String cover;
  final String duration; // 形如 "12:34"
  final String play; // 播放量文字
  /// 只下这几个分P（cid）；空 = 按设置里「多 P 视频全部下载」来
  final List<int> cids;

  /// 从哪个收藏夹 / 合集 / 订阅来的（v1.4.0，下载时按它分文件夹）；空 = 不分
  final String group;

  /// 在合集里是第几个（从 1 开始，下载时文件名前面加编号）；0 = 不编号
  final int no;

  /// 合集一共几个（决定编号补几位零：99 个以内 01，100 个起 001）
  final int of;
  VideoItem({
    required this.aid,
    required this.bvid,
    required this.title,
    required this.upMid,
    required this.upName,
    required this.pubTs,
    this.cover = '',
    this.duration = '',
    this.play = '',
    this.cids = const [],
    this.group = '',
    this.no = 0,
    this.of = 0,
  });

  /// 同一个视频挑了不同分P，算不同的任务
  String get partKey => cids.join(',');

  /// v1.2.0：B站 课堂的一节课（bvid 写成 cheese:课时id）
  bool get isCourse => bvid.startsWith('cheese:');
  int get courseEp => isCourse ? int.tryParse(bvid.substring(7)) ?? 0 : 0;

  /// v1.3.0：番剧的一集（bvid 写成 pgc:ep_id）
  bool get isPgc => bvid.startsWith('pgc:');
  int get pgcEp => isPgc ? int.tryParse(bvid.substring(4)) ?? 0 : 0;

  /// 网页地址（普通视频 / 课程 / 番剧）
  String get webUrl => isCourse
      ? 'https://www.bilibili.com/cheese/play/ep$courseEp'
      : isPgc
      ? 'https://www.bilibili.com/bangumi/play/ep$pgcEp'
      : 'https://www.bilibili.com/video/$bvid';

  /// 课程课时、番剧集数：一个「视频」就是一个文件，没有分P、没有普通稿件信息
  bool get isEpisode => isCourse || isPgc;

  /// 番剧一集包成「视频」：按番名分文件夹、按集数编号
  factory VideoItem.pgcOf(PgcSeason s, PgcEp e) => VideoItem(
    aid: e.aid,
    bvid: 'pgc:${e.epId}',
    title: e.display.isEmpty ? s.title : e.display,
    upMid: 0,
    upName: s.title,
    pubTs: 0,
    cover: e.cover.isEmpty ? s.cover : e.cover,
    duration: e.durSec <= 0
        ? ''
        : '${e.durSec ~/ 60}:${'${e.durSec % 60}'.padLeft(2, '0')}',
    cids: [e.cid],
    group: e.section.isEmpty ? s.title : '${s.title} ${e.section}',
    no: e.section.isEmpty ? e.index : 0,
    of: e.section.isEmpty ? s.total : 0,
  );

  /// 课程课时包成「视频」：按课程名分文件夹、按课时编号
  factory VideoItem.courseOf(Course c, CourseEp e) => VideoItem(
    aid: e.aid,
    bvid: 'cheese:${e.epId}',
    title: e.title,
    upMid: c.upMid,
    upName: c.upName,
    pubTs: 0,
    cover: e.cover.isEmpty ? c.cover : e.cover,
    duration: e.durSec <= 0
        ? ''
        : '${e.durSec ~/ 60}:${'${e.durSec % 60}'.padLeft(2, '0')}',
    cids: [e.cid],
    group: c.title,
    no: e.index,
    of: c.total,
  );

  CourseEp get asCourseEp => CourseEp(
    epId: courseEp,
    aid: aid,
    cid: cids.isEmpty ? 0 : cids.first,
    index: no,
    title: title,
  );

  /// 挑好分P的副本
  VideoItem withCids(List<int> c) => VideoItem(
    aid: aid,
    bvid: bvid,
    title: title,
    upMid: upMid,
    upName: upName,
    pubTs: pubTs,
    cover: cover,
    duration: duration,
    play: play,
    cids: List.unmodifiable(c),
    group: group,
    no: no,
    of: of,
  );

  /// 记上来源（收藏夹 / 合集名）和编号的副本
  VideoItem withGroup(String g, {int no = 0, int of = 0}) => VideoItem(
    aid: aid,
    bvid: bvid,
    title: title,
    upMid: upMid,
    upName: upName,
    pubTs: pubTs,
    cover: cover,
    duration: duration,
    play: play,
    cids: cids,
    group: g,
    no: no,
    of: of,
  );

  Map<String, dynamic> toJson() => {
    'aid': aid,
    'bvid': bvid,
    'title': title,
    'mid': upMid,
    'up': upName,
    'ts': pubTs,
    'cover': cover,
    'dur': duration,
    'play': play,
    if (cids.isNotEmpty) 'cids': cids,
    if (group.isNotEmpty) 'grp': group,
    if (no > 0) 'no': no,
    if (of > 0) 'of': of,
  };

  factory VideoItem.fromJson(Map<String, dynamic> j) => VideoItem(
    aid: toInt(j['aid']),
    bvid: '${j['bvid'] ?? ''}',
    title: '${j['title'] ?? ''}',
    upMid: toInt(j['mid']),
    upName: '${j['up'] ?? ''}',
    pubTs: toInt(j['ts']),
    cover: '${j['cover'] ?? ''}',
    duration: '${j['dur'] ?? ''}',
    play: '${j['play'] ?? ''}',
    cids: [for (final c in (j['cids'] as List?) ?? const []) toInt(c)],
    group: '${j['grp'] ?? ''}',
    no: toInt(j['no']),
    of: toInt(j['of']),
  );

  /// 动态原图任务用：一条动态包成一个"视频"，图片地址用换行拼在 cover 里，bvid 放动态 id
  factory VideoItem.dynOf(DynPost p) => VideoItem(
    aid: -(int.tryParse(p.id) ?? p.ts),
    bvid: p.id,
    title: p.text.isEmpty ? '${p.upName} 的动态（${p.pics.length} 图）' : p.text,
    upMid: p.mid,
    upName: p.upName,
    pubTs: p.ts,
    cover: p.pics.join('\n'),
  );

  /// 下载头像任务用：把 UP 包成一个"视频"（aid 用负的 mid，避免和真视频撞）
  factory VideoItem.faceOf(UpInfo u) => VideoItem(
    aid: -u.mid,
    bvid: '',
    title: '${u.name} 的头像',
    upMid: u.mid,
    upName: u.name,
    pubTs: 0,
    cover: u.face,
  );
}

/// 一个分P
class VideoPart {
  final int cid;
  final int page; // 第几 P，从 1 开始
  final String title;
  final String duration;
  const VideoPart({
    required this.cid,
    required this.page,
    required this.title,
    this.duration = '',
  });
}

/// 视频详情：分P + 所属合集（ugc_season）
class VideoDetail {
  final VideoItem video;
  final List<VideoPart> pages;
  final String seasonTitle; // 空 = 不在合集里
  final List<VideoItem> episodes; // 合集里的全部视频（按合集顺序）
  final List<String> episodeSections; // 和 episodes 一一对应：所在小节名
  final String ogvUrl; // 其实是番剧 / 课程：它自己的网页；空 = 普通视频
  const VideoDetail({
    required this.video,
    required this.pages,
    this.seasonTitle = '',
    this.episodes = const [],
    this.episodeSections = const [],
    this.ogvUrl = '',
  });

  bool get inSeason => episodes.length > 1;
  bool get multiPart => pages.length > 1;
}

/// 清晰度 qn → 文字
String qnLabel(int qn) => switch (qn) {
  129 => 'HDR Vivid',
  127 => '8K',
  126 => '杜比视界',
  125 => 'HDR',
  120 => '4K',
  116 => '1080P60',
  112 => '1080P+',
  100 => '智能修复',
  80 => '1080P',
  74 => '720P60',
  64 => '720P',
  32 => '480P',
  16 => '360P',
  6 => '240P',
  _ => 'qn$qn',
};

/// 编码字符串 → 文字
String codecLabel(String c) {
  if (c.startsWith('avc')) return 'AVC';
  if (c.startsWith('hev') || c.startsWith('hvc')) return 'HEVC';
  if (c.startsWith('av01')) return 'AV1';
  if (c.startsWith('dvh') || c.startsWith('dvav')) return '杜比视界';
  return c;
}

/// 取流结果：DASH（音视频分开）或者老式分段
class PlayPick {
  final bool isDash;
  final List<String> videoUrls; // 主地址在前，备用在后
  final List<String> audioUrls; // 空 = 没有音轨
  final List<List<String>> segments; // 非 DASH 时的分段，每段 [主, 备用…]
  final int qn;
  final String codecs;
  final String audioCodecs;
  final int width;
  final int height;
  final String fps;

  /// 普通 AAC 音轨（码率最高的那条）。主音轨是无损 / 杜比时，用它做兼容音轨或兜底；
  /// 主音轨本身就是 AAC 时为空
  final List<String> aacUrls;

  /// 这个视频一共有哪些清晰度（含要登录 / 大会员的档）；判断「是不是被降画质了」用
  final List<int> acceptQn;

  /// v1.5：DASH 画面 / 声音的初始化段和索引位置（只下其中一段时用）；拿不到是 null
  final SegBase? videoSeg;
  final SegBase? audioSeg;
  PlayPick({
    required this.isDash,
    this.videoUrls = const [],
    this.audioUrls = const [],
    this.segments = const [],
    required this.qn,
    this.codecs = '',
    this.audioCodecs = '',
    this.width = 0,
    this.height = 0,
    this.fps = '',
    this.aacUrls = const [],
    this.acceptQn = const [],
    this.videoSeg,
    this.audioSeg,
  });

  bool get isHevc => codecs.startsWith('hev') || codecs.startsWith('hvc');
  bool get isFlac => audioCodecs.toLowerCase().contains('flac');

  /// 主音轨是杜比（ec-3 / ac-3）
  bool get isDolby {
    final c = audioCodecs.toLowerCase();
    return c.contains('ec-3') || c.contains('ac-3');
  }

  /// 主音轨是不是「高规格」（无损 / 杜比），这类音轨不少播放器放不出声
  bool get hiResAudio => isFlac || isDolby;

  String get label {
    final c = codecLabel(codecs);
    return c.isEmpty ? qnLabel(qn) : '${qnLabel(qn)} · $c';
  }
}

/// v1.6：每档清晰度估出来的大小（字节）
class DlSizes {
  /// 清晰度 qn → 视频 + 音轨一共多大
  final Map<int, int> video;

  /// 只要音频：M4A（不转码，就是 B站 的音轨）/ MP3（按设置的码率）
  final int m4a;
  final int mp3;
  final double seconds;
  const DlSizes(this.video, this.m4a, this.mp3, this.seconds);
}

/// 按码率 × 时长估大小。同一档有好几种编码时，挑和下载设置一样的那种（和真正下载时挑的一致）
DlSizes? estimateSizes(Map data, {String codec = 'avc', int mp3Kbps = 320}) {
  final dash = data['dash'];
  if (dash is! Map) return null;
  var sec = toInt(dash['duration']).toDouble();
  if (sec <= 0) sec = toInt(data['timelength']) / 1000;
  if (sec <= 0) return null;
  final videos = ((dash['video'] as List?) ?? const []).whereType<Map>();
  final audios =
      ((dash['audio'] as List?) ?? const []).whereType<Map>().toList()..sort(
        (a, b) => toInt(b['bandwidth']).compareTo(toInt(a['bandwidth'])),
      );
  final aBw = audios.isEmpty ? 0 : toInt(audios.first['bandwidth']);
  int bytes(int bw) => (bw * sec / 8).round();
  final want = switch (codec) {
    'hevc' => ['hev', 'hvc'],
    'av1' => ['av01'],
    _ => ['avc'],
  };
  final byQn = <int, List<Map>>{};
  for (final v in videos) {
    byQn.putIfAbsent(toInt(v['id']), () => []).add(v);
  }
  final out = <int, int>{};
  for (final e in byQn.entries) {
    if (e.key <= 0) continue;
    final pick = e.value.firstWhere(
      (v) => want.any((p) => '${v['codecs'] ?? ''}'.startsWith(p)),
      orElse: () => e.value.reduce(
        (a, b) => toInt(a['bandwidth']) >= toInt(b['bandwidth']) ? a : b,
      ),
    );
    final bw = toInt(pick['bandwidth']);
    if (bw > 0) out[e.key] = bytes(bw + aBw);
  }
  return DlSizes(out, bytes(aBw), bytes(mp3Kbps * 1000), sec);
}

/// 「约 230 MB」
String sizeText(int b) {
  if (b <= 0) return '';
  if (b >= 1024 * 1024 * 1024) {
    return '约 ${(b / 1024 / 1024 / 1024).toStringAsFixed(1)} GB';
  }
  final mb = b / 1024 / 1024;
  if (mb >= 10) return '约 ${mb.round()} MB';
  if (mb >= 1) return '约 ${mb.toStringAsFixed(1)} MB';
  return '约 ${(b / 1024).round().clamp(1, 1023)} KB';
}

/// 从取流接口的 data / result 里挑清晰度、编码、音轨（普通视频和番剧共用）
PlayPick pickFromPlayData(
  Map data,
  int qn, {
  String codec = 'avc',
  bool hiRes = false,
}) {
  List<String> urlsOf(Map m) => [
    '${m['baseUrl'] ?? m['base_url'] ?? m['url'] ?? ''}',
    for (final b in ((m['backupUrl'] ?? m['backup_url']) as List?) ?? const [])
      '$b',
  ].where((s) => s.startsWith('http')).toList();

  final accept = [
    for (final x in (data['accept_quality'] as List?) ?? const []) toInt(x),
  ].where((x) => x > 0).toList();
  final dash = data['dash'] as Map<String, dynamic>?;
  final videos = ((dash?['video'] as List?) ?? const [])
      .whereType<Map>()
      .toList();
  if (videos.isNotEmpty) {
    // 清晰度：不超过想要的那档里最高的；全都比它高就取最低档
    final ids = videos.map((v) => toInt(v['id'])).toSet().toList()..sort();
    final under = ids.where((x) => x <= qn);
    final target = under.isEmpty ? ids.first : under.last;
    final same = videos.where((v) => toInt(v['id']) == target).toList();
    final order = <String>[
      ...switch (codec) {
        'hevc' => ['hev', 'hvc'],
        'av1' => ['av01'],
        _ => ['avc'],
      },
      'avc',
      'hev',
      'hvc',
      'av01',
      'dvh',
      'dva',
    ];
    Map pick = same.first;
    outer:
    for (final p in order) {
      for (final v in same) {
        if ('${v['codecs'] ?? ''}'.startsWith(p)) {
          pick = v;
          break outer;
        }
      }
    }

    // 音频：普通 AAC 按码率从高到低；开了「无损/杜比」就先看 FLAC、杜比
    final normal =
        ((dash?['audio'] as List?) ?? const []).whereType<Map>().toList()..sort(
          (a, b) => toInt(b['bandwidth']).compareTo(toInt(a['bandwidth'])),
        );
    final dolby = (((dash?['dolby'] as Map?)?['audio'] as List?) ?? const [])
        .whereType<Map>();
    final flac = (dash?['flac'] as Map?)?['audio'];
    final audios = <Map>[
      if (hiRes && flac is Map) flac,
      if (hiRes) ...dolby,
      ...normal,
    ];
    final audio = audios.isEmpty ? null : audios.first;
    final aac = normal.isEmpty || identical(audio, normal.first)
        ? null
        : normal.first;
    return PlayPick(
      isDash: true,
      videoUrls: urlsOf(pick),
      audioUrls: audio == null ? const [] : urlsOf(audio),
      aacUrls: aac == null ? const [] : urlsOf(aac),
      qn: target,
      codecs: '${pick['codecs'] ?? ''}',
      audioCodecs: '${audio?['codecs'] ?? ''}',
      width: toInt(pick['width']),
      height: toInt(pick['height']),
      fps: '${pick['frameRate'] ?? pick['frame_rate'] ?? ''}',
      acceptQn: accept,
      videoSeg: SegBase.of(pick),
      audioSeg: audio == null ? null : SegBase.of(audio),
    );
  }

  // 少数老视频没有 DASH，只给分段的 flv / mp4
  final durl = ((data['durl'] as List?) ?? const []).whereType<Map>().toList();
  if (durl.isEmpty) throw ApiError(-1, '没拿到视频地址');
  return PlayPick(
    isDash: false,
    segments: [for (final s in durl) urlsOf(s)],
    qn: toInt(data['quality']),
    acceptQn: accept,
  );
}

/// v1.3.0：AI 总结（B站 官方，或者自己的 AI 读字幕生成）
class AiSummary {
  final bool ok;
  final String summary;
  final List<AiOutline> outline;
  final String why; // 没有总结时的原因
  final bool mine; // true = 用自己配置的 AI 读字幕生成的
  const AiSummary({
    required this.ok,
    this.summary = '',
    this.outline = const [],
    this.why = '',
    this.mine = false,
  });

  /// conclusion/get 的 data：code 0 有总结，1 没识别到语音，-1 不支持
  factory AiSummary.parse(Map data) {
    final code = toInt(data['code']);
    final m = (data['model_result'] as Map?) ?? const {};
    final summary = '${m['summary'] ?? ''}'.trim();
    final outline = [
      for (final o in ((m['outline'] as List?) ?? const []).whereType<Map>())
        AiOutline(
          title: '${o['title'] ?? ''}',
          at: toInt(o['timestamp']),
          points: [
            for (final p
                in ((o['part_outline'] as List?) ?? const []).whereType<Map>())
              (at: toInt(p['timestamp']), text: '${p['content'] ?? ''}'),
          ],
        ),
    ];
    if (code == 0 && (summary.isNotEmpty || outline.isNotEmpty)) {
      return AiSummary(ok: true, summary: summary, outline: outline);
    }
    return AiSummary(
      ok: false,
      why: switch (code) {
        1 => 'B站 没识别到这个视频的语音，没有生成总结',
        -1 => 'B站 不给这个视频做 AI 总结',
        _ => 'B站 还没给这个视频生成 AI 总结',
      },
    );
  }
}

/// 总结里的一段（带时间点）
class AiOutline {
  final String title;
  final int at; // 秒
  final List<({int at, String text})> points;
  const AiOutline({required this.title, this.at = 0, this.points = const []});
}

/// v1.2.0：在线预览的地址
class PreviewSrc {
  final List<String> urls;
  final int qn;
  final List<(int, String)> accept; // 能选的清晰度（只到 1080P）
  final String bvid;
  const PreviewSrc({
    required this.urls,
    required this.qn,
    this.accept = const [],
    this.bvid = '',
  });
}

/// v1.2.0：B站 课堂课程（只列自己买过的）
class Course {
  final int seasonId;
  final String title;
  final String cover;
  final String subtitle;
  final int total;
  final String done;
  final String upName;
  final int upMid;
  const Course({
    required this.seasonId,
    required this.title,
    this.cover = '',
    this.subtitle = '',
    this.total = 0,
    this.done = '',
    this.upName = '',
    this.upMid = 0,
  });
}

/// 课程里的一节
class CourseEp {
  final int epId;
  final int aid;
  final int cid;
  final int index;
  final String title;
  final int durSec;
  final String cover;
  final bool playable;
  const CourseEp({
    required this.epId,
    required this.aid,
    required this.cid,
    required this.index,
    required this.title,
    this.durSec = 0,
    this.cover = '',
    this.playable = true,
  });
}

/// 某个 UP 的全部投稿，分页拉取。
/// 优先走空间投稿接口（wbi 签名）；被风控拦了就自动改走按 UP 翻动态。
class VideoPager {
  final int mid;
  VideoPager(this.mid);

  final List<VideoItem> items = [];
  bool hasMore = true;
  int? total;
  bool _useDyn = false;
  int _pn = 1;
  String _offset = '';

  bool get usingFallback => _useDyn;

  Future<List<VideoItem>> next() async {
    if (!hasMore) return const [];
    final api = BiliApi.I;
    if (_pn == 1 && api.spaceBlocked) _useDyn = true;
    if (!_useDyn) {
      try {
        final (list, count) = await api.spaceVideos(mid, _pn);
        total = count;
        _pn++;
        items.addAll(list);
        hasMore = list.isNotEmpty && items.length < count;
        return list;
      } catch (e) {
        if (isOffline(e)) rethrow; // 没网，换哪个接口都一样
        if (_pn > 1) rethrow; // 翻到一半才出错，就别换方式了，免得重复
        if (e is ApiError && e.isRiskControl)
          api.spaceBlocked = true; // 本次运行不再试空间接口
        _useDyn = true;
      }
    }
    final (list, offset, more) = await api.dynVideos(mid, _offset);
    _offset = offset;
    hasMore = more && offset.isNotEmpty;
    final seen = items.map((e) => e.aid).toSet();
    final fresh = list.where((v) => seen.add(v.aid)).toList();
    items.addAll(fresh);
    return fresh;
  }

  /// 一直翻到底
  Future<List<VideoItem>> all({
    void Function(int)? onProgress,
    bool Function()? cancelled,
  }) async {
    final rnd = Random();
    while (hasMore) {
      if (cancelled?.call() == true) break;
      await next();
      onProgress?.call(items.length);
      if (hasMore)
        await Future.delayed(Duration(milliseconds: 1000 + rnd.nextInt(1000)));
    }
    return items;
  }
}

/// 登录体检结果（v1.4.0）
class LoginHealth {
  final bool loggedIn;

  /// B站 说「该换一份新的 Cookie 了」。登一个月左右就会来一次，旧的照样能用到真正到期那天，
  /// 所以只拿它当续期的信号，不拿它吓人
  final bool needRefresh;
  final DateTime? expires; // 登录 Cookie 的过期时间（拿不到为 null）
  final bool vip;

  /// 这次有没有真问到 B站。没网时问不到，只能看本机存的过期时间
  final bool asked;
  const LoginHealth({
    required this.loggedIn,
    this.asked = true,
    this.needRefresh = false,
    this.expires,
    this.vip = false,
  });
}

/// SESSDATA 中间那截就是到期时间（秒）。Cookie 自己没带日期时（从链接、登录页里拿的）看它
DateTime? sessExpiry(String v) {
  final p = v.replaceAll(RegExp('%2C', caseSensitive: false), ',').split(',');
  final s = p.length < 2 ? null : int.tryParse(p[1]);
  // 2020 年到 2100 年之间才算数，别的就是格式变了
  if (s == null || s < 1577836800 || s > 4102444800) return null;
  return DateTime.fromMillisecondsSinceEpoch(s * 1000);
}

class NavInfo {
  final bool isLogin;
  final int mid;
  final String uname;
  final double money;
  final String face;
  final int level;
  final int curExp;
  final int nextExp;
  final int vipStatus; // 1 = 大会员有效
  final String vipLabel; // 「大会员」「年度大会员」
  NavInfo(
    this.isLogin,
    this.mid,
    this.uname,
    this.money, {
    this.face = '',
    this.level = 0,
    this.curExp = 0,
    this.nextExp = 0,
    this.vipStatus = 0,
    this.vipLabel = '',
  });

  bool get isVip => vipStatus == 1;

  /// 没登录的样子
  static NavInfo get guest => NavInfo(false, 0, '', 0);

  Map<String, Object> toJson() => {
    'in': isLogin,
    'mid': mid,
    'name': uname,
    'money': money,
    'face': face,
    'lv': level,
    'exp': curExp,
    'next': nextExp,
    'vip': vipStatus,
    'vipL': vipLabel,
  };

  static NavInfo fromJson(Map<String, dynamic> j) => NavInfo(
    j['in'] == true,
    toInt(j['mid']),
    '${j['name'] ?? ''}',
    j['money'] is num ? (j['money'] as num).toDouble() : 0,
    face: '${j['face'] ?? ''}',
    level: toInt(j['lv']),
    curExp: toInt(j['exp']),
    nextExp: toInt(j['next']),
    vipStatus: toInt(j['vip']),
    vipLabel: '${j['vipL'] ?? ''}',
  );
}

/// 每日经验任务完成情况（/x/member/web/exp/reward）
class DailyReward {
  final bool login;
  final bool watch;
  final bool share;
  final int coinsExp; // 投币获得的经验，满 50
  DailyReward(this.login, this.watch, this.share, this.coinsExp);
}

/// av 号 → BV 号（算法照 PiliPlus utils/id_utils.dart）
String av2bv(int aid) {
  const xorCode = 23442827791579;
  const maxAid = 1 << 51;
  const base = 58;
  const table = 'FcwAPNKTMug3GV5Lj7EJnHpWsx4tb8haYeviqBz6rkCy12mUSDQX9RdoZf';
  final b = 'BV1000000000'.split('');
  var i = b.length - 1;
  var tmp = (maxAid | aid) ^ xorCode;
  while (tmp > 0) {
    b[i--] = table[tmp % base];
    tmp ~/= base;
  }
  void swap(int x, int y) {
    final t = b[x];
    b[x] = b[y];
    b[y] = t;
  }

  swap(3, 9);
  swap(4, 7);
  return b.join();
}

/// 账号统计（/x/web-interface/nav/stat）
class NavStat {
  final int following;
  final int follower;
  final int dynamics;
  const NavStat(this.following, this.follower, this.dynamics);
}

/// 收藏夹 / 订阅的合集
class FavFolder {
  final int id;
  final String title;
  final String cover;
  final int count;
  final bool isSeason; // true = 合集（season），false = 收藏夹
  final String upName;
  const FavFolder({
    required this.id,
    required this.title,
    this.cover = '',
    this.count = 0,
    this.isSeason = false,
    this.upName = '',
  });
}

/// 一条字幕轨
/// 一条带图的动态（图文 / 老的相册动态）
class DynPost {
  final String id;
  final int mid;
  final String upName;
  final int ts;
  final String text;
  final List<String> pics; // 原图地址（已去掉 @ 缩略参数）
  const DynPost(this.id, this.mid, this.upName, this.ts, this.text, this.pics);
}

/// 一条「回复我的」通知
class ReplyNotice {
  final int id;
  final String user;
  final int userMid;
  final int type; // 评论区类型：1 视频，11/17 动态 …
  final int oid; // 评论区 id（视频 = aid）
  final int rpid; // 对方这条评论
  final int root; // 所在楼层（0 = 自己就是楼层）
  final String content; // 对方说了啥
  final String myContent; // 回复的是我哪句
  final String title; // 视频 / 动态标题
  final String uri;
  final int ts;
  const ReplyNotice({
    required this.id,
    required this.user,
    required this.userMid,
    required this.type,
    required this.oid,
    required this.rpid,
    required this.root,
    required this.content,
    required this.myContent,
    required this.title,
    required this.uri,
    required this.ts,
  });
}

/// 写 NFO / 弹幕要用的视频详细信息（/x/web-interface/view）
class VideoMeta {
  final String bvid;
  final String title;
  final String desc;
  final String tname; // 分区
  final int pubTs;
  final int upMid;
  final String upName;
  final String upFace;
  final String cover;
  final String season; // 所属合集名
  final Map<int, int> partSec; // cid → 时长（秒）
  final int durationSec;
  List<String> tags;
  VideoMeta({
    required this.bvid,
    required this.title,
    this.desc = '',
    this.tname = '',
    this.pubTs = 0,
    this.upMid = 0,
    this.upName = '',
    this.upFace = '',
    this.cover = '',
    this.season = '',
    this.partSec = const {},
    this.durationSec = 0,
    this.tags = const [],
  });
}

class SubtitleTrack {
  final String lan; // zh-CN / ai-zh / en-US …
  final String lanDoc; // 「中文（中国）」
  final String url;
  final bool ai; // AI 生成
  const SubtitleTrack(this.lan, this.lanDoc, this.url, this.ai);
}

/// 一句字幕：起止秒 + 文字
typedef SubLine = ({double from, double to, String text});

class BiliApi {
  BiliApi._();
  static final BiliApi I = BiliApi._();

  static const _ua =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/141.0.0.0 Safari/537.36';
  static const _api = 'https://api.bilibili.com';
  static const _passport = 'https://passport.bilibili.com';

  late Dio _dio;
  late PersistCookieJar _jar;
  bool _inited = false;

  /// 空间投稿接口被风控过，本次运行改走动态接口
  bool spaceBlocked = false;

  /// 登录 Cookie 是否加密保存（Keystore 不可用的手机会退回明文）
  bool cookieEncrypted = false;

  /// 给分段下载器等外部模块用（带 Cookie 和 B站 请求头）
  Dio get dio => _dio;

  /// 测试里假装 App 被关掉重开：下次 init 从存着的文件重新读
  @visibleForTesting
  void restart() => _inited = false;

  Future<void> init() async {
    if (_inited) return;
    final dir = await getApplicationSupportDirectory();
    final plain = '${dir.path}/cookies/';
    if (await Native.secureOk()) {
      cookieEncrypted = true;
      _jar = PersistCookieJar(
        storage: SecureFileStorage(
          '${dir.path}/cookies_enc/',
          encrypt: Native.encrypt,
          decrypt: Native.decrypt,
          legacyDir: plain,
          onLog: (m) => Store.I.addLog(m),
        ),
      );
    } else {
      // v1.8：以前能加密、这次不能，会显示成没登录。加密的那份还在，下次密钥库好了就回来
      if (await Directory('${dir.path}/cookies_enc').exists()) {
        Oops.note('登录', '系统的密钥库这次用不了，之前加密存的登录信息打不开，先当没登录');
      }
      _jar = PersistCookieJar(storage: FileStorage(plain));
    }
    _dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 15),
        receiveTimeout: const Duration(seconds: 15),
        headers: {
          'User-Agent': _ua,
          'Referer': 'https://www.bilibili.com/',
          'Origin': 'https://www.bilibili.com',
          'Accept': 'application/json, text/plain, */*',
          'Accept-Language': 'zh-CN,zh;q=0.9',
        },
        validateStatus: (s) => s != null && s < 500,
      ),
    );
    _dio.interceptors.add(CookieManager(_jar));
    _dio.interceptors.add(Online.watcher); // 看有没有网
    _inited = true;
  }

  /// 访问一次主站，拿到 buvid3 等基础 cookie
  Future<void> warmUp() async {
    try {
      await _dio.get(
        'https://www.bilibili.com/',
        options: Options(responseType: ResponseType.plain),
      );
    } catch (_) {}
  }

  Map<String, dynamic> _json(dynamic data) {
    if (data is Map<String, dynamic>) return data;
    if (data is String) {
      try {
        final j = jsonDecode(data);
        if (j is Map<String, dynamic>) return j;
      } on FormatException {
        // 是个网页：B站 出故障了，或者这个 Wi-Fi 要先登录
        throw ApiError(-1, 'B站 没正经回话，可能是这个网要先登录才能用');
      }
    }
    throw ApiError(-1, '返回格式异常');
  }

  void _check(Map<String, dynamic> d) {
    final code = toInt(d['code']);
    if (code != 0) throw ApiError(code, '${d['message'] ?? '未知错误'}');
  }

  Future<Map<String, dynamic>> _get(
    String url, [
    Map<String, dynamic>? q,
  ]) async {
    final r = await _dio.get(url, queryParameters: q);
    return _json(r.data);
  }

  Future<Map<String, dynamic>> _postForm(
    String url,
    Map<String, dynamic> form,
  ) async {
    final r = await _dio.post(
      url,
      data: form,
      options: Options(contentType: Headers.formUrlEncodedContentType),
    );
    return _json(r.data);
  }

  Future<String> _csrf() async {
    final cookies = await _jar.loadForRequest(Uri.parse(_api));
    for (final c in cookies) {
      if (c.name == 'bili_jct') return c.value;
    }
    throw ApiError(-101, '登录信息缺少 bili_jct，请重新登录');
  }

  // ---------------- 登录 ----------------

  /// 返回 (二维码内容, qrcode_key)
  Future<(String, String)> qrGenerate() async {
    final d = await _get('$_passport/x/passport-login/web/qrcode/generate');
    _check(d);
    return ('${d['data']['url']}', '${d['data']['qrcode_key']}');
  }

  /// 返回扫码状态码：0 成功 / 86101 未扫码 / 86090 已扫码待确认 / 86038 已过期
  Future<int> qrPoll(String key) async {
    final d = await _get('$_passport/x/passport-login/web/qrcode/poll', {
      'qrcode_key': key,
    });
    _check(d);
    final data = dataOf(d);
    final code = toInt(data['code']);
    if (code == 0) await signedIn(data);
    return code;
  }

  /// 登录成功以后（扫码、短信、密码都走这里）：Cookie 没写进来的从链接里补，再记下续期用的凭证
  Future<void> signedIn(Map data) async {
    await _saveCookiesFromUrl('${data['url'] ?? ''}');
    await LoginRenew.I.remember('${data['refresh_token'] ?? ''}');
  }

  /// 登录用的那几样 Cookie（发给 api.bilibili.com 的），名字 → 值
  Future<Map<String, String>> loginCookies() async => {
    for (final c in await _jar.loadForRequest(Uri.parse(_api)))
      if (loginCookieNames.contains(c.name)) c.name: c.value,
  };

  static const loginCookieNames = {
    'SESSDATA',
    'bili_jct',
    'DedeUserID',
    'DedeUserID__ckMd5',
    'sid',
  };

  /// 把登录 Cookie 写进来（续期换来的、从 B站 登录页里拿的），别的 Cookie 不动
  Future<void> putLoginCookies(List<Cookie> cs) =>
      _jar.saveFromResponse(Uri.parse('https://www.bilibili.com/'), cs);

  /// 兜底：如果 Set-Cookie 没被写入，就从登录成功返回的跳转链接里补齐
  Future<void> _saveCookiesFromUrl(String url) async {
    final existing = await _jar.loadForRequest(Uri.parse(_api));
    if (existing.any((c) => c.name == 'SESSDATA')) return;
    final qi = url.indexOf('?');
    if (qi < 0) return;
    final wanted = {'SESSDATA', 'bili_jct', 'DedeUserID', 'DedeUserID__ckMd5'};
    final cookies = <Cookie>[];
    for (final part in url.substring(qi + 1).split('&')) {
      final eq = part.indexOf('=');
      if (eq <= 0) continue;
      final k = part.substring(0, eq);
      final v = part.substring(eq + 1);
      if (!wanted.contains(k)) continue;
      try {
        cookies.add(
          Cookie(k, v)
            ..domain = '.bilibili.com'
            ..path = '/',
        );
      } catch (e) {
        Oops.note('登录', '登录拿回来的「$k」存不下，登录可能不完整', e);
      }
    }
    if (cookies.isNotEmpty) {
      await _jar.saveFromResponse(
        Uri.parse('https://www.bilibili.com/'),
        cookies,
      );
    }
  }

  /// v1.4：退出登录。[server] 为 true 时先请求 B站 让这份登录在服务器上失效
  /// （拷走的 Cookie 也跟着作废），失败也照样删本机 Cookie。
  /// 切换账号时要留着旧账号的登录，所以传 false。
  /// 返回 false = B站 那边没注销成功（没联上网），只删了本机的
  Future<bool> logout({bool server = true}) async {
    await LoginRenew.I.idle();
    if (server) await LoginRenew.I.forget(await localMid());
    var done = true;
    if (server && await localMid() > 0) {
      try {
        final csrf = await _csrf();
        await _dio.post(
          '$_passport/login/exit/v2',
          data: {'biliCSRF': csrf},
          options: Options(contentType: Headers.formUrlEncodedContentType),
        );
      } catch (e) {
        // 没网 / 已经失效：只删本机，但要让人知道
        done = false;
        Oops.note('登录', '退出时没联上 B站，那边的登录没注销掉', e);
      }
    }
    await _jar.deleteAll();
    await LastLogin.clear();
    return done;
  }

  /// v1.3：多账号切换用。只是把当前登录 Cookie 存一份 / 换回去，不在账号之间做任何操作
  Future<List<String>> snapshotCookies() async {
    final seen = <String>{};
    final out = <String>[];
    for (final u in ['https://www.bilibili.com/', '$_api/', '$_passport/']) {
      for (final c in await _jar.loadForRequest(Uri.parse(u))) {
        if (seen.add('${c.domain}|${c.path}|${c.name}')) {
          c.domain ??= '.bilibili.com';
          out.add(c.toString());
        }
      }
    }
    return out;
  }

  Future<void> restoreCookies(List<String> raw) async {
    final cs = <Cookie>[];
    for (final r in raw) {
      try {
        cs.add(Cookie.fromSetCookieValue(r));
      } catch (e) {
        Oops.note('登录', '有一条存着的登录信息读不出来，跳过了', e);
      }
    }
    // v1.8：先读懂了再换。以前是先删掉现在的登录，读不出来就两头都没了
    if (raw.isNotEmpty && cs.isEmpty) throw StateError('存着的登录信息读不出来');
    await _jar.deleteAll();
    if (cs.isNotEmpty) {
      await _jar.saveFromResponse(Uri.parse('https://www.bilibili.com/'), cs);
    }
  }

  /// 本机登录的是哪个账号（看 Cookie，不联网）；没登录是 0
  Future<int> localMid() async {
    for (final c in await _jar.loadForRequest(Uri.parse(_api))) {
      if (c.name == 'DedeUserID') return int.tryParse(c.value) ?? 0;
    }
    return 0;
  }

  /// 本机存着登录没有（只看 Cookie，不联网）：没有 = 0，有但认不出编号 = -1，不然是账号编号。
  /// 登录 Cookie 自己到期了的不算
  Future<int> savedLogin() async {
    var has = false;
    var mid = 0;
    for (final c in await _jar.loadForRequest(Uri.parse(_api))) {
      if (c.name == 'SESSDATA' && c.value.isNotEmpty) has = true;
      if (c.name == 'DedeUserID') mid = int.tryParse(c.value) ?? 0;
    }
    return !has
        ? 0
        : mid > 0
        ? mid
        : -1;
  }

  /// 登录状态体检（v1.4.0）：有没有登录、B站 是不是提示该刷新登录了、登录 Cookie 哪天过期。
  /// 只读两个接口，不改任何东西；网络不好时拿到多少算多少
  Future<LoginHealth> loginHealth() async {
    final cookies = await _jar.loadForRequest(Uri.parse(_api));
    DateTime? expires;
    String csrf = '';
    var hasSess = false;
    for (final c in cookies) {
      if (c.name == 'SESSDATA') {
        hasSess = true;
        expires = c.expires ?? sessExpiry(c.value);
      }
      if (c.name == 'bili_jct') csrf = c.value;
    }
    if (!hasSess) return const LoginHealth(loggedIn: false);
    var loggedIn = true;
    var vip = false;
    var asked = true;
    try {
      final n = await nav();
      loggedIn = n.isLogin;
      vip = n.isVip;
    } catch (_) {
      asked = false; // 没问到不等于登录掉了
    }
    var refresh = false;
    if (loggedIn && csrf.isNotEmpty) {
      try {
        final d = await _get('$_passport/x/passport-login/web/cookie/info', {
          'csrf': csrf,
        });
        if (toInt(d['code']) == -101) {
          loggedIn = false;
        } else {
          refresh = (d['data'] as Map?)?['refresh'] == true;
        }
      } catch (_) {}
    }
    return LoginHealth(
      loggedIn: loggedIn,
      asked: asked,
      needRefresh: refresh,
      expires: expires,
      vip: vip,
    );
  }

  Future<NavInfo> nav() async {
    final d = await _get('$_api/x/web-interface/nav');
    // 只有这两种才是 B站 在说登没登录：0 登着，-101 没登。
    // 被风控、出故障时也会回话，以前那也当成没登录，害人白扫一次码
    final code = toInt(d['code']);
    if (d['code'] == null || (code != 0 && code != -101)) {
      throw ApiError(code == 0 ? -1 : code, '${d['message'] ?? 'B站 没说清登录状态'}');
    }
    final data = (d['data'] as Map<String, dynamic>?) ?? {};
    if (data['isLogin'] is! bool) throw ApiError(-1, 'B站 没说清登录状态');
    final money = data['money'];
    final lv = (data['level_info'] as Map?) ?? const {};
    final level = toInt(lv['current_level']);
    return NavInfo(
      data['isLogin'] == true,
      toInt(data['mid']),
      '${data['uname'] ?? ''}',
      money is num ? money.toDouble() : double.tryParse('$money') ?? 0,
      face: '${data['face'] ?? ''}',
      level: level,
      curExp: toInt(lv['current_exp']),
      // 6 级满级时 next_exp 是字符串 "--"
      nextExp: level >= 6 ? toInt(lv['current_exp']) : toInt(lv['next_exp']),
      vipStatus: toInt(data['vipStatus']),
      vipLabel: '${(data['vip_label'] as Map?)?['text'] ?? ''}',
    );
  }

  // ---------------- 每日任务 ----------------

  Future<DailyReward> dailyReward() async {
    final r = await _dio.get(
      '$_api/x/member/web/exp/reward',
      options: Options(
        headers: {
          'Referer': 'https://account.bilibili.com/account/home',
          'Origin': 'https://account.bilibili.com',
        },
      ),
    );
    final d = _json(r.data);
    _check(d);
    final data = dataOf(d);
    return DailyReward(
      data['login'] == true,
      data['watch'] == true,
      data['share'] == true,
      toInt(data['coins']),
    );
  }

  /// 返回 (cid, 时长秒, 是否原创)。原创 copyright=1，转载=2
  Future<(int, int, bool)> videoView(int aid) async {
    final d = await _get('$_api/x/web-interface/view', {'aid': aid});
    _check(d);
    final data = dataOf(d);
    return (
      toInt(data['cid']),
      toInt(data['duration']),
      toInt(data['copyright']) != 2,
    );
  }

  /// 上报观看进度（BiliBiliToolPro 同款字段）
  Future<void> heartbeat({
    required int aid,
    required String bvid,
    required int cid,
    required int mid,
    required int playedTime,
    required int startTs,
  }) async {
    final r = await _dio.post(
      '$_api/x/click-interface/web/heartbeat',
      queryParameters: {'aid': aid, 'played_time': playedTime},
      data: {
        'aid': aid,
        'cid': cid,
        'bvid': bvid,
        'mid': mid,
        'csrf': await _csrf(),
        'played_time': playedTime,
        'real_played_time': playedTime,
        'realtime': playedTime,
        'start_ts': startTs,
        'type': 3,
        'dt': 2,
        'play_type': 3,
      },
      options: Options(contentType: Headers.formUrlEncodedContentType),
    );
    _check(_json(r.data));
  }

  Future<void> share(int aid) async {
    final d = await _postForm('$_api/x/web-interface/share/add', {
      'aid': aid,
      'csrf': await _csrf(),
      'eab_x': 1,
      'ramval': 3 + DateTime.now().millisecond % 17,
      'source': 'web_normal',
      'ga': 1,
    });
    _check(d);
  }

  // ---------------- 关注列表 ----------------

  Future<List<UpInfo>> followings(int myMid) async {
    final out = <UpInfo>[];
    for (var pn = 1; pn <= 40; pn++) {
      final d = await _get('$_api/x/relation/followings', {
        'vmid': myMid,
        'pn': pn,
        'ps': 50,
        'order': 'desc',
        'order_type': '',
      });
      _check(d);
      final list = (d['data']?['list'] as List?) ?? const [];
      for (final e in list) {
        out.add(
          UpInfo(
            mid: toInt(e['mid']),
            name: '${e['uname'] ?? ''}',
            face: '${e['face'] ?? ''}',
          ),
        );
      }
      if (list.length < 50) break;
      await Future.delayed(const Duration(milliseconds: 800));
    }
    return out;
  }

  // ---------------- UP 动态里的图片（原图） ----------------

  /// 某 UP 空间动态的一页，只挑带图的（图文 opus / 老相册 draw；转发的不要）。
  /// 返回 (带图的动态, 下一页 offset, 是否还有)
  Future<(List<DynPost>, String, bool)> dynImages(
    int mid,
    String offset,
  ) async {
    final d = await _get('$_api/x/polymer/web-dynamic/v1/feed/space', {
      'host_mid': mid,
      'features': 'itemOpusStyle',
      if (offset.isNotEmpty) 'offset': offset,
    });
    if (toInt(d['code']) == 4101132) return (<DynPost>[], '', false);
    _check(d);
    final data = dataOf(d);
    final out = <DynPost>[];
    for (final it in (data['items'] as List?) ?? const []) {
      final m = it['modules'];
      final author = m?['module_author'];
      final major = m?['module_dynamic']?['major'];
      if (author == null || major == null) continue;
      final pics = <String>[];
      var text = '';
      final opus = major['opus'];
      if (opus is Map) {
        for (final p in (opus['pics'] as List?) ?? const []) {
          pics.add(rawImg('${p['url'] ?? ''}'));
        }
        text = '${opus['title'] ?? ''}'.trim();
        if (text.isEmpty) text = '${opus['summary']?['text'] ?? ''}';
      }
      final draw = major['draw'];
      if (draw is Map) {
        for (final p in (draw['items'] as List?) ?? const []) {
          pics.add(rawImg('${p['src'] ?? ''}'));
        }
        text = '${m?['module_dynamic']?['desc']?['text'] ?? ''}';
      }
      pics.removeWhere((e) => e.isEmpty);
      if (pics.isEmpty) continue;
      out.add(
        DynPost(
          '${it['id_str'] ?? ''}',
          toInt(author['mid']),
          '${author['name'] ?? ''}',
          toInt(author['pub_ts']),
          text.replaceAll(RegExp(r'\s+'), ' ').trim(),
          pics,
        ),
      );
    }
    return (out, '${data['offset'] ?? ''}', data['has_more'] == true);
  }

  // ---------------- 搜 UP ----------------

  Future<List<UpInfo>> searchUser(String keyword) async {
    final q = await _wbiSign({
      'search_type': 'bili_user',
      'keyword': keyword,
      'page': 1,
      'platform': 'pc',
      'web_location': 1430654,
    });
    final r = await _dio.get(
      '$_api/x/web-interface/wbi/search/type',
      queryParameters: q,
      options: Options(headers: {'Referer': 'https://search.bilibili.com/'}),
    );
    final d = _json(r.data);
    _check(d);
    final data = (d['data'] as Map<String, dynamic>?) ?? const {};
    if (data['v_voucher'] != null) throw ApiError(-352, '搜索触发了 B站 风控');
    return [
      for (final e in ((data['result'] as List?) ?? const []).whereType<Map>())
        if (toInt(e['mid']) > 0)
          UpInfo(
            mid: toInt(e['mid']),
            name: _plain('${e['uname'] ?? ''}'),
            face: '${e['upic'] ?? ''}',
          ),
    ];
  }

  // ---------------- 回复我的 / 回复评论 ----------------

  Future<List<ReplyNotice>> replyNotices() async {
    final d = await _get('$_api/x/msgfeed/reply', {
      'platform': 'web',
      'build': 0,
      'mobi_app': 'web',
    });
    _check(d);
    final out = <ReplyNotice>[];
    for (final e
        in ((d['data']?['items'] as List?) ?? const []).whereType<Map>()) {
      final u = e['user'] as Map? ?? const {};
      final it = e['item'] as Map? ?? const {};
      if (toInt(it['source_id']) <= 0) continue;
      out.add(
        ReplyNotice(
          id: toInt(e['id']),
          user: '${u['nickname'] ?? ''}',
          userMid: toInt(u['mid']),
          type: toInt(it['business_id']),
          oid: toInt(it['subject_id']),
          rpid: toInt(it['source_id']),
          root: toInt(it['root_id']),
          content: '${it['source_content'] ?? ''}',
          myContent:
              '${it['target_reply_content'] ?? ''}${it['root_reply_content'] ?? ''}',
          title: '${it['title'] ?? ''}',
          uri: '${it['uri'] ?? ''}',
          ts: toInt(e['reply_time']),
        ),
      );
    }
    return out;
  }

  /// v1.3：评论区主楼一页（wbi 版接口，mode 3 = 按热度，2 = 按时间）
  Future<Map> replyMainRaw(int aid, String offset, {int mode = 3}) async {
    final q = await _wbiSign({
      'oid': aid,
      'type': 1,
      'mode': mode,
      'pagination_str': jsonEncode({'offset': offset}),
      'plat': 1,
      'web_location': 1315875,
    });
    final d = await _get('$_api/x/v2/reply/wbi/main', q);
    _check(d);
    return (d['data'] as Map?) ?? const {};
  }

  /// v1.3：楼中楼一页（每页 20 条）
  Future<Map> replySubRaw(int aid, int root, int pn) async {
    final d = await _get('$_api/x/v2/reply/reply', {
      'oid': aid,
      'type': 1,
      'root': root,
      'ps': 20,
      'pn': pn,
    });
    _check(d);
    return (d['data'] as Map?) ?? const {};
  }

  /// 回复某条评论（楼中楼）：root = 楼层，parent = 直接回的那条
  Future<void> replyTo(
    int type,
    int oid,
    int root,
    int parent,
    String message,
  ) async {
    final r = await _dio.post(
      '$_api/x/v2/reply/add',
      data: {
        'type': type,
        'oid': oid,
        'root': root,
        'parent': parent,
        'message': message,
        'csrf': await _csrf(),
      },
      options: Options(contentType: Headers.formUrlEncodedContentType),
    );
    _check(_json(r.data));
  }

  // ---------------- 私信 ----------------

  static const _vc = 'https://api.vc.bilibili.com';

  /// 私信会话列表（最近 20 个）：(对方 mid, 名字, 未读数, 最后一条文字, 时间)
  Future<List<(int, String, int, String, int)>> dmSessions() async {
    final d = await _get('$_vc/session_svr/v1/session_svr/get_sessions', {
      'session_type': 1,
      'group_fold': 1,
      'unfollow_fold': 0,
      'sort_rule': 2,
      'build': 0,
      'mobi_app': 'web',
    });
    _check(d);
    final ss = ((d['data']?['session_list'] as List?) ?? const [])
        .whereType<Map>()
        .toList();
    final ids = [
      for (final s in ss) toInt(s['talker_id']),
    ].where((e) => e > 0).toList();
    final names = <int, String>{};
    if (ids.isNotEmpty) {
      try {
        final c = await _get('$_vc/account/v1/user/cards', {
          'uids': ids.join(','),
        });
        for (final u in ((c['data'] as List?) ?? const []).whereType<Map>()) {
          names[toInt(u['mid'])] = '${u['name'] ?? ''}';
        }
      } catch (_) {}
    }
    return [
      for (final s in ss)
        (
          toInt(s['talker_id']),
          names[toInt(s['talker_id'])] ?? '${s['talker_id']}',
          toInt(s['unread_count']),
          _dmText(s['last_msg']),
          toInt((s['last_msg'] as Map?)?['timestamp'] ?? s['session_ts']),
        ),
    ];
  }

  static String _dmText(dynamic m) {
    if (m is! Map) return '';
    final c = '${m['content'] ?? ''}';
    try {
      final j = jsonDecode(c);
      if (j is Map) return '${j['content'] ?? j['title'] ?? '[图片/卡片]'}';
    } catch (_) {}
    return c;
  }

  /// 和某人的最近私信（旧的在前）：(是否我发的, 文字)
  Future<List<(bool, String)>> dmMessages(
    int talker,
    int myMid, {
    int size = 20,
  }) async {
    final d = await _get('$_vc/svr_sync/v1/svr_sync/fetch_session_msgs', {
      'talker_id': talker,
      'session_type': 1,
      'size': size,
      'build': 0,
      'mobi_app': 'web',
    });
    _check(d);
    final ms = ((d['data']?['messages'] as List?) ?? const [])
        .whereType<Map>()
        .toList();
    return [
      for (final m in ms.reversed)
        (toInt(m['sender_uid']) == myMid, _dmText(m)),
    ];
  }

  /// 发私信（文字）。web 端写法：表单 + w_ 参数 wbi 签名
  Future<void> dmSend(int myMid, int to, String text) async {
    final csrf = await _csrf();
    final dev = _uuid4();
    final q = await _wbiSign({
      'w_sender_uid': myMid,
      'w_receiver_id': to,
      'w_dev_id': dev,
    });
    final r = await _dio.post(
      '$_vc/web_im/v1/web_im/send_msg',
      queryParameters: q,
      data: {
        'msg[sender_uid]': myMid,
        'msg[receiver_id]': to,
        'msg[receiver_type]': 1,
        'msg[msg_type]': 1,
        'msg[msg_status]': 0,
        'msg[dev_id]': dev,
        'msg[timestamp]': DateTime.now().millisecondsSinceEpoch ~/ 1000,
        'msg[new_face_version]': 1,
        'msg[content]': jsonEncode({'content': text}),
        'from_firework': 0,
        'build': 0,
        'mobi_app': 'web',
        'csrf_token': csrf,
        'csrf': csrf,
      },
      options: Options(
        contentType: Headers.formUrlEncodedContentType,
        headers: {
          'Referer': 'https://message.bilibili.com/',
          'Origin': 'https://message.bilibili.com',
        },
      ),
    );
    _check(_json(r.data));
  }

  static String _uuid4() {
    final b = List<int>.generate(16, (_) => _rnd.nextInt(256));
    b[6] = (b[6] & 0x0f) | 0x40;
    b[8] = (b[8] & 0x3f) | 0x80;
    final h = b
        .map((e) => e.toRadixString(16).padLeft(2, '0'))
        .join()
        .toUpperCase();
    return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
  }

  // ---------------- 某个关注 UP 的最近投稿 ----------------

  /// 按 UP 单独拉关注动态的一页（feed/all + host_mid，PiliPlus 同款写法，不需要 wbi 签名）。
  /// 返回 (该 UP 自己发的视频（不含转发）, 下一页 offset, 是否还有)
  Future<(List<VideoItem>, String, bool)> dynVideos(
    int mid,
    String offset,
  ) async {
    final d = await _get('$_api/x/polymer/web-dynamic/v1/feed/all', {
      // v1.4-C4：mid <= 0 = 我关注的所有人的视频动态
      if (mid > 0) 'host_mid': mid else 'type': 'video',
      'features': 'itemOpusStyle',
      if (offset.isNotEmpty) 'offset': offset,
    });
    if (toInt(d['code']) == 4101132) return (<VideoItem>[], '', false); // 没有数据
    _check(d);
    final data = dataOf(d);
    final out = <VideoItem>[];
    for (final it in (data['items'] as List?) ?? const []) {
      final m = it['modules'];
      final author = m?['module_author'];
      final archive = m?['module_dynamic']?['major']?['archive'];
      if (author == null || archive == null) continue;
      if (toInt(author['mid']) != mid) continue;
      final aid = toInt(archive['aid']);
      if (aid <= 0) continue;
      out.add(
        VideoItem(
          aid: aid,
          bvid: '${archive['bvid'] ?? ''}',
          title: '${archive['title'] ?? ''}',
          upMid: mid,
          upName: '${author['name'] ?? ''}',
          pubTs: toInt(author['pub_ts']),
          cover: '${archive['cover'] ?? ''}',
          duration: '${archive['duration_text'] ?? ''}',
          play: '${archive['stat']?['play'] ?? ''}',
        ),
      );
    }
    return (out, '${data['offset'] ?? ''}', data['has_more'] == true);
  }

  /// 巡检用：某 UP 最新的几个视频。按发布时间从新到旧。
  Future<List<VideoItem>> upVideos(int mid, {int maxPages = 2}) async {
    final out = <VideoItem>[];
    var offset = '';
    for (var p = 0; p < maxPages; p++) {
      final (list, next, more) = await dynVideos(mid, offset);
      out.addAll(list);
      // 第一页已经有视频就够了；全是图文动态才翻第二页
      if (out.isNotEmpty || !more || next.isEmpty) break;
      offset = next;
      await Future.delayed(const Duration(milliseconds: 1200));
    }
    out.sort((a, b) => b.pubTs.compareTo(a.pubTs)); // 置顶的老视频也能排对
    return out;
  }

  // ---------------- wbi 签名（算法在 wbi.dart，有离线测试） ----------------

  static final _rnd = Random();
  String? _mixinKey;
  String _mixinDay = '';

  Future<String> _wbiKey() async {
    final n = DateTime.now();
    final day = '${n.year}-${n.month}-${n.day}';
    if (_mixinKey != null && _mixinDay == day) return _mixinKey!;
    final d = await _get('$_api/x/web-interface/nav');
    final img = d['data']?['wbi_img'];
    final orig =
        wbiStem('${img?['img_url'] ?? ''}') +
        wbiStem('${img?['sub_url'] ?? ''}');
    if (orig.length < 64) throw ApiError(-1, '拿不到 wbi 签名密钥');
    _mixinKey = wbiMixinKey(orig);
    _mixinDay = day;
    return _mixinKey!;
  }

  Future<Map<String, Object>> _wbiSign(Map<String, Object> p) async =>
      wbiSignWith(
        p,
        await _wbiKey(),
        DateTime.now().millisecondsSinceEpoch ~/ 1000,
      );

  static String _randB64(int minLen, int maxLen) {
    final n = minLen + _rnd.nextInt(maxLen - minLen + 1);
    final b = base64.encode(List<int>.generate(n, (_) => _rnd.nextInt(256)));
    return b.substring(0, b.length - 2);
  }

  /// 空间投稿列表一页，返回 (视频, 总数)
  Future<(List<VideoItem>, int)> spaceVideos(
    int mid,
    int pn, {
    int ps = 30,
  }) async {
    final q = await _wbiSign({
      'mid': mid,
      'ps': ps,
      'tid': 0,
      'pn': pn,
      'order': 'pubdate',
      'platform': 'web',
      'web_location': 333.1387,
      'order_avoided': true,
      'dm_img_list': '[]',
      'dm_img_str': _randB64(16, 64),
      'dm_cover_img_str': _randB64(32, 128),
      'dm_img_inter': '{"ds":[],"wh":[0,0,0],"of":[0,0,0]}',
    });
    final r = await _dio.get(
      '$_api/x/space/wbi/arc/search',
      queryParameters: q,
      options: Options(
        headers: {
          'Referer': 'https://space.bilibili.com/$mid',
          'Origin': 'https://space.bilibili.com',
        },
      ),
    );
    final d = _json(r.data);
    _check(d);
    final data = dataOf(d);
    final out = <VideoItem>[];
    for (final e in (data['list']?['vlist'] as List?) ?? const []) {
      final aid = toInt(e['aid']);
      if (aid <= 0) continue;
      out.add(
        VideoItem(
          aid: aid,
          bvid: '${e['bvid'] ?? ''}',
          title: '${e['title'] ?? ''}',
          upMid: mid,
          upName: '${e['author'] ?? ''}',
          pubTs: toInt(e['created']),
          cover: '${e['pic'] ?? ''}',
          duration: '${e['length'] ?? ''}',
          play: '${e['play'] ?? ''}',
        ),
      );
    }
    return (out, toInt(data['page']?['count']));
  }

  // ---------------- 下载 ----------------

  /// 视频的所有分 P：[(cid, 分P标题)]
  Future<List<(int, String)>> videoPages(int aid) async {
    final d = await _get('$_api/x/web-interface/view', {'aid': aid});
    _check(d);
    final data = dataOf(d);
    final pages = (data['pages'] as List?) ?? const [];
    final out = <(int, String)>[
      for (final p in pages) (toInt(p['cid']), '${p['part'] ?? ''}'),
    ];
    if (out.isEmpty) out.add((toInt(data['cid']), ''));
    return out;
  }

  /// 单个视频的信息（分享进来的 BV / av 号用）
  Future<VideoItem> videoInfo({String bvid = '', int aid = 0}) async =>
      (await videoDetail(bvid: bvid, aid: aid)).video;

  /// v1.3：互动视频入口。不是互动视频返回 null；是的话返回 (剧情图版本, 第一段的 cid)
  Future<(int, int)?> steinStart(String bvid) async {
    final d = await _get('$_api/x/web-interface/view', {'bvid': bvid});
    _check(d);
    final data = (d['data'] as Map?) ?? const {};
    final rights = (data['rights'] as Map?) ?? const {};
    if (toInt(rights['is_stein_gate']) != 1) return null;
    final gv = toInt(
      ((data['interaction'] as Map?) ?? const {})['graph_version'],
    );
    return gv == 0 ? null : (gv, toInt(data['cid']));
  }

  /// v1.3：互动视频的一个节点（edgeId 0 = 开头）
  Future<SteinNode> steinEdge(String bvid, int graphVersion, int edgeId) async {
    final d = await _get('$_api/x/stein/edgeinfo_v2', {
      'bvid': bvid,
      'graph_version': graphVersion,
      if (edgeId > 0) 'edge_id': edgeId,
    });
    _check(d);
    return SteinNode.parse((d['data'] as Map?) ?? const {});
  }

  /// v1.4-B2：B站 对下架 / 风控 / 仅自己可见的视频有时回 code=0、data=null，别崩成类型错误
  static Map viewData(Map d) {
    final m = d['data'];
    if (m is Map && m.isNotEmpty) return m;
    throw ApiError(-404, '这个视频看不了：可能已删除、下架或设了仅自己可见');
  }

  /// 推荐、收藏里混着的番剧和课程，详情里会带一个「真正的页面」
  static String ogvUrlOf(String url) {
    final u = Uri.tryParse(url);
    if (u == null ||
        !(u.host == 'bilibili.com' || u.host.endsWith('.bilibili.com')))
      return '';
    return u.path.startsWith('/bangumi/') || u.path.startsWith('/cheese/')
        ? u.replace(scheme: 'https').toString()
        : '';
  }

  /// 视频详情：本身 + 分P 列表 + 所属合集（字段对照 PiliPlus models_new/video/video_detail）
  Future<VideoDetail> videoDetail({String bvid = '', int aid = 0}) async {
    final d = await _get('$_api/x/web-interface/view', {
      if (bvid.isNotEmpty) 'bvid': bvid else 'aid': aid,
    });
    _check(d);
    final data = viewData(d);
    final video = _fromArchive(data);
    final pages = <VideoPart>[
      for (final p in ((data['pages'] as List?) ?? const []).whereType<Map>())
        VideoPart(
          cid: toInt(p['cid']),
          page: toInt(p['page']),
          title: '${p['part'] ?? ''}',
          duration: _durText(toInt(p['duration'])),
        ),
    ];
    final season = data['ugc_season'] as Map?;
    final eps = <VideoItem>[];
    final secs = <String>[];
    if (season != null) {
      final owner = data['owner'] as Map?;
      for (final sec
          in ((season['sections'] as List?) ?? const []).whereType<Map>()) {
        for (final e
            in ((sec['episodes'] as List?) ?? const []).whereType<Map>()) {
          final arc = (e['arc'] as Map?) ?? const {};
          final epAid = toInt(e['aid']) > 0
              ? toInt(e['aid'])
              : toInt(arc['aid']);
          if (epAid <= 0) continue;
          final author = arc['author'] as Map?;
          eps.add(
            VideoItem(
              aid: epAid,
              bvid: '${e['bvid'] ?? ''}',
              title: '${e['title'] ?? arc['title'] ?? ''}',
              upMid: toInt(author?['mid'] ?? owner?['mid']),
              upName: '${author?['name'] ?? owner?['name'] ?? ''}',
              pubTs: toInt(arc['pubdate']),
              cover: '${arc['pic'] ?? ''}',
              duration: _durText(toInt(arc['duration'])),
              play: '${arc['stat']?['view'] ?? ''}',
            ),
          );
          secs.add('${sec['title'] ?? ''}');
        }
      }
    }
    return VideoDetail(
      video: video,
      pages: pages,
      seasonTitle: season == null ? '' : '${season['title'] ?? ''}',
      episodes: eps,
      episodeSections: secs,
      ogvUrl: ogvUrlOf('${data['redirect_url'] ?? ''}'),
    );
  }

  /// UP 主名片（分享进来的空间链接用）
  Future<UpInfo> upCard(int mid) async {
    final d = await _get('$_api/x/web-interface/card', {'mid': mid});
    _check(d);
    final c = d['data']?['card'] as Map? ?? const {};
    return UpInfo(
      mid: mid,
      name: '${c['name'] ?? mid}',
      face: '${c['face'] ?? ''}',
    );
  }

  /// v1.3：UP 主公开资料（给 AI 读）：名字、签名、粉丝、关注、投稿数、等级、认证
  Future<Map<String, dynamic>> upProfile(int mid) async {
    final d = await _get('$_api/x/web-interface/card', {
      'mid': mid,
      'photo': 'false',
    });
    _check(d);
    final data = (d['data'] as Map?) ?? const {};
    final c = (data['card'] as Map?) ?? const {};
    return {
      'mid': mid,
      'name': '${c['name'] ?? ''}',
      'sign': '${c['sign'] ?? ''}',
      'fans': toInt(c['fans'] ?? data['follower']),
      'following': toInt(c['attention']),
      'videos': toInt(data['archive_count']),
      'likes': toInt(data['like_num']),
      'level': toInt((c['level_info'] as Map?)?['current_level']),
      'official': '${(c['Official'] as Map?)?['title'] ?? ''}',
    };
  }

  /// b23.tv 等短链 → 跳转后的完整地址（只跟跳转，不下载页面内容）
  Future<String> resolveShort(String url) async {
    var cur = url;
    for (var i = 0; i < 5; i++) {
      final r = await _dio.get(
        cur,
        options: Options(
          followRedirects: false,
          responseType: ResponseType.plain,
          validateStatus: (s) => s != null && s < 400,
        ),
      );
      final loc = r.headers.value('location');
      if (loc == null || loc.isEmpty) return cur;
      cur = Uri.parse(cur).resolve(loc).toString();
    }
    return cur;
  }

  /// 高清取流（/x/player/wbi/playurl，fnval=4048 拿全部格式；参数照 PiliPlus lib/http/video.dart videoUrl）
  /// 登录后能拿 1080P；1080P60 / 1080P+ / 4K / HDR / 杜比 一般要大会员，不够格时 B站 只给低一档，这里自动取能拿到的最高档。
  /// codec：'avc' / 'hevc' / 'av1'，同一清晰度下优先这个编码，没有就退回别的。
  /// hiRes：有无损（FLAC）/ 杜比音轨时优先用（一般也要大会员）。
  Future<PlayPick> playPick(
    String bvid,
    int cid,
    int qn, {
    String codec = 'avc',
    bool hiRes = false,
    bool loggedIn = true,
  }) async {
    final q = await _wbiSign({
      'bvid': bvid,
      'cid': cid,
      'qn': qn,
      'fnval': 4048,
      'fourk': 1,
      'fnver': 0,
      'voice_balance': 1,
      'gaia_source': 'pre-load',
      'isGaiaAvoided': true,
      'web_location': 1315873,
      if (!loggedIn) 'try_look': 1,
      'dm_img_list': '[]',
      'dm_img_str': _randB64(16, 64),
      'dm_cover_img_str': _randB64(32, 128),
      'dm_img_inter': '{"ds":[],"wh":[0,0,0],"of":[0,0,0]}',
    });
    final r = await _dio.get(
      '$_api/x/player/wbi/playurl',
      queryParameters: q,
      options: Options(
        headers: {'Referer': 'https://www.bilibili.com/video/$bvid/'},
      ),
    );
    final d = _json(r.data);
    if (toInt(d['code']) == 87008) throw ApiError(87008, '充电专属视频，没充电下不了');
    _check(d);
    final data = dataOf(d);
    if (_lastPlayData.length > 30) _lastPlayData.clear();
    _lastPlayData['${bvid}_$cid'] = data;
    return pickFromPlayData(data, qn, codec: codec, hiRes: hiRes);
  }

  /// v1.6：最近一次取流拿到的原始数据（估大小时不用再请求一次）
  final _lastPlayData = <String, Map>{};

  /// v1.6：下载面板里每档清晰度大概多大。取一次流（要最高档，B站 会把能拿到的各档都列出来），
  /// 按码率 × 时长 / 8 估。拿不到返回 null，面板照常用
  Future<DlSizes?> dlSizes(
    String bvid,
    int cid, {
    String codec = 'avc',
    int mp3Kbps = 320,
  }) async {
    try {
      var data = _lastPlayData['${bvid}_$cid'];
      if (data == null) {
        await playPick(bvid, cid, 127, codec: codec);
        data = _lastPlayData['${bvid}_$cid'];
      }
      if (data == null) return null;
      return estimateSizes(data, codec: codec, mp3Kbps: mp3Kbps);
    } catch (_) {
      return null;
    }
  }

  /// 只要音轨（给 MP3 用）
  Future<PlayPick> audioPick(String bvid, int cid) => playPick(bvid, cid, 32);

  // ---------------- v1.2.0：在线预览 ----------------
  /// 下载前在线看：要一个音画合在一起的 MP4（html5 档，不用合并），qn 拿不到会自动降一档。
  /// 播放时要带 [playHeaders]，不然 B站 CDN 会 403。
  Future<PreviewSrc> previewSrc(String bvid, int cid, {int qn = 64}) async {
    final q = await _wbiSign({
      'bvid': bvid,
      'cid': cid,
      'qn': qn,
      'fnval': 1,
      'fnver': 0,
      'fourk': 0,
      'platform': 'html5',
      'high_quality': 1,
    });
    final r = await _dio.get(
      '$_api/x/player/wbi/playurl',
      queryParameters: q,
      options: Options(
        headers: {'Referer': 'https://www.bilibili.com/video/$bvid/'},
      ),
    );
    final d = _json(r.data);
    if (toInt(d['code']) == 87008) throw ApiError(87008, '充电专属视频，没充电看不了');
    _check(d);
    final data = dataOf(d);
    final durl = ((data['durl'] as List?) ?? const [])
        .whereType<Map>()
        .toList();
    if (durl.isEmpty) throw ApiError(-1, '这个视频在线放不了：可能要付费，或者是番剧');
    final first = durl.first;
    final urls = [
      '${first['url'] ?? ''}',
      for (final b in (first['backup_url'] as List?) ?? const []) '$b',
    ].where((u) => u.startsWith('http')).toList();
    final ids = (data['accept_quality'] as List?) ?? const [];
    final names = (data['accept_description'] as List?) ?? const [];
    return PreviewSrc(
      urls: urls,
      qn: toInt(data['quality']),
      accept: [
        for (var i = 0; i < ids.length; i++)
          if (toInt(ids[i]) <= 80)
            (
              toInt(ids[i]),
              i < names.length ? '${names[i]}' : qnLabel(toInt(ids[i])),
            ),
      ],
      bvid: bvid,
    );
  }

  /// 在线听：只要音轨地址（m4s / AAC）
  Future<List<String>> audioUrls(String bvid, int cid) async {
    final p = await audioPick(bvid, cid);
    if (p.isDash) return p.audioUrls;
    return p.segments.isEmpty ? const [] : p.segments.first;
  }

  /// 播放 B站 媒体地址要带的请求头
  static Map<String, String> playHeaders([String bvid = '']) => {
    'User-Agent': _ua,
    'Referer': bvid.isEmpty
        ? 'https://www.bilibili.com/'
        : 'https://www.bilibili.com/video/$bvid/',
  };

  // ---------------- v1.2.0：已购课程（B站 课堂） ----------------
  /// 自己买过的课程（用你自己的登录；只列已购的）
  Future<List<Course>> paidCourses(int pn) async {
    final d = await _get('$_api/pugv/pay/web/my/paid', {'pn': pn, 'ps': 20});
    _check(d);
    final data = (d['data'] as Map?) ?? const {};
    return [
      for (final e in ((data['data'] as List?) ?? const []).whereType<Map>())
        if (toInt(e['season_id']) > 0)
          Course(
            seasonId: toInt(e['season_id']),
            title: '${e['title'] ?? ''}',
            cover: '${e['cover'] ?? ''}',
            subtitle: '${e['subtitle'] ?? ''}',
            total: toInt(e['ep_count']),
            done: '${e['status'] ?? ''}',
          ),
    ];
  }

  /// 课程的全部课时
  Future<(Course, List<CourseEp>)> courseEps(int seasonId) async {
    final d = await _get('$_api/pugv/view/web/season', {'season_id': seasonId});
    _check(d);
    final data = (d['data'] as Map?) ?? const {};
    final up = (data['up_info'] as Map?) ?? const {};
    final c = Course(
      seasonId: seasonId,
      title: '${data['title'] ?? ''}',
      cover: '${data['cover'] ?? ''}',
      subtitle: '${data['subtitle'] ?? ''}',
      total: ((data['episodes'] as List?) ?? const []).length,
      upName: '${up['uname'] ?? ''}',
      upMid: toInt(up['mid']),
    );
    return (
      c,
      [
        for (final e
            in ((data['episodes'] as List?) ?? const []).whereType<Map>())
          CourseEp(
            epId: toInt(e['id']),
            aid: toInt(e['aid']),
            cid: toInt(e['cid']),
            index: toInt(e['index']),
            title: '${e['title'] ?? ''}',
            durSec: toInt(e['duration']),
            cover: '${e['cover'] ?? ''}',
            // status 1 = 能看（已购或试看）
            playable: toInt(e['status']) == 1,
          ),
      ],
    );
  }

  /// 课程课时的取流（DASH，和普通视频一样）。没买的课时 B站 不给地址
  Future<PlayPick> coursePick(
    CourseEp e,
    int qn, {
    String codec = 'avc',
  }) async {
    final r = await _dio.get(
      '$_api/pugv/player/web/playurl',
      queryParameters: {
        'avid': e.aid,
        'cid': e.cid,
        'ep_id': e.epId,
        'qn': qn,
        'fnval': 16,
        'fnver': 0,
        'fourk': 1,
      },
      options: Options(
        headers: {
          'Referer': 'https://www.bilibili.com/cheese/play/ep${e.epId}',
        },
      ),
    );
    final d = _json(r.data);
    _check(d);
    final data = (d['data'] as Map<String, dynamic>?) ?? const {};
    final dash = data['dash'] as Map<String, dynamic>?;
    List<String> urlsOf(Map m) => [
      '${m['baseUrl'] ?? m['base_url'] ?? ''}',
      for (final b
          in ((m['backupUrl'] ?? m['backup_url']) as List?) ?? const [])
        '$b',
    ].where((s) => s.startsWith('http')).toList();
    final videos = ((dash?['video'] as List?) ?? const [])
        .whereType<Map>()
        .toList();
    if (videos.isEmpty) throw ApiError(-1, '这节课拿不到地址（没买或者还没上线）');
    final ids = videos.map((v) => toInt(v['id'])).toSet().toList()..sort();
    final under = ids.where((x) => x <= qn);
    final target = under.isEmpty ? ids.first : under.last;
    final same = videos.where((v) => toInt(v['id']) == target).toList();
    final want = codec == 'hevc' ? 'hev' : (codec == 'av1' ? 'av01' : 'avc');
    final pick = same.firstWhere(
      (v) => '${v['codecs']}'.startsWith(want),
      orElse: () => same.first,
    );
    final audios =
        ((dash?['audio'] as List?) ?? const []).whereType<Map>().toList()..sort(
          (a, b) => toInt(b['bandwidth']).compareTo(toInt(a['bandwidth'])),
        );
    return PlayPick(
      isDash: true,
      videoUrls: urlsOf(pick),
      audioUrls: audios.isEmpty ? const [] : urlsOf(audios.first),
      qn: target,
      codecs: '${pick['codecs'] ?? ''}',
      audioCodecs: audios.isEmpty ? '' : '${audios.first['codecs'] ?? ''}',
      width: toInt(pick['width']),
      height: toInt(pick['height']),
    );
  }

  // ---------------- v1.3.0：番剧 / 影视（只下你账号能看的） ----------------
  /// 一部番的全部集数（season_id 或 ep_id 给一个）
  Future<(PgcSeason, List<PgcEp>)> pgcSeason({
    int seasonId = 0,
    int epId = 0,
  }) async {
    final d = await _get('$_api/pgc/view/web/season', {
      if (seasonId > 0) 'season_id': seasonId,
      if (seasonId <= 0) 'ep_id': epId,
    });
    _check(d);
    return parsePgcSeason((d['result'] as Map?) ?? const {});
  }

  /// 自己的追番（type 1）/ 追剧（type 2）
  Future<(List<PgcSeason>, int)> pgcFollow(int mid, int type, int pn) async {
    final d = await _get('$_api/x/space/bangumi/follow/list', {
      'type': type,
      'follow_status': 0,
      'pn': pn,
      'ps': 20,
      'vmid': mid,
    });
    _check(d);
    final data = (d['data'] as Map?) ?? const {};
    return (
      [
        for (final e in ((data['list'] as List?) ?? const []).whereType<Map>())
          parseFollowItem(e),
      ],
      toInt(data['total']),
    );
  }

  /// 番剧一集的取流：用你自己的登录，和网页播放器同一个接口。
  /// 有 DRM、只给试看、要会员而你不是、地区限制 → 抛 ApiError 说明原因，不下载
  Future<PlayPick> pgcPick(
    int epId,
    int aid,
    int cid,
    int qn, {
    String codec = 'avc',
  }) async {
    final r = await _dio.get(
      '$_api/pgc/player/web/playurl',
      queryParameters: {
        'avid': aid,
        'cid': cid,
        'ep_id': epId,
        'qn': qn,
        'fnval': 4048,
        'fnver': 0,
        'fourk': 1,
      },
      options: Options(
        headers: {'Referer': 'https://www.bilibili.com/bangumi/play/ep$epId'},
      ),
    );
    final d = _json(r.data);
    final code = toInt(d['code']);
    if (code != 0)
      throw ApiError(code, pgcErrorText(code, '${d['message'] ?? ''}'));
    final res = (d['result'] as Map?) ?? const {};
    final block = pgcPlayBlock(res);
    if (block != null) throw ApiError(-10403, block);
    return pickFromPlayData(res, qn, codec: codec);
  }

  // ---------------- v1.3.0：B站 官方 AI 视频总结 ----------------
  /// 没有总结时 [AiSummary.ok] 为 false，[AiSummary.why] 说原因
  Future<AiSummary> aiConclusion(String bvid, int cid, int upMid) async {
    final q = await _wbiSign({'bvid': bvid, 'cid': cid, 'up_mid': upMid});
    final r = await _dio.get(
      '$_api/x/web-interface/view/conclusion/get',
      queryParameters: q,
      options: Options(
        headers: {'Referer': 'https://www.bilibili.com/video/$bvid/'},
      ),
    );
    final d = _json(r.data);
    _check(d);
    return AiSummary.parse((d['data'] as Map?) ?? const {});
  }

  /// 下载一个文件；主地址失败会自动换备用地址
  Future<void> fetch(
    List<String> urls,
    String path, {
    void Function(int, int)? onProgress,
    CancelToken? cancel,
  }) async {
    Object? lastErr;
    for (final u in urls) {
      try {
        final r = await _dio.download(
          u,
          path,
          onReceiveProgress: onProgress,
          cancelToken: cancel,
          options: Options(
            headers: {'Referer': 'https://www.bilibili.com/'},
            receiveTimeout: const Duration(seconds: 60),
          ),
        );
        final code = r.statusCode ?? 0;
        if (code >= 400) throw ApiError(code, '下载失败（HTTP $code）');
        return;
      } on DioException catch (e) {
        if (e.type == DioExceptionType.cancel) rethrow;
        if (DlGuard.isNoSpace(e)) throw DlGuard.noSpaceMidway();
        lastErr = e;
      } on ApiError catch (e) {
        lastErr = e;
      }
    }
    if (lastErr is DioException)
      throw ApiError(-1, '下载出错：${lastErr.message ?? lastErr.type.name}');
    throw lastErr ?? ApiError(-1, '没有可用的下载地址');
  }

  /// 图片原图地址（去掉 @ 后面的缩放参数，补 https）
  static String rawImg(String url) {
    var u = url.trim();
    if (u.isEmpty) return '';
    if (u.startsWith('//')) u = 'https:$u';
    u = u.replaceFirst('http://', 'https://');
    final at = u.indexOf('@', u.lastIndexOf('/'));
    return at > 0 ? u.substring(0, at) : u;
  }

  // ---------------- 发现：推荐 / 热门 / 搜索 ----------------

  static String _durText(int s) {
    if (s <= 0) return '';
    final h = s ~/ 3600, m = s % 3600 ~/ 60, sec = s % 60;
    String two(int x) => x.toString().padLeft(2, '0');
    return h > 0 ? '$h:${two(m)}:${two(sec)}' : '$m:${two(sec)}';
  }

  VideoItem _fromArchive(Map e, {int? aid}) => VideoItem(
    aid: aid ?? toInt(e['aid']),
    bvid: '${e['bvid'] ?? ''}',
    title: '${e['title'] ?? ''}',
    upMid: toInt(e['owner']?['mid']),
    upName: '${e['owner']?['name'] ?? ''}',
    pubTs: toInt(e['pubdate']),
    cover: '${e['pic'] ?? ''}',
    duration: _durText(toInt(e['duration'])),
    play: '${e['stat']?['view'] ?? ''}',
  );

  /// 热门（/x/web-interface/popular）
  Future<List<VideoItem>> popular(int pn, {int ps = 20}) async {
    final d = await _get('$_api/x/web-interface/popular', {'pn': pn, 'ps': ps});
    _check(d);
    return [
      for (final e
          in ((d['data']?['list'] as List?) ?? const []).whereType<Map>())
        if (toInt(e['aid']) > 0) _fromArchive(e),
    ];
  }

  /// 首页推荐（wbi 签名；参数照 PiliPlus rcmdVideoList 网页版分支）
  Future<List<VideoItem>> recommend(int freshIdx, {int ps = 20}) async {
    final q = await _wbiSign({
      'version': 1,
      'feed_version': 'V8',
      'homepage_ver': 1,
      'ps': ps,
      'fresh_idx': freshIdx,
      'brush': freshIdx,
      'fresh_type': 4,
    });
    final d = await _get('$_api/x/web-interface/wbi/index/top/feed/rcmd', q);
    _check(d);
    return [
      for (final e
          in ((d['data']?['item'] as List?) ?? const []).whereType<Map>())
        if (e['goto'] == 'av' && toInt(e['id']) > 0)
          _fromArchive(e, aid: toInt(e['id'])),
    ];
  }

  static final _tag = RegExp(r'<[^>]+>');
  static String _plain(String s) => s
      .replaceAll(_tag, '')
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'");

  /// 搜索视频（wbi 签名；参数、请求头照 PiliPlus searchByType）
  Future<List<VideoItem>> search(
    String keyword,
    int page, {
    String order = '',
  }) async {
    final q = await _wbiSign({
      'search_type': 'video',
      'keyword': keyword,
      'page': page,
      if (order.isNotEmpty) 'order': order,
      'page_size': 20,
      'platform': 'pc',
      'web_location': 1430654,
    });
    final r = await _dio.get(
      '$_api/x/web-interface/wbi/search/type',
      queryParameters: q,
      options: Options(
        headers: {
          'Origin': 'https://search.bilibili.com',
          'Referer':
              'https://search.bilibili.com/video?keyword=${Uri.encodeFull(keyword)}',
        },
      ),
    );
    final d = _json(r.data);
    _check(d);
    final data = (d['data'] as Map<String, dynamic>?) ?? const {};
    if (data['v_voucher'] != null) throw ApiError(-352, '搜索触发了 B站 风控');
    return [
      for (final e in ((data['result'] as List?) ?? const []).whereType<Map>())
        if (toInt(e['aid']) > 0)
          VideoItem(
            aid: toInt(e['aid']),
            bvid: '${e['bvid'] ?? ''}',
            title: _plain('${e['title'] ?? ''}'),
            upMid: toInt(e['mid']),
            upName: '${e['author'] ?? ''}',
            pubTs: toInt(e['pubdate']),
            cover: '${e['pic'] ?? ''}',
            duration: '${e['duration'] ?? ''}',
            play: '${e['play'] ?? ''}',
          ),
    ];
  }

  // ---------------- 评论（@ 人） ----------------

  /// 发一条视频评论（/x/v2/reply/add，type=1）。
  /// @ 人的写法照 PiliPlus：正文里写「@名字 」（名字后面一个空格），再用 at_name_to_mid 告诉 B站 名字对应的 mid
  Future<void> replyAdd(
    int aid,
    String bvid,
    String message,
    Map<String, int> at,
  ) async {
    final r = await _dio.post(
      '$_api/x/v2/reply/add',
      data: {
        'type': 1,
        'oid': aid,
        'message': message,
        if (at.isNotEmpty) 'at_name_to_mid': jsonEncode(at),
        'csrf': await _csrf(),
      },
      options: Options(
        contentType: Headers.formUrlEncodedContentType,
        headers: {'Referer': 'https://www.bilibili.com/video/$bvid/'},
      ),
    );
    _check(_json(r.data));
  }

  // ---------------- 点赞 / 投币 ----------------

  /// 返回 (是否已点赞, 已投币数)
  Future<(bool, int)> relation(int aid) async {
    final d = await _get('$_api/x/web-interface/archive/relation', {
      'aid': aid,
    });
    _check(d);
    final data = dataOf(d);
    return (data['like'] == true, toInt(data['coin']));
  }

  Future<void> like(int aid) async {
    final d = await _postForm('$_api/x/web-interface/archive/like', {
      'aid': aid,
      'like': 1,
      'csrf': await _csrf(),
    });
    _check(d);
    Usage.add(likes: 1); // v1.3：每天用量
  }

  /// v1.3：取消点赞（投币没法撤回）
  Future<void> unlike(int aid) async {
    final d = await _postForm('$_api/x/web-interface/archive/like', {
      'aid': aid,
      'like': 2,
      'csrf': await _csrf(),
    });
    _check(d);
  }

  /// v1.3：加到「稍后再看」
  Future<void> toViewAdd(int aid) async {
    final d = await _postForm('$_api/x/v2/history/toview/add', {
      'aid': aid,
      'csrf': await _csrf(),
    });
    _check(d);
  }

  /// multiply：投几个（B站规定原创最多 2、转载最多 1）
  Future<void> coin(int aid, {int multiply = 1}) async {
    final d = await _postForm('$_api/x/web-interface/coin/add', {
      'aid': aid,
      'multiply': multiply,
      'select_like': 0,
      'csrf': await _csrf(),
    });
    _check(d);
    Usage.add(coins: multiply); // v1.3：每天用量
  }

  // ---------------- 我的主页（接口、字段对照 PiliPlus http/user.dart / fav.dart / member.dart） ----------------

  /// 关注 / 粉丝 / 动态数（要登录）
  Future<NavStat> navStat() async {
    final d = await _get('$_api/x/web-interface/nav/stat');
    _check(d);
    final m = (d['data'] as Map?) ?? const {};
    return NavStat(
      toInt(m['following']),
      toInt(m['follower']),
      toInt(m['dynamic_count']),
    );
  }

  /// 观看历史（只取视频）。返回 (列表, 下一页 max, 下一页 view_at)，max 为 0 表示到底
  Future<(List<VideoItem>, int, int)> historyPage(int max, int viewAt) async {
    final d = await _get('$_api/x/web-interface/history/cursor', {
      'type': 'archive',
      'ps': 20,
      'max': max,
      'view_at': viewAt,
    });
    _check(d);
    final data = (d['data'] as Map?) ?? const {};
    final raw = ((data['list'] as List?) ?? const []).whereType<Map>().toList();
    final out = <VideoItem>[];
    for (final e in raw) {
      final h = (e['history'] as Map?) ?? const {};
      if ('${h['business'] ?? 'archive'}' != 'archive') continue;
      final aid = toInt(h['oid']);
      if (aid <= 0) continue;
      final bvid = '${h['bvid'] ?? ''}';
      out.add(
        VideoItem(
          aid: aid,
          bvid: bvid.isEmpty ? av2bv(aid) : bvid,
          title: '${e['title'] ?? ''}',
          upMid: toInt(e['author_mid']),
          upName: '${e['author_name'] ?? ''}',
          pubTs: toInt(e['view_at']), // 历史里拿「看的时间」当时间
          cover: '${e['cover'] ?? ''}',
          duration: _durText(toInt(e['duration'])),
        ),
      );
    }
    if (raw.isEmpty) return (out, 0, 0);
    final cur = (data['cursor'] as Map?) ?? const {};
    final last = raw.last;
    final nMax = toInt(cur['max']) > 0
        ? toInt(cur['max'])
        : toInt(last['history']?['oid']);
    final nAt = toInt(cur['view_at']) > 0
        ? toInt(cur['view_at'])
        : toInt(last['view_at']);
    return (out, nMax, nAt);
  }

  /// 最近投币 / 点赞（网页端接口，cookie 即可；App 端 likearc 不带 access_key 永远 0 条）
  /// 接口不分页：投币 data 直接是数组，点赞是 data.list
  Future<List<VideoItem>> _arcList(String path, int mid) async {
    final d = await _get('$_api$path', {'vmid': mid});
    _check(d);
    final raw = d['data'];
    final list = raw is List
        ? raw
        : ((raw as Map?)?['list'] as List?) ?? const [];
    final out = <VideoItem>[];
    for (final e in list.whereType<Map>()) {
      final bvid = '${e['bvid'] ?? ''}';
      final aid = toInt(e['aid']);
      if (bvid.isEmpty && aid <= 0) continue;
      final owner = (e['owner'] as Map?) ?? const {};
      final stat = (e['stat'] as Map?) ?? const {};
      out.add(
        VideoItem(
          aid: aid,
          bvid: bvid.isNotEmpty ? bvid : av2bv(aid),
          title: '${e['title'] ?? ''}',
          upMid: toInt(owner['mid']),
          upName: '${owner['name'] ?? ''}',
          pubTs: toInt(e['pubdate']),
          cover: '${e['pic'] ?? ''}'.replaceFirst('http://', 'https://'),
          duration: _durText(toInt(e['duration'])),
          play: stat['view'] == null ? '' : '${stat['view']}',
        ),
      );
    }
    return out;
  }

  Future<List<VideoItem>> coinArc(int mid) =>
      _arcList('/x/space/coin/video', mid);
  Future<List<VideoItem>> likeArc(int mid) =>
      _arcList('/x/space/like/video', mid);

  /// 自己建的收藏夹
  Future<List<FavFolder>> favFolders(int mid) async {
    final d = await _get('$_api/x/v3/fav/folder/created/list-all', {
      'up_mid': mid,
    });
    _check(d);
    final list = ((d['data'] as Map?)?['list'] as List?) ?? const [];
    return [
      for (final e in list.whereType<Map>())
        FavFolder(
          id: toInt(e['id']),
          title: '${e['title'] ?? ''}',
          cover: '${e['cover'] ?? ''}',
          count: toInt(e['media_count']),
        ),
    ];
  }

  /// 订阅（收藏）的合集 / 别人的收藏夹。返回 (列表, 还有没有)
  Future<(List<FavFolder>, bool)> collectedFolders(int mid, int pn) async {
    final d = await _get('$_api/x/v3/fav/folder/collected/list', {
      'up_mid': mid,
      'pn': pn,
      'ps': 20,
      'platform': 'web',
    });
    _check(d);
    final data = (d['data'] as Map?) ?? const {};
    final out = [
      for (final e in ((data['list'] as List?) ?? const []).whereType<Map>())
        FavFolder(
          id: toInt(e['id']),
          title: '${e['title'] ?? ''}',
          cover: '${e['cover'] ?? ''}',
          count: toInt(e['media_count']),
          isSeason: toInt(e['type']) == 21,
          upName: '${(e['upper'] as Map?)?['name'] ?? ''}',
        ),
    ];
    return (out, data['has_more'] == true);
  }

  VideoItem? _fromMedia(Map e) {
    if (e.containsKey('type') && toInt(e['type']) != 2) return null; // 只要视频
    final aid = toInt(e['id']);
    if (aid <= 0) return null;
    final bv = '${e['bvid'] ?? e['bv_id'] ?? ''}';
    final up = (e['upper'] as Map?) ?? const {};
    return VideoItem(
      aid: aid,
      bvid: bv.isEmpty ? av2bv(aid) : bv,
      title: '${e['title'] ?? ''}',
      upMid: toInt(up['mid']),
      upName: '${up['name'] ?? ''}',
      pubTs: toInt(e['pubtime']),
      cover: '${e['cover'] ?? ''}',
      duration: _durText(toInt(e['duration'])),
      play: '${(e['cnt_info'] as Map?)?['play'] ?? ''}',
    );
  }

  /// 收藏夹里的视频。返回 (列表, 还有没有)
  Future<(List<VideoItem>, bool)> favMedias(int mediaId, int pn) async {
    final d = await _get('$_api/x/v3/fav/resource/list', {
      'media_id': mediaId,
      'pn': pn,
      'ps': 20,
      'keyword': '',
      'order': 'mtime',
      'type': 0,
      'tid': 0,
      'platform': 'web',
    });
    _check(d);
    final data = (d['data'] as Map?) ?? const {};
    final raw = ((data['medias'] as List?) ?? const []).whereType<Map>();
    return ([for (final e in raw) ?_fromMedia(e)], data['has_more'] == true);
  }

  /// 合集里的视频。返回 (列表, 合集总数)
  Future<(List<VideoItem>, int)> seasonMedias(int seasonId, int pn) async {
    final d = await _get('$_api/x/space/fav/season/list', {
      'season_id': seasonId,
      'pn': pn,
      'ps': 20,
    });
    _check(d);
    final data = (d['data'] as Map?) ?? const {};
    final raw = ((data['medias'] as List?) ?? const []).whereType<Map>();
    return (
      [for (final e in raw) ?_fromMedia(e)],
      toInt((data['info'] as Map?)?['media_count']),
    );
  }

  // ---------------- 字幕 ----------------

  /// 某个分P 的字幕轨（一般要登录才有）。中文、人工字幕排前面
  /// v1.3：进度条预览拼图（给 AI 看视频用）
  Future<Map> videoShotRaw(String bvid, int cid) async {
    final d = await _get('$_api/x/player/videoshot', {
      'bvid': bvid,
      'cid': cid,
      'index': 1,
    });
    _check(d);
    return (d['data'] as Map?) ?? const {};
  }

  Future<List<SubtitleTrack>> subtitles(String bvid, int cid) async {
    final data = await _playerV2(bvid, cid);
    final subs =
        ((data['subtitle'] as Map?)?['subtitles'] as List?) ?? const [];
    final out = <SubtitleTrack>[];
    for (final s in subs.whereType<Map>()) {
      var url = '${s['subtitle_url'] ?? ''}';
      if (url.isEmpty) continue;
      if (url.startsWith('//')) url = 'https:$url';
      url = url.replaceFirst('http://', 'https://');
      final lan = '${s['lan'] ?? ''}';
      out.add(
        SubtitleTrack(
          lan,
          '${s['lan_doc'] ?? lan}',
          url,
          toInt(s['type']) == 1 || lan.startsWith('ai-'),
        ),
      );
    }
    int rank(SubtitleTrack t) =>
        (t.lan.contains('zh') ? 0 : 2) + (t.ai ? 1 : 0);
    out.sort((a, b) => rank(a).compareTo(rank(b)));
    return out;
  }

  /// 下载一条字幕轨的内容
  Future<List<SubLine>> subtitleBody(String url) async {
    final r = await _dio.get(
      url,
      options: Options(responseType: ResponseType.plain),
    );
    final d = _json(r.data);
    return [
      for (final e in ((d['body'] as List?) ?? const []).whereType<Map>())
        (
          from: (e['from'] as num?)?.toDouble() ?? 0,
          to: (e['to'] as num?)?.toDouble() ?? 0,
          text: '${e['content'] ?? ''}',
        ),
    ];
  }

  /// 播放器信息（字幕轨、章节都在这里）。同一个分P 短时间内只请求一次
  /// v1.5.1：缓存只留 5 分钟（字幕地址会过期；刚登录后要重新拿 AI 字幕）
  final Map<String, (DateTime, Map<String, dynamic>)> _pv2 = {};
  static const _pv2Ttl = Duration(minutes: 5);
  Future<Map<String, dynamic>> _playerV2(String bvid, int cid) async {
    final key = '$bvid|$cid';
    final hit = _pv2[key];
    if (hit != null && DateTime.now().difference(hit.$1) < _pv2Ttl)
      return hit.$2;
    final q = await _wbiSign({'bvid': bvid, 'cid': cid});
    final r = await _dio.get(
      '$_api/x/player/wbi/v2',
      queryParameters: q,
      options: Options(
        headers: {'Referer': 'https://www.bilibili.com/video/$bvid/'},
      ),
    );
    final d = _json(r.data);
    _check(d);
    final data =
        (d['data'] as Map?)?.cast<String, dynamic>() ?? <String, dynamic>{};
    if (_pv2.length > 30) _pv2.clear();
    _pv2[key] = (DateTime.now(), data);
    return data;
  }

  // ---------------- 章节 / 详细信息 / 弹幕 / 稍后再看（v1.2.0） ----------------

  /// UP 主分的章节（播放器进度条上那些段落），没有就是空
  Future<List<Chapter>> viewPoints(
    String bvid,
    int cid, {
    double duration = 0,
  }) async {
    final data = await _playerV2(bvid, cid);
    return parseViewPoints(
      (data['view_points'] as List?) ?? const [],
      duration: duration,
    );
  }

  /// 视频详细信息：简介、分区、发布时间、UP 头像、各分P 时长；顺带取标签（取不到不要紧）
  Future<VideoMeta> videoMeta({
    String bvid = '',
    int aid = 0,
    bool withTags = false,
  }) async {
    final d = await _get('$_api/x/web-interface/view', {
      if (bvid.isNotEmpty) 'bvid': bvid else 'aid': aid,
    });
    _check(d);
    final m = viewData(d);
    final owner = (m['owner'] as Map?) ?? const {};
    final parts = <int, int>{
      for (final p in ((m['pages'] as List?) ?? const []).whereType<Map>())
        toInt(p['cid']): toInt(p['duration']),
    };
    if (parts.isEmpty && toInt(m['cid']) > 0)
      parts[toInt(m['cid'])] = toInt(m['duration']);
    final meta = VideoMeta(
      bvid: '${m['bvid'] ?? bvid}',
      title: '${m['title'] ?? ''}',
      desc: '${m['desc'] ?? ''}',
      tname: '${m['tname'] ?? ''}',
      pubTs: toInt(m['pubdate']),
      upMid: toInt(owner['mid']),
      upName: '${owner['name'] ?? ''}',
      upFace: '${owner['face'] ?? ''}'.replaceFirst('http://', 'https://'),
      cover: rawImg('${m['pic'] ?? ''}'),
      season: '${(m['ugc_season'] as Map?)?['title'] ?? ''}',
      partSec: parts,
      durationSec: toInt(m['duration']),
    );
    if (withTags && meta.bvid.isNotEmpty) {
      try {
        final t = await _get('$_api/x/tag/archive/tags', {'bvid': meta.bvid});
        if (toInt(t['code']) == 0) {
          meta.tags = [
            for (final e in ((t['data'] as List?) ?? const []).whereType<Map>())
              if ('${e['tag_name'] ?? ''}'.isNotEmpty) '${e['tag_name']}',
          ];
        }
      } catch (_) {}
    }
    return meta;
  }

  /// 一个分P 的全部弹幕：先走新版分段接口（每 6 分钟一段，比 XML 全），失败再退回老 XML 接口。
  /// [durationSec] 用来算有几段；不知道就填 0（只取第一段 + 往后试探）
  Future<List<Dm>> danmaku(
    int aid,
    int cid, {
    int durationSec = 0,
    bool Function()? cancelled,
    void Function(int done, int total)? onProgress,
  }) async {
    const ref = {'Referer': 'https://www.bilibili.com/'};
    // v1.5.1：不知道时长时一段段往后试，遇到空段就停（以前只取第一段 = 只有前 6 分钟）
    final known = durationSec > 0;
    final segs = known ? max(1, (durationSec / 360).ceil()) : 80;
    try {
      final out = <Dm>[];
      for (var i = 1; i <= min(segs, 80); i++) {
        if (cancelled?.call() == true) break;
        final r = await _dio.get<List<int>>(
          '$_api/x/v2/dm/web/seg.so',
          queryParameters: {
            'type': 1,
            'oid': cid,
            if (aid > 0) 'pid': aid,
            'segment_index': i,
          },
          options: Options(responseType: ResponseType.bytes, headers: ref),
        );
        final bytes = Uint8List.fromList(r.data ?? const []);
        // 出错时返回的是 JSON
        if (bytes.isNotEmpty && bytes.first == 0x7b) {
          final j = jsonDecode(utf8.decode(bytes, allowMalformed: true));
          if (j is Map && toInt(j['code']) != 0) {
            throw ApiError(toInt(j['code']), '${j['message']}');
          }
          if (!known) break;
        } else {
          final got = parseDmSeg(bytes);
          out.addAll(got);
          if (!known && got.isEmpty) break;
        }
        onProgress?.call(i, known ? segs : 0);
        if (i < segs)
          await Future.delayed(Duration(milliseconds: 150 + _rnd.nextInt(200)));
      }
      if (out.isNotEmpty) return out..sort((a, b) => a.t.compareTo(b.t));
    } on ApiError catch (e) {
      if (e.isRiskControl) rethrow;
    } on FormatException {
      // 格式变了：退回 XML
    }
    return danmakuXml(cid);
  }

  /// 老接口：整个分P 的弹幕 XML（长视频只给一部分）。返回内容经过 deflate 压缩
  Future<List<Dm>> danmakuXml(int cid) async {
    final r = await _dio.get<List<int>>(
      '$_api/x/v1/dm/list.so',
      queryParameters: {'oid': cid},
      options: Options(
        responseType: ResponseType.bytes,
        headers: {'Referer': 'https://www.bilibili.com/'},
      ),
    );
    return parseDmXml(inflateText(r.data ?? const []));
  }

  /// 弹幕 XML 有时是裸 deflate、有时是 zlib、有时已经解开了：都试一下
  static String inflateText(List<int> b) {
    if (b.isEmpty) return '';
    if (b.first == 0x3c || b.first == 0xef)
      return utf8.decode(b, allowMalformed: true);
    for (final raw in [true, false]) {
      try {
        return utf8.decode(
          ZLibDecoder(raw: raw).convert(b),
          allowMalformed: true,
        );
      } catch (_) {}
    }
    return utf8.decode(b, allowMalformed: true);
  }

  /// 稍后再看列表（要登录；B站 一次给全部，最多几百个）。返回 (列表, 总数)
  Future<(List<VideoItem>, int)> toView() async {
    final d = await _get('$_api/x/v2/history/toview');
    _check(d);
    final data = (d['data'] as Map?) ?? const {};
    final list = ((data['list'] as List?) ?? const []).whereType<Map>();
    final out = <VideoItem>[];
    for (final e in list) {
      final aid = toInt(e['aid']);
      if (aid <= 0) continue;
      final v = _fromArchive(e);
      out.add(
        v.bvid.isNotEmpty
            ? v
            : VideoItem(
                aid: aid,
                bvid: av2bv(aid),
                title: v.title,
                upMid: v.upMid,
                upName: v.upName,
                pubTs: v.pubTs,
                cover: v.cover,
                duration: v.duration,
                play: v.play,
              ),
      );
    }
    return (out, toInt(data['count']) > 0 ? toInt(data['count']) : out.length);
  }
}

/// v1.3：把错误翻译成人话（不显示一长串 DioException）
String friendly(Object e) {
  if (DlGuard.isNoSpace(e)) {
    return e is NoSpace ? e.message : DlGuard.noSpaceMidway().message;
  }
  // v1.3：存不进去时说清楚是哪里（link-downloader v2.5.6：保存位置不可用会卡住队列）
  if (e is FileSystemException) {
    return '保存位置写不进去（没权限、被占用或空间满了）：${e.path ?? ''}';
  }
  if (e is ApiError) {
    if (e.isRiskControl) return '请求太频繁被 B站 拦了，过一会儿再试';
    if (e.code == -101) return '没登录或登录过期了';
    if (e.code == 12002) return '评论区已关闭';
    return e.message.isEmpty ? '出错了（${e.code}）' : e.message;
  }
  if (e is DioException) {
    return switch (e.type) {
      DioExceptionType.connectionTimeout ||
      DioExceptionType.receiveTimeout ||
      DioExceptionType.sendTimeout => '网络超时了',
      DioExceptionType.connectionError => '连不上网络',
      DioExceptionType.cancel => '已取消',
      DioExceptionType.badResponse =>
        '对方服务器出错了（${e.response?.statusCode ?? '没说原因'}），等会儿再试',
      DioExceptionType.badCertificate => '这个网不对劲，可能要先登录 Wi-Fi',
      _ => isOffline(e) ? '连不上网络' : '网络出错了',
    };
  }
  if (isOffline(e)) return '连不上网络';
  final s = '$e';
  return s.length > 120 ? '${s.substring(0, 120)}…' : s;
}

/// v1.3：改自己投稿的标题 / 封面。用的是创作中心网页版的接口（非公开），
/// 只对当前登录账号自己的投稿有效；改完 B站 会重新审核。
class CreatorEdit {
  CreatorEdit._();
  static const _member = 'https://member.bilibili.com';

  /// 读稿件当前的全部信息（不是自己的稿件 B站 会报错）
  static Future<Map<String, dynamic>> view(String bvid) async {
    final d = await BiliApi.I._get('$_member/x/vupre/web/archive/view', {
      'bvid': bvid,
    });
    BiliApi.I._check(d);
    return Map<String, dynamic>.from((d['data'] as Map?) ?? const {});
  }

  /// 上传新封面（JPEG 字节），返回封面地址
  static Future<String> uploadCover(List<int> jpeg) async {
    final d = await BiliApi.I._postForm('$_member/x/vu/web/cover/up', {
      'cover': 'data:image/jpeg;base64,${base64Encode(jpeg)}',
      'csrf': await BiliApi.I._csrf(),
    });
    BiliApi.I._check(d);
    final url = '${(d['data'] as Map?)?['url'] ?? ''}';
    if (url.isEmpty) throw ApiError(-1, '封面没传上去');
    return url;
  }

  /// 按原稿件的全部字段提交，只换标题 / 封面，别的原样带回去
  static Map<String, dynamic> editBody(
    Map<String, dynamic> view, {
    String? title,
    String? cover,
  }) {
    final arc = Map<String, dynamic>.from(
      (view['archive'] as Map?) ?? const {},
    );
    final vids = [
      for (final v in (view['videos'] as List?) ?? const [])
        if (v is Map)
          {
            'filename': v['filename'] ?? '',
            'title': v['title'] ?? '',
            'desc': v['desc'] ?? '',
            'cid': v['cid'] ?? 0,
          },
    ];
    return {
      ...arc,
      if (title != null) 'title': title,
      if (cover != null) 'cover': cover,
      'videos': vids,
    };
  }

  /// 提交修改，再读一遍确认真的改了
  static Future<void> edit(String bvid, {String? title, String? cover}) async {
    final v = await view(bvid);
    if (((v['videos'] as List?) ?? const []).isEmpty)
      throw ApiError(-1, '读不到分P信息，没敢改');
    final csrf = await BiliApi.I._csrf();
    final r = await BiliApi.I._dio.post(
      '$_member/x/vu/web/edit',
      queryParameters: {'csrf': csrf},
      data: jsonEncode({
        ...editBody(v, title: title, cover: cover),
        'csrf': csrf,
      }),
      options: Options(contentType: Headers.jsonContentType),
    );
    final d = BiliApi.I._json(r.data);
    BiliApi.I._check(d);
  }
}

/// v1.3：互动视频的一个节点：标题 + 下面的选项
class SteinNode {
  final int edgeId;
  final String title;
  final List<SteinChoice> choices;
  const SteinNode(this.edgeId, this.title, this.choices);

  static SteinNode parse(Map data) {
    final qs =
        (((data['edges'] as Map?) ?? const {})['questions'] as List?) ??
        const [];
    final out = <SteinChoice>[];
    for (final q in qs.whereType<Map>()) {
      for (final c in ((q['choices'] as List?) ?? const []).whereType<Map>()) {
        final id = toInt(c['id']);
        if (id > 0)
          out.add(
            SteinChoice(id, '${c['option'] ?? ''}'.trim(), toInt(c['cid'])),
          );
      }
    }
    return SteinNode(toInt(data['edge_id']), '${data['title'] ?? ''}', out);
  }
}

class SteinChoice {
  final int id; // 选了以后去的节点（edge_id）
  final String option;
  final int cid; // 那一段的视频
  const SteinChoice(this.id, this.option, this.cid);
}
