// 有没有网。不问系统：连着 Wi-Fi 也可能上不了网（要登录的 Wi-Fi、路由器断了）。
// 只看 B站 的接口：连不上就当断了，有回音就当通了。
// 断了以后隔一会儿悄悄试一次，通了就说一声：主页更新登录，停在「连不上网络」的页面自己重新加载
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'store.dart';

/// 是不是「网不通」造成的错（和 B站 说不行、登录过期分开）
bool isOffline(Object? e) {
  if (e is DioException) {
    return switch (e.type) {
      DioExceptionType.connectionError ||
      DioExceptionType.connectionTimeout ||
      DioExceptionType.receiveTimeout ||
      DioExceptionType.sendTimeout ||
      DioExceptionType.badCertificate => true,
      DioExceptionType.unknown => isOffline(e.error),
      _ => false,
    };
  }
  // 连到一半断了、要先登录的 Wi-Fi 冒充 B站（证书对不上）
  return e is SocketException ||
      e is HandshakeException ||
      e is HttpException ||
      e is TimeoutException;
}

class Online {
  Online._();
  static final Online I = Online._();

  /// 刚打开时先当通，第一个请求连不上才变
  final ok = ValueNotifier<bool>(true);

  /// 断过又通了一次就加一
  final back = ValueNotifier<int>(0);

  /// 隔多久试一次：刚断试得勤，断久了就慢下来
  static const gaps = [4, 6, 10, 15, 30, 60];

  Future<void> Function()? _probe;
  bool Function() _awake = () => true;
  Timer? _t;
  int _n = 0;
  bool _busy = false;
  DateTime? _okAt;

  /// 主页开着才试。[probe] 随便问 B站 一句；[awake]：切到后台就不试了
  void start(Future<void> Function() probe, {bool Function()? awake}) {
    _probe = probe;
    if (awake != null) _awake = awake;
    if (!ok.value) _arm();
  }

  void stop() {
    _t?.cancel();
    _t = null;
    _probe = null;
  }

  void _arm() {
    if (_probe == null) return;
    _t?.cancel();
    final s = gaps[_n.clamp(0, gaps.length - 1)];
    _n++;
    _t = Timer(Duration(seconds: s), () async {
      if (_awake()) await poke();
      if (!ok.value) _arm();
    });
  }

  /// 马上试一次（切回 App、点「再试一次」时）
  Future<void> poke() async {
    final p = _probe;
    if (p == null || ok.value || _busy) return;
    _busy = true;
    try {
      await p();
    } catch (_) {
      // 还没通，等下一次
    } finally {
      _busy = false;
    }
  }

  /// 别的服务器连不上了，拿不准是不是整个断网：问一句 B站 就知道
  void doubt() {
    final p = _probe;
    if (p == null || !ok.value || _busy) return;
    _busy = true;
    unawaited(p().catchError((Object _) {}).whenComplete(() => _busy = false));
  }

  void lost() {
    if (!ok.value) return;
    // 只通了一小会儿又断（网一阵一阵的）：接着上次的间隔，别又从最勤的开始
    final at = _okAt;
    if (at == null || DateTime.now().difference(at).inSeconds > 60) _n = 0;
    ok.value = false;
    _arm();
  }

  void got() {
    if (ok.value) return;
    _t?.cancel();
    _t = null;
    _okAt = DateTime.now();
    ok.value = true;
    back.value++;
  }

  @visibleForTesting
  void reset() {
    stop();
    _awake = () => true;
    _n = 0;
    _busy = false;
    _okAt = null;
    ok.value = true;
  }

  /// 接到 B站 的请求上。只看 bilibili.com：视频文件在一堆别的服务器上，坏一个不算断网
  static Interceptor get watcher => InterceptorsWrapper(
    onResponse: (r, h) {
      if (_mine(r.requestOptions)) I.got();
      h.next(r);
    },
    onError: (e, h) {
      if (_mine(e.requestOptions)) {
        if (isOffline(e)) {
          I.lost();
        } else if (e.response != null) {
          I.got();
        }
      }
      h.next(e);
    },
  );

  static bool _mine(RequestOptions o) =>
      o.uri.host.endsWith('bilibili.com') || o.uri.host == 'b23.tv';
}

/// 页面要联网才有内容、又加载失败了：网一通自己再来一次。
/// 混进 State，写好 [stuck]（现在是不是停在出错页）和 [again]（重新加载）就行
mixin BackOnline<T extends StatefulWidget> on State<T> {
  bool get stuck;
  void again();

  @override
  void initState() {
    super.initState();
    Online.I.back.addListener(_onBack);
  }

  @override
  void dispose() {
    Online.I.back.removeListener(_onBack);
    super.dispose();
  }

  void _onBack() {
    if (mounted && stuck) again();
  }
}

/// 上次联网时的账号样子（名字、头像、等级）。没网时拿它先进去，网通了马上换成新的。
/// 丢了、坏了都没事：联网时会再拿一份，所以不进 Keep；也不进备份，换设备要重新登录
class LastLogin {
  LastLogin._();
  static const key = 'navLast';

  static Map<String, dynamic>? read() {
    try {
      final j = jsonDecode(Store.I.str(key));
      return j is Map<String, dynamic> ? j : null;
    } catch (_) {
      return null;
    }
  }

  static Future<void> write(Map<String, Object> j) =>
      Store.I.setStr(key, jsonEncode(j));

  static Future<void> clear() => Store.I.setStr(key, '');
}
