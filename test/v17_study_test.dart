// v1.7：跟着网课学（边看边测、错题第二天复习）、复习音频（手机自带朗读、混进歌单）、学习计划。不联网。
import 'dart:io';

import 'package:bili_helper/ai.dart';
import 'package:bili_helper/ai_cache.dart';
import 'package:bili_helper/ai_learn.dart';
import 'package:bili_helper/ai_study.dart';
import 'package:bili_helper/api.dart';
import 'package:bili_helper/batch.dart';
import 'package:bili_helper/learn_along.dart';
import 'package:bili_helper/lesson.dart';
import 'package:bili_helper/music.dart';
import 'package:bili_helper/pages/ai_learn_pages.dart' show ReviewAudioPage;
import 'package:bili_helper/pages/learn_along_page.dart';
import 'package:bili_helper/pages/study_page.dart' show WrongBookPage, dueText;
import 'package:bili_helper/pages/study_plan_page.dart';
import 'package:bili_helper/store.dart';
import 'package:bili_helper/study_focus.dart';
import 'package:bili_helper/study_plan.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

List<SubLine> _subs(int seconds, {String text = '这里讲的是动量守恒定律的条件和应用'}) => [
  for (var t = 0; t < seconds; t += 5)
    (from: t.toDouble(), to: t + 5.0, text: text),
];

QuizQ _q(String q, {int answer = 1}) =>
    QuizQ(q, const ['甲', '乙', '丙', '丁'], answer, '因为', 30);

VideoItem _v(String bvid, String title, {String dur = '10:00'}) => VideoItem(
  aid: 1,
  bvid: bvid,
  title: title,
  upMid: 0,
  upName: '老师',
  pubTs: 0,
  duration: dur,
);

void main() {
  late Directory tmp;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Store.I.init();
    tmp = await Directory.systemTemp.createTemp('v17');
    AiCache.dirOverride = tmp;
  });
  tearDown(() async {
    AiCache.dirOverride = null;
    try {
      await tmp.delete(recursive: true);
    } catch (_) {}
  });

  group('猜科目', () {
    test('标题里写了科目名', () {
      expect(guessSubject('【高中物理】动量守恒 一轮复习'), '物理');
      expect(guessSubject('高考数学 导数压轴题'), '数学');
      expect(guessSubject('英语作文万能模板'), '英语', reason: '英语作文不算语文');
    });
    test('没写科目名，按关键词', () {
      expect(guessSubject('电磁感应 楞次定律 一节课讲透'), '物理');
      expect(guessSubject('圆锥曲线 椭圆 离心率'), '数学');
      expect(guessSubject('文言文实词 120 个'), '语文');
      expect(guessSubject('今天吃什么'), '');
    });
    test('满分：语数英 150，其他 100', () {
      expect(fullMark('数学'), 150);
      expect(fullMark('物理'), 100);
    });
  });

  group('边看边测：停在哪里', () {
    test('没章节：每 5 分钟一段，最后一段太短并到前面', () {
      final l = _subs(940); // 15 分 40 秒：最后 40 秒并到前一段
      final c = checkpoints(l, every: 300);
      expect(c.map((x) => x.to.round()), [300, 600, 940]);
      expect(c.first.from, 0);
      expect(c.last.from, 600);
    });
    test('有章节按章节切，太近的章节并掉', () {
      final l = _subs(20 * 60);
      final c = checkpoints(
        l,
        every: 300,
        chapterStarts: [0, 200, 260, 700, 1100],
      );
      // 260 离上一刀只有 60 秒（不到半段），并掉
      expect(c.map((x) => x.to.round()).toList(), [200, 700, 1100, 1200]);
    });
    test('字幕太少的段并到下一段；整个视频字很少就不出题', () {
      final l = [
        ...[(from: 0.0, to: 5.0, text: '嗯')],
        ..._subs(900).where((x) => x.from >= 300),
      ];
      final c = checkpoints(l, every: 300);
      expect(c.first.from, 0);
      expect(c.first.to, 600, reason: '第一段只有一个字，并到第二段');
      expect(checkpoints([(from: 0.0, to: 400.0, text: '短')]), isEmpty);
      expect(checkpoints(const []), isEmpty);
    });
    test('正常播过才停，拖进度条跳过去不算；做过的不再停', () {
      const cps = [
        Checkpoint(0, 300),
        Checkpoint(300, 600),
        Checkpoint(600, 900),
      ];
      expect(crossed(cps, 299.5, 300.2), 0);
      expect(crossed(cps, 200, 400), isNull, reason: '一下跳了 200 秒');
      expect(crossed(cps, 299.5, 300.2, done: {'0'}), isNull);
      expect(crossed(cps, 897.5, 898.2), 2, reason: '最后一段提前 2 秒');
      expect(crossed(cps, 300.2, 299.5), isNull, reason: '往回拖');
    });
    test('快到停点先出题', () {
      const cps = [Checkpoint(0, 300), Checkpoint(300, 600)];
      expect(upcoming(cps, 250), 0);
      expect(upcoming(cps, 100), isNull);
      expect(upcoming(cps, 250, started: {'0'}), isNull);
      expect(upcoming(cps, 560), 1);
    });
    test('提示词带科目，材料只带这一段', () {
      expect(LiveQuiz.sys('物理'), contains('湖北新高考「物理」'));
      expect(LiveQuiz.sys(''), isNot(contains('「」')));
      final l = [
        (from: 10.0, to: 12.0, text: '第一段'),
        (from: 310.0, to: 312.0, text: '第二段'),
      ];
      final m = LiveQuiz.material('动量', l, const Checkpoint(300, 600));
      expect(m, contains('[05:10] 第二段'));
      expect(m, isNot(contains('第一段')));
    });
    test('出过的题从缓存拿，不再问 AI', () async {
      final l = _subs(400);
      const c = Checkpoint(0, 300);
      await AiCache.put(
        'livequiz',
        'BV1_11_0',
        '[{"q":"动量守恒的条件","options":["a","b","c","d"],"answer":2,"explain":"x","at":"01:00"}]',
      );
      final qs = await LiveQuiz.make(
        bvid: 'BV1',
        cid: 11,
        title: '动量',
        lines: l,
        c: c,
      );
      expect(qs.single.answer, 2);
    });
    test('开关：默认专注模式才出', () async {
      expect(LiveQuiz.mode, 'focus');
      expect(LiveQuiz.on, StudyFocus.I.on);
      await LiveQuiz.setMode('always');
      expect(LiveQuiz.on, isTrue);
      await LiveQuiz.setMode('off');
      expect(LiveQuiz.on, isFalse);
      await LiveQuiz.setEveryMin(100);
      expect(LiveQuiz.everyMin, 30);
    });
    test('今天做了几题', () async {
      final d = DateTime(2026, 12, 21, 9);
      await LiveQuiz.count(true, now: d);
      await LiveQuiz.count(false, now: d);
      expect(LiveQuiz.today(now: d), (1, 2));
      expect(LiveQuiz.today(now: DateTime(2026, 12, 22)), (0, 0));
    });
  });

  group('错题第二天复习', () {
    test('做错 → 明天该复习；明天做对 → 隔两天；不同日子对够 3 次 → 学会', () async {
      final d0 = DateTime(2026, 12, 21, 20);
      final q = _q('动量守恒的条件是什么');
      await WrongBook.answered('BV1', 11, '动量', q, false, now: d0);
      expect(WrongBook.due(now: d0), isEmpty, reason: '今天刚错，明天再来');
      final d1 = DateTime(2026, 12, 22, 7);
      expect(WrongBook.due(now: d1).single.q.q, q.q);
      await WrongBook.answered('BV1', 11, '动量', q, true, now: d1);
      expect(WrongBook.due(now: d1), isEmpty);
      expect(WrongBook.due(now: DateTime(2026, 12, 23)), isEmpty);
      expect(WrongBook.due(now: DateTime(2026, 12, 24)), hasLength(1));
      await WrongBook.answered(
        'BV1',
        11,
        '动量',
        q,
        true,
        now: DateTime(2026, 12, 24),
      );
      final w = WrongBook.all().single;
      expect(w.right, 2);
      expect(
        w.dueDay.isAfter(DateTime(2026, 12, 26)),
        isTrue,
        reason: '第二次对了要隔得比第一次久',
      );
      await WrongBook.answered('BV1', 11, '动量', q, true, now: w.dueDay);
      expect(WrongBook.all(), isEmpty, reason: '第三次对了算学会');
      expect(WrongBook.archived(), hasLength(1));
    });
    test('又错了回到第二天', () async {
      final d0 = DateTime(2026, 12, 21);
      final q = _q('a');
      await WrongBook.answered('BV1', 1, 't', q, false, now: d0);
      await WrongBook.answered(
        'BV1',
        1,
        't',
        q,
        true,
        now: DateTime(2026, 12, 22),
      );
      await WrongBook.answered(
        'BV1',
        1,
        't',
        q,
        false,
        now: DateTime(2026, 12, 23),
      );
      final w = WrongBook.all().single;
      expect(w.right, 0);
      expect(w.dueDay, DateTime(2026, 12, 24));
    });
    test('老数据没有 due：按进本子的第二天', () {
      final w = WrongQ.fromJson({
        'bvid': 'BV1',
        'q': _q('a').toJson(),
        'ts': DateTime(2026, 12, 1, 15).millisecondsSinceEpoch,
      })!;
      expect(w.due, 0);
      expect(w.dueDay, DateTime(2026, 12, 2));
      expect(w.isDue(DateTime(2026, 12, 21)), isTrue);
      expect(WrongQ.fromJson(w.toJson())!.due, 0);
    });
    test('复习日写法', () {
      final n = DateTime(2026, 12, 21, 9);
      expect(dueText(DateTime(2026, 12, 20), now: n), '今天');
      expect(dueText(DateTime(2026, 12, 22), now: n), '明天');
      expect(dueText(DateTime(2026, 12, 23), now: n), '后天');
      expect(dueText(DateTime(2027, 1, 2), now: n), '1月2日');
    });
  });

  group('复习音频', () {
    Song song(String t, {bool review = false}) => Song(
      path: '/m/$t.mp3',
      title: t,
      artist: review ? Music.reviewArtist : 'UP',
    );
    test('穿插：每 3 首一段，旧的复习重新排，多的放最后', () {
      final songs = [
        for (var i = 1; i <= 7; i++) song('歌$i'),
        song('旧复习', review: true),
      ];
      final out = Music.interleave(songs, [song('新复习', review: true)]);
      expect(out.map((s) => s.title), [
        '歌1',
        '歌2',
        '歌3',
        '新复习',
        '歌4',
        '歌5',
        '歌6',
        '旧复习',
        '歌7',
      ]);
      final few = Music.interleave(
        [song('歌1')],
        [song('r1', review: true), song('r2', review: true)],
      );
      expect(few.map((s) => s.title), ['歌1', 'r1', 'r2']);
    });
    test('加进歌单：穿插时改成自己排的顺序，同一个文件不重复', () async {
      final p = await Music.I.createPlaylist(
        '学习',
        songs: [for (var i = 1; i <= 4; i++) song('歌$i')],
      );
      p.sort = SongSort.added;
      await Music.I.savePlaylist(p);
      final r = Song(path: '/m/复习.mp3', title: '复习');
      await Music.I.addReview(p.id, r, mix: true);
      await Music.I.addReview(p.id, r, mix: true);
      final got = Music.I.playlists.single;
      expect(got.sort, SongSort.custom);
      expect(got.songs.map((s) => s.title), ['歌1', '歌2', '歌3', '复习', '歌4']);
      expect(got.songs[3].artist, Music.reviewArtist);
      await Music.I.addReview(p.id, Song(path: '/m/b.mp3', title: 'b'));
      expect(Music.I.playlists.single.songs.last.title, 'b');
    });
    test('文件名、ffmpeg 参数', () {
      final now = DateTime(2026, 12, 21, 21, 5);
      final r = LessonRec(bvid: 'BV1', cid: 1, title: '动量/守恒', at: 0);
      expect(
        ReviewAudio.fileName([r], now),
        '2026-12-21 复习 ${Batch.safeName('动量/守恒')}.mp3',
      );
      expect(ReviewAudio.fileName([r, r], now), '2026-12-21 复习 2105.mp3');
      expect(
        ReviewAudio.joinArgs('l', 'o', copy: true),
        containsAllInOrder(['-c', 'copy', 'o']),
      );
      expect(
        ReviewAudio.joinArgs('l', 'o', copy: false),
        containsAllInOrder(['-c:a', 'libmp3lame', 'o']),
      );
    });
    test('讲稿带上这几节课做错过的题', () {
      final r = LessonRec(bvid: 'BV1', cid: 1, title: '动量', at: 0);
      final w = [
        WrongQ('BV1', 1, '动量', _q('碰撞前后什么守恒', answer: 2), 0),
        WrongQ('BV9', 1, '别的', _q('不相关'), 0),
      ];
      final t = ReviewAudio.wrongOf([r], w);
      expect(t, contains('碰撞前后什么守恒'));
      expect(t, contains('正确答案：丙'));
      expect(t, isNot(contains('不相关')));
      expect(ReviewAudio.wrongOf([r], const []), '');
    });
    test('读哪个：自动 = 没设 AI 语音模型就用手机自带', () async {
      expect(ReviewAudio.engine, 'auto');
      expect(ReviewAudio.useSystem, isTrue);
      await ReviewAudio.setEngine('ai');
      expect(ReviewAudio.useSystem, isFalse);
      await ReviewAudio.setEngine('system');
      expect(ReviewAudio.useSystem, isTrue);
      expect(ReviewAudio.sysRate, 1.0);
    });
    test('课后小结按模型和版本找（v1.5 找不到的老毛病）', () async {
      final r = LessonRec(bvid: 'BV1', cid: 11, title: '动量', at: 0);
      expect(await ReviewAudio.lessonNote(r), isNull);
      await AiCache.put(
        'lesson',
        'BV1_11',
        '## 知识点\n动量守恒',
        model: AiConfig.current.label,
        ver: Study.ver,
      );
      expect(await ReviewAudio.lessonNote(r), contains('动量守恒'));
      expect(await ReviewAudio.material([r]), contains('## 动量'));
    });
  });

  group('学习计划', () {
    final exam = ExamScore('12月月考', 0, {
      '语文': 106,
      '数学': 84,
      '英语': 65,
      '物理': 18,
    });
    test('丢分多的科目时间多；勾弱项再加；没考的不排', () {
      final w = StudyPlan.weights(exam, const {});
      expect(w.keys.toSet(), {'语文', '数学', '英语', '物理'});
      final a = StudyPlan.allocate(w, 120);
      expect(a.keys.first, '物理');
      expect(a['物理']! > a['数学']!, isTrue);
      expect(a['英语']! > a['语文']!, isTrue);
      expect(a.values.every((m) => m >= 10 && m % 5 == 0), isTrue);
      final w2 = StudyPlan.weights(exam, {'语文', '化学'});
      expect(w2['语文']! > w['语文']!, isTrue);
      expect(w2.containsKey('化学'), isTrue, reason: '没考但勾了弱项');
      expect(StudyPlan.allocate(const {}, 120), isEmpty);
    });
    test('挑视频：按先后、跳过学过的、放不下挑短的、每科至少一个', () {
      PlanVid v(String b, String s, int min) =>
          PlanVid(bvid: b, title: b, subject: s, sec: (min * 60 / 1.2).round());
      final pool = [
        v('p1', '物理', 20),
        v('p2', '物理', 30),
        v('p3', '物理', 10),
        v('m1', '数学', 50),
        v('e1', '英语', 10),
      ];
      final (items, gaps) = StudyPlan.pick(
        {'物理': 40, '数学': 20, '语文': 15},
        pool,
        learned: {'p2'},
      );
      expect(items.map((x) => x.bvid), ['p1', 'p3', 'm1']);
      expect(gaps, ['语文']);
      final (again, _) = StudyPlan.pick(
        {'物理': 20},
        pool,
        keep: [v('old', '物理', 20)],
      );
      expect(again.map((x) => x.bvid), ['old'], reason: '上周没看完的先排，时间用完了');
    });
    test('周一算一周的开始', () {
      expect(weekStart(DateTime(2026, 12, 21, 23)), DateTime(2026, 12, 21));
      expect(weekStart(DateTime(2026, 12, 27, 10)), DateTime(2026, 12, 21));
      expect(weekStart(DateTime(2026, 12, 28)), DateTime(2026, 12, 28));
      expect(weekRange('2026-12-28'), '12月28日–1月3日');
    });
    test('排一周：从整理出的网课里挑；看完自动算；换周带上没看完的', () async {
      await StudyPlan.addExam(exam);
      await StudyFocus.I.addCourseVids({
        '物理': [_v('BVp1', '动量守恒'), _v('BVp2', '电磁感应', dur: '25:00')],
        '数学': [_v('BVm1', '导数单调性')],
        '其他': [_v('BVx', '英语完形填空技巧')],
      });
      final mon = DateTime(2026, 12, 21, 10);
      final p = await StudyPlan.make(now: mon, fetch: false);
      expect(p.week, '2026-12-21');
      expect(p.items.map((x) => x.bvid), containsAll(['BVp1', 'BVm1', 'BVx']));
      expect(p.items.firstWhere((x) => x.bvid == 'BVx').subject, '英语');
      expect(p.gaps, contains('语文'));
      expect(StudyPlan.current(now: mon)!.items, hasLength(p.items.length));
      expect(StudyPlan.progress(p).$1, 0);
      await Lessons.log(_v('BVp1', '动量守恒'), 1, now: DateTime(2026, 12, 22));
      final (d, t) = StudyPlan.progress(StudyPlan.saved!);
      expect(d, 1);
      expect(t, p.items.length);
      expect(StudyPlan.bySubject(StudyPlan.saved!)['物理']!.$1, 1);
      // 下一周：看完的不再排，没看完的接着排
      final next = DateTime(2026, 12, 28, 9);
      expect(StudyPlan.current(now: next), isNull);
      await StudyPlan.rollOver(now: next);
      final p2 = StudyPlan.current(now: next)!;
      expect(p2.items.map((x) => x.bvid), isNot(contains('BVp1')));
      expect(p2.items.map((x) => x.bvid), contains('BVm1'));
    });
    test('手动勾掉；json 来回', () async {
      await StudyPlan.save(
        WeekPlan(
          dayKey(weekStart(DateTime.now())),
          [const PlanVid(bvid: 'BV1', title: 'a', subject: '物理', sec: 600)],
          minutes: {'物理': 40},
        ),
      );
      await StudyPlan.tick('BV1', true);
      final p = StudyPlan.current()!;
      expect(StudyPlan.isDone(p, p.items.single), isTrue);
      final back = WeekPlan.fromJson(p.toJson())!;
      expect(back.minutes['物理'], 40);
      expect(back.items.single.costMin, 12);
      expect(
        ExamScore.fromJson(exam.toJson())!.ratio('物理'),
        closeTo(0.18, 1e-9),
      );
    });
  });

  group('界面', () {
    testWidgets('学习计划页：没成绩时能打开、录成绩', (t) async {
      await t.pumpWidget(const MaterialApp(home: StudyPlanPage()));
      await t.pump();
      expect(find.text('这周还没排'), findsOneWidget);
      expect(find.text('录入'), findsOneWidget);
      await t.tap(find.text('录入'));
      await t.pumpAndSettle();
      expect(find.text('录入月考成绩'), findsOneWidget);
      await t.enterText(find.widgetWithText(TextField, '物理'), '18');
      await t.tap(find.text('排计划'));
      await t.pumpAndSettle();
      expect(StudyPlan.latest!.scores['物理'], 18);
    });
    testWidgets('复习音频页：从一节课点进来只勾这一节，能选朗读和歌单', (t) async {
      await Lessons.log(_v('BV1', '动量守恒'), 11);
      await Lessons.log(_v('BV2', '电磁感应'), 22);
      await t.pumpWidget(
        MaterialApp(home: ReviewAudioPage(only: Lessons.find('BV1', 11))),
      );
      await t.pump();
      expect(find.text('手机自带朗读'), findsOneWidget);
      expect(find.text('穿插在歌中间'), findsOneWidget);
      expect(find.text('做复习音频（1 节课）'), findsOneWidget);
      await t.tap(find.text('AI 语音'));
      await t.pump();
      expect(ReviewAudio.engine, 'ai');
    });
    testWidgets('首页小卡片', (t) async {
      await t.pumpWidget(
        const MaterialApp(home: Scaffold(body: StudyPlanTile())),
      );
      expect(find.text('学习计划'), findsOneWidget);
    });
    testWidgets('错题本：今天该复习 / 全部', (t) async {
      await WrongBook.answered(
        'BV1',
        1,
        '动量',
        _q('昨天错的'),
        false,
        now: DateTime.now().subtract(const Duration(days: 1)),
      );
      await WrongBook.answered('BV2', 1, '电磁', _q('今天错的'), false);
      await t.pumpWidget(const MaterialApp(home: WrongBookPage(today: true)));
      expect(find.text('今天复习（1）'), findsOneWidget);
      expect(find.textContaining('昨天错的'), findsOneWidget);
      expect(find.textContaining('今天错的'), findsNothing);
      await t.tap(find.text('全部'));
      await t.pump();
      expect(find.text('错题本（2）'), findsOneWidget);
    });
    testWidgets('停下来做题：选错进错题本', (t) async {
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StopQuiz(
              qs: Future.value([_q('动量守恒的条件', answer: 1)]),
              bvid: 'BV1',
              cid: 1,
              title: '动量',
              range: '00:00～05:00',
            ),
          ),
        ),
      );
      await t.pump();
      expect(find.textContaining('刚看完 00:00～05:00'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('opt_1_0')));
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      expect(find.textContaining('错了'), findsOneWidget);
      expect(WrongBook.all().single.q.q, '动量守恒的条件');
      expect(LiveQuiz.today().$2, 1);
      expect(find.text('接着看'), findsOneWidget);
    });
  });
}
