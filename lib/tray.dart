// v1.3：电脑版托盘图标（右下角「^」里那只猫）。
//  - 关窗口默认缩到托盘，下载、定时巡检、通知照常跑；设置里可以改成「关窗口 = 退出」
//  - 托盘菜单：打开喵载 / 暂停或继续下载 / 退出
//  - 开机自启动：默认关，设置里打开
import 'dart:io';

import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';

import 'batch.dart';
import 'ff.dart';
import 'store.dart';

class DeskTray with TrayListener, WindowListener {
  DeskTray._();
  static final I = DeskTray._();

  bool get closeToTray => Store.I.flag('closeToTray', true);

  Future<void> init() async {
    try {
      await trayManager.setIcon('assets/tray.ico');
      await trayManager.setToolTip('喵载');
      await _menu();
      trayManager.addListener(this);
      windowManager.addListener(this);
      await windowManager.setPreventClose(true);
    } catch (_) {}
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
    Batch.I.flush(); // 下载列表先存好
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
    } catch (_) {}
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
