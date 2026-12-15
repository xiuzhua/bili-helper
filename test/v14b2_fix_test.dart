import 'package:bili_helper/ai.dart';
import 'package:bili_helper/api.dart';
import 'package:bili_helper/logsafe.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('视频 data 为空时给出能看懂的错误，而不是类型错误', () {
    expect(
      BiliApi.viewData({
        'data': {'bvid': 'BV1'},
      })['bvid'],
      'BV1',
    );
    for (final bad in [
      {'data': null},
      {'data': {}},
      {'data': 'x'},
      <String, dynamic>{},
    ]) {
      expect(
        () => BiliApi.viewData(bad),
        throwsA(
          isA<ApiError>().having((e) => e.message, 'message', contains('看不了')),
        ),
      );
    }
  });

  test('日志里的 ak / apikey / api_key 会被打码', () {
    final s = redact(
      'https://x.com/a?ak=AAA111&apikey=BBB222&api_key=CCC333&q=1',
    );
    expect(s, isNot(contains('AAA111')));
    expect(s, isNot(contains('BBB222')));
    expect(s, isNot(contains('CCC333')));
    expect(s, contains('q=1'));
  });

  test('AI Key 解不开时提示重新填', () {
    AiConfig.keyLost = false;
    expect(AiConfig.notReadyWhy, '还没配置 AI 模型');
    AiConfig.keyLost = true;
    expect(AiConfig.notReadyWhy, contains('重新填 Key'));
    AiConfig.keyLost = false;
  });
}
