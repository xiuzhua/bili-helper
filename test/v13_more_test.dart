// v1.3 第二批：下载统计、只读模式、不感兴趣
import 'package:bili_helper/ai.dart';
import 'package:bili_helper/batch.dart';
import 'package:bili_helper/pages/dl_stats_page.dart';
import 'package:bili_helper/store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

DlRecord _r(String up, DateTime t) => DlRecord(
  id: '${t.millisecondsSinceEpoch}',
  kind: 'video',
  title: 't',
  upName: up,
  cover: '',
  label: '',
  paths: const [],
  ts: t.millisecondsSinceEpoch,
);

void main() {
  test('dlStats counts last 6 months and top uploaders', () {
    final now = DateTime(2026, 12, 14);
    final (months, ups) = dlStats([
      _r('A', DateTime(2026, 12, 1)),
      _r('A', DateTime(2026, 11, 3)),
      _r('B', DateTime(2026, 12, 2)),
      _r('C', DateTime(2025, 1, 1)), // 太早，不算进月份
    ], now: now);
    expect(months.length, 6);
    expect(months.first.$1, '2026-07');
    expect(months.last, ('2026-12', 2));
    expect(ups.first, ('A', 2));
    expect(ups.length, 3);
  });

  test('read-only mode blocks writes, keeps downloads', () async {
    SharedPreferences.setMockInitialValues({});
    await Store.I.init();
    expect(Batch.allowed(JobKind.video), isTrue);
    await Store.I.setFlag('readOnly', true);
    expect(Store.I.readOnly, isTrue);
    expect(Batch.allowed(JobKind.like), isFalse);
    expect(Batch.allowed(JobKind.coin), isFalse);
    expect(Batch.allowed(JobKind.video), isTrue);
    expect(
      readOnlyBlocked,
      containsAll(['like', 'unlike', 'coin', 'reply_comment', 'edit_my_title']),
    );
    expect(readOnlyBlocked.contains('download'), isFalse);
    await Store.I.setFlag('readOnly', false);
  });

  test('not interested set keeps bvids', () async {
    SharedPreferences.setMockInitialValues({});
    await Store.I.init();
    await Store.I.addNotInterested('BV1xx');
    expect(Store.I.notInterested, contains('BV1xx'));
  });

  test('dlCsv quotes fields and has a header', () {
    final csv = dlCsv([_r('A "x"', DateTime(2026, 12, 1, 9, 5))]);
    expect(csv.startsWith('﻿时间,类型,标题'), isTrue);
    expect(csv, contains('"2026-12-01 09:05"'));
    expect(csv, contains('"A ""x"""'));
  });
}
