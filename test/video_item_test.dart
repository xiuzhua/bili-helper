import 'package:bili_helper/api.dart';
import 'package:flutter_test/flutter_test.dart';

VideoItem _v({List<int> cids = const []}) => VideoItem(
      aid: 170001,
      bvid: 'BV17x411w7KC',
      title: '合集第 3 集',
      upMid: 2,
      upName: 'up',
      pubTs: 1700000000,
      cids: cids,
    );

void main() {
  test('没挑分P：json 里不带 cids，读回来还是空', () {
    final j = _v().toJson();
    expect(j.containsKey('cids'), isFalse);
    final back = VideoItem.fromJson(j);
    expect(back.cids, isEmpty);
    expect(back.partKey, '');
  });

  test('挑了分P：json 往返不丢', () {
    final v = _v().withCids([333, 111]);
    final back = VideoItem.fromJson(v.toJson());
    expect(back.cids, [333, 111]);
    expect(back.partKey, '333,111');
    expect(back.aid, 170001);
    expect(back.title, '合集第 3 集');
  });

  test('withCids 不改原对象，清空后等于整个视频', () {
    final v = _v();
    final p = v.withCids([5]);
    expect(v.cids, isEmpty);
    expect(p.cids, [5]);
    expect(p.withCids(const []).partKey, v.partKey);
  });
}
