// v1.4-D：听歌区。参考常见音乐 App 的做法：歌单（新建、改名、封面、排序、播放方式）、
// 下载的歌自动分好合集（全部、最近下载、最常听、按 UP、按文件夹、我喜欢）、听歌记录、每日推荐，
// 再接上 AI（按心情 / 场景排歌单、学习时放的纯音乐、这首歌的背景）。纯逻辑，界面在 pages/music_page.dart。
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:just_audio/just_audio.dart';

import 'ai.dart';
import 'ai_cache.dart';
import 'api.dart';
import 'dl_recover.dart';
import 'keep.dart';
import 'local_songs.dart';
import 'media.dart';
import 'plat.dart';
import 'song_meta.dart';
import 'store.dart';

/// 一首歌：本地文件，或 B站 上的一个视频（在线放 / 边听边存）
class Song {
  final String path;
  final String bvid;
  final int cid;
  final String title;
  final String artist;
  final String cover;

  /// 什么时候进的曲库（下载时间 / 加进歌单的时间）
  final int ts;
  const Song({
    this.path = '',
    this.bvid = '',
    this.cid = 0,
    required this.title,
    this.artist = '',
    this.cover = '',
    this.ts = 0,
  });

  bool get local => path.isNotEmpty;

  /// 歌的身份：本地用路径，在线用 bvid + cid
  String get id => local ? 'f:$path' : 'b:${bvid}_$cid';

  /// 所在文件夹名（按文件夹分合集用）
  String get folder {
    if (!local) return '';
    final parts = path.split(RegExp(r'[/\\]'));
    return parts.length >= 2 ? parts[parts.length - 2] : '';
  }

  AudioEntry get entry => AudioEntry(
    id: id,
    title: title,
    artist: artist,
    cover: cover,
    path: path,
    bvid: bvid,
    cid: cid,
  );

  Map<String, dynamic> toJson() => {
    if (path.isNotEmpty) 'p': path,
    if (bvid.isNotEmpty) 'b': bvid,
    if (cid > 0) 'c': cid,
    't': title,
    if (artist.isNotEmpty) 'a': artist,
    if (cover.isNotEmpty) 'v': cover,
    if (ts > 0) 'ts': ts,
  };

  static Song? fromJson(Object? j) {
    if (j is! Map) return null;
    final p = '${j['p'] ?? ''}', b = '${j['b'] ?? ''}';
    if (p.isEmpty && b.isEmpty) return null;
    return Song(
      path: p,
      bvid: b,
      cid: (j['c'] as num?)?.toInt() ?? 0,
      title: cleanSongTitle('${j['t'] ?? ''}'),
      artist: '${j['a'] ?? ''}',
      cover: '${j['v'] ?? ''}',
      ts: (j['ts'] as num?)?.toInt() ?? 0,
    );
  }

  factory Song.ofVideo(VideoItem v, {int cid = 0}) => Song(
    bvid: v.bvid,
    cid: cid > 0 ? cid : (v.cids.isNotEmpty ? v.cids.first : 0),
    title: v.title,
    artist: v.upName,
    cover: v.cover,
    ts: DateTime.now().millisecondsSinceEpoch,
  );
}

/// 播放方式
enum PlayMode { order, loopAll, loopOne, shuffle }

extension PlayModeName on PlayMode {
  String get label => switch (this) {
    PlayMode.order => '顺序播放',
    PlayMode.loopAll => '列表循环',
    PlayMode.loopOne => '单曲循环',
    PlayMode.shuffle => '随机播放',
  };
  PlayMode get next => PlayMode.values[(index + 1) % PlayMode.values.length];
}

/// 歌单排序
enum SongSort { custom, added, title, artist, plays }

extension SongSortName on SongSort {
  String get label => switch (this) {
    SongSort.custom => '自己排的顺序',
    SongSort.added => '最近加的在前',
    SongSort.title => '按歌名',
    SongSort.artist => '按 UP / 歌手',
    SongSort.plays => '听得最多的在前',
  };
}

class Playlist {
  final String id;
  String name;
  String desc;

  /// 自己挑的封面图（本机路径）；空 = 用第一首的封面
  String cover;
  SongSort sort;
  final List<Song> songs;
  final int created;
  Playlist(
    this.id,
    this.name, {
    this.desc = '',
    this.cover = '',
    this.sort = SongSort.custom,
    List<Song>? songs,
    int? created,
  }) : songs = songs ?? [],
       created = created ?? DateTime.now().millisecondsSinceEpoch;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'desc': desc,
    'cover': cover,
    'sort': sort.name,
    'songs': [for (final s in songs) s.toJson()],
    'created': created,
  };

  static Playlist? fromJson(Object? j) {
    if (j is! Map) return null;
    return Playlist(
      '${j['id'] ?? ''}',
      '${j['name'] ?? '歌单'}',
      desc: '${j['desc'] ?? ''}',
      cover: '${j['cover'] ?? ''}',
      sort: SongSort.values.firstWhere(
        (x) => x.name == j['sort'],
        orElse: () => SongSort.custom,
      ),
      songs: Keep.inner(j['songs'], Song.fromJson),
      created: (j['created'] as num?)?.toInt(),
    );
  }

  /// 按设置排好的歌
  List<Song> sorted(Map<String, int> plays) => sortSongs(songs, sort, plays);
}

List<Song> sortSongs(List<Song> songs, SongSort sort, Map<String, int> plays) {
  final l = [...songs];
  switch (sort) {
    case SongSort.custom:
      break;
    case SongSort.added:
      l.sort((a, b) => b.ts.compareTo(a.ts));
    case SongSort.title:
      l.sort((a, b) => a.title.compareTo(b.title));
    case SongSort.artist:
      l.sort((a, b) {
        final c = a.artist.compareTo(b.artist);
        return c != 0 ? c : a.title.compareTo(b.title);
      });
    case SongSort.plays:
      l.sort((a, b) => (plays[b.id] ?? 0).compareTo(plays[a.id] ?? 0));
  }
  return l;
}

/// 自动合集（不用自己建，按曲库实时算）
class AutoMix {
  final String key;
  final String name;
  final String sub;
  final List<Song> songs;
  const AutoMix(this.key, this.name, this.sub, this.songs);
}

class Music {
  Music._();
  static final Music I = Music._();

  // ------------------------- 曲库 -------------------------

  /// 下载过的音频（已下载记录里 MP3 那几类，文件还在的），加上扫到的本地歌。[exists] 测试时换掉
  List<Song> library({bool Function(String)? exists}) {
    final ok = exists ?? (p) => File(p).existsSync();
    final seen = <String>{};
    final out = <Song>[];
    final hist = Store.I.dlHistory;
    for (final r in hist) {
      for (final p in r.paths) {
        if (!isAudioPath(p) || !seen.add(p) || !ok(p)) continue;
        final meta = DlRecover.fromName(p);
        var title = r.title.isNotEmpty ? r.title : meta.title;
        var artist = r.upName.isNotEmpty ? r.upName : meta.up;
        var cover = r.cover;
        // v1.6：找回的老文件没有 UP / 封面时，再去同一个视频的其他下载记录、旁边的封面图里找
        if (artist.isEmpty || cover.isEmpty) {
          final m = SongMetaFinder.of(p, history: hist);
          if (artist.isEmpty) artist = m.artist;
          if (cover.isEmpty) cover = m.cover;
          if (r.title.isEmpty) title = m.title;
        }
        out.add(
          Song(
            path: p,
            bvid: meta.bvid,
            title: cleanSongTitle(title),
            artist: artist,
            cover: cover,
            ts: r.ts,
          ),
        );
      }
    }
    out.addAll(LocalSongs.I.extra([for (final s in out) s.path]));
    out.sort((a, b) => b.ts.compareTo(a.ts));
    return out;
  }

  // ------------------------- 听歌记录 -------------------------

  /// 播放器里的一项 → 歌的 id（和 Song.id 一样的算法）
  static String idOf(AudioEntry e) =>
      e.path.isNotEmpty ? 'f:${e.path}' : 'b:${e.bvid}_${e.cid}';

  /// 播放器里的一项 → 歌
  static Song songOf(AudioEntry e) => Song(
    path: e.path,
    bvid: e.bvid,
    cid: e.cid,
    title: cleanSongTitle(e.title),
    artist: e.artist,
    cover: e.cover,
    ts: DateTime.now().millisecondsSinceEpoch,
  );

  /// 歌的 id → 听了几次
  Map<String, int> get plays => _intMap('musicPlays');

  /// 歌的 id → 最后一次听的时间
  Map<String, int> get lastPlayed => _intMap('musicLast');

  Map<String, int> _intMap(String k) =>
      Keep.map(k, (j) => j is num ? j.toInt() : null);

  /// 一首听了超过一半或 60 秒就记一次
  Future<void> played(String id, {DateTime? now}) async {
    final p = plays..[id] = (plays[id] ?? 0) + 1;
    final l = lastPlayed..[id] = (now ?? DateTime.now()).millisecondsSinceEpoch;
    // 只留最近 3000 首的记录
    if (l.length > 3000) {
      final old =
          (l.entries.toList()..sort((a, b) => a.value.compareTo(b.value))).take(
            l.length - 3000,
          );
      for (final e in old) {
        l.remove(e.key);
        p.remove(e.key);
      }
    }
    await Store.I.setStr('musicPlays', jsonEncode(p));
    await Store.I.setStr('musicLast', jsonEncode(l));
  }

  // ------------------------- 喜欢 -------------------------

  List<Song> get liked => Keep.list('musicLiked', Song.fromJson);
  bool isLiked(String id) => liked.any((s) => s.id == id);

  Future<bool> toggleLike(Song s) async {
    final l = liked;
    final had = l.any((x) => x.id == s.id);
    if (had) {
      l.removeWhere((x) => x.id == s.id);
    } else {
      l.insert(
        0,
        Song.fromJson({
          ...s.toJson(),
          'ts': DateTime.now().millisecondsSinceEpoch,
        })!,
      );
    }
    await Store.I.setStr(
      'musicLiked',
      jsonEncode([for (final x in l) x.toJson()]),
    );
    return !had;
  }

  // ------------------------- 歌单 -------------------------

  List<Playlist> get playlists => Keep.list('playlists', Playlist.fromJson);

  Future<void> _savePls(List<Playlist> l) =>
      Store.I.setStr('playlists', jsonEncode([for (final p in l) p.toJson()]));

  Future<Playlist> createPlaylist(
    String name, {
    List<Song> songs = const [],
    String desc = '',
  }) async {
    final p = Playlist(
      'pl${DateTime.now().microsecondsSinceEpoch}',
      name,
      desc: desc,
      songs: _dedup(songs),
    );
    await _savePls([...playlists, p]);
    return p;
  }

  Future<void> savePlaylist(Playlist p) async {
    final l = playlists;
    final i = l.indexWhere((x) => x.id == p.id);
    if (i >= 0) {
      l[i] = p;
    } else {
      l.add(p);
    }
    await _savePls(l);
  }

  Future<void> deletePlaylist(String id) async =>
      _savePls(playlists..removeWhere((x) => x.id == id));

  /// 调整歌单本身的先后
  Future<void> movePlaylist(int from, int to) async {
    final l = playlists;
    if (from < 0 || from >= l.length) return;
    final p = l.removeAt(from);
    l.insert(to.clamp(0, l.length), p);
    await _savePls(l);
  }

  /// 往歌单里加歌（已经有的跳过），返回加了几首
  Future<int> addTo(String playlistId, List<Song> songs) async {
    final l = playlists;
    final p = l.firstWhere(
      (x) => x.id == playlistId,
      orElse: () => throw StateError('歌单不在了'),
    );
    final have = {for (final s in p.songs) s.id};
    var n = 0;
    for (final s in songs) {
      if (have.add(s.id)) {
        p.songs.add(
          Song.fromJson({
            ...s.toJson(),
            'ts': DateTime.now().millisecondsSinceEpoch,
          })!,
        );
        n++;
      }
    }
    await _savePls(l);
    return n;
  }

  // ------------------------- v1.7：复习音频混进歌单 -------------------------

  /// 复习音频的「歌手」名，靠它认出哪些是复习音频
  static const reviewArtist = '喵载复习';

  static bool isReview(Song s) => s.artist == reviewArtist;

  /// 把复习音频穿插进歌里：每 [every] 首歌后面放一段复习，复习用完了剩下的歌照排；
  /// 歌不够时多出来的复习接在最后。原来歌单里的复习音频先拿出来重新排
  static List<Song> interleave(
    List<Song> songs,
    List<Song> reviews, {
    int every = 3,
  }) {
    final music = [
      for (final s in songs)
        if (!isReview(s)) s,
    ];
    final rev = _dedup([
      ...reviews,
      for (final s in songs)
        if (isReview(s)) s,
    ]);
    final n = max(1, every);
    final out = <Song>[];
    var r = 0;
    for (var i = 0; i < music.length; i++) {
      out.add(music[i]);
      if ((i + 1) % n == 0 && r < rev.length) out.add(rev[r++]);
    }
    out.addAll(rev.skip(r));
    return out;
  }

  /// 把复习音频放进歌单；[mix] = 穿插在歌中间（歌单改成「自己排的顺序」），否则加在最后
  Future<Playlist> addReview(
    String playlistId,
    Song review, {
    bool mix = false,
    int every = 3,
  }) async {
    final l = playlists;
    final p = l.firstWhere(
      (x) => x.id == playlistId,
      orElse: () => throw StateError('歌单不在了'),
    );
    final s = Song.fromJson({
      ...review.toJson(),
      'a': reviewArtist,
      'ts': DateTime.now().millisecondsSinceEpoch,
    })!;
    final kept = [
      for (final x in p.songs)
        if (x.id != s.id) x,
    ];
    final next = mix ? interleave(kept, [s], every: every) : [...kept, s];
    p.songs
      ..clear()
      ..addAll(next);
    if (mix) p.sort = SongSort.custom;
    await _savePls(l);
    return p;
  }

  static List<Song> _dedup(List<Song> l) {
    final seen = <String>{};
    return [
      for (final s in l)
        if (seen.add(s.id)) s,
    ];
  }

  // ------------------------- 自动合集 -------------------------

  /// 扫了本地歌以后，按歌手、按文件夹各最多这么多个合集（几千首能分出几百个，首数多的在前）
  static const maxGroups = 60;

  /// 按曲库算的合集：最近下载、本地歌曲、最常听、我喜欢、学习时听、按 UP（≥2 首）、按文件夹（≥2 首）
  List<AutoMix> autoMixes(List<Song> lib, {DateTime? now}) {
    final t = now ?? DateTime.now();
    final p = plays;
    final out = <AutoMix>[AutoMix('all', '全部歌曲', '${lib.length} 首', lib)];
    final mine = LocalSongs.I.mineOf(lib);
    final mineIds = {for (final s in mine) s.id};
    final recent = lib
        .where(
          (s) =>
              !mineIds.contains(s.id) &&
              t.millisecondsSinceEpoch - s.ts <
                  const Duration(days: 30).inMilliseconds,
        )
        .toList();
    if (recent.isNotEmpty)
      out.add(AutoMix('recent', '最近下载', '30 天里下的 ${recent.length} 首', recent));
    if (mine.isNotEmpty)
      out.add(
        AutoMix('local', '本地歌曲', Plat.words('手机里扫到的 ${mine.length} 首'), mine),
      );
    final most = sortSongs(
      lib.where((s) => (p[s.id] ?? 0) > 0).toList(),
      SongSort.plays,
      p,
    ).take(50).toList();
    if (most.isNotEmpty)
      out.add(AutoMix('most', '最常听', '听得最多的 ${most.length} 首', most));
    final lk = liked;
    if (lk.isNotEmpty) out.add(AutoMix('liked', '我喜欢', '${lk.length} 首', lk));
    final calm = lib.where(isCalm).toList();
    if (calm.isNotEmpty)
      out.add(AutoMix('calm', '学习时听', '纯音乐、轻音乐 ${calm.length} 首', calm));
    final day = dailyMix(lib, t);
    if (day.isNotEmpty) out.add(AutoMix('daily', '今日推荐', '每天换一批', day));
    // v1.5：睡前歌单
    final sleep = sleepMix(lib);
    if (sleep.isNotEmpty)
      out.add(AutoMix('sleep', '睡前歌单', '安静的 ${sleep.length} 首', sleep));
    void group(String prefix, String Function(Song) key, String sub) {
      final m = <String, List<Song>>{};
      for (final s in lib) {
        final k = key(s);
        if (k.isNotEmpty) m.putIfAbsent(k, () => []).add(s);
      }
      final keys = m.keys.where((k) => m[k]!.length >= 2).toList()
        ..sort((a, b) => m[b]!.length.compareTo(m[a]!.length));
      for (final k in mine.isEmpty ? keys : keys.take(maxGroups)) {
        out.add(AutoMix('$prefix:$k', k, '$sub · ${m[k]!.length} 首', m[k]!));
      }
    }

    group('up', (s) => s.artist, 'UP / 歌手');
    // 本地歌不算：歌最多的那个文件夹正是用户自己分好的，不能当成下载目录藏掉
    final root = _mp3Root([
      for (final s in lib)
        if (!mineIds.contains(s.id)) s,
    ]);
    group('dir', (s) => s.folder == root ? '' : s.folder, '文件夹');
    return out;
  }

  /// 曲库里最常见的那个文件夹（一般就是 MP3 下载目录本身，不算一个合集）
  static String _mp3Root(List<Song> lib) {
    final c = <String, int>{};
    for (final s in lib) {
      c[s.folder] = (c[s.folder] ?? 0) + 1;
    }
    if (c.isEmpty) return '';
    return (c.entries.toList()..sort((a, b) => b.value.compareTo(a.value)))
        .first
        .key;
  }

  /// 每日推荐：一半常听但这几天没听的，一半很少听的，按日期固定洗牌，每天 20 首
  List<Song> dailyMix(List<Song> lib, DateTime day, {int n = 20}) {
    if (lib.length < 5) return const [];
    final p = plays, l = lastPlayed;
    final seed = day.year * 10000 + day.month * 100 + day.day;
    final r = Random(seed);
    final week =
        day.millisecondsSinceEpoch - const Duration(days: 3).inMilliseconds;
    final fav =
        lib.where((s) => (p[s.id] ?? 0) >= 2 && (l[s.id] ?? 0) < week).toList()
          ..shuffle(r);
    final fresh = lib.where((s) => (p[s.id] ?? 0) < 2).toList()..shuffle(r);
    final out = <Song>[
      ...fav.take(n ~/ 2),
      ...fresh.take(n - min(fav.length, n ~/ 2)),
    ];
    if (out.length < n) {
      final rest = lib.where((s) => !out.contains(s)).toList()..shuffle(r);
      out.addAll(rest.take(n - out.length));
    }
    return out..shuffle(r);
  }

  /// 看名字像纯音乐 / 轻音乐（学习时听）
  static bool isCalm(Song s) {
    final t = '${s.title} ${s.artist}'.toLowerCase();
    return RegExp(
      r'纯音乐|轻音乐|钢琴|吉他|古筝|白噪音|雨声|助眠|学习|专注|bgm|lofi|lo-fi|instrumental|piano|ambient|轻快|放松|冥想|伴奏|八音盒',
    ).hasMatch(t);
  }

  /// v1.5：看名字像助眠 / 睡前听的
  static bool isSleepy(Song s) {
    final t = '${s.title} ${s.artist}'.toLowerCase();
    return RegExp(
      r'助眠|睡前|睡眠|入睡|晚安|摇篮|催眠|雨声|海浪|白噪音|冥想|安静|治愈|轻音乐|纯音乐|钢琴|八音盒|lullaby|sleep|good ?night|rain|calm|ambient|piano',
    ).hasMatch(t);
  }

  /// v1.5：睡前歌单。自己指定了歌单就用那个；不然从曲库里挑名字像助眠、纯音乐的
  List<Song> sleepMix(List<Song> lib) {
    final id = Store.I.str('sleepList', '');
    if (id.isNotEmpty) {
      for (final p in playlists) {
        if (p.id == id && p.songs.isNotEmpty) return p.songs;
      }
    }
    final seen = <String>{};
    return [
      for (final s in lib)
        if ((isSleepy(s) || isCalm(s)) && seen.add(s.id)) s,
    ];
  }

  // ------------------------- 播放 -------------------------

  /// 第几次点播放
  int _playSeq = 0;

  /// 放一串歌，按播放方式设好循环 / 随机
  Future<void> play(List<Song> songs, {int start = 0, PlayMode? mode}) async {
    if (songs.isEmpty) return;
    final my = ++_playSeq;
    if (LocalSongs.I.songs.isNotEmpty) {
      songs = await LocalSongs.I.withCovers(songs, start);
      if (my != _playSeq) return; // 找封面的工夫又点了别的
    }
    await AudioHub.I.play([for (final s in songs) s.entry], start: start);
    // 「随机放全部」这类一次性的随机不改记住的播放方式
    await applyMode(mode ?? this.mode, save: mode == null);
  }

  PlayMode get mode => PlayMode.values.firstWhere(
    (m) => m.name == Store.I.str('musicMode', 'order'),
    orElse: () => PlayMode.order,
  );

  Future<void> applyMode(PlayMode m, {bool save = true}) async {
    if (save) await Store.I.setStr('musicMode', m.name);
    final p = AudioHub.I.player;
    try {
      await p.setShuffleModeEnabled(m == PlayMode.shuffle);
      if (m == PlayMode.shuffle) await p.shuffle();
      await p.setLoopMode(switch (m) {
        PlayMode.order => LoopMode.off,
        PlayMode.loopAll || PlayMode.shuffle => LoopMode.all,
        PlayMode.loopOne => LoopMode.one,
      });
    } catch (_) {}
  }

  // ------------------------- AI -------------------------

  /// 给 AI 看的那一批，最多 [max] 首。扫了本地歌以后曲库能有几千首，点了名的歌手、
  /// 歌名、文件夹先放进去，剩下的位置随便抽
  static List<Song> aiPool(List<Song> lib, String want, {int max = 400}) {
    if (lib.length <= max) return lib;
    final w = want.toLowerCase();
    bool named(String s) => s.length > 1 && w.contains(s.toLowerCase());
    final l = lib.toList()..shuffle(Random(want.hashCode));
    final hit = [
      for (final s in l)
        if (named(s.title) ||
            named(s.folder) ||
            s.artist.split(RegExp(r'[/、&,，;；]')).any((x) => named(x.trim())))
          s,
    ];
    return {...hit, ...l}.take(max).toList();
  }

  /// 按心情 / 场景从曲库里挑歌。返回 (歌单名, 挑中的歌, 一句话说明)
  Future<(String, List<Song>, String)> aiPick(
    List<Song> lib,
    String want, {
    int n = 20,
    CancelToken? cancel,
  }) async {
    final c = AiConfig.current.light;
    if (!c.ready) throw StateError(AiConfig.notReadyWhy);
    if (lib.isEmpty) throw StateError('曲库是空的，先下载几首 MP3，或者扫一下本地的歌');
    final pool = aiPool(lib, want);
    final b = StringBuffer();
    for (var i = 0; i < pool.length; i++) {
      b.writeln(
        '$i. ${pool[i].title}${pool[i].artist.isEmpty ? '' : ' — ${pool[i].artist}'}',
      );
    }
    final r = await AiClient(c).chatFull(
      '你是懂音乐的歌单编辑。根据用户想要的心情或场景，从给的曲库里挑最合适的最多 $n 首，排成听起来顺的顺序'
      '（比如由缓到快或由快到缓）。只能用曲库里的编号，不要编歌。只输出 JSON：'
      '{"name":"歌单名（10 个字以内）","why":"一句话说明怎么挑的","pick":[编号,…]}',
      [AiMsg('user', '想要：$want\n\n曲库：\n$b')],
      const [],
      cancel: cancel,
      think: false,
    );
    final (name, ids, why) = parsePick(r.text, pool.length);
    if (ids.isEmpty) throw StateError('AI 没挑出合适的歌，换个说法试试');
    return (name.isEmpty ? want : name, [for (final i in ids) pool[i]], why);
  }

  /// 这首歌的背景（AI 凭自己知道的说，会标明可能不准），存缓存
  Future<String> aiAbout(
    Song s, {
    CancelToken? cancel,
    void Function(String)? onText,
  }) async {
    final c = AiConfig.current;
    if (!c.ready) throw StateError(AiConfig.notReadyWhy);
    final id = sha1
        .convert(utf8.encode('${s.title}|${s.artist}'))
        .toString()
        .substring(0, 16);
    final hit = await AiCache.get('song', id, model: c.label);
    if (hit != null) return hit;
    final buf = StringBuffer();
    final r = await AiClient(c).chatStream(
      '你是音乐电台主持人。用简体中文介绍这首歌：原唱 / 作者、出自哪里（专辑、动画、游戏、影视）、创作背景、好听在哪、'
      '适合什么时候听，最后推荐 3 首风格相近的歌。标题是 B站 视频标题，可能是翻唱或剪辑，先判断原曲是什么。'
      '不确定的地方直说「不确定」，不要编。200～350 字，Markdown。',
      [AiMsg('user', '标题：${s.title}\nUP / 歌手：${s.artist}')],
      const [],
      cancel: cancel,
      think: false,
      onText: (x) {
        buf.write(x);
        onText?.call(buf.toString());
      },
    );
    final t = (r.text.isNotEmpty ? r.text : buf.toString()).trim();
    if (t.isNotEmpty) await AiCache.put('song', id, t, model: c.label);
    return t;
  }
}

/// AI 挑歌回的 JSON → (名字, 编号, 说明)。编号越界、重复的丢掉
(String, List<int>, String) parsePick(String text, int size) {
  final s = text.indexOf('{'), e = text.lastIndexOf('}');
  if (s < 0 || e <= s) return ('', const [], '');
  try {
    final j = jsonDecode(text.substring(s, e + 1));
    if (j is! Map) return ('', const [], '');
    final seen = <int>{};
    final ids = [
      for (final x in (j['pick'] as List?) ?? const [])
        if (x is num &&
            x.toInt() >= 0 &&
            x.toInt() < size &&
            seen.add(x.toInt()))
          x.toInt(),
    ];
    return ('${j['name'] ?? ''}'.trim(), ids, '${j['why'] ?? ''}'.trim());
  } catch (_) {
    return ('', const [], '');
  }
}
