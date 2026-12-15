import 'dart:convert';
import 'dart:typed_data';

import 'package:bili_helper/danmaku.dart';
import 'package:flutter_test/flutter_test.dart';

// 手搓一点 protobuf，用来测解码
List<int> _varint(int v) {
  final out = <int>[];
  while (v >= 0x80) {
    out.add((v & 0x7f) | 0x80);
    v >>= 7;
  }
  out.add(v);
  return out;
}

List<int> _vf(int field, int v) => [..._varint(field << 3), ..._varint(v)];
List<int> _bf(int field, List<int> b) => [
  ..._varint(field << 3 | 2),
  ..._varint(b.length),
  ...b,
];
List<int> _sf(int field, String s) => _bf(field, utf8.encode(s));

List<int> _elem({
  int ms = 0,
  int mode = 1,
  int color = 0xffffff,
  String text = '',
  String id = '',
}) => [
  ..._vf(1, 123456789012),
  ..._vf(2, ms),
  ..._vf(3, mode),
  ..._vf(4, 25),
  ..._vf(5, color),
  ..._sf(6, 'abcd1234'),
  if (text.isNotEmpty) ..._sf(7, text),
  ..._vf(8, 1700000000),
  ..._vf(9, 5),
  // 没见过的字段要能跳过
  ..._sf(20, 'unknown'),
  if (id.isNotEmpty) ..._sf(12, id),
];

void main() {
  test('分段 protobuf 解码', () {
    final data = Uint8List.fromList([
      ..._bf(1, _elem(ms: 1500, text: '前方高能', id: '998877')),
      ..._bf(1, _elem(ms: 61000, mode: 5, color: 0xff0000, text: '顶部')),
      ..._bf(1, _elem(ms: 3000)), // 没内容的丢掉
      ..._vf(2, 7), // 外层其他字段跳过
    ]);
    final list = parseDmSeg(data);
    expect(list.length, 2);
    expect(list[0].t, 1.5);
    expect(list[0].text, '前方高能');
    expect(list[0].id, '998877');
    expect(list[0].midHash, 'abcd1234');
    expect(list[0].ctime, 1700000000);
    expect(list[1].isTop, isTrue);
    expect(list[1].color, 0xff0000);
    expect(list[1].id, '123456789012');
  });

  test('XML 解析和导出能来回', () {
    const xml =
        '<?xml version="1.0" encoding="UTF-8"?><i><chatid>1</chatid>'
        '<d p="12.5,1,25,16777215,1700000000,0,abcd,111,5">a &amp; b &lt;3</d>'
        '<d p="3.0,4,36,255,1700000001,0,ef,222,0">底部</d>'
        '<d p="bad">坏的</d></i>';
    final list = parseDmXml(xml);
    expect(list.length, 2);
    expect(list[0].text, 'a & b <3');
    expect(list[0].t, 12.5);
    expect(list[1].isBottom, isTrue);
    expect(list[1].size, 36);
    final again = parseDmXml(dmToXml(list, cid: 42));
    expect(again.map((d) => d.text), list.map((d) => d.text));
    expect(again.map((d) => d.mode), list.map((d) => d.mode));
    expect(dmToXml(list, cid: 42), contains('<chatid>42</chatid>'));
  });

  test('ASS 时间和转义', () {
    expect(assTime(0), '0:00:00.00');
    expect(assTime(3661.256), '1:01:01.26');
    expect(
      assText(
        r'a{b}\c'
        '\n2',
      ),
      r'a｛b｝＼c\N2',
    );
  });

  test('ASS 输出：滚动 / 顶部 / 底部 / 脚本弹幕', () {
    final list = [
      const Dm(t: 1, text: '滚动一'),
      const Dm(t: 1, text: '滚动二'),
      const Dm(t: 2, text: '顶部', mode: 5, color: 0x00ff00),
      const Dm(t: 3, text: '底部', mode: 4),
      const Dm(t: 4, text: '[脚本]', mode: 7),
    ];
    final ass = dmToAss(list, title: '测试');
    expect(ass, contains('[Script Info]'));
    expect(ass, contains('PlayResX: 1920'));
    final events = ass
        .split('\n')
        .where((l) => l.startsWith('Dialogue:'))
        .toList();
    expect(events.length, 4); // 脚本弹幕转不了
    expect(events.where((l) => l.contains(r'\move(')).length, 2);
    // 同一时刻的两条滚动弹幕不能在同一行
    final ys = events
        .where((l) => l.contains(r'\move('))
        .map((l) => RegExp(r'\\move\([^,]+,([^,]+),').firstMatch(l)!.group(1))
        .toSet();
    expect(ys.length, 2);
    expect(events.any((l) => l.contains(r'\an8') && l.contains('顶部')), isTrue);
    expect(events.any((l) => l.contains(r'\an2') && l.contains('底部')), isTrue);
    expect(events.any((l) => l.contains('&H00FF00&')), isTrue); // 绿色 BGR
    expect(ass, isNot(contains('&sh')));
  });

  test('ASS：满屏时丢掉放不下的', () {
    final many = [for (var i = 0; i < 200; i++) Dm(t: 1, text: '刷屏$i')];
    final kept = dmToAss(
      many,
      o: const AssOpts(dropOverflow: true),
    ).split('\n').where((l) => l.startsWith('Dialogue:')).length;
    final all = dmToAss(
      many,
    ).split('\n').where((l) => l.startsWith('Dialogue:')).length;
    expect(all, 200);
    expect(kept, lessThan(200));
    expect(kept, greaterThan(0));
  });
}
