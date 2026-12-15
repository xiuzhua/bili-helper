// v1.5.2：合并失败最多整个重下一次；弹幕写不进视频文件夹时改存别处；AI 能改新下载设置 / 订阅
import 'dart:io';

import 'package:bili_helper/ai.dart';
import 'package:bili_helper/api.dart';
import 'package:bili_helper/batch.dart';
import 'package:bili_helper/store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('合并失败', () {
    test('开着自动重试、没重下过：整个重下一次', () {
      expect(
        Batch.mergeRedownload(
          redownloadedBefore: false,
          retrySetting: 3,
          tries: 0,
        ),
        isTrue,
      );
    });
    test('已经因为合并失败重下过：不再重下', () {
      expect(
        Batch.mergeRedownload(
          redownloadedBefore: true,
          retrySetting: 3,
          tries: 1,
        ),
        isFalse,
      );
    });
    test('没开自动重试 / 次数用完：文件留着交给用户', () {
      expect(
        Batch.mergeRedownload(
          redownloadedBefore: false,
          retrySetting: 0,
          tries: 0,
        ),
        isFalse,
      );
      expect(
        Batch.mergeRedownload(
          redownloadedBefore: false,
          retrySetting: 3,
          tries: 3,
        ),
        isFalse,
      );
    });
    test('-2 会自动重试，-3（不再重下）不会', () {
      expect(Batch.retryable(ApiError(-2, '合并失败：已删掉，整个重下一次')), isTrue);
      expect(Batch.retryable(ApiError(-3, '合并还是失败')), isFalse);
    });
  });

  group('弹幕存哪', () {
    late Directory tmp;
    setUp(() async => tmp = await Directory.systemTemp.createTemp('v152_'));
    tearDown(() async => tmp.delete(recursive: true));

    test('视频旁边写得进：就放视频旁边，不提示', () async {
      final (path, note) = await Batch.writeBesideOr(
        '${tmp.path}/a.ass',
        'x',
        () async => '${tmp.path}/fb',
      );
      expect(path, '${tmp.path}/a.ass');
      expect(note, isEmpty);
      expect(await File(path!).readAsString(), 'x');
    });

    test('视频旁边写不进：改存到弹幕文件夹，并说明', () async {
      // 父路径是个文件 → 写不进，模拟安卓 11 的「影片」文件夹拒收 .ass
      await File('${tmp.path}/movies').writeAsString('');
      final (path, note) = await Batch.writeBesideOr(
        '${tmp.path}/movies/a.ass',
        'x',
        () async => '${tmp.path}/弹幕',
      );
      expect(path, '${tmp.path}/弹幕/a.ass');
      expect(note, contains('改存到'));
      expect(await File(path!).readAsString(), 'x');
    });

    test('两处都写不进：不再悄悄跳过，返回没存上的说明', () async {
      await File('${tmp.path}/f').writeAsString('');
      final (path, note) = await Batch.writeBesideOr(
        '${tmp.path}/f/a.ass',
        'x',
        () async => '${tmp.path}/f/弹幕',
      );
      expect(path, isNull);
      expect(note, startsWith('弹幕没存上'));
    });
  });

  group('AI 能改的新设置', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await Store.I.init();
    });

    AiSetting find(String k) => aiSettings.firstWhere((e) => e.key == k);

    test('分文件夹、加序号、订阅开关都能读写', () {
      for (final k in ['dlGroupDirs', 'dlNumber', 'subsOn']) {
        expect(find(k).apply(false), isNull);
        expect(find(k).get(), isFalse);
        expect(find(k).apply(true), isNull);
        expect(find(k).get(), isTrue);
      }
    });

    test('订阅间隔、下成什么只收给定的值', () {
      expect(find('subsGapH').apply(12), isNull);
      expect(Store.I.subsGapH, 12);
      expect(find('subsGapH').apply(5), isNotNull);
      expect(Store.I.subsGapH, 12);
      expect(find('subsKind').apply('mp3'), isNull);
      expect(Store.I.subsKind, 'mp3');
      expect(find('subsKind').apply('flac'), isNotNull);
    });

    test('订阅工具只有 list / add / remove', () {
      final t = aiTools.firstWhere((e) => e.name == 'subs');
      expect((t.props['action'] as Map)['enum'], ['list', 'add', 'remove']);
    });
  });
}
