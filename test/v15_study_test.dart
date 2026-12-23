// v1.5：专注模式、网课笔记、每日单词卡、高考打卡、睡前提醒。不联网。
import 'package:bili_helper/api.dart';
import 'package:bili_helper/bedtime.dart';
import 'package:bili_helper/gaokao.dart';
import 'package:bili_helper/lesson.dart';
import 'package:bili_helper/music.dart';
import 'package:bili_helper/sleep_timer.dart';
import 'package:bili_helper/store.dart';
import 'package:bili_helper/study_focus.dart';
import 'package:bili_helper/words.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

VideoItem _v(String bvid, {String title = '高中物理 动量守恒'}) => VideoItem(
  aid: 1,
  bvid: bvid,
  title: title,
  upMid: 2,
  upName: '物理老师',
  pubTs: 0,
);

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Store.I.init();
    WordBook.I.clock = DateTime.now;
  });

  group('专注模式', () {
    test('开始、结束，分钟数记进当天', () async {
      var now = DateTime(2026, 12, 20, 8, 0);
      final f = StudyFocus(clock: () => now);
      expect(f.on, isFalse);
      await f.start(minutes: 45);
      expect(f.on, isTrue);
      expect(f.plannedMin, 45);
      now = now.add(const Duration(minutes: 20));
      expect(f.elapsed.inMinutes, 20);
      expect(f.left!.inMinutes, 25);
      expect(f.needsWait, isTrue); // 没到点，要等
      expect(f.todayMin, 20);
      final m = await f.stop();
      expect(m, 20);
      expect(f.on, isFalse);
      expect(f.days['2026-12-20'], 20);
      expect(f.week().last, 20);
    });

    test('不限时：没有剩余时间；锁设成 0 就不用等', () async {
      final now = DateTime(2026, 12, 20, 8);
      final f = StudyFocus(clock: () => now);
      await f.start();
      expect(f.left, isNull);
      expect(f.needsWait, isTrue);
      await f.setLockSec(0);
      expect(f.needsWait, isFalse);
      await f.stop();
    });

    test('定时到点了再打开 App：自动结束并记分钟', () async {
      var now = DateTime(2026, 12, 20, 8);
      final f = StudyFocus(clock: () => now);
      await f.start(minutes: 25);
      now = now.add(const Duration(minutes: 40));
      await f.resume();
      expect(f.on, isFalse);
      expect(f.days['2026-12-20'], 40);
    });

    test('藏什么：只有专注开着才藏', () async {
      final f = StudyFocus(clock: DateTime.now);
      expect(f.feedHidden, isFalse);
      expect(f.commentsHidden, isFalse);
      await f.start();
      expect(f.feedHidden, isTrue);
      expect(f.commentsHidden, isTrue);
      expect(f.upsHidden, isTrue);
      await f.setHide('focusHideComments', false);
      expect(f.commentsHidden, isFalse);
      await f.stop();
    });

    test('网课收藏夹存取，坏数据跳过', () async {
      final f = StudyFocus(clock: DateTime.now);
      await f.setFolders(const [
        CourseFolder(11, '物理网课'),
        CourseFolder(22, '英语合集', isSeason: true),
      ]);
      expect(f.folders.map((c) => c.title), ['物理网课', '英语合集']);
      expect(f.folders.last.isSeason, isTrue);
      await Store.I.setStr(
        'focusFolders',
        '[{"id":0},{"id":5,"title":"x"},"bad"]',
      );
      expect(f.folders.map((c) => c.id), [5]);
    });

    test('时间文字', () {
      expect(StudyFocus.minText(25), '25 分钟');
      expect(StudyFocus.minText(60), '1 小时');
      expect(StudyFocus.minText(65), '1 小时 5 分');
      expect(StudyFocus.clock(const Duration(minutes: 25)), '25:00');
      expect(
        StudyFocus.clock(const Duration(minutes: 65, seconds: 3)),
        '1:05:03',
      );
    });
  });

  group('高考打卡', () {
    test('默认高考 2027-06-07，倒计时按日历天', () {
      final e = Gaokao.next(now: DateTime(2026, 12, 20, 23))!;
      expect(e.name, '高考');
      expect(Gaokao.daysLeft(e, now: DateTime(2026, 12, 20, 23)), 169);
      expect(Gaokao.daysLeft(e, now: DateTime(2027, 6, 7, 8)), 0);
    });

    test('好几个考试：显示最近还没到的', () async {
      await Gaokao.setExams([
        Gaokao.defaultExam,
        Exam('期末', DateTime(2027, 1, 20, 8)),
      ]);
      expect(Gaokao.next(now: DateTime(2026, 12, 20))!.name, '期末');
      expect(Gaokao.next(now: DateTime(2027, 2, 1))!.name, '高考');
    });

    test('默认小块照复习计划：物理 40、英语 30、数学 20、语文 10、单词卡', () {
      final b = Gaokao.blocks;
      expect(b.map((x) => x.label).toList(), [
        '物理 40 分钟',
        '英语 30 分钟',
        '数学 20 分钟',
        '语文 10 分钟',
        '背今天的单词卡',
      ]);
      expect(b.last.link, 'words');
    });

    test('打卡、比例、连续天数（今天没打完不算断）', () async {
      final d1 = DateTime(2026, 12, 18, 21);
      final d2 = DateTime(2026, 12, 19, 21);
      final d3 = DateTime(2026, 12, 20, 9);
      for (final b in Gaokao.blocks) {
        await Gaokao.tick(b.id, true, now: d1);
        await Gaokao.tick(b.id, true, now: d2);
      }
      await Gaokao.tick('phy', true, now: d3);
      expect(Gaokao.ratioOn(d3), closeTo(0.2, 1e-9));
      expect(Gaokao.streak(now: d3), 2);
      for (final b in Gaokao.blocks) {
        await Gaokao.tick(b.id, true, now: d3);
      }
      expect(Gaokao.streak(now: d3), 3);
      await Gaokao.tick('phy', false, now: d2);
      expect(Gaokao.streak(now: d3), 1);
    });

    test('单词卡背完自动勾上链接的那块', () async {
      final t = DateTime(2026, 12, 20, 22);
      await Gaokao.wordsDone(now: t);
      expect(Gaokao.doneOn(t), {'words'});
    });
  });

  group('每日单词卡', () {
    test('自带词表：400 多个、不重复、每个都有意思', () {
      final l = WordBook.I.builtin;
      expect(l.length, greaterThan(400));
      expect(l.map((c) => c.key).toSet().length, l.length);
      expect(l.every((c) => c.m.isNotEmpty), isTrue);
    });

    test('今天的新词一天里固定；答错进错词本，有 2 天连着对才拿走', () async {
      var now = DateTime(2026, 12, 20, 7);
      final wb = WordBook.I..clock = () => now;
      final t = wb.todayNew();
      expect(t.length, 20);
      expect(wb.todayNew().map((c) => c.w), t.map((c) => c.w));
      await wb.grade(t[0].w, false);
      expect(wb.wrongList().map((x) => x.$1.w), [t[0].w]);
      await wb.grade(t[0].w, true);
      await wb.grade(t[0].w, true);
      expect(wb.wrongList().length, 1, reason: '当天刚错过，再对不算');
      // 第二天：新词换一批，昨天答错的到期复习
      now = DateTime(2026, 12, 21, 7);
      final t2 = wb.todayNew();
      expect(t2.first.w, isNot(t[0].w));
      expect(wb.dueReview().map((c) => c.w), contains(t[0].w));
      await wb.grade(t[0].w, true);
      expect(wb.wrongList().length, 1);
      await wb.grade(t[1].w, true); // 第一次就认识 → 隔 3 天
      now = DateTime(2026, 12, 23, 7);
      await wb.grade(t[0].w, true);
      expect(wb.wrongList(), isEmpty);
      expect(wb.dueReview().map((c) => c.w), isNot(contains(t[1].w)));
      now = DateTime(2026, 12, 24, 7);
      expect(wb.dueReview().map((c) => c.w), contains(t[1].w));
    });

    test('今天的都答过一遍：算背完，高考打卡自动勾上', () async {
      final now = DateTime(2026, 12, 20, 7);
      final wb = WordBook.I..clock = () => now;
      await wb.setDaily(5);
      final t = wb.todayNew();
      expect(t.length, 5);
      for (final c in t.take(4)) {
        await wb.grade(c.w, true);
      }
      expect(wb.todayDone, isFalse);
      await wb.grade(t.last.w, false);
      expect(wb.todayDone, isTrue);
      expect(Gaokao.doneOn(now), contains('words'));
    });

    test('四选一：4 个选项里有正确的意思', () {
      final c = WordBook.I.builtin.first;
      final o = WordBook.I.options(c);
      expect(o.length, 4);
      expect(o, contains(c.m));
      expect(o.toSet().length, 4);
    });

    test('AI 回的 JSON：包了代码块、有坏条目也能读', () {
      const t =
          '好的：\n```json\n[{"w":"resilient","m":"adj. 有韧性的"},{"w":"","m":"x"},'
          '{"w":"<b>x</b>","m":"坏"},{"w":"Resilient","m":"重复"},{"word":"cope","meaning":"v. 应对","example":"How to cope."}]\n```';
      final l = parseWordJson(t, src: 'BV1');
      expect(l.map((c) => c.w), ['resilient', 'cope']);
      expect(l.last.ex, 'How to cope.');
      expect(l.first.src, 'BV1');
      expect(parseWordJson('不是 JSON'), isEmpty);
    });

    test('粘贴导入：单词|意思 或 Tab 分隔', () async {
      final l = parseWordLines(
        'abandon|v. 放弃\nboost\tv. 促进\n# 注释\n乱写的一行\nabandon|重复',
      );
      expect(l.map((c) => c.w), ['abandon', 'boost']);
      final n = await WordBook.I.add(l);
      expect(n, 2);
      expect(await WordBook.I.add(l), 0);
      // 自己加的排在自带词表前面
      expect(WordBook.I.all.first.w, 'abandon');
    });
  });

  group('网课笔记', () {
    test('看完九成、超过 3 分钟、专注开着才问；出过的不再问', () {
      expect(
        Lessons.shouldAsk(watched: 590, total: 600, focusOn: true),
        isTrue,
      );
      expect(
        Lessons.shouldAsk(watched: 300, total: 600, focusOn: true),
        isFalse,
      );
      expect(
        Lessons.shouldAsk(watched: 100, total: 100, focusOn: true),
        isFalse,
      );
      expect(
        Lessons.shouldAsk(watched: 590, total: 600, focusOn: false),
        isFalse,
      );
      expect(
        Lessons.shouldAsk(
          watched: 590,
          total: 600,
          focusOn: false,
          always: true,
        ),
        isTrue,
      );
      expect(
        Lessons.shouldAsk(
          watched: 590,
          total: 600,
          focusOn: true,
          logged: true,
        ),
        isFalse,
      );
    });

    test('记一节课、再学挪到最前、成绩保留、按天分组', () async {
      await Lessons.log(_v('BV1'), 11, now: DateTime(2026, 12, 19, 20));
      await Lessons.log(
        _v('BV2', title: '英语完形'),
        22,
        now: DateTime(2026, 12, 20, 8),
      );
      await Lessons.score('BV1', 11, 5, 6);
      await Lessons.log(_v('BV1'), 11, now: DateTime(2026, 12, 20, 9));
      final l = Lessons.all();
      expect(l.map((r) => r.bvid), ['BV1', 'BV2']);
      expect(l.first.right, 5);
      expect(l.first.total, 6);
      expect(Lessons.find('BV2', 22)!.title, '英语完形');
      final days = Lessons.byDay(l);
      expect(days.length, 1);
      expect(days.first.$1, '12月20日');
      await Lessons.remove('BV2', 22);
      expect(Lessons.all().length, 1);
    });
  });

  group('睡前', () {
    test('23:00 到第二天 5 点算该睡了', () {
      expect(Bedtime.late(DateTime(2026, 12, 20, 22, 59)), isFalse);
      expect(Bedtime.late(DateTime(2026, 12, 20, 23, 0)), isTrue);
      expect(Bedtime.late(DateTime(2026, 12, 21, 1, 30)), isTrue);
      expect(Bedtime.late(DateTime(2026, 12, 21, 5, 0)), isFalse);
      expect(Bedtime.late(DateTime(2026, 12, 21, 0, 40), at: 30), isTrue);
      expect(Bedtime.late(DateTime(2026, 12, 21, 0, 10), at: 30), isFalse);
    });

    test('一晚只提醒一次：前台弹框、后台发通知；凌晨算前一晚', () async {
      expect(
        await Bedtime.check(DateTime(2026, 12, 20, 22), foreground: true),
        BedAction.none,
      );
      expect(
        await Bedtime.check(DateTime(2026, 12, 20, 23, 1), foreground: false),
        BedAction.notify,
      );
      expect(
        await Bedtime.check(DateTime(2026, 12, 21, 0, 30), foreground: true),
        BedAction.none,
      );
      expect(
        await Bedtime.check(DateTime(2026, 12, 21, 23, 0), foreground: true),
        BedAction.dialog,
      );
      await Bedtime.setOn(false);
      expect(
        await Bedtime.check(DateTime(2026, 12, 22, 23, 0), foreground: true),
        BedAction.none,
      );
    });

    test('定时最后慢慢变小声', () {
      final t = SleepTimer(tick: const Duration(hours: 1));
      t.startTimer(
        const Duration(minutes: 30),
        fade: const Duration(seconds: 60),
      );
      expect(t.volumeAt(const Duration(minutes: 5)), 1);
      expect(t.volumeAt(const Duration(seconds: 30)), closeTo(0.5, 0.01));
      expect(t.volumeAt(Duration.zero), 0.05);
      t.cancel();
      expect(t.volumeAt(Duration.zero), 1);
    });

    test('睡前歌单：认得助眠 / 纯音乐的名字，可以指定歌单', () async {
      const a = Song(path: '/m/雨声助眠.mp3', title: '雨声助眠 1 小时');
      const b = Song(path: '/m/燃.mp3', title: '燃到爆的战歌');
      const c = Song(path: '/m/piano.mp3', title: 'Sleep Piano');
      expect(Music.isSleepy(a), isTrue);
      expect(Music.isSleepy(b), isFalse);
      expect(Music.I.sleepMix(const [a, b, c]).map((s) => s.title), [
        '雨声助眠 1 小时',
        'Sleep Piano',
      ]);
    });
  });
}
