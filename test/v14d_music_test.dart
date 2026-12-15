import 'package:bili_helper/media.dart';
import 'package:bili_helper/music.dart';
import 'package:bili_helper/pages/music_page.dart';
import 'package:flutter/material.dart';
import 'package:bili_helper/store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

DlRecord rec(String id, String title, String up, List<String> paths, int ts) =>
    DlRecord(
      id: id,
      kind: 'mp3',
      title: title,
      upName: up,
      cover: 'https://i0.hdslb.com/$id.jpg',
      label: '',
      paths: paths,
      ts: ts,
    );

void main() {
  final now = DateTime(2026, 12, 15, 20);
  final day = now.millisecondsSinceEpoch;
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Store.I.init();
    await Store.I.addDlRecords([
      rec('1', '晴天', '周同学', ['/m/晴天 [BV1xx411c7mD].mp3'], day - 1000),
      rec('2', '夜曲', '周同学', ['/m/夜曲.mp3', '/m/夜曲.jpg'], day - 2000),
      rec('3', '钢琴曲 专注学习', '琴房', ['/m/学习/钢琴曲.m4a'], day - 3000),
      rec('4', '雨声白噪音', '琴房', ['/m/学习/雨声.mp3'], day - 40 * 86400000),
      rec('5', '被删掉的歌', 'X', ['/m/gone.mp3'], day - 5000),
      rec('6', '一个视频', 'Y', ['/v/a.mp4'], day - 6000),
    ]);
  });

  List<Song> lib() => Music.I.library(exists: (p) => !p.contains('gone'));

  test('曲库：只要音频、文件还在、按下载时间排、认出 BV 号', () {
    final l = lib();
    expect(l.map((s) => s.title), ['晴天', '夜曲', '钢琴曲 专注学习', '雨声白噪音']);
    expect(l.first.bvid, 'BV1xx411c7mD');
    expect(l.first.artist, '周同学');
    expect(l[2].folder, '学习');
    expect(l.first.id, 'f:/m/晴天 [BV1xx411c7mD].mp3');
  });

  test('歌：存取、在线歌的 id、变成播放项', () {
    const s = Song(bvid: 'BV1a', cid: 9, title: 't', artist: 'a');
    expect(s.local, isFalse);
    expect(s.id, 'b:BV1a_9');
    expect(Song.fromJson(s.toJson())!.id, s.id);
    expect(Song.fromJson({'t': 'x'}), isNull);
    final e = s.entry;
    expect(Music.idOf(e), s.id);
    expect(
      Music.idOf(const AudioEntry(id: 'x', title: 'y', path: '/a.mp3')),
      'f:/a.mp3',
    );
    expect(Music.songOf(e).id, s.id);
  });

  test('歌单：新建去重、加歌跳过重复、排序、移动、删除', () async {
    final l = lib();
    final p = await Music.I.createPlaylist('通勤', songs: [l[0], l[0], l[1]]);
    expect(p.songs.length, 2);
    expect(await Music.I.addTo(p.id, [l[1], l[2]]), 1);
    final q = await Music.I.createPlaylist('睡前');
    var all = Music.I.playlists;
    expect(all.map((x) => x.name), ['通勤', '睡前']);
    await Music.I.movePlaylist(1, 0);
    expect(Music.I.playlists.first.id, q.id);
    final back = Music.I.playlists.firstWhere((x) => x.id == p.id);
    expect(back.songs.length, 3);
    back.sort = SongSort.title;
    back.name = '通勤路上';
    await Music.I.savePlaylist(back);
    all = Music.I.playlists;
    final b2 = all.firstWhere((x) => x.id == p.id);
    expect(b2.name, '通勤路上');
    expect(b2.sort, SongSort.title);
    expect(
      b2.sorted(const {}).map((s) => s.title).toList(),
      ['夜曲', '晴天', '钢琴曲 专注学习']..sort(),
    );
    await Music.I.deletePlaylist(p.id);
    await Music.I.deletePlaylist(q.id);
    expect(Music.I.playlists, isEmpty);
  });

  test('听歌记录和喜欢', () async {
    final l = lib();
    await Music.I.played(l[1].id, now: now);
    await Music.I.played(l[1].id, now: now);
    await Music.I.played(l[0].id, now: now);
    expect(Music.I.plays[l[1].id], 2);
    expect(Music.I.lastPlayed[l[0].id], day);
    expect(sortSongs(l, SongSort.plays, Music.I.plays).first.id, l[1].id);
    expect(await Music.I.toggleLike(l[2]), isTrue);
    expect(Music.I.isLiked(l[2].id), isTrue);
    expect(await Music.I.toggleLike(l[2]), isFalse);
    expect(Music.I.liked, isEmpty);
  });

  test('自动合集：最近下载、最常听、学习时听、按 UP、按文件夹', () async {
    final l = lib();
    final m = {for (final x in Music.I.autoMixes(l, now: now)) x.key: x};
    expect(m['all']!.songs.length, 4);
    expect(m['recent']!.songs.length, 3);
    expect(m['most']!.songs.first.title, '夜曲');
    expect(m['calm']!.songs.map((s) => s.title), ['钢琴曲 专注学习', '雨声白噪音']);
    expect(m['up:周同学']!.songs.length, 2);
    expect(m['up:琴房']!.songs.length, 2);
    // 根目录 /m 不算合集，子文件夹「学习」算
    expect(m.containsKey('dir:m'), isFalse);
    expect(m['dir:学习']!.songs.length, 2);
  });

  test('每日推荐：同一天固定，换一天会变，歌太少不推', () {
    final many = [
      for (var i = 0; i < 40; i++) Song(path: '/x/$i.mp3', title: '歌$i'),
    ];
    final a = Music.I.dailyMix(many, DateTime(2026, 12, 15));
    final b = Music.I.dailyMix(many, DateTime(2026, 12, 15));
    final c = Music.I.dailyMix(many, DateTime(2026, 12, 16));
    expect(a.length, 20);
    expect(a.map((s) => s.id), b.map((s) => s.id));
    expect(a.map((s) => s.id).toList() == c.map((s) => s.id).toList(), isFalse);
    expect(a.map((s) => s.id).toSet().length, 20);
    expect(
      Music.I.dailyMix(many.take(3).toList(), DateTime(2026, 12, 15)),
      isEmpty,
    );
  });

  test('AI 挑歌的回答：去掉越界和重复的编号', () {
    final (n, ids, why) = parsePick(
      '好的：\n```json\n{"name":"雨天","why":"慢一点","pick":[2,0,2,9,-1,"x",1]}\n```',
      3,
    );
    expect(n, '雨天');
    expect(ids, [2, 0, 1]);
    expect(why, '慢一点');
    expect(parsePick('没有 JSON', 3).$2, isEmpty);
    expect(parsePick('{坏的}', 3).$2, isEmpty);
  });

  test('播放方式轮换、像不像纯音乐', () {
    expect(PlayMode.order.next, PlayMode.loopAll);
    expect(PlayMode.shuffle.next, PlayMode.order);
    expect(Music.isCalm(const Song(title: 'Lofi 学习 BGM')), isTrue);
    expect(Music.isCalm(const Song(title: '晴天')), isFalse);
  });

  testWidgets('听歌区首页和歌单页能打开', (t) async {
    await t.pumpWidget(const MaterialApp(home: MusicHomePage()));
    await t.pump();
    expect(find.text('听歌区'), findsOneWidget);
    expect(find.textContaining('曲库还是空的'), findsOneWidget);
    final p = await Music.I.createPlaylist(
      '在线的',
      songs: const [Song(bvid: 'BV1a', cid: 1, title: '在线歌', artist: 'UP')],
    );
    await t.pumpWidget(MaterialApp(home: PlaylistPage(id: p.id)));
    await t.pump();
    expect(find.text('在线的'), findsOneWidget);
    expect(find.text('在线歌'), findsOneWidget);
    expect(find.textContaining('在线'), findsWidgets);
    await Music.I.deletePlaylist(p.id);
  });
}
