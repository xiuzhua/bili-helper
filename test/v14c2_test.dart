import 'package:bili_helper/ai_study.dart';
import 'package:bili_helper/danmaku.dart';
import 'package:bili_helper/md_view.dart';
import 'package:bili_helper/pages/study_page.dart';
import 'package:flutter/material.dart';
import 'package:bili_helper/store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Store.I.init();
  });

  test('时间格式和解析', () {
    expect(mmss(5), '00:05');
    expect(mmss(125), '02:05');
    expect(mmss(3725), '1:02:05');
    expect(secOf('02:05'), 125);
    expect(secOf('1:02:05'), 3725);
    expect(secOf('abc'), isNull);
  });

  test('章节：容忍各种写法，按时间排、去重', () {
    final c = parseChapters('''
好的，这是章节：
[05:10] 牛顿第二定律｜F=ma 的推导
- [00:00] 开场 | 介绍今天的内容
[02:30] 受力分析
[05:10] 重复的
1:01:00 总结｜回顾
''');
    expect(c.map((e) => e.at), [0, 150, 310, 3660]);
    expect(c[0].title, '开场');
    expect(c[0].gist, '介绍今天的内容');
    expect(c[1].gist, '');
    expect(c[2].title, '牛顿第二定律');
  });

  test('思维导图：标题 + 缩进列表变成树，时间点能取出来', () {
    final r = parseMindmap('''
```markdown
# 牛顿定律
- 第一定律 [01:00]
  - 惯性
  - 参考系
- 第二定律
  - F=ma [05:10]
    - 单位
- 第三定律
```
''');
    expect(r.text, '牛顿定律');
    expect(r.kids.length, 3);
    expect(r.kids[0].label, '第一定律');
    expect(r.kids[0].at, 60);
    expect(r.kids[0].kids.map((k) => k.text), ['惯性', '参考系']);
    expect(r.kids[1].kids[0].at, 310);
    expect(r.kids[1].kids[0].kids.single.text, '单位');
    expect(r.count, 8);
    final md = mindToMarkdown(r);
    expect(md, startsWith('# 牛顿定律\n- 第一定律 [01:00]\n  - 惯性'));
    expect(parseMindmap(md).count, 8);
  });

  test('思维导图：## 小标题也算一层；没有 # 也不崩', () {
    final r = parseMindmap('# 中心\n## 分支一\n- 叶子\n## 分支二\n- 叶子2');
    expect(r.kids.map((k) => k.text), ['分支一', '分支二']);
    expect(r.kids[0].kids.single.text, '叶子');
    final r2 = parseMindmap('- a\n  - b');
    expect(r2.kids.single.kids.single.text, 'b');
    expect(parseMindmap('').text, '导图');
  });

  test('测验：容忍 ```json、字母答案、带前缀的选项、坏题跳过', () {
    final q = parseQuiz('''
题目如下：
```json
[
 {"q":"F=ma 里 a 是什么","options":["A. 加速度","B. 速度","C. 位移","D. 时间"],"answer":"A","explain":"a 是加速度","at":"05:10"},
 {"q":"坏题","options":["只有一个"],"answer":0},
 {"q":"第三定律说的是","options":["作用力和反作用力","惯性"],"answer":1,"at":90}
]
```
''');
    expect(q.length, 2);
    expect(q[0].options, ['加速度', '速度', '位移', '时间']);
    expect(q[0].answer, 0);
    expect(q[0].at, 310);
    expect(q[1].answer, 1);
    expect(q[1].at, 90);
    expect(parseQuiz('没有题'), isEmpty);
    expect(parseQuiz('[{"q":1'), isEmpty);
  });

  test('弹幕高能时刻：找最密的几段，相邻的合并，带样本', () {
    final dms = <Dm>[
      for (var i = 0; i < 40; i++)
        Dm(t: 100 + i * 0.2, text: i.isEven ? '哈哈哈' : '前方高能'),
      for (var i = 0; i < 25; i++) Dm(t: 400 + i * 0.3, text: '懂了'),
      for (var i = 0; i < 600; i += 20) Dm(t: i.toDouble(), text: '路过'),
      const Dm(t: 101, text: '字幕池的不算', pool: 1),
    ];
    final p = dmPeaks(dms, duration: 600, top: 3);
    expect(p.length, 2);
    expect(p[0].at, 100);
    expect(p[0].count, greaterThanOrEqualTo(40));
    expect(p[0].samples, containsAll(['哈哈哈', '前方高能']));
    expect(p[1].at, 400);
    expect(dmPeaks(const []), isEmpty);
  });

  test('错题本：错了进、再错加次数、不同日子连对 3 次收进已学会', () async {
    final q = parseQuiz('[{"q":"1+1","options":["1","2"],"answer":1}]').single;
    Future<void> ans(int day, bool ok) => WrongBook.answered(
      'BV1',
      11,
      '数学',
      q,
      ok,
      now: DateTime(2026, 12, day, 20),
    );
    await ans(1, true);
    expect(WrongBook.all(), isEmpty, reason: '没错过的题做对不进本子');
    await ans(1, false);
    await ans(1, false);
    final w = WrongBook.all().single;
    expect(w.wrong, 2);
    expect(w.title, '数学');
    await ans(1, true);
    expect(WrongBook.all().single.right, 0, reason: '当天刚看过答案，做对不算');
    await ans(2, true);
    await ans(2, true);
    expect(WrongBook.all().single.right, 1, reason: '同一天只算一次');
    await ans(3, false);
    expect(WrongBook.all().single.right, 0, reason: '又错了重新数');
    await ans(4, true);
    await ans(6, true);
    expect(WrongBook.all().single.right, 2);
    await ans(11, true);
    expect(WrongBook.all(), isEmpty);
    expect(WrongBook.archived().single.title, '数学');
    await ans(12, false);
    expect(WrongBook.archived(), isEmpty, reason: '学会的又错了，回来接着练');
    await WrongBook.remove(WrongBook.all().single.key);
    expect(WrongBook.all(), isEmpty);
  });

  test('语音转文字：segments 加偏移、只有 text、纯文字', () {
    final l = Asr.parse({
      'text': 'x',
      'segments': [
        {'start': 0.0, 'end': 2.5, 'text': ' 大家好 '},
        {'start': 2.5, 'end': 5, 'text': ''},
        {'start': 5, 'end': 8, 'text': '今天讲力学'},
      ],
    }, offset: 600);
    expect(l.length, 2);
    expect(l[0].from, 600);
    expect(l[0].text, '大家好');
    expect(l[1].to, 608);
    expect(Asr.parse('{"text":"只有全文"}').single.text, '只有全文');
    expect(Asr.parse('纯文字结果').single.text, '纯文字结果');
    expect(Asr.parse(null), isEmpty);
  });

  test('字幕存取', () {
    final l = <({double from, double to, String text})>[
      (from: 1.0, to: 2.0, text: 'a'),
    ];
    final back = Study.linesFromJson(Study.linesToJson(l));
    expect(back.single.text, 'a');
    expect(back.single.to, 2.0);
    expect(Study.linesFromJson('坏'), isEmpty);
  });

  testWidgets('笔记里的时间点能点，错题本空的时候有说明', (t) async {
    int? hit;
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MdView('## 知识点\n- 惯性 [01:05] 很重要', onTime: (s) => hit = s),
        ),
      ),
    );
    await t.tap(find.text('▶ 01:05'));
    expect(hit, 65);
    await t.pumpWidget(const MaterialApp(home: WrongBookPage()));
    expect(find.textContaining('还没有错题'), findsOneWidget);
  });
}
