// v1.3：电脑版托盘图标（右下角「^」里那只猫）。
//  - 关窗口默认缩到托盘，下载、定时巡检、通知照常跑；设置里可以改成「关窗口 = 退出」
//  - 托盘菜单：打开喵载 / 暂停或继续下载 / 退出
//  - 开机自启动：默认关，设置里打开
import 'dart:io';

import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';

import 'batch.dart';
import 'crash_watch.dart';
import 'ff.dart';
import 'oops.dart';
import 'store.dart';

class DeskTray with TrayListener, WindowListener {
  DeskTray._();
  static final I = DeskTray._();

  bool get closeToTray {
    try {
      return Store.I.flag('closeToTray', true);
    } catch (_) {
      return false; // v1.8：设置都打不开时，关窗口就是退出，不然关不掉
    }
  }

  bool _on = false;

  /// 已经弄好了就不重复来（重复听的话，关一次窗口会当成关两次）
  Future<void> init() async {
    if (_on) return;
    try {
      await trayManager.setIcon('assets/tray.ico');
      await trayManager.setToolTip('喵载');
      await _menu();
      trayManager.addListener(this);
      windowManager.addListener(this);
      await windowManager.setPreventClose(true);
      _on = true;
    } catch (e) {
      Oops.note('电脑版', '托盘图标没做出来，关窗口会直接退出', e);
    }
  }

  Future<void> _menu() => trayManager.setContextMenu(
    Menu(
      items: [
        MenuItem(key: 'open', label: '打开喵载'),
        MenuItem.separator(),
        MenuItem(key: 'pause', label: '暂停全部下载'),
        MenuItem(key: 'resume', label: '继续下载'),
        MenuItem.separator(),
        MenuItem(key: 'quit', label: '退出'),
      ],
    ),
  );

  Future<void> show() async {
    await windowManager.show();
    await windowManager.focus();
  }

  Future<void> quit() async {
    CrashWatch.mark(false); // v1.8：自己退出的，不算闪退
    try {
      Batch.I.flush(); // 下载列表先存好
    } catch (e) {
      Oops.note('电脑版', '退出时下载列表没存好', e);
    }
    Ff.killAll(); // 别留 ffmpeg.exe 在后台
    await windowManager.setPreventClose(false);
    await trayManager.destroy();
    await windowManager.destroy();
  }

  Future<void> setAutoStart(bool on) async {
    try {
      // 写当前用户的「启动」注册表项（HKCU\...\Run），不需要管理员权限
      const key = r'HKCU\Software\Microsoft\Windows\CurrentVersion\Run';
      final r = on
          ? await Process.run('reg', [
              'add', key, '/v', 'MiaoZai', '/t', 'REG_SZ', //
              '/d', '"${Platform.resolvedExecutable}"', '/f',
            ])
          : await Process.run('reg', ['delete', key, '/v', 'MiaoZai', '/f']);
      if (on && r.exitCode != 0) return;
      await Store.I.setFlag('autoStart', on);
    } catch (e) {
      Oops.note('电脑版', '开机自动启动没改成', e);
    }
  }

  @override
  void onTrayIconMouseDown() => show();

  @override
  void onTrayIconRightMouseDown() => trayManager.popUpContextMenu();

  @override
  void onTrayMenuItemClick(MenuItem item) {
    switch (item.key) {
      case 'open':
        show();
      case 'pause':
        Batch.I.pauseDownloads();
      case 'resume':
        Batch.I.resumePaused();
      case 'quit':
        quit();
    }
  }

  @override
  void onWindowClose() async {
    if (closeToTray) {
      await windowManager.hide();
    } else {
      await quit();
    }
  }
}
