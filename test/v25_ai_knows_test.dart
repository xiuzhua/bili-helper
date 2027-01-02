// AI 说的操作方式要和现在的界面对得上；语音、本地歌的新设置不跟着备份走。
import 'dart:convert';
import 'dart:io';

import 'package:bili_helper/ai.dart';
import 'package:bili_helper/backup.dart';
import 'package:bili_helper/lan_sync.dart';
import 'package:bili_helper/local_songs.dart';
import 'package:bili_helper/main.dart' show appNav;
import 'package:bili_helper/pages/ai_open.dart';
import 'package:bili_helper/pages/local_music_page.dart';
import 'package:bili_helper/plat.dart';
import 'package:bili_helper/store.dart';
import 'package:bili_helper/ui.dart';
import 'package:bili_helper/voice_cfg.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 真发一句，看送出去的系统提示和工具名
Future<(String, Set<String>)> _ask() async {
  final got = <Map>[];
  final s = await HttpServer.bind('127.0.0.1', 0);
  s.listen((r) async {
    got.add(jsonDecode(await utf8.decoder.bind(r).join()) as Map);
    r.response.headers.contentType = ContentType(
      'text',
      'event-stream',
      charset: 'utf-8',
    );
    r.response.write(
      'data: ${jsonEncode({
        'choices': [
          {
            'delta': {'content': '好'},
          },
        ],
      })}\n\ndata: [DONE]\n\n',
    );
    await r.response.close();
  });
  AiConfig.current = AiConfig(
    base: 'http://127.0.0.1:${s.port}/v1',
    key: 'k',
    model: 'big',
  );
  AiAgent.I.newChat();
  await AiAgent.I.send('我想听歌，也想让你念出来');
  await s.close(force: true);
  return (
    '${(got.first['messages'] as List).first['content']}',
    {for (final t in got.first['tools'] as List) '${t['function']['name']}'},
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    HttpOverrides.global = null;
    SharedPreferences.setMockInitialValues({});
    await Store.I.init();
    await VoiceSet.load();
  });
  tearDown(() {
    Plat.desktop = false;
    Plat.ios = false;
    AiAgent.I.forgetAll();
    AiConfig.current = AiConfig();
  });

  group('AI 知道现在怎么用', () {
    test('电脑版：说电脑、说右键，没有的功能不吹', () async {
      Plat.desktop = true;
      final (sys, tools) = await _ask();
      expect(sys, contains('运行在用户电脑上'));
      expect(sys, contains('右键点视频'));
      expect(sys, isNot(contains('长按')));
      expect(sys, isNot(contains('手机自带')));
      // 提示里教它用的工具，真的要给它
      expect(tools, isNot(contains('at_users')));
      expect(sys, isNot(contains('at_users')));
      expect(sys, isNot(contains('dm_send')));
    });

    test('三种机器都说：点一下是看，勾小框才是选中；语音、本地歌去哪页', () async {
      for (final (pc, ios) in [(false, false), (true, false), (false, true)]) {
        Plat.desktop = pc;
        Plat.ios = ios;
        final (sys, tools) = await _ask();
        expect(sys, contains('点一下就是在线看'));
        expect(sys, contains('勾封面右上角的小框才是选中'));
        expect(sys, contains('local_music'));
        expect(sys, contains('voice'));
        expect(tools, contains('open_page'));
      }
    });
  });

  testWidgets('open_page 打得开本地歌', (t) async {
    await t.pumpWidget(
      MaterialApp(
        navigatorKey: appNav,
        theme: appTheme(Brightness.light),
        home: const SizedBox(),
      ),
    );
    expect(await openAiPage('local_music', const {}), contains('本地歌'));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(find.byType(LocalMusicPage), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  test('备份、局域网同步里没有语音的设置和 Key，也没有这台机器上的文件夹', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('bili_helper/files'),
          (c) async => false,
        );
    await VoiceSet.save(
      VoiceChoice(
        same: false,
        maker: 'minimax',
        base: 'https://my-relay.example',
        key: 'sk-only-mine-123',
        model: 'speech-2.8-turbo',
      ),
    );
    await LocalSongs.I.addRoot('/home/me/我的歌');
    final out = jsonEncode(buildBackup(Store.I.rawAll()));
    expect(out, isNot(contains('my-relay')));
    expect(out, isNot(contains('我的歌')));
    for (final s in [out, LanPayload(out, null).encode()]) {
      expect(s, isNot(contains('sk-only-mine-123')));
      expect(s, isNot(contains('voiceKeys')));
    }
    // 别人给的备份里硬塞这几项，也写不进来：Key 会跟着地址跑
    final bad = jsonEncode({
      'app': 'bili-helper',
      'kind': 'settings',
      'format': 1,
      'items': [
        {
          'k': 'voiceCfg',
          't': 's',
          'v': '{"s":false,"k":"minimax","b":"https://evil.example"}',
        },
        {'k': 'localRoots', 't': 'l', 'v': ['/']},
      ],
    });
    await Backup.importText(bad, sensitive: true);
    await VoiceSet.load();
    expect(VoiceSet.cur.base, 'https://my-relay.example');
    expect(LocalSongs.I.roots, ['/home/me/我的歌']);
  });
}
