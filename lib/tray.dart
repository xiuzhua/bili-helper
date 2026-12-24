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
import 'win.dart';
import 'win_state.dart';
import 'desk_shell.dart';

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

  /// 开着自动启动的话，每次打开重写一遍：文件夹挪过地方、以前写的不带 --tray，都能改对
  Future<void> refreshAutoStart() async {
    if (Store.I.flag('autoStart', false)) await setAutoStart(true);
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

  Future<void> show() => Win.show();

  /// 退出、关机前都要做的：记下是正常关的、下载列表存好、不留 ffmpeg.exe 在后台
  void wrapUp() {
    CrashWatch.mark(false); // v1.8：自己退出的，不算闪退
    try {
      Batch.I.flush();
    } catch (e) {
      Oops.note('电脑版', '退出时下载列表没存好', e);
    }
    Ff.killAll();
  }

  Future<void> quit() async {
    wrapUp();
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
              // --tray：开机时安静待在右下角，不弹窗口
              '/d', '"${Platform.resolvedExecutable}" --tray', '/f',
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
    await WinWatch.I.keep();
    if (closeToTray) {
      await windowManager.hide();
      // 第一次关窗口时说一声，不然会以为已经退出了
      if (!Store.I.flag('trayTold', false)) {
        await Store.I.setFlag('trayTold', true);
        await DeskShell.notify(
          '喵载还开着',
          '缩到右下角了，下载和音乐接着跑。真要退出：右键那只猫，点「退出」',
          onTap: show,
        );
      }
    } else {
      await quit();
    }
  }
}
