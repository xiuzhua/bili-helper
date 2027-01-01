// iPhone 版：切出去、切回来时要做的事。
// 切出去大约半分钟后系统会把喵载整个停住（在放歌就不会），连着的网也一起断。
//  - 切出去时还在下载：头一次说一声，以后不再说
//  - 切回来：把本机中转的口子重新打开，断掉的下载马上接着下
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'batch.dart';
import 'ios_loop.dart';
import 'media.dart';
import 'native.dart';
import 'online.dart';
import 'plat.dart';
import 'store.dart';

class IosLife {
  IosLife._();
  static final IosLife I = IosLife._();

  static const hintKey = 'iosBgHint';

  AppLifecycleListener? _l;
  bool away = false;
  DateTime? _back;

  /// 在外面，或者刚回来：这时候断网多半是系统掐的，不算下载失败
  bool get shaky {
    final b = _back;
    return away || b != null && DateTime.now().difference(b).inSeconds < 90;
  }

  /// Batch.restore 里调一次；别的系统上什么都不做
  void start() {
    if (!Plat.ios || _l != null) return;
    _l = AppLifecycleListener(onStateChange: changed);
  }

  @visibleForTesting
  void reset() {
    _l?.dispose();
    _l = null;
    away = false;
    _back = null;
  }

  void changed(AppLifecycleState s) {
    if (s == AppLifecycleState.paused) {
      away = true;
      _hint();
    } else if (s == AppLifecycleState.resumed && away) {
      away = false;
      _back = DateTime.now();
      unawaited(LoopMedia.I.wake());
      Batch.I.iosBack(online: Online.I.ok.value);
    }
  }

  void _hint() {
    if (!Batch.I.downloading || Store.I.flag(hintKey)) return;
    if (AudioHub.I.active && AudioHub.I.player.playing) return; // 放着歌不会停
    unawaited(Store.I.setFlag(hintKey, true));
    unawaited(
      Native.notifyResult(
        '下载会先停一停',
        'iPhone 上切出去大约半分钟，系统就会让喵载停下。打开喵载会自己接着下；边放歌边下就不会停。',
      ),
    );
  }
}
