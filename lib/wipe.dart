// v1.4：「清空全部数据」。和「退出登录」分开：
//  - 退出登录：让这份登录在 B站 服务器上失效，删本机 Cookie，设置都留着
//  - 清空全部数据：退出登录 + 所有设置、其他账号、AI Key / 对话 / 记忆、插件、WebDAV、
//    记录、草稿、缓存和临时文件全部删掉，App 回到刚装好的样子
// 已经下载到相册 / 音乐 / 下载文件夹里的视频和音乐不删（那是用户自己的文件）。
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'ai.dart';
import 'ai_daily.dart';
import 'api.dart';
import 'batch.dart';
import 'devtools.dart';
import 'local_songs.dart';
import 'memory.dart';
import 'oops.dart';
import 'store.dart';
import 'talk_cfg.dart';
import 'talk_host.dart';
import 'talk_watch.dart';
import 'voice_cfg.dart';
import 'whats_new.dart';

/// 删掉 [dirs] 里的全部内容（目录本身留着）。返回删掉的条目数；单个删不掉的跳过。
/// [only] 给了就只删它说可以的
Future<int> wipeDirContents(
  List<Directory> dirs, {
  bool Function(FileSystemEntity)? only,
}) async {
  var n = 0, left = 0;
  for (final d in dirs) {
    if (!await d.exists()) continue;
    await for (final e in d.list(followLinks: false)) {
      if (only != null && !only(e)) continue;
      try {
        await e.delete(recursive: true);
        n++;
      } catch (_) {
        left++; // 正在被占用的文件（比如系统锁着的）下次再说
      }
    }
  }
  if (left > 0) Oops.note('清空数据', '有 $left 个文件正被占用，这次没删掉');
  return n;
}

Future<void> wipeAllData() async {
  Batch.I.cancelAll();
  await TalkCtl.close(); // 悬浮窗关掉：图、麦克风、单独填的 Key 都不留
  AiAgent.I.forgetAll();
  await BiliApi.I.logout(); // 先注销服务器上的登录，再删本机 Cookie
  await Store.I.wipeAll();
  await WhatsNew.markFresh(); // v1.7.2：和刚装好一样，再给一次新手教程
  await LocalSongs.I.forget(); // 只忘掉扫到了哪些，歌的文件不动
  AiMemory.I.forget();
  AiDaily.I.forget(); // 今天挑好的三个视频
  WatchUse.reset(); // 自动看屏花了多少的数
  AiConfig.current = AiConfig(); // 内存里的 Key 也扔掉
  await TalkCfg.load(); // 存档已经空了，读一遍就是全忘掉
  await VoiceSet.load();
  final dirs = <Directory>[], temps = <Directory>[];
  try {
    dirs.add(
      await getApplicationSupportDirectory(),
    ); // Cookie、AI 图片、分段、歌词、字体、崩溃记录
  } catch (_) {}
  try {
    // 安卓上手挑的歌另留了一份在喵载自己的文件夹里（原来的那首不动）
    if (Platform.isAndroid) dirs.add(Directory(await LocalSongs.keepDir()));
  } catch (_) {}
  try {
    temps.add(await getTemporaryDirectory());
    if (Platform.isIOS) temps.add(Directory.systemTemp); // iPhone 有两个临时目录
  } catch (_) {}
  await wipeDirContents(dirs);
  await wipeDirContents(temps, only: CacheInfo.ours);
}
