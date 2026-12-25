// v1.8：AI 自己写的长记忆。老短条不丢、写坏写断不丢、不该记的不记、什么时候写、聊天时带多少
import 'dart:convert';
import 'dart:io';

import 'package:bili_helper/ai.dart';
import 'package:bili_helper/ai_usage.dart';
import 'package:bili_helper/backup.dart';
import 'package:bili_helper/keep.dart';
import 'package:bili_helper/mem_doc.dart';
import 'package:bili_helper/memory.dart';
import 'package:bili_helper/store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 假模型：[say] 收到 (系统提示, 用户内容)，返回它要说的话；返回数字就当接口报这个错
class Fake {
  late HttpServer srv;
  final asks = <(String, String)>[];
  final bodies = <List<dynamic>>[];
  Object Function(String sys, String user) say = (_, _) => '完';

  Future<void> start() async {
    srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    srv.listen((req) async {
      final j = jsonDecode(await utf8.decodeStream(req)) as Map;
      final ms = j['messages'] as List;
      final sys = '${ms.first['content']}';
      final user = '${ms.lastWhere((m) => m['role'] == 'user')['content']}';
      asks.add((sys, user));
      bodies.add(ms);
      final r = say(sys, user);
      if (r is int) {
        req.response.statusCode = r;
        req.response.write('{"error":{"message":"坏了"}}');
      } else {
        req.response.headers.contentType = ContentType.json;
        req.response.write(
          jsonEncode({
            'choices': [
              {
                'message': {'content': '$r'},
              },
            ],
          }),
        );
      }
      await req.response.close();
    });
    AiConfig.current = AiConfig(
      base: 'http://127.0.0.1:${srv.port}/v1',
      key: 'k',
      model: 'm',
    );
  }

  /// 写记忆的那几次
  List<(String, String)> get writes =>
      asks.where((a) => a.$1.contains('写一份长期记忆')).toList();
  List<(String, String)> get tidies =>
      asks.where((a) => a.$1.contains('这一段，现在')).toList();
}

MemItem it(String t, String sec, {int? ts, bool own = false, String? id}) =>
    MemItem(id ?? MemDoc.newId(), t, ts, sec, own);

Map<int, (MemItem, String)> refs(List<MemItem> l) => {
  for (final (i, e) in l.indexed) i + 1: (e, e.text),
};

MemTurn say(String u, {String a = '好', String chat = 'float'}) =>
    MemTurn.of(chat, u, a);

final m = AiMemory.I;

void main() {
  late Fake ai;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Store.I.init();
    // 答完另外去要的那三句（ai_next.dart）不在这儿测，免得混进来数错
    await Store.I.setFlag('aiNext', false);
    AiUsage.memory = {};
    AiClient.retries = 0;
    AiAgent.I.chats.clear();
    AiAgent.I.cur = null;
    m.resetForTest();
    m.load();
    ai = Fake();
    await ai.start();
  });
  tearDown(() async {
    m.resetForTest();
    AiAgent.I
      ..chats.clear()
      ..cur = null
      ..memoryPrompt = null
      ..turnMemory = null
      ..onTurnDone = null;
    AiConfig.current = AiConfig();
    AiClient.retries = 2;
    AiUsage.memory = null;
    await ai.srv.close(force: true);
  });

  group('老的短条搬过来', () {
    final old = [
      for (final (i, t) in [
        '用户喜欢猫娘题材的视频',
        '用户希望助手说话可爱一点，带颜文字',
        '用户下载默认 1080P 带字幕',
        '用户是高三学生，数学弱',
        '用户正在做一个叫喵载的 App',
        '用户常看 UP 主「一起学数学」（mid 12345678）',
        '用户住校',
      ].indexed)
        {'id': '170000000000$i', 't': t, 'ts': 1000 + i},
      {'id': 'u1700000000001', 't': '叫我秀猪', 'ts': 9000},
    ];

    test('一条不丢、一个字不改；自己加的那条锁住不让 AI 动', () async {
      await Store.I.setStr('aiMemory', jsonEncode(old));
      m.load();
      expect(m.items.map((e) => e.text), old.map((e) => e['t']));
      expect(m.items.map((e) => e.ts), old.map((e) => e['ts']));
      expect(m.items.last.own, isTrue);
      expect(m.items.where((e) => e.own).length, 1);
      expect(m.items[1].sec, MemDoc.tone);
      expect(m.items[2].sec, MemDoc.habit);
      expect(m.items[3].sec, MemDoc.study);
      expect(m.items[4].sec, MemDoc.doing);
      // 存一次再读，段名和锁都还在
      await m.save();
      m.load();
      expect(m.items.length, 8);
      expect(m.items[3].sec, MemDoc.study);
      expect(m.items.last.own, isTrue);
    });

    test('200 条满的也全在；坏了一条不影响别的，原件留着', () async {
      await Store.I.setStr(
        'aiMemory',
        jsonEncode([
          for (var i = 0; i < 200; i++) {'id': '$i', 't': '第 $i 条', 'ts': i},
        ]),
      );
      m.load();
      expect(m.items.length, 200);
      await Store.I.setStr(
        'aiMemory',
        '[{"id":"1","t":"好的","ts":1},[],{"id":"2","t":"断',
      );
      Keep.reset();
      m.load();
      expect(m.items.single.text, '好的');
      expect(Keep.all.any((k) => k.key == 'aiMemory'), isTrue);
    });

    test('整本都读不出来：先换上最近的旧版本', () async {
      await m.add('用户喜欢下雨天听歌', MemDoc.taste);
      ai.say = (_, _) => '+ 学习 | 用户想把数学提到 110 分\n完';
      await m.feed(say('记住我想把数学提到 110 分'));
      expect(m.items.length, 2);
      await Store.I.setStr('aiMemory', '乱七八糟的东西');
      Keep.reset();
      m.load();
      expect(m.items.single.text, '用户喜欢下雨天听歌');
    });
  });

  group('读模型的回答', () {
    test('加、改、删；全角符号、代码框、多余的话都认得', () {
      final (ops, whole) = MemDoc.parse('''```
好的，我来整理：
+ 学习 | 用户数学月考从 50 分涨到 84 分
＋【爱看爱听】｜用户爱听《晴天》
+ 说话方式：用户喜欢带颜文字
= 12 | 用户原来住校，现在自己租房
- 7
- 3, 5
- 这是随口列的一句话
完
```''');
      expect(whole, isTrue);
      expect(ops.map((o) => o.kind).join(), '+++=--');
      expect(ops[0].sec, '学习');
      expect(ops[1].sec, '爱看爱听');
      expect(ops[2].sec, '说话方式');
      expect(ops[3].at, [12]);
      expect(ops.last.at, [3, 5]);
    });

    test('冒号前面不是段名的，整句都留着', () {
      final (ops, _) = MemDoc.parse('+ 用户说：以后都叫他秀猪\n完');
      expect(ops.single.text, '用户说：以后都叫他秀猪');
    });

    test('没写完：最后半句不要，前面的照算', () {
      final (ops, whole) = MemDoc.parse('+ 学习 | 用户在背单词，一天 20 个\n+ 学习 | 用户想考');
      expect(whole, isFalse);
      expect(ops.single.text, '用户在背单词，一天 20 个');
    });

    test('忘了写「完」但句子是完整的，照收；混进来的思考过程不算', () {
      final (ops, _) = MemDoc.parse(
        '<think>\n+ 学习 | 我想想要不要记\n- 1\n</think>\n+ 学习 | 用户想考一本。',
      );
      expect(ops.single.text, '用户想考一本。');
    });

    test('只写「完」= 没有要记的', () {
      final (ops, whole) = MemDoc.parse('完。');
      expect(ops, isEmpty);
      expect(whole, isTrue);
    });
  });

  group('写坏了也不丢', () {
    late List<MemItem> l;
    setUp(() {
      l = [
        for (var i = 0; i < 10; i++)
          it('第 $i 件事，这一句写得比较长，说的是用户做过的一件具体的事情，有前因也有后果。', MemDoc.study),
      ];
    });

    test('没提到的句子一个字不动', () {
      final was = l.map((e) => e.text).toList();
      MemDoc.apply(
        l,
        MemDoc.parse('= 3 | 第 2 件事改过了，前因后果都写清楚了，还多了一点新的进展。\n完').$1,
        refs(l),
      );
      for (var i = 0; i < 10; i++) {
        if (i != 2) expect(l[i].text, was[i]);
      }
      expect(l[2].text, contains('改过了'));
    });

    test('叫它删一大片：不听', () {
      final d = MemDoc.apply(
        l,
        MemDoc.parse('- 1\n- 2\n- 3\n- 4\n- 5\n- 6\n- 7\n- 8\n- 9\n- 10\n完').$1,
        refs(l),
      );
      expect(l.length, 10);
      expect(d.removed, isEmpty);
      expect(d.refused, 10);
    });

    test('把长句改得只剩几个字：不听', () {
      MemDoc.apply(l, MemDoc.parse('= 1 | 没了\n完').$1, refs(l));
      expect(l.first.text, startsWith('第 0 件事'));
    });

    test('用户自己写的不许动；用户开口叫忘掉才行', () {
      final mine = it('叫我秀猪', MemDoc.base, own: true);
      final a = [mine];
      final ops = MemDoc.parse('= 1 | 叫他小王\n- 1\n完').$1;
      MemDoc.apply(a, ops, refs(a));
      expect(a.single.text, '叫我秀猪');
      MemDoc.apply(a, MemDoc.parse('- 1\n完').$1, refs(a), forget: true);
      expect(a, isEmpty);
    });

    test('等模型的时候用户改过那句：以用户的为准', () {
      final at = refs(l);
      l[0].text = '用户刚改的';
      MemDoc.apply(l, MemDoc.parse('= 1 | 模型想改成这样子的一句话\n- 1\n完').$1, at);
      expect(l[0].text, '用户刚改的');
    });

    test('已经有的不重复记；数学 84 和化学 84 是两件事', () {
      final a = [it('用户月考数学考了 84 分，比上次高', MemDoc.study)];
      MemDoc.apply(
        a,
        MemDoc.parse(
          '+ 学习 | 用户月考数学考了84分，比上次高。\n'
          '+ 学习 | 用户月考化学考了 84 分，比上次高\n'
          '+ 学习 | 用户月考数学考了 84 分，比上次高，最怕圆锥曲线\n完',
        ).$1,
        refs(a),
      );
      expect(a.map((e) => e.text), [
        '用户月考数学考了 84 分，比上次高，最怕圆锥曲线',
        '用户月考化学考了 84 分，比上次高',
      ]);
    });

    test('只会回 JSON 的模型也写得进去，照样不许乱删', () async {
      m.items.addAll([
        it('用户喜欢猫', MemDoc.taste),
        it('叫我秀猪', MemDoc.base, own: true),
      ]);
      ai.say = (_, _) =>
          '[{"op":"add","text":"用户每天背 20 个单词"},{"op":"delete","id":"2"},'
          '{"op":"update","id":"1","text":"用户喜欢猫，尤其是橘猫"}]';
      await m.feed(say('记住我每天背 20 个单词'));
      expect(
        m.items.map((e) => e.text),
        unorderedEquals(['用户喜欢猫，尤其是橘猫', '叫我秀猪', '用户每天背 20 个单词']),
      );
    });

    test('回了一堆废话：本子不动，聊天留着下次再试；三次都不行才放弃', () async {
      m.items.add(it('用户喜欢猫', MemDoc.taste));
      ai.say = (_, _) => '好的，我已经帮你更新了记忆！\n这位用户很可爱。';
      await m.feed(say('记住我考试考了第三名'));
      expect(m.items.single.text, '用户喜欢猫');
      expect(m.queue.length, 1);
      expect(m.trouble, isNotEmpty);
      await m.flush(); // 刚失败过，不会马上又花钱
      expect(ai.asks.length, 1);
      await m.flush(now: true);
      await m.flush(now: true);
      expect(m.queue, isEmpty);
      expect(m.items.single.text, '用户喜欢猫');
    });

    test('断网、接口报错：攒着的都在，好了接着写', () async {
      ai.say = (_, _) => 500;
      await m.feed(say('记住我想考一本'));
      expect(m.queue.single.user, contains('一本'));
      expect(m.trouble, isNotEmpty);
      // 重开一次 App
      m.resetForTest();
      m.load();
      expect(m.queue.single.user, contains('一本'));
      ai.say = (_, _) => '+ 学习 | 用户想考一本\n完';
      await m.flush();
      expect(m.items.single.text, '用户想考一本');
      expect(m.queue, isEmpty);
      expect(m.trouble, isEmpty);
    });

    test('写的这会儿用户自己加了一句、又聊了一轮：都不丢', () async {
      ai.say = (_, _) => '+ 学习 | 用户想考一本\n完';
      final f = m.feed(say('记住我想考一本'));
      await Future<void>.delayed(Duration.zero);
      await m.add('我自己加的一句', MemDoc.base);
      await m.feed(say('我还喜欢猫'));
      await f;
      expect(m.items.map((e) => e.text), ['我自己加的一句', '用户想考一本']);
      expect(m.queue, isEmpty); // 跟着又写了一次
      expect(ai.writes.length, 2);
    });

    test('写到一半用户清空、关掉：回来的结果不要', () async {
      m.items.add(it('用户喜欢猫', MemDoc.taste));
      ai.say = (_, _) => '+ 学习 | 用户想考一本\n完';
      final f = m.feed(say('记住我想考一本'));
      await Future<void>.delayed(Duration.zero);
      await m.clear();
      await f;
      expect(m.items, isEmpty);
      final g = m.feed(say('记住我想考一本'));
      await Future<void>.delayed(Duration.zero);
      await m.setOn(false);
      await g;
      expect(m.items, isEmpty);
      expect(m.queue, isEmpty);
    });
  });

  group('不该记的', () {
    test('密码、号码、住址、身体、钱、信仰，模型写了也不收', () {
      final l = <MemItem>[];
      final bad = [
        '用户的密码是 abc123',
        '用户的 key 是 sk-abcdefabcdefabcdefabcdef',
        '用户手机 13812345678',
        '用户身份证 11010519491231002X',
        '用户银行卡 6222 0212 3456 7890 128',
        '用户家住幸福路 12 号',
        '用户住在阳光小区 3 栋',
        '用户最近感冒了，请了晚自习的假',
        '用户确诊了什么病',
        '用户月薪五千',
        '用户信教',
      ];
      final d = MemDoc.apply(
        l,
        MemDoc.parse('${bad.map((e) => '+ 基本情况 | $e').join('\n')}\n完').$1,
        {},
      );
      expect(l.map((e) => e.text), isEmpty);
      expect(d.refused, bad.length);
    });

    test('学习和视频里常见的词不会误伤', () {
      for (final t in [
        '用户做了 12 月学情诊断卷，化学大题第 16 题不会',
        '用户语文病句题总错',
        '用户常看 UP 主「某某」（mid 3546771234567890）',
        '用户在湖北参加高考，目标一本',
        '用户政治选择题错得多',
        '用户最怕圆锥曲线，一看到就慌',
      ]) {
        expect(memLooksSecret(t) || memLooksPrivate(t), isFalse, reason: t);
      }
    });

    test('写给模型的话里，原来那几样不记的都还在', () {
      final p = AiMemory.writer(const []);
      for (final w in [
        '一次性的请求', '视频里的内容', '密码', 'Key', 'Token', 'Cookie', '手机号', //
        '住址', '身体', '钱', '政治宗教', '别人的隐私',
      ]) {
        expect(p, contains(w));
      }
    });
  });

  group('什么时候写', () {
    test('纯指令不花钱；讲到自己的攒 4 轮写一次', () async {
      ai.say = (_, _) => '+ 最近聊过 | 聊了数学和歌单\n完';
      for (final t in ['下一首', '暂停', '下载第一个', '好']) {
        await m.feed(say(t));
      }
      expect(m.queue, isEmpty);
      await m.feed(say('我数学考了 84 分'));
      await m.feed(say('我喜欢听纯音乐'));
      await m.feed(say('下一首'));
      await m.feed(say('我打算暑假学编程'));
      expect(ai.asks, isEmpty);
      await m.feed(say('我最怕圆锥曲线'));
      expect(ai.writes.length, 1);
      for (final t in ['84 分', '纯音乐', '编程', '圆锥曲线']) {
        expect(ai.writes.single.$2, contains(t));
      }
      expect(m.queue, isEmpty);
    });

    test('说「记住」马上写；停下来一会儿也写', () async {
      ai.say = (_, _) => '完';
      await m.feed(say('记住我叫秀猪'));
      expect(ai.writes.length, 1);
      AiMemory.idle = const Duration(milliseconds: 60);
      addTearDown(() => AiMemory.idle = const Duration(seconds: 90));
      await m.feed(say('我数学考了 84 分'));
      expect(ai.writes.length, 1);
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(ai.writes.length, 2);
    });

    test('关着就一次都不调；没配模型也不调', () async {
      await m.setOn(false);
      await m.feed(say('记住我叫秀猪'));
      await m.flush(now: true);
      expect(ai.asks, isEmpty);
      await m.setOn(true);
      AiConfig.current = AiConfig();
      await m.feed(say('记住我叫秀猪'));
      expect(ai.asks, isEmpty);
    });

    test('对话删掉了：还没写的那几轮不再写进记忆', () async {
      ai.say = (_, _) => '+ 学习 | 用户数学 84\n完';
      final c = AiChat('1766500000000000')
        ..msgs.addAll([AiMsg('user', '我数学考了 84 分'), AiMsg('assistant', '厉害')]);
      AiAgent.I.chats.add(c);
      await m.learn(c);
      expect(m.queue.length, 1);
      AiAgent.I.chats.clear();
      await m.flush();
      expect(ai.asks, isEmpty);
      expect(m.queue, isEmpty);
    });

    test('叫它忘掉：删掉，旧版本里也没有了', () async {
      m.items.addAll([it('用户喜欢小红', MemDoc.taste), it('用户喜欢猫', MemDoc.taste)]);
      ai.say = (_, _) => '+ 学习 | 用户在背单词\n完';
      await m.feed(say('记住我在背单词'));
      expect(m.olds.single.items.length, 2);
      ai.say = (_, u) {
        final n = RegExp(r'(\d+) \[爱看爱听\] 用户喜欢小红').firstMatch(u)![1];
        return '- $n\n完';
      };
      final c = AiChat('c')..msgs.add(AiMsg('user', '你好'));
      expect(m.prompt('你好', c), contains('小红'));
      await m.feed(say('忘掉小红那件事'));
      expect(m.items.any((e) => e.text.contains('小红')), isFalse);
      expect(Store.I.str('aiMemHist'), isNot(contains('小红')));
      expect(m.prompt('你好', c), isNot(contains('小红'))); // 正在聊的这个对话也不带了
      expect(m.items.length, 2);
    });
  });

  group('旧版本', () {
    test('动笔前先留一份，能退回去；退回去之前的也留着', () async {
      m.items.add(it('用户喜欢猫', MemDoc.taste));
      ai.say = (_, _) => '= 1 | 用户原来喜欢猫，现在喜欢狗\n+ 学习 | 用户在背单词\n完';
      await m.feed(say('记住我现在喜欢狗了'));
      expect(m.last['a'], 1);
      expect(m.last['c'], 1);
      final o = m.olds.single;
      expect(o.items.single.text, '用户喜欢猫');
      await m.restore(o);
      expect(m.items.single.text, '用户喜欢猫');
      expect(m.olds.first.items.length, 2);
      m.load();
      expect(m.items.single.text, '用户喜欢猫');
    });

    test('最多留 10 份；自己亲手删的那句，旧版本里一起没', () async {
      for (var i = 0; i < 14; i++) {
        ai.say = (_, _) => '+ 学习 | 第 $i 次写的内容\n完';
        await m.feed(say('记住第 $i 次'));
      }
      expect(m.olds.length, lessThanOrEqualTo(AiMemory.keepOlds));
      final x = m.items.first;
      await m.remove(x);
      expect(Store.I.str('aiMemHist'), isNot(contains(x.text)));
      expect(Store.I.str('aiMemory'), isNot(contains(x.text)));
    });

    test('全部清空：旧版本、没写的都清掉', () async {
      ai.say = (_, _) => '+ 学习 | 用户在背单词\n完';
      await m.feed(say('记住我在背单词'));
      await m.feed(say('记住我在背单词'));
      await m.clear();
      m.load();
      expect(m.items, isEmpty);
      expect(m.olds, isEmpty);
      expect(m.queue, isEmpty);
    });
  });

  group('整篇当文章改', () {
    test('没动的原样留着，改的算自己写的，能加新的一段', () {
      final l = [
        it('叫他秀猪', MemDoc.base, ts: 1, id: 'a'),
        it('用户喜欢猫', MemDoc.taste, ts: 2, id: 'b'),
      ];
      final t = MemDoc.toText(l);
      expect(t, '## 基本情况\n- 叫他秀猪\n\n## 爱看爱听\n- 用户喜欢猫');
      final same = MemDoc.fromText(t, l);
      expect(same.map((e) => (e.id, e.ts, e.own)), [
        ('a', 1, false),
        ('b', 2, false),
      ]);
      final n = MemDoc.fromText(
        '## 基本情况\n叫他秀猪\n## 我的猫\n- 叫橘子\n\n${'很长。' * 200}',
        l,
      );
      expect(n.first.id, 'a');
      expect(n[1].sec, '我的猫');
      expect(n[1].own, isTrue);
      expect(n.every((e) => e.text.length <= MemDoc.maxLine), isTrue);
      expect(n.skip(2).map((e) => e.text).join(), '很长。' * 200);
    });
  });

  group('太长了自己整理', () {
    test('几句合一句；没提到的留着；断在半路也不丢', () {
      final l = [
        for (var i = 1; i <= 8; i++)
          it('12 月 $i 日聊了第 $i 套数学卷子的大题怎么做', MemDoc.recent),
      ];
      final d = MemDoc.tidy(
        l,
        MemDoc.parse('1,2,3 | 12 月初聊了前三套数学卷子的大题怎么做\n4,5 | 12 月').$1,
        refs(l),
      );
      expect(l.length, 6);
      expect(l.first.text, '12 月初聊了前三套数学卷子的大题怎么做');
      expect(l.map((e) => e.text), contains('12 月 4 日聊了第 4 套数学卷子的大题怎么做'));
      expect(d.changed.length, 1);
    });

    test('合完丢了 BV 号、编号、书名：这句不收', () {
      final l = [
        it('用户收藏了 BV1xx411c7mD 讲导数', MemDoc.study),
        it('用户常看《晴天》的翻唱，UP 是 mid 12345678', MemDoc.study),
      ];
      MemDoc.tidy(l, MemDoc.parse('1,2 | 用户收藏了导数课，常看《晴天》的翻唱\n完').$1, refs(l));
      expect(l.length, 2);
      MemDoc.tidy(
        l,
        MemDoc.parse(
          '1,2 | 用户收藏了 BV1xx411c7mD 讲导数，常看《晴天》翻唱（mid 12345678）\n完',
        ).$1,
        refs(l),
      );
      expect(l.length, 1);
    });

    test('想删一大片、压得太狠：整批不收', () {
      final l = [
        for (var i = 0; i < 10; i++) it('第 $i 件具体的事情写在这里', MemDoc.study),
      ];
      MemDoc.tidy(
        l,
        MemDoc.parse(
          '${[for (var i = 1; i <= 8; i++) '- $i'].join('\n')}\n完',
        ).$1,
        refs(l),
      );
      expect(l.length, 10);
      MemDoc.tidy(l, MemDoc.parse('1,2,3,4,5,6,7,8,9,10 | 一堆事\n完').$1, refs(l));
      expect(l.length, 10);
    });

    test('过了上限才整理，用户自己写的不拿去整理', () async {
      await m.setLimit(3000);
      m.items.add(it('我自己写的这句谁也不许动', MemDoc.recent, own: true));
      for (var i = 0; i < 100; i++) {
        m.items.add(
          it('第 $i 次聊天，讲了数学大题的做法，还有第 $i 首歌好不好听', MemDoc.recent, ts: i),
        );
      }
      while (m.length < 3000) {
        m.items.add(it('补字数用的一句话，凑到三千字上下就行了', MemDoc.recent));
      }
      ai.say = (s, u) {
        if (s.contains('写一份长期记忆')) return '+ 学习 | 用户在背单词\n完';
        // 每三句合成一句
        final n = u.split('\n').length;
        return '${[
          for (var i = 1; i + 2 <= n; i += 3) '${[for (var k = 0; k < 3; k++) i + k].join(',')} | 这几次聊的都是数学大题的做法，从圆锥曲线讲到导数，还顺便说了几首歌好不好听',
        ].join('\n')}\n完';
      };
      await m.feed(say('记住我在背单词'));
      expect(ai.tidies, isNotEmpty);
      expect(ai.tidies.first.$2, isNot(contains('谁也不许动')));
      expect(m.length, lessThan(3000));
      expect(m.items.map((e) => e.text), contains('我自己写的这句谁也不许动'));
      expect(m.items.map((e) => e.text), contains('用户在背单词'));
    });

    test('整理一直不成：不会每轮都花钱再试，也不会无限长下去', () async {
      await m.setLimit(3000);
      ai.say = (s, _) => s.contains('写一份长期记忆')
          ? '+ 最近聊过 | ${'又聊了一件新的事，写得很长很长，' * 8}${ai.asks.length}\n完'
          : '我不会整理';
      for (var i = 0; i < 60; i++) {
        await m.feed(say('记住第 $i 件事'));
      }
      expect(m.length, lessThanOrEqualTo(4500));
      expect(ai.tidies.length, lessThan(ai.writes.length ~/ 2));
    });
  });

  group('聊天时带多少', () {
    void fill() {
      m.items.addAll([
        it('叫他秀猪，高三学生', MemDoc.base),
        it('喜欢可爱一点的语气，带颜文字', MemDoc.tone),
        it('在做喵载这个 App', MemDoc.doing),
        it('最怕圆锥曲线，联立以后算不下去', MemDoc.study),
        it('下载默认 1080P，字幕要 SRT', MemDoc.habit),
        it('常听周杰伦，睡前听雨声', MemDoc.taste),
        for (var i = 0; i < 80; i++)
          it('第 $i 次闲聊，说了些学校里的小事情，没什么特别的', MemDoc.recent, ts: i),
      ]);
    }

    AiChat chat(String u) =>
        AiChat('c1')..msgs.addAll([AiMsg('user', u), AiMsg('assistant', '嗯')]);
    String turn(AiChat c) =>
        m.turn(c, c.msgs.lastWhere((e) => e.role == 'user'));

    test('本子小就整本带上，不再另外挑', () {
      m.items.addAll([it('叫他秀猪', MemDoc.base), it('爱听雨声', MemDoc.taste)]);
      final c = chat('你好');
      expect(m.prompt('你好', c), allOf(contains('秀猪'), contains('雨声')));
      expect(turn(c), '');
    });

    test('本子大了：常用的一直带，聊到的才带，加起来有上限', () {
      fill();
      final c = chat('圆锥曲线那道大题怎么做');
      final p = m.prompt('圆锥曲线那道大题怎么做', c), t = turn(c);
      expect(p, allOf(contains('秀猪'), contains('颜文字'), contains('喵载')));
      expect(p, isNot(contains('圆锥曲线')));
      expect(t, contains('圆锥曲线'));
      expect(t, isNot(contains('1080P')));
      expect(p.length + t.length, lessThan(2200));
      expect(turn(chat('放点雨声')), contains('雨声'));
      expect(turn(chat('把这个下载了，要字幕')), contains('SRT'));
      expect(turn(chat('嗯')), '');
    });

    test('问「你还记得我什么」就整本拿出来', () {
      fill();
      final t = turn(chat('你还记得我什么呀'));
      expect(t, allOf(contains('圆锥曲线'), contains('SRT'), contains('第 79 次')));
    });

    test('同一个对话里带的那段不变，自己改了、压缩了才换', () async {
      fill();
      final c = chat('你好');
      final a = m.prompt('你好', c);
      m.items.add(it('新记的一件大事', MemDoc.base));
      expect(m.prompt('圆锥曲线', c), a);
      c.cut = 1;
      expect(m.prompt('你好', c), contains('新记的一件大事'));
      await m.add('我自己加的', MemDoc.base);
      expect(m.prompt('你好', c), contains('我自己加的'));
    });

    test('带过的那句以后还在原处、不重复带；自己删掉的马上不带了', () async {
      fill();
      final c = chat('圆锥曲线那道大题怎么做');
      m.prompt('', c);
      final u = c.msgs.first, t = turn(c);
      expect(t, contains('圆锥曲线'));
      c.msgs.add(AiMsg('user', '圆锥曲线再讲一遍吧我没听懂'));
      expect(turn(c), isNot(contains('最怕圆锥曲线')));
      expect(m.turn(c, u), t);
      await m.remove(m.items.firstWhere((e) => e.text.contains('圆锥曲线')));
      expect(m.turn(c, u), '');
    });

    test('关掉就什么都不带；开「整本带上」就全带', () async {
      fill();
      await m.setFull(true);
      expect(m.prompt('你好', chat('你好')), contains('第 79 次'));
      await m.setOn(false);
      expect(m.prompt('你好', chat('你好')), '');
      expect(turn(chat('圆锥曲线')), '');
    });

    test('悬浮窗这种没有对话的，一次给全', () {
      fill();
      final p = m.prompt('圆锥曲线怎么做');
      expect(p, allOf(contains('秀猪'), contains('圆锥曲线')));
    });
  });

  group('接进对话里', () {
    test('聊 4 轮，下一个新对话就认得人', () async {
      await Store.I.setFlag('aiStream', false);
      AiAgent.I
        ..memoryPrompt = m.prompt
        ..turnMemory = m.turn
        ..onTurnDone = m.learn;
      ai.say = (s, u) => s.contains('写一份长期记忆')
          ? '+ 基本情况 | 叫他秀猪，湖北高三\n+ 学习 | 最怕圆锥曲线\n+ 最近聊过 | 聊了数学\n完'
          : '好呀';
      for (final t in ['我叫小明不对我叫秀猪', '我在湖北读高三', '我数学 84 分', '我最怕圆锥曲线']) {
        await AiAgent.I.send(t);
      }
      while (m.busy || m.items.isEmpty) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(ai.writes.length, 1);
      AiAgent.I.newChat();
      ai.asks.clear();
      await AiAgent.I.send('你好');
      expect(ai.asks.first.$1, allOf(contains('秀猪'), contains('圆锥曲线')));
      expect(AiAgent.I.cur!.msgs.first.text, '你好'); // 界面和存档里的原话没被加东西
    });

    test('跟在后面的那几句只发给模型，不写进对话里', () async {
      await Store.I.setFlag('aiStream', false);
      AiAgent.I
        ..memoryPrompt = m.prompt
        ..turnMemory = m.turn;
      m.items.addAll([
        it('最怕圆锥曲线', MemDoc.study),
        for (var i = 0; i < 100; i++) it('第 $i 次闲聊，说了些学校里的小事情', MemDoc.recent),
      ]);
      ai.say = (_, _) => '好呀';
      await AiAgent.I.send('圆锥曲线怎么学');
      expect(
        ai.asks.single.$2,
        allOf(startsWith('圆锥曲线怎么学'), contains('最怕圆锥曲线')),
      );
      expect(AiAgent.I.cur!.msgs.first.text, '圆锥曲线怎么学');
    });
  });

  test('接着聊的时候，前面发过的一个字都不变，接口才能按缓存价算', () async {
    await Store.I.setFlag('aiStream', false);
    await Store.I.setFlag('aiToolGroups', false); // 只看记忆这一块
    AiAgent.I
      ..memoryPrompt = m.prompt
      ..turnMemory = m.turn
      ..onTurnDone = m.learn;
    m.items.addAll([
      it('叫他秀猪', MemDoc.base),
      it('最怕圆锥曲线', MemDoc.study),
      it('常听周杰伦', MemDoc.taste),
      for (var i = 0; i < 100; i++) it('第 $i 次闲聊，说了些学校里的小事情', MemDoc.recent),
    ]);
    ai.say = (s, _) => s.contains('写一份长期记忆') ? '+ 基本情况 | 他住在学校\n完' : '好呀';
    for (final t in ['圆锥曲线怎么学', '我想听周杰伦', '我叫什么来着', '我喜欢下雨', '圆锥曲线再来一遍']) {
      await AiAgent.I.send(t);
    }
    await m.flush(now: true);
    await AiAgent.I.send('我喜欢猫');
    expect(ai.writes, isNotEmpty);
    // 去掉最后那个空的占位，上一次发的每一条都原样在这一次的开头
    List<String> body(List<dynamic> l) => [
      for (final x in l)
        if ('${x['content']}'.isNotEmpty) '${x['role']}:${x['content']}',
    ];
    final chats = [
      for (final b in ai.bodies)
        if (!'${b.first['content']}'.contains('写一份长期记忆')) body(b),
    ];
    expect(chats.length, 6);
    for (var i = 1; i < chats.length; i++) {
      expect(chats[i].take(chats[i - 1].length), chats[i - 1]);
    }
    expect('最怕圆锥曲线'.allMatches(chats.last.join()).length, 1);
  });

  group('把以前的聊天也写进来', () {
    AiChat old(int i, List<String> us) =>
        AiChat('17665000000000$i', ts: i * 86400000)
          ..msgs.addAll([
            for (final u in us) ...[
              AiMsg('user', u),
              AiMsg('assistant', '知道了'),
            ],
          ]);

    test('从早到晚都看一遍，看过的不再看，没讲自己的跳过', () async {
      AiAgent.I.chats.addAll([
        old(12, ['我喜欢下雨天', '下一首']),
        old(11, ['我在学吉他', '我想考一本']),
      ]);
      final (c, t, tok) = m.pastSize();
      expect((c, t), (2, 3));
      expect(tok, greaterThan(500));
      ai.say = (_, _) => '+ 学习 | 用户想考一本\n+ 爱看爱听 | 用户喜欢下雨天\n完';
      final steps = <int>[];
      expect(await m.readPast((d, _) => steps.add(d)), contains('多记了'));
      expect(steps.last, 1);
      final u = ai.writes.single.$2;
      expect(u.indexOf('吉他'), lessThan(u.indexOf('下雨天')));
      expect(u, isNot(contains('下一首')));
      expect(m.pastSize().$2, 0);
      m.load();
      expect(m.pastSize().$2, 0);
    });

    test('旧聊天不能推翻新记的', () async {
      m.items.add(it('用户现在喜欢狗', MemDoc.taste));
      AiAgent.I.chats.add(old(11, ['我喜欢猫']));
      ai.say = (_, _) => '= 1 | 用户现在喜欢猫咪\n- 1\n完';
      await m.readPast((_, _) {});
      expect(m.items.single.text, '用户现在喜欢狗');
    });

    test('断在半路：写好的留着，下次接着来', () async {
      AiAgent.I.chats.addAll([
        for (var i = 11; i < 21; i++) old(i, ['我第 $i 天做了一件事', '我又想起第 $i 件']),
      ]);
      var n = 0;
      ai.say = (_, _) => ++n == 2 ? 500 : '+ 最近聊过 | 第 $n 批的事情写在这里\n完';
      expect(await m.readPast((_, _) {}), contains('停在半路'));
      expect(m.items.length, 1);
      final left = m.pastSize().$2;
      expect(left, 12);
      expect(await m.readPast((_, _) {}), contains('看完了'));
      expect(m.pastSize().$2, 0);
      expect(m.items.length, greaterThan(1));
    });

    test('装新版以后聊的，平时就写了，不算在「以前的」里', () async {
      final c = old(11, ['我喜欢猫', '我想考一本']);
      AiAgent.I.chats.add(c);
      await m.learn(c); // 第二轮聊完时才装上新版
      expect(m.pastSize().$2, 1);
    });
  });

  test('记忆不进备份，两个开关进；清空数据时内存里也清掉', () {
    for (final k in ['aiMemory', 'aiMemHist', 'aiMemQueue', 'aiMemMeta']) {
      expect(backupKeys, isNot(contains(k)));
      expect(Keep.names, contains(k));
    }
    expect(backupKeys, containsAll(['aiMemOn', 'aiMemMax', 'aiMemFull']));
    m.items.add(it('x', MemDoc.base));
    m.forget();
    expect(m.items, isEmpty);
  });
}
