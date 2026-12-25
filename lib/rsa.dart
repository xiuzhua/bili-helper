// 只用公钥加密的一小段 RSA。两处要用，都是 B站 网页自己的做法：
//  - 密码登录：盐 + 密码，用 B站 当场给的公钥加密（PKCS#1 v1.5）再发出去
//  - 自动续期：把时间戳加密成一段网址（OAEP，SHA-256）
// 照 RFC 8017 第 7 节写的，测试里拿 openssl 解开对过。为这点事不值得再加一个依赖包。
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

class RsaPub {
  final BigInt n, e;
  final int size; // 模数占几个字节
  RsaPub(this.n, this.e) : size = (n.bitLength + 7) >> 3;

  /// 读 PEM（-----BEGIN PUBLIC KEY-----，也认 RSA PUBLIC KEY）
  factory RsaPub.pem(String pem) {
    final b64 = pem
        .split(RegExp(r'[\r\n]+'))
        .where((l) => !l.startsWith('-----'))
        .join()
        .replaceAll(RegExp(r'\s'), '');
    var d = _Der(base64Decode(b64)).seq();
    // 外面那层：算法名 + 一段比特，里面才是 n 和 e
    if (d.peek == 0x30) {
      d.skip();
      final bits = d.take(0x03);
      d = _Der(Uint8List.sublistView(bits, 1)).seq();
    }
    return RsaPub(_big(d.take(0x02)), _big(d.take(0x02)));
  }

  Uint8List _raw(Uint8List block) => _bytes(_big(block).modPow(e, n), size);

  /// PKCS#1 v1.5
  Uint8List encryptV15(List<int> msg, {Random? rnd}) {
    final r = rnd ?? Random.secure();
    if (msg.length > size - 11) throw ArgumentError('内容太长，这把钥匙装不下');
    final b = Uint8List(size)..[1] = 2;
    final end = size - msg.length - 1;
    for (var i = 2; i < end; i++) {
      b[i] = 1 + r.nextInt(255); // 不能有 0
    }
    b.setAll(end + 1, msg);
    return _raw(b);
  }

  /// OAEP，两处都用 SHA-256，没有标签
  Uint8List encryptOaep(List<int> msg, {Random? rnd}) {
    final r = rnd ?? Random.secure();
    const h = 32;
    if (msg.length > size - 2 * h - 2) throw ArgumentError('内容太长，这把钥匙装不下');
    final db = Uint8List(size - h - 1)
      ..setAll(0, sha256.convert(const []).bytes)
      ..[size - h - 2 - msg.length] = 1;
    db.setAll(db.length - msg.length, msg);
    final seed = Uint8List.fromList([
      for (var i = 0; i < h; i++) r.nextInt(256),
    ]);
    _xor(db, _mgf(seed, db.length));
    _xor(seed, _mgf(db, h));
    return _raw(
      Uint8List(size)
        ..setAll(1, seed)
        ..setAll(1 + h, db),
    );
  }

  static void _xor(Uint8List a, List<int> b) {
    for (var i = 0; i < a.length; i++) {
      a[i] ^= b[i];
    }
  }

  static List<int> _mgf(List<int> seed, int len) {
    final out = <int>[];
    for (var i = 0; out.length < len; i++) {
      out.addAll(
        sha256.convert([
          ...seed,
          i >> 24,
          i >> 16 & 255,
          i >> 8 & 255,
          i & 255,
        ]).bytes,
      );
    }
    return out;
  }

  static BigInt _big(List<int> b) {
    var v = BigInt.zero;
    for (final x in b) {
      v = v << 8 | BigInt.from(x);
    }
    return v;
  }

  static Uint8List _bytes(BigInt v, int len) {
    final out = Uint8List(len);
    for (var i = len - 1; i >= 0; i--) {
      out[i] = (v & BigInt.from(255)).toInt();
      v >>= 8;
    }
    return out;
  }
}

/// 够读一把公钥的 DER
class _Der {
  final Uint8List b;
  int _i = 0;
  _Der(this.b);

  int get peek => _i < b.length ? b[_i] : -1;

  Uint8List _next() {
    if (_i + 2 > b.length) throw const FormatException('公钥不完整');
    var n = b[_i + 1];
    _i += 2;
    if (n > 0x80) {
      var k = n & 0x7f;
      n = 0;
      if (k > 4 || _i + k > b.length) throw const FormatException('公钥不完整');
      while (k-- > 0) {
        n = n << 8 | b[_i++];
      }
    }
    if (_i + n > b.length) throw const FormatException('公钥不完整');
    return Uint8List.sublistView(b, _i, _i += n);
  }

  void skip() => _next();

  Uint8List take(int tag) {
    if (peek != tag) throw const FormatException('不是认识的公钥');
    return _next();
  }

  _Der seq() => _Der(take(0x30));
}
