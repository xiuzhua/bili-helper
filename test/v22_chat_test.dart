// 接着聊的三句、隔天推荐、自动看屏陪聊。服务器都是本机起的假的，不联网、不花钱。
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bili_helper/ai.dart';
import 'package:bili_helper/ai_daily.dart';
import 'package:bili_helper/ai_next.dart';
import 'package:bili_helper/ai_usage.dart';
import 'package:bili_helper/api.dart';
import 'package:bili_helper/catfood.dart';
import 'package:bili_helper/keep.dart';
import 'package:bili_helper/secret_screen.dart';
import 'package:bili_helper/store.dart';
import 'package:bili_helper/talk.dart';
import 'package:bili_helper/talk_cfg.dart';
import 'package:bili_helper/talk_watch.dart';
import 'package:bili_helper/win_eye.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 假模型：每来一次请求，拿 [reply] 决定回什么；返回 null 就回 500
class Api {
  late HttpServer s;
  final got = <Map>[];
  String? Function(Map j) reply = (_) => '好';
  int bad = 500;
  Duration wait = Duration.zero;
  bool usage = true;
  Future<void> start() async {
    s = await HttpServer.bind('127.0.0.1', 0);
    s.listen((r) async {
      try {
        final j = jsonDecode(await utf8.decoder.bind(r).join()) as Map;
        got.add(j);
        if (wait > Duration.zero) await Future<void>.delayed(wait);
        final t = reply(j);
        if (t == null) {
          r.response.statusCode = bad;
          r.response.write('{"error":{"message":"坏了"}}');
          return await r.response.close();
        }
        final use = {'prompt_tokens': 2000, 'completion_tokens': 40};
        if (j['stream'] == true) {
          r.response.headers.contentType = ContentType(
            'text',
            'event-stream',
            charset: 'utf-8',
          );
          r.response.write(
            'data: ${jsonEncode({
              'choices': [
                {
                  'delta': {'content': t},
                },
              ],
              if (usage) 'usage': use,
            })}\n\ndata: [DONE]\n\n',
          );
        } else {
          r.response.headers.contentType = ContentType.json;
          r.response.write(
            jsonEncode({
              'choices': [
                {
                  'message': {'content': t},
                },
              ],
              if (usage) 'usage': use,
            }),
          );
        }
        await r.response.close();
      } catch (_) {
        // 那头半路不要了
      }
    });
  }

  /// 这次发过来几张图
  static int pics(Map j) {
    var n = 0;
    for (final m in j['messages'] as List) {
      final c = (m as Map)['content'];
      if (c is List) n += c.where((x) => x['type'] == 'image_url').length;
    }
    return n;
  }
}

/// 假手机：只会看
class Eye extends TalkHost {
  void Function(WatchSeen)? seen;
  void Function(String)? end;
  int looks = 0, keeps = 0, takes = 0, offs = 0, unlooks = 0;
  int? side;
  bool? only;
  TalkFail? no;
  Completer<void>? gate;
  final vms = <TalkVm>[];
  final said = <String>[];

  @override
  bool get canWatch => true;
  @override
  bool get canSay => true;
  @override
  Future<void> watchOn({
    required int side,
    required bool only,
    required void Function(WatchSeen s) onSeen,
    required void Function(String why) onEnd,
  }) async {
    await gate?.future;
    if (no != null) throw no!;
    this.side = side;
    this.only = only;
    seen = onSeen;
    end = onEnd;
  }

  int _kept = 0;
  @override
  Future<void> watchKeep() async {
    keeps++;
    if (_kept < 2) _kept++;
  }

  @override
  Future<List<TalkShot>> watchTake(int max) async {
    takes++;
    final n = _kept + 1;
    _kept = 0;
    return [
      for (var i = 0; i < n; i++)
        TalkShot(Uint8List.fromList([0xFF, 0xD8, takes, i]), 540, 1200),
    ];
  }

  @override
  Future<void> watchOff() async {
    offs++;
    seen = null;
  }

  @override
  Future<TalkShot> look(int side, {int max = 0}) async {
    looks++;
    return TalkShot(Uint8List.fromList([9, 9, 9]), 720, 1600);
  }

  @override
  Future<void> unlook() async => unlooks++;
  @override
  Future<void> micOpen(
    int rate, {
    bool echo = false,
    bool hush = true,
    required void Function(Uint8List pcm) onPcm,
  }) async {}
  @override
  Future<void> micClose() async {}
  @override
  Future<void> say(String text) async => said.add(text);
  @override
  void show(TalkVm vm) =>
      vms.add(TalkVm.fromJson(jsonDecode(jsonEncode(vm.toJson())) as Map));
}

/// 一张灰点图：第 [n] 个画面，[jit] = 有百分之几的点在动
Uint8List pic(int n, [double jit = 0, int t = 0]) {
  final out = Uint8List(WatchBrain.cols * WatchBrain.rows);
  for (var i = 0; i < out.length; i++) {
    out[i] = 1 + (i * (n * 7 + 3) + n * 53) % 250;
    if (i < out.length * jit) out[i] = 1 + (out[i] + 40 + t * 31) % 250;
  }
  return out;
}

VideoItem vid(int i, {String d = '12:00', int? up, String? bv}) => VideoItem(
  aid: i,
  bvid: bv ?? 'BV1xx411c7m$i',
  title: '第 $i 个视频',
  upMid: up ?? 100 + i,
  upName: 'UP$i',
  pubTs: 1,
  duration: d,
  play: '1.2万',
);

Future<void> until(bool Function() f, [String why = '']) async {
  for (var i = 0; i < 500; i++) {
    if (f()) return;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  fail('等了 5 秒也没等到：$why');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Api api;
  late DateTime now;

  setUp(() async {
    HttpOverrides.global = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('bili_helper/files'),
          (c) async => c.method == 'secureOk' ? false : null,
        );
    SharedPreferences.setMockInitialValues({});
    await Store.I.init();
    await TalkCfg.load();
    WatchUse.reset();
    CatFood.on = false;
    AiClient.retries = 0;
    api = Api();
    await api.start();
    AiConfig.current = AiConfig(
      base: 'http://127.0.0.1:${api.s.port}/v1',
      key: 'k',
      model: 'big',
      fastModel: 'small',
    );
    now = DateTime(2026, 12, 25, 20);
    Talk.clock = () => now;
    AiDaily.clock = () => now;
  });
  tearDown(() async {
    AiAgent.I.forgetAll();
    await api.s.close(force: true);
    AiConfig.current = AiConfig();
    AiClient.retries = 2;
    Talk.clock = DateTime.now;
    AiDaily.clock = DateTime.now;
  });

  group('接着聊的三句', () {
    bool isNext(Map j) =>
        '${(j['messages'] as List).first['content']}'.contains('替用户想');

    test('模型回得乱七八糟，也能挑出三句干净的', () {
      expect(
        AiNext.parse(
          '可以这样问：\n1. 「哪一段讲了傅里叶？」\n- 帮我整理成笔记\n③ **找几个同类的视频**\n4. 第四句不要',
        ),
        ['哪一段讲了傅里叶？', '帮我整理成笔记', '找几个同类的视频'],
      );
      // 会动到账号的、和刚问过的一样的、太长的都不要
      expect(
        AiNext.parse(
          '给这个视频投两个币\n帮我点赞\n这视频讲了啥\n${'很长' * 20}\n@一下 UP\n评论区怎么说',
          asked: '这视频讲了啥',
        ),
        ['评论区怎么说'],
      );
      expect(AiNext.fill(['甲'], ['甲', '乙', '丙', '丁']), ['甲', '乙', '丙']);
      for (final tools in [
        <String>[],
        ['get_subtitles'],
        ['search_videos'],
        ['music_play'],
        ['download'],
        ['read_comments'],
      ]) {
        expect(AiNext.local('答完了', tools: tools).toSet(), hasLength(3));
      }
    });

    test('答完就有三句：用小活模型想，存得下来，不发给大模型', () async {
      api.reply = (j) => isNext(j) ? '哪段最精彩？\n整理成笔记存下来\n找几个相似的' : '讲的是冬至。';
      final ag = AiAgent.I;
      ag.newChat();
      await ag.send('BV1xx 讲了什么');
      final m = ag.cur!.msgs.last;
      expect(ag.busy, false);
      expect(ag.nexting(m), true, reason: '先占着位置');
      await until(() => m.next.isNotEmpty, '三句');
      expect(m.next, ['哪段最精彩？', '整理成笔记存下来', '找几个相似的']);
      expect(ag.nexting(m), false);
      expect(api.got.map((j) => j['model']), ['big', 'small']);
      expect(api.got[1]['tools'], isNull, reason: '想下一句不给工具');
      // 存了又读回来还在
      final back = AiChat.fromJson(
        jsonDecode(jsonEncode(ag.cur!.toJson())) as Map<String, dynamic>,
      );
      expect(back.msgs.last.next, m.next);
      // 点一下 = 当成我说的发出去；旧的三句收掉，也没混进给模型的话里
      await ag.send(m.next.first);
      expect(m.next, isEmpty);
      expect(jsonEncode(api.got[2]), isNot(contains('整理成笔记存下来')));
      expect(jsonEncode(api.got[2]), contains('哪段最精彩'));
      await until(() => ag.cur!.msgs.last.next.length == 3, '第二轮也有');
    });

    test('模型想不出来、出错：用现成的，照样三句', () async {
      api.reply = (j) => isNext(j) ? null : '这道题先求导。';
      AiAgent.I.newChat();
      await AiAgent.I.send('这题怎么做');
      final m = AiAgent.I.cur!.msgs.last;
      await until(() => m.next.length == 3, '现成的');
      expect(m.next, AiNext.local(m.text));
    });

    test('还没想好我就接着说了：那三句不要了', () async {
      api.wait = const Duration(milliseconds: 80);
      api.reply = (j) => isNext(j) ? '甲甲\n乙乙\n丙丙' : '答';
      AiAgent.I.newChat();
      await AiAgent.I.send('一');
      final first = AiAgent.I.cur!.msgs.last;
      expect(AiAgent.I.nexting(first), true);
      await AiAgent.I.send('二');
      expect(AiAgent.I.nexting(first), false);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(first.next, isEmpty);
      expect(AiAgent.I.cur!.msgs.last.next, hasLength(3));
    });

    test('关了开关、答到一半点停、出错：都不冒', () async {
      await Store.I.setFlag(AiNext.key, false);
      AiAgent.I.newChat();
      await AiAgent.I.send('一');
      expect(AiAgent.I.nexting(AiAgent.I.cur!.msgs.last), false);
      expect(api.got, hasLength(1));
      await Store.I.setFlag(AiNext.key, true);
      api.reply = (_) => null;
      await AiAgent.I.send('二');
      expect(AiAgent.I.cur!.msgs.last.role, 'error');
      expect(api.got, hasLength(2));
    });

    test('一次大约多少 token：设置页上写的数是照这个来的', () async {
      api.reply = (j) => isNext(j) ? '甲甲\n乙乙\n丙丙' : '答' * 3000;
      AiAgent.I.newChat();
      await AiAgent.I.send('问' * 500);
      await until(() => AiAgent.I.cur!.msgs.last.next.isNotEmpty);
      final n = AiUsage.estimate(
        (api.got[1]['messages'] as List).map((m) => m['content']).join(),
      );
      // ignore: avoid_print
      print('最多带 $n token');
      expect(n, lessThan(2800));
    });
  });

  group('隔天推荐', () {
    late AiDaily d;
    setUp(() {
      d = AiDaily.test();
      AiDaily.feed = () async => [for (var i = 1; i < 12; i++) vid(i)];
      AiDaily.taste = null;
      api.reply = (_) => '3|讲得细，还有实验\n1|和你在学的对得上\n7|十分钟看懂一件怪事';
    });

    test('头一次用不弹；隔天弹一次，当天不再弹；熬到半夜不算隔天', () async {
      d.enter();
      expect(d.due, false, reason: '头一次');
      now = DateTime(2026, 12, 26, 1, 30);
      d.enter();
      expect(d.due, false, reason: '半夜一点半还是同一天');
      now = DateTime(2026, 12, 26, 9);
      d.enter();
      expect(d.due, true);
      expect(d.gap, 1);
      d.shown();
      expect(d.due, false, reason: '弹过了');
      d.enter();
      expect(d.due, false);
      now = DateTime(2026, 12, 30, 9);
      d.enter();
      expect(d.due, true);
      expect(d.gap, 4);
      await Store.I.setFlag(AiDaily.key, false);
      expect(d.due, false, reason: '设置里关了');
    });

    test('从旧版升上来：看最后一次聊天是哪天', () async {
      AiAgent.I.chats.add(
        AiChat('1', ts: DateTime(2026, 12, 23, 20).millisecondsSinceEpoch),
      );
      d.enter();
      expect(d.due, true);
      expect(d.gap, 2);
    });

    test('没网：这次不弹，当天再进来还会试', () async {
      await Store.I.setStr('aiDay', '{"s":20261224}');
      d.enter();
      AiDaily.feed = () async => throw ApiError(-1, '没网');
      expect(await d.prepare(), false);
      d.enter();
      expect(d.due, true);
      AiDaily.feed = () async => [for (var i = 1; i < 12; i++) vid(i)];
      expect(await d.prepare(), true);
      expect(d.ready, true);
    });

    test('照模型说的挑，理由也用它的；喜好带过去', () async {
      AiDaily.taste = () => '在学物理';
      expect(await d.prepare(), true);
      expect(d.picks.map((p) => p.v.aid), [3, 1, 7]);
      expect(d.picks.first.why, '讲得细，还有实验');
      final j = api.got.single;
      expect(j['model'], 'small');
      expect(jsonEncode(j), contains('在学物理'));
      expect(d.picks.first.ask, contains('BV1xx411c7m3'));
      expect(d.picks.first.ask, contains('先读字幕'));
      // 换三个：推过的不再推
      await d.prepare();
      expect(jsonEncode(api.got[1]), isNot(contains('第 3 个视频')));
    });

    test('模型胡说、出错：按长短挑三个', () async {
      final l = [
        vid(1, d: '30:00'),
        vid(2, d: '3:00'),
        vid(3, d: '10:00'),
        vid(4, d: '11:00'),
      ];
      expect(AiDaily.parse('99|没有这个\n2|\n随便说说', l), isEmpty);
      expect(AiDaily.plain(l).map((p) => p.v.aid), [3, 2, 1]);
      AiDaily.feed = () async => l;
      api.reply = (_) => null;
      expect(await d.prepare(), true);
      expect(d.picks, hasLength(3));
    });

    test('太短太长的、番剧课程、同一个 UP 的都筛掉', () {
      final l = AiDaily.pool(
        [
          vid(1, d: '0:45'),
          vid(2, d: '2:10:00'),
          vid(3, up: 9),
          vid(4, up: 9),
          vid(5, bv: 'pgc:12'),
          vid(6),
          vid(7),
        ],
        skip: {'BV1xx411c7m7'},
      );
      expect(l.map((v) => v.aid), [3, 6]);
      expect(AiDaily.secs('1:02:03'), 3723);
    });
  });

  group('要不要开口', () {
    late WatchBrain b;
    var t = DateTime(2026);
    int run(int secs, Uint8List Function(int s) f, {bool free = true}) {
      var n = 0;
      for (var i = 0; i < secs; i++) {
        t = t.add(const Duration(seconds: 1));
        final p = f(i);
        if (b.see(p, t, free: free) == WatchDo.send) {
          b.sent(p, t);
          n++;
        }
      }
      return n;
    }

    setUp(() => b = WatchBrain(const Duration(seconds: 20)));

    test('画面不动：开头看一次，之后一次都不发', () {
      expect(run(600, (_) => pic(1)), 1);
      expect(b.still(t).inSeconds, greaterThan(590));
    });
    test('每五秒换一个画面：一分钟最多三次，不是六十次', () {
      expect(run(60, (s) => pic(s ~/ 5)), inInclusiveRange(2, 3));
    });
    test('同一个画面里有人一直在动：隔久一点接一句', () {
      expect(run(300, (s) => pic(1, 0.1, s)), inInclusiveRange(4, 5));
    });
    test('正在滑动不拍，停下来才拍；一直不停也不会永远等', () {
      run(1, (_) => pic(1));
      run(30, (_) => pic(1));
      expect(run(3, (s) => pic(10 + s)), 0);
      expect(run(2, (_) => pic(12)), 1);
      run(25, (_) => pic(12));
      expect(run(10, (s) => pic(20 + s)), 1);
    });
    test('没空的时候不发，有空了马上补', () {
      expect(run(30, (s) => pic(s ~/ 5), free: false), 0);
      expect(run(3, (_) => pic(9)), 1);
    });
    test('没话说就越隔越久，理它一句就恢复', () {
      b
        ..quiet()
        ..quiet()
        ..quiet()
        ..quiet();
      expect(b.wait.inSeconds, 80);
      b.talked();
      expect(b.wait.inSeconds, 20);
    });
    test('自己的窗口那块不算：小条冒出来不会当成换了画面', () {
      final a = pic(1), c = pic(1);
      for (var i = 0; i < c.length ~/ 2; i++) {
        c[i] = 0;
      }
      expect(WatchBrain.diff(a, c), 0);
      expect(WatchBrain.diff(pic(1), pic(2)), greaterThan(0.5));
    });
  });

  group('自动看屏', () {
    late Talk t;
    late Eye h;
    late List<AiChat> kept;
    late List<String> learned;

    setUp(() async {
      Store.I.devMode = true;
      await TalkCfg.set('auto', true);
      h = Eye();
      kept = [];
      learned = [];
      t = Talk.test()
        ..onKeep = ((c) async => kept.add(c))
        ..onLearn = ((c, m, a) async => learned.add(m))
        ..start(h);
      const say = ['这个转场绝了', '弹幕在刷泪目诶', '他手上那本是必修二', '雪下得好大啊'];
      api.reply = (j) => say[(api.got.length - 1) % say.length];
    });
    tearDown(() => t.stop());

    /// 过 [s] 秒，每秒看到 [f]
    Future<void> pass(int s, Uint8List Function(int i) f) async {
      for (var i = 0; i < s; i++) {
        now = now.add(const Duration(seconds: 1));
        h.seen?.call(WatchSeen(f(i)));
        if (t.watch.sending) await until(() => !t.watch.sending, '说完');
      }
    }

    test('没在开发者选项里打开，怎么点都开不了', () async {
      await TalkCfg.set('auto', false);
      await t.act('auto');
      expect(h.seen, isNull);
      expect(t.lines.last.text, contains('开发者选项'));
      await TalkCfg.set('auto', true);
      Store.I.devMode = false; // 开发者选项整个关了，也算关
      await t.act('auto');
      expect(h.seen, isNull);
      expect(t.vm().autoOk, false);
    });

    test('每秒看，变了才发；图带着，工具一个不给；不存、不进记忆', () async {
      await t.act('auto');
      expect(t.watch.on, true);
      expect(h.only, true, reason: '默认只在 B站 里看');
      expect(h.side, 540);
      await pass(60, (s) => pic(s ~/ 12));
      expect(t.watch.looks, 60);
      expect(api.got.length, inInclusiveRange(2, 3));
      expect(t.watch.sends, api.got.length);
      final j = api.got.last;
      expect(j['tools'], isNull);
      expect(Api.pics(j), greaterThan(1), reason: '中间留的小图也带上');
      expect(jsonEncode(j), contains('你刚才说过'));
      expect(t.lines.where((l) => l.auto), hasLength(api.got.length));
      await until(() => h.vms.last.autoTxt.contains('看了'), '面板上有数');
      expect(h.vms.last.auto, true);
      expect(kept, isEmpty);
      expect(learned, isEmpty);
      expect(WatchUse.sends, api.got.length);
      expect(WatchUse.today, closeTo(api.got.length * 0.24, 0.001));
    });

    test('画面不动一直不花钱，十分钟自己停，许可还回去', () async {
      await t.watch.start();
      await pass(640, (_) => pic(1));
      expect(api.got, hasLength(1));
      expect(t.watch.on, false);
      expect(h.offs, 1);
      expect(t.lines.last.text, contains('十分钟没动'));
    });

    test('切到别的 App：一张都不拿，十分钟不回来就停', () async {
      await t.watch.start();
      await pass(3, (_) => pic(1));
      final n = h.takes;
      for (var i = 0; i < 599; i++) {
        now = now.add(const Duration(seconds: 1));
        h.seen?.call(const WatchSeen(null, away: true));
      }
      expect(t.watch.on, true);
      expect(t.vm().autoTxt, contains('闭着眼'));
      expect(h.takes, n);
      now = now.add(const Duration(seconds: 5));
      h.seen?.call(const WatchSeen(null, away: true));
      expect(t.watch.on, false);
    });

    test('喵载自己的密码、验证码页开着：不算眼、不发；点眼睛也不看；关了接着看', () async {
      addTearDown(() {
        while (SecretScreen.on.value) {
          SecretScreen.release();
        }
      });
      await t.watch.start();
      SecretScreen.hold();
      await pass(40, (s) => pic(s ~/ 5));
      expect(api.got, isEmpty);
      expect(t.watch.looks, 0);
      expect(h.takes, 0);
      expect(t.vm().autoTxt, contains('密码'));
      await t.act('look', '这是什么');
      expect(h.looks, 0);
      expect(api.got, isEmpty);
      expect(t.lines.last.text, contains('填密码'));
      SecretScreen.release();
      await pass(20, (_) => pic(3));
      expect(api.got, hasLength(1));
    });

    test('不让截的 App：全黑的不发', () async {
      await t.watch.start();
      for (var i = 0; i < 30; i++) {
        now = now.add(const Duration(seconds: 1));
        h.seen!(WatchSeen(Uint8List(0), black: true));
      }
      expect(api.got, isEmpty);
      expect(t.vm().autoTxt, contains('不让截屏'));
    });

    test('长按小球马上停；正在等模型回的那句也不要了', () async {
      api.wait = const Duration(milliseconds: 100);
      await t.watch.start();
      for (var i = 0; i < 3; i++) {
        now = now.add(const Duration(seconds: 1));
        h.seen!(WatchSeen(pic(1)));
      }
      await until(() => api.got.isNotEmpty, '发出去了');
      await t.act('hold');
      expect(t.watch.on, false);
      expect(h.offs, 1);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(t.lines.where((l) => l.who == 'ai'), isEmpty);
      expect(WatchUse.sends, 1, reason: '已经发出去的要算钱');
      expect(WatchUse.inTok, greaterThan(1000));
      // 没在自动看的时候，长按还是看一眼
      await t.act('hold');
      expect(h.looks, 1);
    });

    test('锁屏、通知里点了停：那头说停就停', () async {
      await t.watch.start();
      h.end!('锁屏了，自动看停了');
      await until(() => !t.watch.on);
      expect(t.lines.last.text, '锁屏了，自动看停了');
    });

    test('没话说回 [安静]、说重复的话：都不显示', () async {
      expect(Watch.isPass('[安静]'), true);
      expect(Watch.isPass('【安静】喵～'), true);
      expect(Watch.isPass('安静。'), true);
      expect(Watch.isPass('PASS'), true);
      expect(Watch.isPass('这段好安静啊'), false);
      expect(Watch.same('这个转场也太丝滑了吧', '这个转场太丝滑了'), true);
      expect(Watch.same('这个转场也太丝滑了吧', '弹幕都在刷泪目'), false);
      var n = 0;
      api.reply = (_) => ++n == 1
          ? '这个转场也太丝滑了吧'
          : n == 2
          ? '[安静]'
          : '这个转场太丝滑了';
      await t.watch.start();
      await pass(150, (s) => pic(s ~/ 10));
      expect(n, greaterThanOrEqualTo(3));
      expect(t.lines.where((l) => l.who == 'ai'), hasLength(1));
    });

    test('到了每天的上限就停，今天再点也开不了，明天又能开', () async {
      await TalkCfg.set('autoCap', 50);
      WatchUse.send(400000, 9000); // 49 分
      await t.watch.start();
      expect(t.watch.on, true);
      WatchUse.send(0, 1000);
      await pass(3, (_) => pic(1));
      await until(() => !t.watch.on, '到上限停');
      expect(t.lines.last.text, contains('上限'));
      await t.watch.start();
      expect(t.watch.on, false);
      now = now.add(const Duration(days: 1));
      expect(WatchUse.today, 0);
      await t.watch.start();
      expect(t.watch.on, true);
    });

    test('我说话的时候它先听我的，带着当时的屏幕；接着问不用再点眼睛', () async {
      await t.watch.start();
      await pass(3, (_) => pic(1));
      final n = api.got.length;
      await t.act('send', '这人是谁');
      expect(h.looks, 1);
      final j = api.got[n];
      expect(Api.pics(j), 1);
      final roles = [for (final m in j['messages'] as List) m['role']];
      for (var i = 1; i < roles.length; i++) {
        expect(roles[i], isNot(roles[i - 1]), reason: '$roles');
      }
      expect(jsonEncode(j), contains('自动看屏'));
      expect(jsonEncode(j), contains('这个转场绝了'), reason: '它刚才说的话也记得');
      expect(learned, isEmpty, reason: '看着屏幕聊的不进长记忆');
      // 刚说完歇几秒，不抢话
      final k = api.got.length;
      await pass(4, (s) => pic(30 + s ~/ 2));
      expect(api.got.length, k);
    });

    test('叫它别吵就十分钟不说话，叫它别看了马上停；普通话不会误伤', () async {
      await t.watch.start();
      await pass(3, (_) => pic(1));
      final n = api.got.length;
      await t.act('send', '别吵');
      await pass(120, (s) => pic(s ~/ 6));
      expect(api.got.length, n);
      await pass(500, (s) => pic(s ~/ 6));
      expect(api.got.length, greaterThan(n));
      for (final s in ['安静的图书馆在哪', '这题别看答案怎么做', '不要说话的那个人是谁']) {
        expect(t.watch.obey(s), false, reason: s);
      }
      expect(t.watch.muted, false);
      await t.act('send', '你别看了');
      expect(t.watch.on, false);
    });

    test('模型看不了图：说清楚，马上停；偶尔出错多试两次', () async {
      api.reply = (_) => null;
      api.bad = 400;
      await t.watch.start();
      await pass(3, (_) => pic(1));
      expect(t.watch.on, false);
      expect(t.lines.last.text, contains('看不了图'));
      api
        ..bad = 500
        ..got.clear();
      await t.watch.start();
      await pass(200, (s) => pic(s ~/ 10));
      expect(api.got, hasLength(3));
      expect(t.watch.on, false);
    });

    test('等系统许可的时候关了窗口：不会悄悄开起来', () async {
      h.gate = Completer();
      unawaited(t.watch.start());
      await Future<void>.delayed(Duration.zero);
      expect(t.watch.opening, true);
      await t.stop();
      h.gate!.complete();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(t.watch.on, false);
      expect(h.offs, 1);
    });

    test('十分钟没点眼睛要还许可：自动看着的时候不能还', () async {
      await t.watch.start();
      await t.act('forget');
      expect(h.unlooks, 0);
      expect(t.watch.on, true);
    });

    test('开着念出来：它自己说的也念', () async {
      await TalkCfg.setSay(true);
      await t.watch.start();
      await pass(3, (_) => pic(1));
      expect(h.said.single, contains('这个转场绝了'));
    });

    test('面板看见答完了来要三句；自己接的话不要', () async {
      api.reply = (j) =>
          '${(j['messages'] as List).first['content']}'.contains('替用户想')
          ? '甲甲\n乙乙\n丙丙'
          : '答你了';
      await t.act('send', '讲讲');
      final id = t.lines.last.id;
      expect(h.vms.last.nextOn, true);
      await t.act('next', id);
      expect(h.vms.last.next, ['甲甲', '乙乙', '丙丙']);
      expect(h.vms.last.nextId, id);
      await t.act('send', '甲甲');
      expect(h.vms.last.next, isEmpty);
      t.chime('自己说一句');
      final n = api.got.length;
      await t.act('next', t.lines.last.id);
      expect(api.got.length, n);
    });
  });

  test('钱怎么算：和价目表对得上，话少的比话多的便宜', () {
    expect(WatchUse.fen(1000000, 0), 100);
    expect(WatchUse.fen(0, 1000000), 1000);
    expect(WatchUse.hour(45, 540), lessThan(WatchUse.hour(10, 540)));
    expect(WatchUse.everySecond(540), greaterThan(WatchUse.hour(20, 540) * 10));
    expect(WatchUse.yuan(0.3), '不到 1 分钱');
    expect(WatchUse.yuan(3), '约 3 分钱');
    expect(WatchUse.yuan(42), '约 0.42 元');
    // ignore: avoid_print
    print(
      [
        for (final g in [45, 20, 10])
          for (final s in [540, 720])
            '$g 秒 $s：${WatchUse.yuan(WatchUse.hour(g, s))}',
        '每秒 540：${WatchUse.yuan(WatchUse.everySecond(540))}',
      ].join('\n'),
    );
  });

  test('要护着的存档里有新加的两份', () {
    expect(Keep.names.keys, containsAll(['aiDay', 'talkAuto']));
  });

  test('电脑：灰点、涂掉自己的窗口、认 B站 的窗口标题', () {
    const w = 180, h = 320;
    final d = Uint8List(w * h * 4);
    for (var i = 0; i < d.length; i += 4) {
      d[i] = d[i + 1] = d[i + 2] = (i ~/ 4 ~/ w) < 160 ? 40 : 200;
      d[i + 3] = 255;
    }
    final a = WinFrame(d, w, h).sig(18, 32);
    expect(a.first, closeTo(40, 2));
    expect(a.last, closeTo(200, 2));
    WinFrame.cover(d, w, h, 90, 160, 999, 999);
    final b = WinFrame(d, w, h).sig(18, 32);
    expect(b.last, 0);
    expect(b[17 * 18], closeTo(200, 2));
    expect(WatchBrain.diff(a, b), 0);
    expect(WinEye.isBili('冬至_哔哩哔哩_bilibili - Google Chrome'), true);
    expect(WinEye.isBili('消息中心_哔哩哔哩_bilibili'), false);
    expect(WinEye.isBili('微信'), false);
    final j = WinEye.pack((d, w, h, 0, true));
    expect(j.sublist(0, 2), [0xFF, 0xD8]);
  });
}
