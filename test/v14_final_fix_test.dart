import 'package:bili_helper/ai_assist.dart';
import 'package:bili_helper/ai_study.dart';
import 'package:bili_helper/api.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('小测验：选项写成对象也能读，一题坏了不影响别的题', () {
    final q = parseQuiz('''
[
  {"q":"1+1=?","options":{"A":"1","B":"2"},"answer":"B"},
  {"q":"坏题","options":"不是列表","answer":0},
  {"q":"2+2=?","options":["3","4"],"answer":1}
]''');
    expect(q.length, 2);
    expect(q.first.options, ['1', '2']);
    expect(q.first.answer, 1);
    expect(q.last.q, '2+2=?');
  });

  test('关注摘要：没做成的会标出来，下次再做', () {
    final v = VideoItem(
      aid: 1,
      bvid: 'BV1',
      title: 't',
      upMid: 0,
      upName: 'u',
      pubTs: 100,
      duration: '1:00',
    );
    final it = DigestItem(v, 'x', false, failed: true);
    expect(it.failed, isTrue);
    expect(DigestItem(v, 'x', true).failed, isFalse);
  });
}
