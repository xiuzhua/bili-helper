import 'dart:convert';
import 'dart:io';

import 'package:bili_helper/secure_cookie.dart';
import 'package:flutter_test/flutter_test.dart';

// 假的加解密：base64 外面再包一层 "E:" + 反转，够检查「落盘的不是明文」
Future<String> _enc(String b64) async => 'E:${b64.split('').reversed.join()}';
Future<String> _dec(String s) async {
  if (!s.startsWith('E:')) throw const FormatException('坏数据');
  return s.substring(2).split('').reversed.join();
}

void main() {
  late Directory tmp;
  setUp(() async => tmp = await Directory.systemTemp.createTemp('bh_cookie_'));
  tearDown(() async {
    try {
      await tmp.delete(recursive: true);
    } catch (_) {}
  });

  test('读写往返，落盘不是明文', () async {
    final logs = <String>[];
    final s = SecureFileStorage(
      '${tmp.path}/enc',
      encrypt: _enc,
      decrypt: _dec,
      onLog: logs.add,
    );
    await s.init(true, false);
    await s.write('.domains', '{"SESSDATA":"secret-value"}');
    expect(await s.read('.domains'), '{"SESSDATA":"secret-value"}');
    final raw = await File('${tmp.path}/enc/ie0_ps1/.domains').readAsString();
    expect(raw.contains('secret'), isFalse);
    expect(File('${tmp.path}/enc/ie0_ps1/.domains.tmp').existsSync(), isFalse);
    await s.delete('.domains');
    expect(await s.read('.domains'), isNull);
  });

  test('旧明文目录自动迁移并删除', () async {
    final old = Directory('${tmp.path}/cookies/ie0_ps1')
      ..createSync(recursive: true);
    File('${old.path}/.index').writeAsStringSync('["bilibili.com"]');
    File('${old.path}/.domains').writeAsStringSync('{"k":"SESSDATA=abc"}');
    final logs = <String>[];
    final s = SecureFileStorage(
      '${tmp.path}/cookies_enc/',
      encrypt: _enc,
      decrypt: _dec,
      legacyDir: '${tmp.path}/cookies/',
      onLog: logs.add,
    );
    await s.init(true, false);
    expect(Directory('${tmp.path}/cookies').existsSync(), isFalse);
    expect(await s.read('.index'), '["bilibili.com"]');
    expect(await s.read('.domains'), '{"k":"SESSDATA=abc"}');
    expect(logs.single, contains('迁移 2 个'));
  });

  test('解不开的文件当作没登录并删掉', () async {
    final logs = <String>[];
    final s = SecureFileStorage(
      tmp.path,
      encrypt: _enc,
      decrypt: _dec,
      onLog: logs.add,
    );
    await s.init(false, true);
    final f = File('${tmp.path}/ie1_ps0/bad')
      ..writeAsStringSync(base64Encode([1, 2, 3]));
    expect(await s.read('bad'), isNull);
    expect(f.existsSync(), isFalse);
    expect(logs.single, contains('重新登录'));
  });

  test('deleteAll 清空当前子目录', () async {
    final s = SecureFileStorage(tmp.path, encrypt: _enc, decrypt: _dec);
    await s.init(true, true);
    await s.write('a', '1');
    await s.write('b', '2');
    await s.deleteAll(['a', 'b']);
    expect(await s.read('a'), isNull);
    expect(Directory('${tmp.path}/ie1_ps1').existsSync(), isFalse);
    await s.write('c', '3'); // 删完还能接着写
    expect(await s.read('c'), '3');
  });
}
