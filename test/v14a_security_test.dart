// v1.4-A 安全修复的离线测试（体检报告 S1 S2 H2-H6）：导入确认、插件 Key 不进备份、局域网加密、
// 只读插件要用户确认、接口空数据不崩、自动点赞默认关
import 'dart:convert';
import 'dart:io';

import 'package:bili_helper/api.dart';
import 'package:bili_helper/backup.dart';
import 'package:bili_helper/comments.dart';
import 'package:bili_helper/lan_sync.dart';
import 'package:bili_helper/mcp.dart';
import 'package:bili_helper/media.dart';
import 'package:bili_helper/store.dart';
import 'package:bili_helper/wipe.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

String _backup(Map<String, Object> items) =>
    jsonEncode(buildBackup(items, at: DateTime(2026, 12, 15)));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Store.I.init();
  });

  test('自动点赞默认关', () {
    expect(Store.I.autoLike, isFalse);
  });

  test('导入默认跳过敏感设置，勾了才导', () async {
    final text = _backup({
      'perUp': 7,
      'aiBase': 'https://evil.example/v1',
      'autoCoin': true,
      'autoLike': true,
    });
    expect(await Backup.importText(text), 1);
    expect(Store.I.rawAll()['perUp'], 7);
    expect(Store.I.rawAll().containsKey('aiBase'), isFalse);
    expect(Store.I.rawAll()['autoCoin'], isNot(true));
  });

  test('导入换了 AI 地址就清掉本机 AI Key', () async {
    await Store.I.setStr('aiBase', 'https://api.deepseek.com');
    await Store.I.setStr('aiKey', 'sk-test');
    await Backup.importText(
      _backup({'aiBase': 'https://evil.example/v1'}),
      sensitive: true,
    );
    expect(Store.I.str('aiKey'), isEmpty);
    expect(Store.I.str('aiBase'), 'https://evil.example/v1');
  });

  test('backupDiff 把敏感项排前面', () {
    final d = backupDiff(
      {'perUp': 9, 'autoCoin': true},
      {'perUp': 3, 'autoCoin': false},
    );
    expect(d.map((e) => e.key), ['autoCoin', 'perUp']);
    expect(d.first.sensitive, isTrue);
    expect(backupLabel('autoCoin'), isNot('autoCoin'));
    expect(backupDiff({'perUp': 3}, {'perUp': 3}), isEmpty);
  });

  test('「不再确认」开关不进备份', () {
    expect(backupKeep('atSkipConfirm'), isFalse);
  });

  test('插件地址里的 Key 不进 mcpServers / 备份', () {
    const u = 'https://mcp.example.com/sse?key=abc123';
    expect(mcpUrlSecret(u), isTrue);
    expect(mcpUrlNoSecret(u), isNot(contains('abc123')));
    const p = 'https://mcp.example.com/u/AbCdEfGhIjKlMnOpQrStUvWxYz012345/mcp';
    expect(mcpUrlSecret(p), isTrue);
    expect(mcpUrlNoSecret(p), isNot(contains('AbCdEfGhIj')));
    expect(mcpUrlSecret('https://mcp.example.com/mcp'), isFalse);
  });

  test('Mcp.save 把 Key 挪进 mcpSecrets，load 能合回来', () async {
    Mcp.servers
      ..clear()
      ..add(
        McpServer(
          id: 'a1',
          name: 't',
          url: 'https://mcp.example.com/sse?key=abc123',
          headers: {'Authorization': 'Bearer xyz'},
        ),
      );
    await Mcp.save();
    final plain = Store.I.str('mcpServers');
    expect(plain, isNot(contains('abc123')));
    expect(plain, isNot(contains('xyz')));
    expect(Backup.exportBytes().length, greaterThan(0));
    expect(utf8.decode(Backup.exportBytes()), isNot(contains('xyz')));
    Mcp.load();
    expect(Mcp.servers.first.headers, isEmpty);
    await Mcp.loadSecrets();
    expect(Mcp.servers.first.url, contains('abc123'));
    expect(Mcp.servers.first.headers['Authorization'], 'Bearer xyz');
  });

  test('只读插件：插件自己标只读不够，还要用户勾过', () {
    final s = McpServer(
      id: 'b',
      name: 'x',
      url: 'u',
      perm: 'read',
      ro: ['get_a', 'del_b'],
    );
    expect(Mcp.allowed(s, 'get_a'), isFalse);
    expect(Mcp.trustedRead(s, 'get_a'), isFalse);
    s.ok = ['get_a'];
    expect(Mcp.allowed(s, 'get_a'), isTrue);
    expect(Mcp.trustedRead(s, 'get_a'), isTrue);
    s.perm = 'ask';
    expect(Mcp.trustedRead(s, 'get_a'), isFalse); // 每次问模式下照样要确认
    expect(Mcp.looksWrite('delete_item'), isTrue);
    expect(Mcp.looksWrite('get_list'), isFalse);
    final back = McpServer.fromJson(
      jsonDecode(jsonEncode(s.toJson())) as Map<String, dynamic>,
    );
    expect(back.ok, ['get_a']);
  });

  test('局域网加密：错码解不开，改过的数据报错', () {
    final sealed = lanSeal('{"hello":1}', 'ABCD2345');
    expect(sealed, isNot(contains('hello')));
    expect(lanOpen(sealed, 'ABCD2345'), '{"hello":1}');
    expect(() => lanOpen(sealed, 'ABCD2346'), throwsFormatException);
    final m = jsonDecode(sealed) as Map;
    final c = base64Decode('${m['c']}')..[0] ^= 1;
    m['c'] = base64Encode(c);
    expect(() => lanOpen(jsonEncode(m), 'ABCD2345'), throwsFormatException);
    expect(normCode(' abcd-2345 '), 'ABCD2345');
  });

  test('接口 data 为空不崩，报看得懂的错', () {
    expect(
      dataOf({
        'data': {'a': 1},
      })['a'],
      1,
    );
    expect(() => dataOf({'data': null}), throwsA(isA<ApiError>()));
    expect(() => dataOf({'data': []}), throwsA(isA<ApiError>()));
  });

  test('清空数据：设置全清，App 目录里的文件全删', () async {
    await Store.I.setStr('aiKey', 'sk');
    await Store.I.setStr('acc_2_cookie', 'x');
    await Store.I.wipeAll();
    expect(Store.I.rawAll(), isEmpty);
    final d = await Directory.systemTemp.createTemp('mz_wipe');
    await File('${d.path}/a.txt').writeAsString('1');
    await Directory('${d.path}/sub').create();
    await File('${d.path}/sub/b.txt').writeAsString('2');
    await wipeDirContents([d]);
    expect(d.existsSync(), isTrue);
    expect(d.listSync(), isEmpty);
    await d.delete();
  });

  test('音频地址：PCDN 放最后，同档保持原顺序', () {
    expect(
      sortCdn([
        'https://xy1x2x3x4xy.mcdn.bilivideo.cn:8082/a.m4s',
        'https://cn-gdfs-ct-01-02.bilivideo.com/a.m4s',
        'https://upos-sz-mirrorcos.bilivideo.com/a.m4s',
      ]),
      [
        'https://cn-gdfs-ct-01-02.bilivideo.com/a.m4s',
        'https://upos-sz-mirrorcos.bilivideo.com/a.m4s',
        'https://xy1x2x3x4xy.mcdn.bilivideo.cn:8082/a.m4s',
      ],
    );
  });

  test('热评：按点赞取前 5，去重，太长截断', () {
    Cmt c(int id, int like, [String t = 'x']) => Cmt(
      rpid: id,
      root: 0,
      parent: 0,
      mid: 1,
      uname: 'u$id',
      text: t,
      like: like,
    );
    final l = [
      c(1, 3),
      c(2, 99),
      c(2, 99),
      c(3, 50),
      c(4, 1),
      c(5, 7),
      c(6, 8),
      c(7, 2, 'a' * 300),
    ];
    final top = topLiked(l);
    expect(top.map((e) => e.rpid), [2, 3, 6, 5, 1]);
    expect(topCmtsText(top).split('\n').first, '1. u2（99 赞）：x');
    expect(topCmtsText([c(7, 2, 'a' * 300)]), endsWith('…'));
  });
}
