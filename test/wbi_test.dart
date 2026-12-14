import 'package:bili_helper/wbi.dart';
import 'package:flutter_test/flutter_test.dart';

// 测试向量来自 bilibili-API-collect 文档 docs/misc/sign/wbi.md
void main() {
  const orig =
      '7cd084941338484aae1ad9425b84077c4932caff0ff746eab6f01bf08b70ac45';

  test('mixin key', () {
    expect(wbiMixinKey(orig), 'ea1db124af3c7062474693fa704f4ff8');
  });

  test('w_rid', () {
    final p = wbiSignWith(
      {'foo': '114', 'bar': '514', 'zab': 1919810},
      'ea1db124af3c7062474693fa704f4ff8',
      1702204169,
    );
    expect(p['wts'], 1702204169);
    expect(p['w_rid'], '8f6f2b5b3d485fe1886cec6a0be8c5d4');
  });

  test('特殊字符 !\'()* 会被去掉', () {
    final a = wbiSignWith({'k': "a!b'c(d)e*f"}, 'x' * 32, 1);
    final b = wbiSignWith({'k': 'abcdef'}, 'x' * 32, 1);
    expect(a['w_rid'], b['w_rid']);
  });

  test('从图片地址取文件名', () {
    expect(
      wbiStem(
        'https://i0.hdslb.com/bfs/wbi/7cd084941338484aae1ad9425b84077c.png',
      ),
      '7cd084941338484aae1ad9425b84077c',
    );
    expect(wbiStem('abc'), 'abc');
  });
}
