// v1.3 第三批：互动视频分支、每天用量、局域网同步
import 'dart:convert';
import 'dart:io';

import 'package:bili_helper/api.dart';
import 'package:bili_helper/lan_sync.dart';
import 'package:bili_helper/pages/stein_page.dart';
import 'package:bili_helper/store.dart';
import 'package:bili_helper/usage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Store.I.init();
  });

  test('SteinNode parses choices', () {
    final n = SteinNode.parse({
      'edge_id': 7,
      'title': '岔路口',
      'edges': {
        'questions': [
          {
            'choices': [
              {'id': 11, 'option': '向左', 'cid': 101},
              {'id': 12, 'option': '向右', 'cid': 102},
            ],
          },
        ],
      },
    });
    expect(n.edgeId, 7);
    expect(n.choices.map((c) => c.option), ['向左', '向右']);
    expect(n.choices.last.cid, 102);
  });

  test('skip seen branches, fall back when all seen', () async {
    const cs = [SteinChoice(11, 'a', 1), SteinChoice(12, 'b', 2)];
    await steinMark('BV1', 11);
    expect(steinSeen('BV1'), {11});
    var (shown, all) = steinVisible(cs, steinSeen('BV1'), true);
    expect(shown.map((c) => c.id), [12]);
    expect(all, isFalse);
    await steinMark('BV1', 12);
    (shown, all) = steinVisible(cs, steinSeen('BV1'), true);
    expect(shown.length, 2);
    expect(all, isTrue);
    (shown, _) = steinVisible(cs, {11}, false);
    expect(shown.length, 2);
  });

  test('daily usage adds up and exports', () async {
    final now = DateTime(2026, 12, 14, 10);
    await Usage.add(bytes: 3 << 20, files: 1, at: now);
    await Usage.add(coins: 2, likes: 1, at: now);
    final days = Usage.lastDays(3, now);
    expect(days.length, 3);
    expect(days.last.$1, '2026-12-14');
    expect(days.last.$2.files, 1);
    expect(days.last.$2.coins, 2);
    expect(days.first.$2.bytes, 0);
    final csv = Usage.csv(days);
    expect(csv, contains('2026-12-14,3.0,1,2,1'));
    expect(topUps(['A', 'B', 'A', ' ', 'A', 'B']).first, ('A', 3));
  });

  test('lan payload round trip, pair code, LAN-only hosts', () {
    final p = LanPayload('{"x":1}', {'bvid': 'BV1', 'sec': 30});
    final back = LanPayload.decode(p.encode());
    expect(back.backup, '{"x":1}');
    expect(back.handoff!['sec'], 30);
    expect(() => LanPayload.decode('{"app":"other"}'), throwsFormatException);
    expect(newPairCode(), matches(RegExp(r'^\d{6}$')));
    expect(isLanHostForTest('192.168.1.5'), isTrue);
    expect(isLanHostForTest('10.0.0.2'), isTrue);
    expect(isLanHostForTest('172.20.1.1'), isTrue);
    expect(isLanHostForTest('8.8.8.8'), isFalse);
    expect(isLanHostForTest('example.com'), isFalse);
  });

  test('lan sender serves backup only with the right code', () async {
    final s = LanSender();
    await s.start();
    try {
      await expectLater(
        lanFetch('192.168.0.1:1', '000000'),
        throwsA(anything),
      ); // 不通的地址
      expect(s.port, greaterThan(0));
      expect(s.code.length, 6);
      Future<(int, String)> get(String code) async {
        final c = HttpClient();
        final rq = await c.getUrl(
          Uri.parse('http://127.0.0.1:${s.port}/miaozai?code=$code'),
        );
        final rs = await rq.close();
        final body = await rs.transform(utf8.decoder).join();
        c.close();
        return (rs.statusCode, body);
      }

      expect((await get('999999x')).$1, 403);
      final (st, body) = await get(s.code);
      expect(st, 200);
      expect(LanPayload.decode(body).backup, contains('{'));
    } finally {
      await s.stop();
    }
  });
}
