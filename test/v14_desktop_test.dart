import 'package:bili_helper/batch.dart';
import 'package:bili_helper/ff.dart';
import 'package:bili_helper/plat.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('v1.4 电脑版', () {
    tearDown(() => Plat.desktop = false);

    test('测试环境按手机逻辑走', () {
      expect(Plat.desktop, isFalse);
    });

    test('Windows 路径统一成正斜杠，资源管理器用反斜杠', () {
      expect(
        Plat.norm(r'C:\Users\a\Downloads\x.mp4'),
        'C:/Users/a/Downloads/x.mp4',
      );
      expect(Plat.winPath('C:/Users/a/x.mp4'), r'C:\Users\a\x.mp4');
    });

    test('ffmpeg -progress 的时间（微秒）', () {
      expect(Ff.progressSec('out_time_us=12500000'), 12.5);
      expect(Ff.progressSec('out_time_ms=3000000'), 3.0);
      expect(Ff.progressSec('out_time=00:00:03.000000'), isNull);
      expect(Ff.progressSec('progress=continue'), isNull);
    });

    test('ffmpeg -i 输出里的时长', () {
      const err = '''Input #0, mov,mp4,m4a, from 'a.m4a':
  Duration: 01:02:03.50, start: 0.000000, bitrate: 128 kb/s''';
      expect(Ff.durationOf(err), 3723.5);
      expect(Ff.durationOf('Duration: N/A, bitrate: N/A'), isNull);
    });

    test('电脑版不排点赞 / 投币 / 评论 @，下载照常', () {
      expect(Batch.allowed(JobKind.like), isTrue);
      Plat.desktop = true;
      expect(Batch.allowed(JobKind.like), isFalse);
      expect(Batch.allowed(JobKind.coin), isFalse);
      expect(Batch.allowed(JobKind.comment), isFalse);
      expect(Batch.allowed(JobKind.video), isTrue);
      expect(Batch.allowed(JobKind.mp3), isTrue);
    });

    test('电脑版去掉的 AI 工具', () {
      expect(
        Plat.desktopSkipTools,
        containsAll([
          'like',
          'coin',
          'patrol',
          'dm_send',
          'at_users',
          'manage_ups',
        ]),
      );
      expect(Plat.desktopSkipTools.contains('download'), isFalse);
    });
  });
}
