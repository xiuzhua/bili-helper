// v1.3 最后六项：关键词订阅、按 UP 规则、批量重命名、明天预告、按 UP 分组
import 'package:bili_helper/api.dart';
import 'package:bili_helper/dl_tools.dart';
import 'package:bili_helper/ff.dart';
import 'package:bili_helper/kw_subs.dart';
import 'package:bili_helper/pages/me_page.dart';
import 'package:bili_helper/pages/plan_page.dart';
import 'package:bili_helper/sched.dart';
import 'package:bili_helper/store.dart';
import 'package:bili_helper/up_rules.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

VideoItem v(String bv, String up, int ts, {int mid = 0}) => VideoItem(
  aid: bv.hashCode,
  bvid: bv,
  title: '标题$bv',
  upMid: mid,
  upName: up,
  pubTs: ts,
);

DlRecord rec({
  String up = '猫',
  String title = 'a/b?',
  String label = '1080P',
}) => DlRecord(
  id: '1',
  kind: 'video',
  title: title,
  upName: up,
  cover: '',
  label: label,
  paths: const ['/x/old.mp4'],
  ts: DateTime(2026, 12, 14).millisecondsSinceEpoch,
);

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Store.I.init();
  });

  test('kwFresh keeps only new, unseen, not hidden', () {
    final s = KwSub('猫', 100, seen: const ['BV2']);
    final got = [
      v('BV1', 'a', 50),
      v('BV2', 'a', 200),
      v('BV3', 'a', 300),
      v('BV4', 'a', 300),
    ];
    expect(kwFresh(got, s, {'BV4'}).map((x) => x.bvid), ['BV3']);
  });

  test('UpRules match by mid or name and give folder', () async {
    await UpRules.put(
      const UpRule(mid: 7, name: '老番茄', folder: ' 番茄 ', kind: 'mp3'),
    );
    expect(UpRules.of(7, '')!.kind, 'mp3');
    expect(UpRules.of(0, '老番茄')!.mid, 7);
    expect(UpRules.of(8, '别人'), isNull);
    expect(UpRules.folderFor(v('BV1', '老番茄', 1, mid: 7)), '番茄');
    expect(UpRules.folderFor(v('BV1', '别人', 1, mid: 8)), isNull);
  });

  test('renameFor fills fields and makes a safe name', () {
    final r = rec();
    final n = renameFor('{up} - {title} {date} {label} {n}', r, 3);
    expect(n, contains('猫 - '));
    expect(n, contains('20261214'));
    expect(n, contains('1080P 03'));
    expect(n.contains('/'), isFalse);
    expect(n.contains('?'), isFalse);
  });

  test('freePath never overwrites', () {
    final taken = {'/d/a.mp4', '/d/a (2).mp4'};
    expect(freePath('/d/', 'a', '.mp4', taken.contains), '/d/a (3).mp4');
    expect(freePath('/d/', 'b', '.mp4', taken.contains), '/d/b.mp4');
  });

  test('setDlPaths updates record paths', () async {
    await Store.I.addDlRecord(rec());
    await Store.I.setDlPaths({
      '1': ['/x/new.mp4'],
    });
    expect(Store.I.dlHistory.first.paths, ['/x/new.mp4']);
  });

  test('nextPatrol and planLines', () {
    final now = DateTime(2026, 12, 14, 20, 0); // 周一
    expect(nextPatrol(const PatrolSchedule(-1, 0), now, ''), isNull);
    expect(
      nextPatrol(const PatrolSchedule(9 * 60, 0), now, ''),
      DateTime(2026, 12, 15, 9),
    );
    expect(
      nextPatrol(const PatrolSchedule(21 * 60, 0), now, ''),
      DateTime(2026, 12, 14, 21),
    );
    expect(
      nextPatrol(
        const PatrolSchedule(21 * 60, 0),
        now,
        PatrolSchedule.dayKey(now),
      ),
      DateTime(2026, 12, 15, 21),
    );
    // 只有周末
    expect(
      nextPatrol(const PatrolSchedule(9 * 60, 0x60), now, ''),
      DateTime(2026, 12, 19, 9),
    );
    final lines = planLines(
      now: now,
      patrol: DateTime(2026, 12, 15, 9),
      patrolLabel: '每天 09:00',
      subsNext: DateTime(2026, 12, 14, 22),
      upOn: 2,
      kwOn: 1,
      waiting: 3,
      readOnly: true,
    );
    expect(lines.join('\n'), contains('明天 09:00'));
    expect(lines.join('\n'), contains('2 个 UP、1 个关键词'));
    expect(lines.join('\n'), contains('今天 22:00'));
    expect(lines.join('\n'), contains('3 个任务'));
    expect(lines.first, contains('只读'));
  });

  test('upCounts sorts by count', () {
    final c = upCounts([
      v('1', 'b', 1),
      v('2', 'a', 1),
      v('3', 'b', 1),
      v('4', '', 1),
    ]);
    expect(c, [('b', 2), ('a', 1)]);
  });

  test('Ff.killAll is safe when nothing runs', () {
    expect(Ff.running, isEmpty);
    Ff.killAll();
  });
}
