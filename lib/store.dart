import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'keep.dart';
import 'logsafe.dart';
import 'oops.dart';
import 'plat.dart';
import 'safe_prefs.dart';
import 'usage.dart';

/// 本地存储：选中的 UP、已处理的视频、设置、统计、日志
class Store {
  Store._();
  static final Store I = Store._();
  late SafePrefs _p;

  Future<void> init() async {
    _p = SafePrefs(await SharedPreferences.getInstance());
    _hist = null;
    Keep.reset();
    Oops.reset();
    Oops.sink = (l) => unawaited(addLog(l)); // v1.8：要紧的错误都进日志
  }

  // ---------- 选中的 UP ----------
  List<UpInfo> get selectedUps =>
      Keep.strings('ups', (j) => UpInfo.fromJson(j as Map<String, dynamic>));

  Future<void> setSelectedUps(List<UpInfo> ups) =>
      _p.setStringList('ups', ups.map((u) => jsonEncode(u.toJson())).toList());

  /// 只点赞、不投币的 UP
  Set<int> get noCoinMids => _ints('noCoin');

  /// 一串编号；不是数字的跳过
  Set<int> _ints(String k) => {
    for (final s in _p.getStringList(k) ?? const <String>[]) ?int.tryParse(s),
  };

  Future<void> setNoCoin(int mid, bool noCoin) async {
    final s = noCoinMids;
    noCoin ? s.add(mid) : s.remove(mid);
    await _p.setStringList('noCoin', s.map((e) => '$e').toList());
  }

  // ---------- 已处理的视频（避免重复操作） ----------
  Set<int> get doneAids => _ints('done');

  Future<void> addDone(int aid) async {
    final l = _p.getStringList('done') ?? <String>[];
    l.add('$aid');
    if (l.length > 1000) l.removeRange(0, l.length - 1000);
    await _p.setStringList('done', l);
  }

  // ---------- v1.3.0：备份 / 恢复用的原始读写 ----------
  /// 全部存着的值（键 → bool / int / double / String / List<String>）
  Map<String, Object> rawAll() => {
    for (final k in _p.getKeys())
      if (_p.get(k) case final Object v) k: v,
  };

  Future<void> rawSet(String k, Object v) async {
    switch (v) {
      case bool b:
        await _p.setBool(k, b);
      case int i:
        await _p.setInt(k, i);
      case double d:
        await _p.setDouble(k, d);
      case String s:
        await _p.setString(k, s);
      case List l:
        await _p.setStringList(k, [for (final e in l) '$e']);
    }
  }

  /// v1.8：留原件用
  Object? rawGet(String k) => _p.get(k);
  bool has(String k) => _p.containsKey(k);
  Iterable<String> keysWith(String prefix) =>
      _p.getKeys().where((k) => k.startsWith(prefix));

  // ---------- 通用读写（AI 设置 / 对话 / 界面状态用） ----------
  String str(String k, [String def = '']) => _p.getString(k) ?? def;
  Future<void> setStr(String k, String v) => _p.setString(k, v);
  bool flag(String k, [bool def = false]) => _p.getBool(k) ?? def;
  Future<void> setFlag(String k, bool v) => _p.setBool(k, v);
  int integer(String k, [int def = 0]) => _p.getInt(k) ?? def;
  Future<void> setInteger(String k, int v) => _p.setInt(k, v);

  /// v1.3：只读模式：不点赞、不投币、不评论、不发私信、不改设置，只看和下载
  bool get readOnly {
    try {
      return flag('readOnly', false);
    } catch (_) {
      return false; // 还没初始化（测试里）时当作关
    }
  }

  /// v1.3：点了「不感兴趣」的视频（BV 号），发现页 / 搜索里不再显示
  Set<String> get notInterested =>
      (_p.getStringList('notInterested') ?? const []).toSet();
  Future<void> addNotInterested(String bvid) {
    final l = [...?_p.getStringList('notInterested'), bvid];
    // 只留最近 2000 个
    return _p.setStringList(
      'notInterested',
      l.length > 2000 ? l.sublist(l.length - 2000) : l,
    );
  }

  Future<void> drop(String k) => _p.remove(k);

  /// v1.5：存一串字符串
  List<String> list(String k) => _p.getStringList(k) ?? const [];
  Future<void> setList(String k, List<String> v) => _p.setStringList(k, v);

  /// 主页模式：AI 对话（没配好模型时自动退回普通模式）
  bool get aiMode => flag('aiMode');
  set aiMode(bool v) => setFlag('aiMode', v);

  // ---------- 设置 ----------
  bool get autoLike => _p.getBool('autoLike') ?? false; // v1.4：默认关
  set autoLike(bool v) => _p.setBool('autoLike', v);

  bool get autoCoin => _p.getBool('autoCoin') ?? false;
  set autoCoin(bool v) => _p.setBool('autoCoin', v);

  /// 每天最多自动投几个币（随便设）
  int get coinPerDay => _p.getInt('coinPerDay') ?? 1;
  set coinPerDay(int v) => _p.setInt('coinPerDay', v);

  /// 每个视频投几个币：1 或 2（转载视频 B站 只允许 1 个）
  int get coinPerVideo => _p.getInt('coinPerVideo') ?? 1;
  set coinPerVideo(int v) => _p.setInt('coinPerVideo', v);

  /// 账户里至少留几个币不动
  int get coinReserve => _p.getInt('coinReserve') ?? 0;
  set coinReserve(int v) => _p.setInt('coinReserve', v);

  /// 每位 UP 只看最新几个视频
  int get perUp => _p.getInt('perUp') ?? 1;
  set perUp(int v) => _p.setInt('perUp', v);

  /// 每次巡检最多处理几个视频
  int get maxPerRun => _p.getInt('maxPerRun') ?? 10;
  set maxPerRun(int v) => _p.setInt('maxPerRun', v);

  /// 每日经验任务：自动观看 + 分享一个视频
  bool get dailyTask => _p.getBool('dailyTask') ?? true;
  set dailyTask(bool v) => _p.setBool('dailyTask', v);

  /// 打开 / 切回 App 时，距上次巡检超过多少分钟就自动巡检
  int get autoGapMin => _p.getInt('autoGapMin') ?? 20;
  set autoGapMin(int v) => _p.setInt('autoGapMin', v);

  /// 下载清晰度 qn（见 api.dart qnLabel）；B站 不给这么高时自动取能拿到的最高档
  int get dlQn => _p.getInt('dlQn') ?? 80;
  set dlQn(int v) => _p.setInt('dlQn', v);

  /// 视频编码偏好：avc（兼容最好）/ hevc（同画质更小）/ av1（最小，老手机放不了）
  String get dlCodec => _p.getString('dlCodec') ?? 'avc';
  set dlCodec(String v) => _p.setString('dlCodec', v);

  /// 有无损 / 杜比音轨时优先用（一般要大会员）
  bool get dlHiRes => _p.getBool('dlHiRes') ?? false;
  set dlHiRes(bool v) => _p.setBool('dlHiRes', v);

  /// 无损 / 杜比时顺带塞一条 AAC 音轨（默认播放 AAC），任何播放器都有声
  bool get dlAacCompat => _p.getBool('dlAacCompat') ?? true;
  set dlAacCompat(bool v) => _p.setBool('dlAacCompat', v);

  /// 字幕导出格式：txt / md / srt 的任意组合
  Set<String> get subFormats =>
      (_p.getStringList('subFormats') ?? const ['txt', 'srt']).toSet();
  set subFormats(Set<String> v) => _p.setStringList('subFormats', v.toList());

  /// 字幕：没有人工字幕时用 AI 字幕
  bool get subUseAi => _p.getBool('subUseAi') ?? true;
  set subUseAi(bool v) => _p.setBool('subUseAi', v);

  /// v1.3.0：下载字幕做成双语（两种语言一句里上下两行）
  bool get subBilingual => _p.getBool('subBilingual') ?? false;
  set subBilingual(bool v) => _p.setBool('subBilingual', v);

  /// 第二种语言：auto（中文配英文，外语配中文）/ zh / en / ja
  String get subSecondLang => _p.getString('subSecondLang') ?? 'auto';
  set subSecondLang(String v) => _p.setString('subSecondLang', v);

  /// B站 没有第二种语言时用自己配置的 AI 翻译
  bool get subAiTranslate => _p.getBool('subAiTranslate') ?? false;
  set subAiTranslate(bool v) => _p.setBool('subAiTranslate', v);

  /// 同时下载几个
  int get dlConcurrency => _p.getInt('dlConcurrency') ?? 2;
  set dlConcurrency(int v) => _p.setInt('dlConcurrency', v);

  /// 自定义下载目录；空 = 视频 / 图片进相册「B站小助手」，MP3 进 Music/B站小助手
  /// iPhone 上别的文件夹只有当时能写，下次打开就没权限了，所以固定放喵载自己的文件夹，不认这一项
  String get dlDir => canPickDlDir ? _p.getString('dlDir') ?? '' : '';
  set dlDir(String v) {
    if (canPickDlDir) _p.setString('dlDir', v);
  }

  /// 能不能自己选下载目录（设置里那一行出不出现）
  static bool get canPickDlDir => !Plat.ios;

  /// 自定义目录下按类型分子文件夹（视频 / 音乐 / 封面 / 头像）
  bool get dlSubDirs => _p.getBool('dlSubDirs') ?? true;
  set dlSubDirs(bool v) => _p.setBool('dlSubDirs', v);

  /// 文件命名：0 = 标题，1 = UP主 - 标题，2 = 标题 [BV号]
  int get dlNaming => _p.getInt('dlNaming') ?? 1;
  set dlNaming(int v) => _p.setInt('dlNaming', v);

  /// 自定义目录里已有同名文件就跳过
  bool get dlSkipExist => _p.getBool('dlSkipExist') ?? true;
  set dlSkipExist(bool v) => _p.setBool('dlSkipExist', v);

  /// MP3 码率 kbps（CBR，44.1kHz 立体声）
  int get mp3Kbps => _p.getInt('mp3Kbps') ?? 192;
  set mp3Kbps(int v) => _p.setInt('mp3Kbps', v);

  // ---------- v1.2.0：转码提速 ----------
  /// 只要音频时存成什么：mp3 = 转 MP3 / m4a = 原样 AAC 不转码（最快）
  /// iPhone 上没选过就用 M4A：不用转码，切出去也不怕转到一半被停
  String get audioFmt {
    final v = _p.getString('audioFmt') ?? (Plat.ios ? 'm4a' : 'mp3');
    return v == 'm4a' ? 'm4a' : 'mp3';
  }

  set audioFmt(String v) =>
      _p.setString('audioFmt', v == 'm4a' ? 'm4a' : 'mp3');

  /// 快速编码（LAME -q 7）
  bool get mp3Fast => _p.getBool('mp3Fast') ?? true;
  set mp3Fast(bool v) => _p.setBool('mp3Fast', v);

  /// 保持原采样率（不转 44.1kHz）
  bool get mp3KeepRate => _p.getBool('mp3KeepRate') ?? false;
  set mp3KeepRate(bool v) => _p.setBool('mp3KeepRate', v);

  /// 单声道
  bool get mp3Mono => _p.getBool('mp3Mono') ?? false;
  set mp3Mono(bool v) => _p.setBool('mp3Mono', v);

  /// 长音频分段并行转码
  bool get mp3Parallel => _p.getBool('mp3Parallel') ?? true;
  set mp3Parallel(bool v) => _p.setBool('mp3Parallel', v);

  /// 这台手机上次转 MP3 的速度（倍速），开转前估时间用
  double get mp3SpeedX => _p.getDouble('mp3SpeedX') ?? 0;
  set mp3SpeedX(double v) => _p.setDouble('mp3SpeedX', v);

  // ---------- v1.2.0：自定义字体 / 发现页筛选 ----------
  /// 用户自己选的字体（复制到 App 私有目录后的路径）；空 = 默认字体
  String get fontPath => _p.getString('fontPath') ?? '';
  set fontPath(String v) => _p.setString('fontPath', v);

  /// 自选字体的原文件名（显示用）
  String get fontName => _p.getString('fontName') ?? '';
  set fontName(String v) => _p.setString('fontName', v);

  /// 开发者选项（设置里版本号点 7 次打开）
  bool get devMode => _p.getBool('devMode') ?? false;
  set devMode(bool v) => _p.setBool('devMode', v);

  /// 发现页时长筛选：0 不限 / 1 5 分钟内 / 2 5～20 / 3 20～60 / 4 1 小时以上
  int get dfDur => _p.getInt('dfDur') ?? 0;
  set dfDur(int v) => _p.setInt('dfDur', v);

  /// 发现页最低播放量（0 = 不限）
  int get dfMinPlay => _p.getInt('dfMinPlay') ?? 0;
  set dfMinPlay(int v) => _p.setInt('dfMinPlay', v);

  /// 发现页屏蔽词（空格分开，标题或 UP 名含其一就不显示）
  String get dfBlock => _p.getString('dfBlock') ?? '';
  set dfBlock(String v) => _p.setString('dfBlock', v);

  /// 搜索排序：'' 综合 / click 最多播放 / pubdate 最新 / dm 最多弹幕 / stow 最多收藏
  String get dfOrder => _p.getString('dfOrder') ?? '';
  set dfOrder(String v) => _p.setString('dfOrder', v);

  /// 多 P 视频：true = 全部分 P 都下，false = 只下 P1
  bool get dlAllParts => _p.getBool('dlAllParts') ?? true;
  set dlAllParts(bool v) => _p.setBool('dlAllParts', v);

  // ---------- 下载加速 / 后台（v0.5.0） ----------
  /// 每个文件开几条连接分段下载（1 = 不分段）
  int get dlConns => _p.getInt('dlConns') ?? 4;
  set dlConns(int v) => _p.setInt('dlConns', v);

  /// 下载前先测哪个 CDN 线路快
  bool get dlSpeedTest => _p.getBool('dlSpeedTest') ?? true;
  set dlSpeedTest(bool v) => _p.setBool('dlSpeedTest', v);

  /// 选的编码本机硬解不了（比如老手机选了 AV1）就自动换一个能放的
  bool get dlAutoCodec => _p.getBool('dlAutoCodec') ?? true;
  set dlAutoCodec(bool v) => _p.setBool('dlAutoCodec', v);

  /// 下载时开前台服务：通知栏显示进度，切到后台 / 息屏也不容易被杀
  bool get dlNotify => _p.getBool('dlNotify') ?? true;
  set dlNotify(bool v) => _p.setBool('dlNotify', v);

  // ---------- v1.2.0：弹幕 / 封装 / 章节 / 媒体库 / 自动重试 / 剪贴板 ----------
  /// 弹幕保存格式：ass（播放器能挂）/ xml（B站 原始格式，其他弹幕工具能用）
  Set<String> get dmFormats =>
      (_p.getStringList('dmFormats') ?? const ['ass']).toSet();
  set dmFormats(Set<String> v) => _p.setStringList('dmFormats', v.toList());

  /// 单独下的弹幕放到视频旁边（同名，本地播放器自动加载）；关掉放 Documents/B站小助手/弹幕
  bool get dmBesideVideo => _p.getBool('dmBesideVideo') ?? false;
  set dmBesideVideo(bool v) => _p.setBool('dmBesideVideo', v);

  /// 弹幕 ASS：滚动弹幕占屏幕上方百分之几（25 / 50 / 75 / 100）
  int get dmArea => _p.getInt('dmArea') ?? 75;
  set dmArea(int v) => _p.setInt('dmArea', v);

  /// 弹幕 ASS：不透明度百分比
  int get dmOpacity => _p.getInt('dmOpacity') ?? 80;
  set dmOpacity(int v) => _p.setInt('dmOpacity', v);

  /// 弹幕 ASS：滚动一条要几秒（越小越快）
  int get dmSpeed => _p.getInt('dmSpeed') ?? 10;
  set dmSpeed(int v) => _p.setInt('dmSpeed', v);

  /// 弹幕 ASS：字号百分比
  int get dmFontPct => _p.getInt('dmFontPct') ?? 100;
  set dmFontPct(int v) => _p.setInt('dmFontPct', v);

  /// 视频封装格式：mp4（兼容最好）/ mkv（能把字幕、弹幕一起封进去）
  /// iPhone 自带的播放器、相册都不认 MKV，只做 MP4
  String get dlContainer =>
      canMkv ? _p.getString('dlContainer') ?? 'mp4' : 'mp4';
  set dlContainer(String v) => _p.setString('dlContainer', v);
  static bool get canMkv => !Plat.ios;

  /// MKV 里顺带封 CC 字幕
  bool get mkvSubs => _p.getBool('mkvSubs') ?? true;
  set mkvSubs(bool v) => _p.setBool('mkvSubs', v);

  /// MKV 里顺带封一条弹幕字幕轨（默认不显示，播放器里切出来）
  bool get mkvDanmaku => _p.getBool('mkvDanmaku') ?? true;
  set mkvDanmaku(bool v) => _p.setBool('mkvDanmaku', v);

  /// 把封面封进视频（相册 / 文件管理器缩略图就是封面）
  bool get dlCoverEmbed => _p.getBool('dlCoverEmbed') ?? true;
  set dlCoverEmbed(bool v) => _p.setBool('dlCoverEmbed', v);

  /// 把 UP 分的章节写进视频（播放器里能按段落跳）
  bool get dlChapters => _p.getBool('dlChapters') ?? true;
  set dlChapters(bool v) => _p.setBool('dlChapters', v);

  /// 视频旁边写 NFO + 海报，Jellyfin / Emby / Kodi 直接刮削
  bool get dlNfo => _p.getBool('dlNfo') ?? false;
  set dlNfo(bool v) => _p.setBool('dlNfo', v);

  /// 下载失败自动重试几次（0 = 不重试），间隔越来越长
  int get dlRetry => _p.getInt('dlRetry') ?? 3;
  set dlRetry(int v) => _p.setInt('dlRetry', v);

  /// 打开 / 切回 App 时看看剪贴板里有没有 B站 链接，有就问要不要解析
  bool get clipDetect => _p.getBool('clipDetect') ?? true;
  set clipDetect(bool v) => _p.setBool('clipDetect', v);

  // ---------- v1.4.0：分文件夹 / 编号 / 订阅自动下载 ----------
  /// 从收藏夹 / 合集 / 订阅下的视频，按来源分一个子文件夹；多 P 视频再按标题分一层
  bool get dlGroupDirs => _p.getBool('dlGroupDirs') ?? true;
  set dlGroupDirs(bool v) => _p.setBool('dlGroupDirs', v);

  /// 合集里的视频按合集顺序编号（01 - 标题）
  bool get dlNumber => _p.getBool('dlNumber') ?? true;
  set dlNumber(bool v) => _p.setBool('dlNumber', v);

  /// 订阅的 UP（JSON 一条一个，格式见 subs.dart）
  List<String> get subsRaw => _p.getStringList('subs') ?? const [];
  set subsRaw(List<String> v) => _p.setStringList('subs', v);

  /// 订阅自动下载总开关
  bool get subsOn => _p.getBool('subsOn') ?? true;
  set subsOn(bool v) => _p.setBool('subsOn', v);

  /// 多久查一次新投稿（小时，1～24）；查得太勤容易被风控
  int get subsGapH => _p.getInt('subsGapH') ?? 6;
  set subsGapH(int v) => _p.setInt('subsGapH', v);

  /// 新投稿下成什么：video / mp3
  String get subsKind => _p.getString('subsKind') ?? 'video';
  set subsKind(String v) => _p.setString('subsKind', v);

  /// 上次查完的时间（毫秒）
  int get subsLastMs => _p.getInt('subsLast') ?? 0;
  set subsLastMs(int v) => _p.setInt('subsLast', v);

  /// 被风控后歇到什么时候（毫秒）；连着被拦几次
  int get subsBlockUntilMs => _p.getInt('subsBlock') ?? 0;
  set subsBlockUntilMs(int v) => _p.setInt('subsBlock', v);
  int get subsStrikes => _p.getInt('subsStrikes') ?? 0;
  set subsStrikes(int v) => _p.setInt('subsStrikes', v);

  /// 上次问过的剪贴板内容（同一段只问一次）
  String get clipSeen => _p.getString('clipSeen') ?? '';
  set clipSeen(String v) => _p.setString('clipSeen', v);

  /// 没下完的下载任务（App 被杀 / 重启后可以继续）
  List<Map<String, dynamic>> get pendingJobs =>
      Keep.strings('pendingJobs', (j) => j as Map<String, dynamic>);

  Future<void> setPendingJobs(List<Map<String, dynamic>> l) =>
      _p.setStringList('pendingJobs', l.map(jsonEncode).toList());

  // ---------- 推荐 @ 人 ----------
  /// 上次 @ 用的评论模板
  String get atTemplate => _p.getString('atTemplate') ?? '这个好好笑哈哈哈';
  set atTemplate(String v) => _p.setString('atTemplate', v);

  /// 每条评论之间至少隔几秒
  int get atGapSec => _p.getInt('atGapSec') ?? 30;
  set atGapSec(int v) => _p.setInt('atGapSec', v);

  /// 用名单 @ 时不再弹确认框（20 条以内）

  /// 保存的 @ 名单
  List<AtList> get atLists => Keep.strings(
    'atLists',
    (j) => AtList.fromJson(j as Map<String, dynamic>),
  );

  Future<void> setAtLists(List<AtList> l) => _p.setStringList(
    'atLists',
    l.map((e) => jsonEncode(e.toJson())).toList(),
  );

  // ---------- 下载记录（App 重开也能找到下好的文件） ----------
  List<DlRecord>? _hist;

  List<DlRecord> get dlHistory {
    return _hist ??= Keep.strings(
      'dlHist',
      (j) => DlRecord.fromJson(j as Map<String, dynamic>),
    );
  }

  Future<void> _saveHist() => _p.setStringList(
    'dlHist',
    dlHistory.map((r) => jsonEncode(r.toJson())).toList(),
  );

  Future<void> addDlRecord(DlRecord r) async {
    // v1.3：每天用量（下载流量按文件大小算）
    var bytes = 0;
    for (final p in r.paths) {
      try {
        final f = File(p);
        if (f.existsSync()) bytes += f.lengthSync();
      } catch (_) {}
    }
    Usage.add(bytes: bytes, files: 1);
    final h = dlHistory;
    h.insert(0, r);
    if (h.length > 2000) h.removeRange(2000, h.length);
    await _saveHist();
  }

  /// v1.4-C1：从下载目录找回的记录一次加进去（不算今天的下载量）
  Future<void> addDlRecords(List<DlRecord> rs) async {
    final h = dlHistory;
    final have = {for (final r in h) r.id};
    h.addAll(rs.where((r) => have.add(r.id)));
    h.sort((a, b) => b.ts.compareTo(a.ts));
    if (h.length > 2000) h.removeRange(2000, h.length);
    await _saveHist();
  }

  /// v1.3 批量重命名后：换掉这些记录里的文件路径
  Future<void> setDlPaths(Map<String, List<String>> byId) async {
    final h = dlHistory;
    for (var i = 0; i < h.length; i++) {
      final np = byId[h[i].id];
      if (np == null) continue;
      final r = h[i];
      h[i] = DlRecord(
        id: r.id,
        kind: r.kind,
        title: r.title,
        upName: r.upName,
        cover: r.cover,
        label: r.label,
        paths: np,
        ts: r.ts,
      );
    }
    await _saveHist();
  }

  Future<void> removeDlRecords(Set<String> ids) async {
    dlHistory.removeWhere((r) => ids.contains(r.id));
    await _saveHist();
  }

  /// 文件被删了：把只剩这些文件的记录也去掉
  Future<void> removeDlByPaths(Iterable<String> paths) async {
    final gone = paths.toSet();
    final before = dlHistory.length;
    dlHistory.removeWhere((r) => r.paths.every(gone.contains));
    if (dlHistory.length != before) await _saveHist();
  }

  // ---------- 前台定时巡检 ----------
  /// App 开着时，每隔多少分钟自动巡检一次；0 = 关（只在打开 / 切回 App 时检查）
  int get pollMin => _p.getInt('pollMin') ?? 0;
  set pollMin(int v) => _p.setInt('pollMin', v);

  /// 批量操作时，每个视频之间至少等几秒（防风控）
  int get batchGapSec => _p.getInt('batchGapSec') ?? 4;
  set batchGapSec(int v) => _p.setInt('batchGapSec', v);

  /// 累计下载数
  int get totalDownloads => _p.getInt('totalDownloads') ?? 0;
  Future<void> addDownload() => _p.setInt('totalDownloads', totalDownloads + 1);

  // ---------- 今日投币计数 ----------
  String _today() {
    final n = DateTime.now();
    return '${n.year}-${n.month}-${n.day}';
  }

  int get coinsUsedToday =>
      _p.getString('coinDay') == _today() ? (_p.getInt('coinUsed') ?? 0) : 0;

  Future<void> addCoinUsed([int n = 1]) async {
    final used = coinsUsedToday + n;
    await _p.setString('coinDay', _today());
    await _p.setInt('coinUsed', used);
    await _p.setInt('totalCoins', totalCoins + n);
  }

  /// 手动批量投的币：只记累计，不占"每天自动投币"的额度
  Future<void> addCoinManual(int n) => _p.setInt('totalCoins', totalCoins + n);

  // ---------- 累计统计 ----------
  int get totalLikes => _p.getInt('totalLikes') ?? 0;
  int get totalCoins => _p.getInt('totalCoins') ?? 0;
  int get totalRuns => _p.getInt('totalRuns') ?? 0;
  Future<void> addLike() => _p.setInt('totalLikes', totalLikes + 1);
  Future<void> addRun() => _p.setInt('totalRuns', totalRuns + 1);

  // ---------- 上次巡检时间 ----------
  int get lastRunMs => _p.getInt('lastRun') ?? 0;
  set lastRunMs(int v) => _p.setInt('lastRun', v);

  // ---------- 日志 ----------
  List<String> get logs => _p.getStringList('logs') ?? const [];

  Future<void> addLog(String s) async {
    final n = DateTime.now();
    String two(int x) => x.toString().padLeft(2, '0');
    // 写进日志前先打码（Cookie / 令牌 / 签名之类），日志可以放心复制给别人看
    final line =
        '${two(n.month)}-${two(n.day)} ${two(n.hour)}:${two(n.minute)}  ${redact(s)}';
    final l = _p.getStringList('logs') ?? <String>[];
    l.insert(0, line);
    if (l.length > 300) l.removeRange(300, l.length);
    await _p.setStringList('logs', l);
  }

  Future<void> clearLogs() => _p.remove('logs');

  /// v1.4：清空全部设置和记录（「清空全部数据」用）。下载好的文件不在这里
  Future<void> wipeAll() {
    _hist = null; // 内存里的下载记录也要扔，不然下次一保存又写回去了
    return _p.clear();
  }

  Future<void> clearAll() async {
    for (final k in [
      'ups',
      'noCoin',
      'done',
      'logs',
      'lastRun',
      'pendingJobs',
    ]) {
      await _p.remove(k);
    }
  }
}

/// @ 名单：一组人 + 怎么发 + 默认评论内容
class AtList {
  String name;
  List<UpInfo> ups;

  /// 每条评论 @ 几个人：0 = 全部合并成一条，1 = 每人单独一条，n = 每 n 人一条
  int group;

  /// 评论内容，可多行（每条随机挑一行）；空 = 只发 @
  String text;

  AtList({
    required this.name,
    required this.ups,
    this.group = 0,
    this.text = '',
  });

  Map<String, dynamic> toJson() => {
    'name': name,
    'ups': ups.map((u) => u.toJson()).toList(),
    'group': group,
    'text': text,
  };

  factory AtList.fromJson(Map<String, dynamic> j) => AtList(
    name: '${j['name'] ?? ''}',
    ups: [
      for (final e in (j['ups'] as List? ?? const []))
        UpInfo.fromJson(e as Map<String, dynamic>),
    ],
    group: toInt(j['group']),
    text: '${j['text'] ?? ''}',
  );
}

/// 一条下载记录（一个任务可能有好几个文件，比如多 P）
/// v1.3：下载记录导出成 CSV（Excel 能直接打开，带 BOM）
String dlCsv(List<DlRecord> hist) {
  String q(String v) => '"${v.replaceAll('"', '""')}"';
  final b = StringBuffer('\uFEFF时间,类型,标题,UP主,规格,文件\n');
  for (final r in hist) {
    final t = DateTime.fromMillisecondsSinceEpoch(r.ts);
    final ts =
        '${t.year}-${_two(t.month)}-${_two(t.day)} ${_two(t.hour)}:${_two(t.minute)}';
    b.writeln(
      [
        ts,
        r.kind,
        r.title,
        r.upName,
        r.label,
        r.paths.join(' | '),
      ].map(q).join(','),
    );
  }
  return b.toString();
}

String _two(int n) => n.toString().padLeft(2, '0');

class DlRecord {
  final String id;
  final String
  kind; // video / mp3 / cover / face / subtitle / danmaku …（JobKind.name）
  final String title;
  final String upName;
  final String cover;
  final String label; // 清晰度 / 码率等
  final List<String> paths;
  final int ts;

  DlRecord({
    required this.id,
    required this.kind,
    required this.title,
    required this.upName,
    required this.cover,
    required this.label,
    required this.paths,
    required this.ts,
  });

  String get kindLabel => switch (kind) {
    'video' => '视频',
    'mp3' => 'MP3',
    'cover' => '封面',
    'face' => '头像',
    'subtitle' => '字幕',
    'danmaku' => '弹幕',
    'dynImg' => '动态图',
    _ => kind,
  };

  Map<String, dynamic> toJson() => {
    'id': id,
    'kind': kind,
    'title': title,
    'up': upName,
    'cover': cover,
    'label': label,
    'paths': paths,
    'ts': ts,
  };

  factory DlRecord.fromJson(Map<String, dynamic> j) => DlRecord(
    id: '${j['id'] ?? ''}',
    kind: '${j['kind'] ?? ''}',
    title: '${j['title'] ?? ''}',
    upName: '${j['up'] ?? ''}',
    cover: '${j['cover'] ?? ''}',
    label: '${j['label'] ?? ''}',
    paths: [for (final p in (j['paths'] as List? ?? const [])) '$p'],
    ts: toInt(j['ts']),
  );
}
