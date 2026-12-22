// v1.5：用手机流量时怎么下载。先问我 / 照常下载 / 只用 Wi-Fi。
// 从 Wi-Fi 换到流量时先把下载停下（半成品留着），「先问我」会问要不要继续用流量；连回 Wi-Fi 自动接着下。
// 思路参考 link-downloader 的「用移动数据时」，代码是自己写的。
import 'dart:async';

import 'batch.dart';
import 'native.dart';
import 'store.dart';

enum NetMode { ask, go, wifi }

class NetGuard {
  NetGuard._();
  static final NetGuard I = NetGuard._();

  static NetMode get mode => NetMode.values.firstWhere(
    (m) => m.name == Store.I.str('dlCellular', 'ask'),
    orElse: () => NetMode.ask,
  );
  static Future<void> setMode(NetMode m) =>
      Store.I.setStr('dlCellular', m.name);

  static String label(NetMode m) => switch (m) {
    NetMode.ask => '先问我',
    NetMode.go => '照常下载',
    NetMode.wifi => '只用 Wi-Fi',
  };

  static String desc(NetMode m) => switch (m) {
    NetMode.ask => '换到流量时先停下所有下载，问你要不要继续用流量；连上 Wi-Fi 自动继续',
    NetMode.go => '用流量也照样下，不停不问',
    NetMode.wifi => '用流量时下载都停着，连上 Wi-Fi 再自动继续',
  };

  /// 查网络用的（测试里换成假的）
  Future<bool> Function() metered = Native.metered;

  /// 这次连着流量时已经说过「继续用流量下」（回到 Wi-Fi 后作废）
  bool okOnCellular = false;

  /// 因为流量停下的任务
  Set<int> heldIds = {};

  /// 「先问我」时要问用户（main 里接成对话框）；返回 true = 继续用流量
  Future<bool> Function()? onAsk;

  bool _asking = false;
  Timer? _t;

  void start() {
    _t ??= Timer.periodic(const Duration(seconds: 20), (_) => check());
  }

  /// 看一眼网络：该停就停、该继续就继续
  Future<void> check({Batch? batch}) async {
    final b = batch ?? Batch.I;
    final m = mode;
    final cell = await metered();
    if (!cell) {
      okOnCellular = false;
      if (heldIds.isNotEmpty) {
        final ids = heldIds;
        heldIds = {};
        b.resumeIds(ids);
      }
      return;
    }
    if (m == NetMode.go || okOnCellular || !b.downloading) return;
    heldIds = {...heldIds, ...b.pauseForNet('用的是流量，等 Wi-Fi')};
    if (m == NetMode.ask && !_asking && onAsk != null) {
      _asking = true;
      try {
        final go = await onAsk!();
        if (go) {
          okOnCellular = true;
          final ids = heldIds;
          heldIds = {};
          b.resumeIds(ids);
        }
      } finally {
        _asking = false;
      }
    }
  }

  /// 刚加下载时：用流量又是「先问我」就问一句。返回 false = 先别下（任务加进去等 Wi-Fi）
  Future<bool> beforeAdd() async {
    final m = mode;
    if (m == NetMode.go || okOnCellular) return true;
    if (!await metered()) return true;
    if (m == NetMode.wifi) return false;
    final ask = onAsk;
    if (ask == null) return true;
    final go = await ask();
    if (go) okOnCellular = true;
    return go;
  }
}
