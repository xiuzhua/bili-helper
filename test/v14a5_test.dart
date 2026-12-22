import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:bili_helper/audio_cache.dart';
import 'package:bili_helper/pages/image_viewer.dart';

void main() {
  test('边听边存：超过上限先删最久没听的', () async {
    final d = await Directory.systemTemp.createTemp('ac');
    AudioCache.testDir = d;
    final now = DateTime.now();
    for (var i = 0; i < 3; i++) {
      final f = File('${d.path}/${AudioCache.name('BV$i', i)}');
      await f.writeAsBytes(List.filled(100, 1));
      await f.setLastModified(now.subtract(Duration(minutes: 10 - i)));
    }
    await File('${d.path}/x.m4a.part').writeAsBytes([1]);
    await AudioCache.trim(250);
    final left = d.listSync().map((e) => e.path.split('/').last).toSet();
    expect(left.contains(AudioCache.name('BV0', 0)), false); // 最旧的删了
    expect(left.contains(AudioCache.name('BV2', 2)), true);
    expect(left.contains('x.m4a.part'), true); // 正在下的不动
    await AudioCache.clear();
    expect(d.listSync(), isEmpty);
    await d.delete(recursive: true);
  });

  testWidgets('看图：往下一拉就关，拉得少会弹回去', (t) async {
    await t.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) => TextButton(
            onPressed: () => openImages(c, ['/nope.jpg'], 0),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    expect(find.byType(ImageViewer), findsOneWidget);
    // 拉一点点：不关
    await t.dragFrom(const Offset(400, 300), const Offset(0, 60));
    await t.pumpAndSettle();
    expect(find.byType(ImageViewer), findsOneWidget);
    // 横着拉：不关
    await t.dragFrom(const Offset(400, 300), const Offset(200, 100));
    await t.pumpAndSettle();
    expect(find.byType(ImageViewer), findsOneWidget);
    // 往下拉够了：关
    await t.dragFrom(const Offset(400, 300), const Offset(0, 200));
    await t.pumpAndSettle();
    expect(find.byType(ImageViewer), findsNothing);
  });
}
