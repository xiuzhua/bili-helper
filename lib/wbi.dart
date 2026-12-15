// B站 wbi 签名（纯函数，方便离线测试）。算法照 PiliPlus lib/utils/wbi_sign.dart 和 bilibili-API-collect 文档。
import 'dart:convert';

import 'package:crypto/crypto.dart';

const wbiMixinTab = <int>[
  46, 47, 18, 2, 53, 8, 23, 32, 15, 50, 10, 31, 58, 3, 45, 35, //
  27, 43, 5, 49, 33, 9, 42, 19, 29, 28, 14, 39, 12, 38, 41, 13,
];

final _chrFilter = RegExp(r"[!'()*]");

/// img_key + sub_key（各 32 位）→ 32 位 mixin key
String wbiMixinKey(String orig) =>
    String.fromCharCodes(wbiMixinTab.map(orig.codeUnitAt));

/// 从 nav 接口给的图片地址里取文件名（不带扩展名）
String wbiStem(String url) {
  final f = url.substring(url.lastIndexOf('/') + 1);
  final dot = f.indexOf('.');
  return dot < 0 ? f : f.substring(0, dot);
}

/// 给参数加上 wts 和 w_rid
Map<String, Object> wbiSignWith(
  Map<String, Object> p,
  String mixinKey,
  int wts,
) {
  final params = Map<String, Object>.from(p);
  params['wts'] = wts;
  final keys = params.keys.toList()..sort();
  final q = keys
      .map(
        (k) =>
            '${Uri.encodeComponent(k)}=${Uri.encodeComponent(params[k].toString().replaceAll(_chrFilter, ''))}',
      )
      .join('&');
  params['w_rid'] = md5.convert(utf8.encode(q + mixinKey)).toString();
  return params;
}
