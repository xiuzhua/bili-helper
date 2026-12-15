import 'package:bili_helper/share_parse.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('App 分享的短链', () {
    expect(parseShare('【抽象视频合集-哔哩哔哩】 https://b23.tv/AbC123x'), [
      const ShareTarget(ShareKind.short, 'https://b23.tv/AbC123x'),
    ]);
    expect(parseShare('看这个 bili2233.cn/xyz'), [
      const ShareTarget(ShareKind.short, 'https://bili2233.cn/xyz'),
    ]);
  });

  test('网页地址里的 BV 号', () {
    expect(
      parseShare(
        'https://www.bilibili.com/video/BV1xx411c7mD/?p=2&share_source=copy',
      ),
      [const ShareTarget(ShareKind.bv, 'BV1xx411c7mD')],
    );
  });

  test('带 BV 号的短链不再跳转', () {
    expect(parseShare('https://b23.tv/BV1xx411c7mD'), [
      const ShareTarget(ShareKind.bv, 'BV1xx411c7mD'),
    ]);
  });

  test('av 号 / UP 主空间', () {
    expect(parseShare('AV170001'), [const ShareTarget(ShareKind.av, '170001')]);
    expect(parseShare('hav123 xav9'), isEmpty);
    expect(parseShare('https://space.bilibili.com/2/dynamic'), [
      const ShareTarget(ShareKind.space, '2'),
    ]);
    expect(parseShare('https://m.bilibili.com/space/12345'), [
      const ShareTarget(ShareKind.space, '12345'),
    ]);
  });

  test('多个目标按顺序、去重', () {
    expect(parseShare('BV1xx411c7mD 和 av2 还有 BV1xx411c7mD'), [
      const ShareTarget(ShareKind.bv, 'BV1xx411c7mD'),
      const ShareTarget(ShareKind.av, '2'),
    ]);
  });

  test('BV 号里不会有 0 O I l', () {
    expect(parseShare('BV1O0Il11111'), isEmpty);
  });

  test('短链域名', () {
    expect(isShortHost('https://b23.tv/x'), isTrue);
    expect(isShortHost('bili22.cn/abc'), isTrue);
    expect(isShortHost('https://www.bilibili.com/video/BV1xx411c7mD'), isFalse);
  });

  test('剪贴板 key 和预览', () {
    final k = clipKey('快看 https://www.bilibili.com/video/BV1xx411c7mD?p=2 好玩');
    expect(k, isNotEmpty);
    expect(
      clipKey('  快看 https://www.bilibili.com/video/BV1xx411c7mD?p=2 好玩 '),
      k,
    );
    expect(clipKey('今天吃什么'), '');
    expect(clipKey(''), '');
    expect(clipPreview('a\n\n b', max: 10), 'a b');
    expect(clipPreview('一二三四五六七八九十十一', max: 10), '一二三四五六七八九十…');
  });
}
