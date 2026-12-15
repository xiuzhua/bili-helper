import 'package:bili_helper/logsafe.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('下载地址里的签名打码，普通参数保留', () {
    expect(
      redact(
        'https://upos-sz.bilivideo.com/x.m4s?e=ig8&deadline=1700000000&upsig=abcdef&uparams=e,deadline&mid=123&os=bcache',
      ),
      'https://upos-sz.bilivideo.com/x.m4s?e=ig8&deadline=***&upsig=***&uparams=***,deadline&mid=***&os=bcache',
    );
  });

  test('Cookie 请求头整行打码', () {
    expect(redact('Cookie: SESSDATA=abc%2C123; bili_jct=xyz'), 'Cookie: ***');
    expect(
      redact('authorization = Bearer xxx\n下一行'),
      'authorization = ***\n下一行',
    );
  });

  test('单独出现的登录 Cookie 值', () {
    expect(
      redact('SESSDATA=abc%2C123%2Cdef; DedeUserID=42'),
      'SESSDATA=***; DedeUserID=***',
    );
    expect(redact('w_rid=8f6f&wts=1702204169'), 'w_rid=***&wts=***');
  });

  test('不误伤', () {
    const s = '下载视频「UP」标题（1080P）aid=123 bvid=BV1xx411c7mD';
    expect(redact(s), s);
    expect(redact(''), '');
    expect(redact('avid=5 hidden_key=1'), 'avid=5 hidden_key=1');
  });
}
