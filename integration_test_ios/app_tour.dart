// 在 iPhone 模拟器里把真的喵载打开走一圈：每个页面截一张图，再把系统那边的功能挨个试一遍。
// 由 sim_run.py 编好、装上、启动，截图和结果都交给它（模拟器和电脑用的是同一个网）。
//
// 没用 integration_test：那一套会换掉界面的底层、还要从电脑连进来，多两样容易坏的东西。
// 这里跑的就是 lib/main.dart 的 main，和用户打开的一样，只是多了一只手去点。
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:bili_helper/api.dart';
import 'package:bili_helper/batch.dart';
import 'package:bili_helper/ff.dart';
import 'package:bili_helper/gesture/hand_frame.dart';
import 'package:bili_helper/gesture/hand_worker.dart';
import 'package:bili_helper/kit.dart';
import 'package:bili_helper/main.dart' as app;
import 'package:bili_helper/media.dart';
import 'package:bili_helper/pages/ai_chat_page.dart';
import 'package:bili_helper/pages/ai_learn_pages.dart';
import 'package:bili_helper/pages/assist_page.dart';
import 'package:bili_helper/pages/audio_page.dart';
import 'package:bili_helper/pages/backup_page.dart';
import 'package:bili_helper/pages/cache_page.dart';
import 'package:bili_helper/pages/dev_page.dart';
import 'package:bili_helper/pages/dl_stats_page.dart';
import 'package:bili_helper/pages/downloads_page.dart';
import 'package:bili_helper/pages/gaokao_page.dart';
import 'package:bili_helper/pages/gesture_page.dart';
import 'package:bili_helper/pages/guide_page.dart';
import 'package:bili_helper/pages/ios_notes_page.dart';
import 'package:bili_helper/pages/lan_page.dart';
import 'package:bili_helper/pages/login_page.dart';
import 'package:bili_helper/pages/memory_page.dart';
import 'package:bili_helper/pages/player_page.dart';
import 'package:bili_helper/pages/settings_page.dart';
import 'package:bili_helper/pages/share_page.dart';
import 'package:bili_helper/pages/study_page.dart';
import 'package:bili_helper/pages/study_plan_page.dart';
import 'package:bili_helper/pages/subs_page.dart';
import 'package:bili_helper/pages/theme_page.dart';
import 'package:bili_helper/pages/trouble_page.dart';
import 'package:bili_helper/pages/update_page.dart';
import 'package:bili_helper/pages/words_page.dart';
import 'package:bili_helper/store.dart';
import 'package:bili_helper/third_party/just_audio_bg.dart' show MediaItem;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:video_player/video_player.dart';

const _host = String.fromEnvironment(
  'TOUR_HOST',
  defaultValue: 'http://127.0.0.1:8793',
);
const _native = MethodChannel('bili_helper/files');

/// 没过的；[_notes] 是模拟器上可能本来就不行的，只记不算错
final _bad = <String>[];
final _notes = <String>[];

// ---------------- 和电脑那边说话 ----------------

Future<Uint8List> _ask(String path, {String? body}) async {
  final c = HttpClient()..connectionTimeout = const Duration(seconds: 5);
  try {
    final u = Uri.parse('$_host$path');
    final q = body == null ? await c.getUrl(u) : await c.postUrl(u);
    if (body != null) {
      final b = utf8.encode(body);
      q.contentLength = b.length;
      q.add(b);
    }
    final r = await q.close().timeout(const Duration(seconds: 60));
    final b = BytesBuilder(copy: false);
    await r.forEach(b.add);
    if (r.statusCode != 200) throw HttpException('${r.statusCode} $path');
    return b.takeBytes();
  } finally {
    c.close(force: true);
  }
}

Future<void> _say(String s) async {
  debugPrint('[走一圈] $s');
  try {
    await _ask('/log', body: s);
  } catch (_) {} // 电脑那边没听见也接着走
}

var _n = 0;
Future<void> _shot(String name) async {
  final no = '${++_n}'.padLeft(2, '0');
  try {
    await _ask('/shot?name=${Uri.encodeQueryComponent('$no-$name')}');
  } catch (e) {
    await _say('截图「$name」没成：$e');
  }
}

Future<void> _wait(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

/// 等到 [ok]，最多 [sec] 秒
Future<bool> _until(bool Function() ok, {int sec = 10}) async {
  for (var i = 0; i < sec * 5; i++) {
    if (ok()) return true;
    await _wait(200);
  }
  return ok();
}

/// 试一样东西。[f] 返回 null = 好的，不然是哪里不对；[soft]：模拟器上不行不算错
Future<void> _check(
  String name,
  Future<String?> Function() f, {
  bool soft = false,
  int sec = 60,
}) async {
  String? why;
  final t = Stopwatch()..start();
  try {
    why = await f().timeout(Duration(seconds: sec));
  } on TimeoutException {
    why = '$sec 秒没有回话';
  } catch (e) {
    why = '$e';
  }
  if (why == null) {
    await _say('✓ $name（${t.elapsedMilliseconds} 毫秒）');
  } else {
    (soft ? _notes : _bad).add('$name：$why');
    await _say('${soft ? '△' : '✗'} $name：$why');
  }
}

// ---------------- 走一圈 ----------------

Future<void> main() async {
  await runZonedGuarded(
    () async {
      WidgetsFlutterBinding.ensureInitialized();
      final mode = await _ask(
        '/mode',
      ).then(utf8.decode).catchError((Object _) => 'tour');
      await app.main();
      if (mode != 'tour') return; // 第二次打开：只看能不能正常起来
      final old = FlutterError.onError;
      FlutterError.onError = (d) {
        final s = d.exceptionAsString().split('\n').first;
        final net =
            d.library == 'image resource service' ||
            d.exception is SocketException ||
            d.exception is HttpException;
        // 同一个毛病每一帧都会报，记一次就够
        final l = net ? _notes : _bad;
        final line = '界面出错：$s（${d.context ?? ''}）';
        if (l.contains(line)) return;
        l.add(line);
        unawaited(_say('${net ? '△' : '✗'} $line\n${d.stack}'));
        old?.call(d);
      };
      try {
        await _tour(LiveWidgetController(WidgetsBinding.instance));
      } catch (e, s) {
        _bad.add('走到一半停了：$e');
        await _say('✗ 走到一半停了：$e\n$s');
      }
      await _ask(
        '/done',
        body: jsonEncode({'bad': _bad, 'notes': _notes, 'shots': _n}),
      );
    },
    (e, s) {
      final net = e is SocketException || e is HttpException;
      (net ? _notes : _bad).add('没接住的错误：$e');
      unawaited(_say('${net ? '△' : '✗'} 没接住的错误：$e\n$s'));
    },
  );
}

NavigatorState get _nav => app.appNav.currentState!;

bool _has(Finder f) => f.evaluate().isNotEmpty;

/// 屏幕多大（点）
Size get _size {
  final v = WidgetsBinding.instance.platformDispatcher.views.first;
  return v.physicalSize / v.devicePixelRatio;
}

Future<void> _tour(LiveWidgetController t) async {
  Future<bool> tap(Finder f, {int ms = 1200}) async {
    if (!_has(f)) return false;
    await t.tap(f.first, warnIfMissed: false);
    await _wait(ms);
    return true;
  }

  /// 往上滑，看看下面的内容
  Future<void> down(String name) async {
    final size = _size;
    final from = Offset(size.width * 0.5, size.height * 0.7);
    for (var i = 0; i < 2; i++) {
      await t.dragFrom(from, Offset(0, -size.height * 0.5));
      await _wait(300);
    }
    await _wait(500);
    await _shot('$name-往下');
  }

  await _wait(4000);
  await _shot('刚打开');
  if (_has(find.byType(GuidePage))) {
    _nav.pop();
    await _wait(1500);
    await _shot('没登录');
  }
  await _check('不登录进主页', () async {
    await tap(find.textContaining('先不登录'));
    return await _until(() => _has(find.byType(MzDock))) ? null : '没看到底栏';
  });

  // 底栏五个
  Finder dock(String s) =>
      find.descendant(of: find.byType(MzDock), matching: find.text(s));
  for (final s in ['主页', '发现', '听歌', '学习', '任务']) {
    if (!await tap(dock(s), ms: 2000)) _bad.add('底栏没有「$s」');
    await _shot(s);
    await down(s);
  }
  await tap(dock('主页'));

  // 侧栏
  final sc = find.byType(Scaffold).evaluate().map((e) {
    return (e as StatefulElement).state as ScaffoldState;
  });
  final drawer = sc.where((s) => s.hasDrawer).firstOrNull;
  if (drawer != null) {
    drawer.openDrawer();
    await _wait(1000);
    await _shot('侧栏');
    await down('侧栏');
    drawer.closeDrawer();
    await _wait(800);
  }

  // 搜索框和键盘
  if (await tap(find.byTooltip('搜视频 / 粘贴链接'), ms: 2000)) {
    await _shot('搜索和键盘');
    _nav.pop();
    await _wait(1000);
  } else {
    _notes.add('没找到搜索按钮');
  }

  final pages = <(String, Widget)>[
    ('设置', const SettingsPage()),
    ('iPhone 说明', const IosNotesPage()),
    ('登录', const LoginPage()),
    ('已下载', const DownloadsPage()),
    ('外观', const ThemePage()),
    ('AI 模型', const AiSettingsPage()),
    ('AI 工具箱', const AssistHubPage()),
    ('长记忆', const MemoryPage()),
    ('隔空手势', const GesturePage()),
    ('单词', const WordsPage()),
    ('错题', const WrongBookPage()),
    ('高考', const GaokaoPage()),
    ('学习计划', const StudyPlanPage()),
    ('复习音频', const ReviewAudioPage()),
    ('订阅', const SubsPage()),
    ('下载统计', const DlStatsPage()),
    ('备份', const BackupPage()),
    ('局域网同步', const LanPage()),
    ('B站 缓存', const CachePage()),
    ('使用说明', const ManualPage()),
    ('检查更新', const UpdatePage()),
    ('开发者选项', const DevPage()),
    ('遇到问题', const TroublePage()),
  ];
  for (final (name, page) in pages) {
    await _say('打开 $name');
    unawaited(_nav.push(MaterialPageRoute<void>(builder: (_) => page)));
    await _wait(1800);
    await _shot(name);
    await down(name);
    _nav.popUntil((r) => r.isFirst);
    await _wait(600);
  }

  // 横过来、深色、大字
  await _say('横屏');
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.landscapeLeft,
  ]);
  await _wait(2500);
  final wide = _size;
  if (wide.width <= wide.height) _notes.add('没能横过来');
  await _shot('横屏-主页');
  unawaited(
    _nav.push(MaterialPageRoute<void>(builder: (_) => const SettingsPage())),
  );
  await _wait(1500);
  await _shot('横屏-设置');
  _nav.popUntil((r) => r.isFirst);
  // 后面都竖着走。放开以后模拟器会自己又横回去，真手机才看手里怎么拿
  await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  await _wait(2500);

  await _ask('/ui?appearance=dark');
  await _wait(2000);
  await _shot('深色-主页');
  await _ask('/ui?appearance=light');
  await _ask('/ui?content_size=accessibility-large');
  await _wait(2000);
  await _shot('大字-主页');
  await tap(dock('任务'));
  await _shot('大字-任务');
  await tap(dock('主页'));
  await _ask('/ui?content_size=large');
  await _wait(1000);

  await _system();
  final video = await _media(t);
  await _online();

  // 切出去再回来
  await _check('切到别的 App 再回来', () async {
    bool front() =>
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    await _ask('/away');
    if (!await _until(() => !front(), sec: 20)) return '没切出去';
    if (!await _until(front, sec: 30)) return '没回到前台';
    await _wait(1500);
    await _shot('切回来');
    return null;
  }, sec: 90);

  // miaozai:// 链接。系统可能先问「要在喵载里打开吗」，模拟器上没人点，所以不算错
  await _check('miaozai:// 链接', () async {
    _nav.popUntil((r) => r.isFirst);
    await _ask(
      '/openurl?u=${Uri.encodeQueryComponent('miaozai://open?url=${Uri.encodeComponent('看这个 https://www.bilibili.com/video/BV1GJ411x7h7')}')}',
    );
    final ok = await _until(() => _has(find.byType(SharePage)), sec: 12);
    await _shot('链接打开');
    _nav.popUntil((r) => r.isFirst);
    return ok ? null : '没跳到分享页';
  }, soft: true);

  // 下面这几样会盖住喵载，放最后
  await _check('预览文件', () async {
    final why = await _native.invokeMethod<String>('open', {'path': video});
    await _wait(3000);
    await _shot('预览文件');
    return why == '' ? null : '$why';
  });
  await _check('分享文件', () async {
    final why = await _native.invokeMethod<String>('share', {
      'paths': [video],
    });
    await _wait(3000);
    await _shot('分享文件');
    return why == '' ? null : '$why';
  });
  await _check('发通知', () async {
    await _native.invokeMethod('notifyResult', {
      'title': '下好了',
      'text': '测试视频',
      'path': video,
    });
    await _wait(2500);
    await _shot('通知');
    return null;
  }, sec: 20);
}

// ---------------- 系统那边 ----------------

Future<void> _system() async {
  Future<T?> call<T>(String m, [Map<String, Object?>? a]) =>
      _native.invokeMethod<T>(m, a);

  await _check('设备信息', () async {
    final d = await _native.invokeMapMethod<String, Object?>('device');
    await _say('$d');
    return d?['brand'] == 'Apple' &&
            '${d?['model']}'.contains(',') &&
            '${d?['release']}'.isNotEmpty &&
            d?['sdk'] == 0
        ? null
        : '$d';
  });
  await _check('剩余空间', () async {
    final n = await call<num>('freeBytes', {
      'path': '${(await getApplicationDocumentsDirectory()).path}/还没有/的文件夹',
    });
    return (n ?? 0) > 1 << 20 ? null : '$n';
  });
  await _check('能放哪些编码', () async {
    final c = await _native.invokeMapMethod<String, Object?>('codecs', {
      'w': 1920,
      'h': 1080,
      'fps': 30.0,
    });
    await _say('$c');
    return c?['avc'] == true && c?['hevc'] == true && c?['av1'] is bool
        ? null
        : '$c';
  });
  await _check('登录信息加密', () async {
    if (await call<bool>('secureOk') != true) return '自检没过';
    final a = base64Encode(utf8.encode('喵载 SESSDATA=测试;' * 50));
    final x = await call<String>('encrypt', {'data': a});
    final y = await call<String>('encrypt', {'data': a});
    if (x == a || x == y) return '加密后不该一样';
    final b = await call<String>('decrypt', {'data': x});
    if (b != a) return '解出来不一样';
    try {
      await call<String>('decrypt', {'data': base64Encode(Uint8List(40))});
      return '乱写的也解得开';
    } on PlatformException {
      return null;
    }
  });
  await _check('私有文件不给打开、分享、存相册', () async {
    final p = '${(await getApplicationSupportDirectory()).path}/tour.txt';
    await File(p).writeAsString('x');
    final back = '${(await getApplicationDocumentsDirectory()).path}/../';
    final sly = '${back}Library/Application Support/tour.txt';
    for (final f in [p, sly]) {
      if ('${await call<String>('open', {'path': f})}'.isEmpty) return '打开了 $f';
      final s = await call<String>('share', {
        'paths': [f],
      });
      if ('$s'.isEmpty) return '分享了 $f';
      final v = await call<String>('saveToPhotos', {'path': f, 'video': false});
      if ('$v'.isEmpty) return '存相册了 $f';
    }
    final n = await call<int>('delete', {
      'paths': [p, '$p.没有', '/etc/hosts'],
    });
    if (File(p).existsSync()) return '没删掉';
    return n == 2 ? null : '删除的个数不对：$n';
  });
  await _check('剪贴板只问不读', () async {
    final n = await call<int>('clipCount');
    final h = await call<bool>('clipHint');
    await _say('剪贴板第 $n 版，像链接：$h');
    await _ask(
      '/paste?s=${Uri.encodeQueryComponent('看 https://b23.tv/abcdefg')}',
    );
    await _wait(1500);
    final n2 = await call<int>('clipCount');
    final h2 = await call<bool>('clipHint');
    await _shot('问过剪贴板');
    if ((n2 ?? 0) <= (n ?? 0)) return '换了内容，数没变：$n → $n2';
    return h2 == true ? null : '没认出链接';
  }, soft: true);
  await _check('别的小东西', () async {
    final boot = (await call<num>('bootAt'))?.toInt() ?? 0;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (boot <= 0 || boot > now) return '开机时间 $boot';
    if (await call<bool>('metered') == null) return 'metered 没回';
    if (await call<Object>('wallpaperColor') != null) return '壁纸颜色该是空的';
    if (await call<Object>('volumeStep', {'up': true}) != null) return '音量该是空的';
    if (await call<bool>('pipSupported') != false) return '小窗该是不支持';
    if (await call<String>('svcStart', {'title': 'a', 'text': 'b'}) != '') {
      return 'svcStart';
    }
    await call<Object>('svcUpdate', {'title': 'a', 'text': 'b', 'pct': 5});
    await call<Object>('svcStop');
    final ex = await _native.invokeListMethod<Object?>('exits', {'since': 0});
    return ex != null && ex.isEmpty ? null : 'exits $ex';
  });
  await _check('链接只放行自己人', () async {
    for (final u in [
      'https://evil.com/?u=bilibili.com',
      'https://bilibili.com.evil.com/',
      'https://github.com/xiuzhua/bili-helper-x',
      'tel:10086',
      '',
    ]) {
      if ('${await call<String>('openLink', {'url': u})}'.isEmpty)
        return '放行了 $u';
    }
    if (await call<bool>('biliConfirm', {'url': 'https://evil.com/'}) !=
        false) {
      return '确认页放行了别的网站';
    }
    final b = await call<bool>('biliConfirm', {
      'url': 'https://passport.bilibili.com/x',
    });
    return b == false ? null : '没装 B站 也说跳过去了';
  });
  await _check('网页登录信息', () async {
    final a = await call<String>('webLogin');
    await call<Object>('webLogout');
    return a == '' ? null : '不该有：$a';
  }, sec: 20);
  // 权限开关是编译时定的（见 permission_handler）。电脑那边已经替我们点了「允许添加照片」，
  // 这里要是说没有，就是开关没编进去
  await _check('权限开关编进去了', () async {
    final s = await Permission.photosAddOnly.status;
    await _say('相机 ${await Permission.camera.status}，相册 $s');
    return s.isGranted ? null : '$s';
  });
  await _check(
    '手机自带朗读',
    () async {
      final s = await _native.invokeMapMethod<String, Object?>('ttsStatus');
      await _say('朗读 $s');
      final dir = (await getTemporaryDirectory()).path;
      final sec = <double>[];
      for (final rate in [1.0, 0.6, 1.5, 2.0]) {
        final p = '$dir/读$rate.wav';
        final ok = await call<bool>('ttsToFile', {
          'text': '今天先背二十个单词，再做一道物理大题。做完了就早点睡觉。',
          'path': p,
          'rate': rate,
          'pitch': 1.0,
        });
        if (ok != true) return '$rate 倍没读出来';
        final d = await Ff.duration(p) ?? 0;
        await _say('$rate 倍：$d 秒，${File(p).lengthSync()} 字节');
        sec.add(d);
      }
      await _say(
        '实际快慢：${[for (final d in sec) (sec.first / d).toStringAsFixed(2)]}',
      );
      return sec.first > 2 ? null : '太短：$sec';
    },
    soft: true,
    sec: 240,
  );
  await _check('认手的模型能用', () async {
    final w = HandWorker();
    await w.open();
    const side = 256;
    final r = await w.look(
      HandFrame(
        rawW: side,
        rawH: side,
        pix: FramePix.bgra,
        a: Uint8List(side * side * 4),
        rowA: side * 4,
      ),
    );
    await w.close();
    if (r == null) return '没回话';
    return r.hand == null ? null : '黑画面里看到了手';
  });
}

// ---------------- 下载、合并、播放 ----------------

/// 返回一个能放的视频，后面预览、分享用
Future<String> _media(LiveWidgetController t) async {
  final dir = await Batch.destDir(JobKind.video);
  final tmp = (await getTemporaryDirectory()).path;
  final mp4 = '$dir/喵载测试.mp4', hevc = '$dir/喵载测试 HEVC.mp4';
  final mp3 = '$tmp/喵载测试.mp3';

  await _check('下载文件夹能写', () async {
    await _say('视频放 $dir');
    final docs = (await getApplicationDocumentsDirectory()).path;
    if (!dir.startsWith(docs)) return '不在「文件」App 看得到的地方：$dir';
    return await Batch.ensureWritable(dir) ? null : '写不进去';
  });
  // 和 B站 给的一样：画面、声音分开的 m4s，HEVC 标成 hev1
  await _check('拿测试视频', () async {
    for (final f in ['avc.m4s', 'hevc.m4s', 'aac.m4s']) {
      await File('$tmp/$f').writeAsBytes(await _ask('/f/$f'));
    }
    return null;
  });
  Future<String?> run(List<String> a, String out) async {
    final r = await (await Ff.start(['-y', ...a, out])).done;
    if (!r.ok) return '${r.code} ${r.tail}';
    final d = await Ff.duration(out) ?? 0;
    return (d - 4).abs() < 0.5 ? null : '时长不对：$d';
  }

  await _check(
    '合并 H.264 + AAC',
    () => run([
      '-i', '$tmp/avc.m4s', '-i', '$tmp/aac.m4s', //
      '-c', 'copy', '-movflags', '+faststart',
    ], mp4),
  );
  await _check(
    '合并 HEVC + AAC',
    () => run([
      '-i', '$tmp/hevc.m4s', '-i', '$tmp/aac.m4s', //
      '-c', 'copy', '-tag:v', 'hvc1', '-movflags', '+faststart',
    ], hevc),
  );
  await _check(
    '转 MP3',
    () => run(['-i', '$tmp/aac.m4s', '-c:a', 'libmp3lame', '-q:a', '5'], mp3),
  );

  Future<String?> play(String path) async {
    final c = VideoPlayerController.file(File(path));
    try {
      await c.initialize();
      final s = c.value.size;
      if (s.width != 320 || s.height != 180) return '画面大小不对：$s';
      await c.play();
      final ok = await _until(
        () => c.value.position.inMilliseconds > 1000 || c.value.hasError,
        sec: 15,
      );
      if (c.value.hasError) return c.value.errorDescription ?? '放不了';
      return ok ? null : '15 秒只走到 ${c.value.position}';
    } finally {
      await c.dispose();
    }
  }

  await _check('放 H.264 视频', () => play(mp4));
  await _check('放 HEVC 视频', () => play(hevc), soft: true);
  await _check('放音频', () async {
    final p = AudioHub.I.player;
    await p.setAudioSource(
      AudioSource.uri(
        Uri.file(mp3),
        tag: const MediaItem(id: 'tour', title: '测试音频', artist: '喵载'),
      ),
    );
    unawaited(p.play());
    final ok = await _until(() => p.position.inMilliseconds > 1000, sec: 15);
    unawaited(
      _nav.push(MaterialPageRoute<void>(builder: (_) => const AudioPage())),
    );
    await _wait(1500);
    await _shot('正在听');
    _nav.popUntil((r) => r.isFirst);
    await p.stop();
    return ok ? null : '15 秒只走到 ${p.position}';
  });
  await _check('播放页', () async {
    unawaited(
      _nav.push(
        MaterialPageRoute<void>(
          builder: (_) => PlayerPage.file(mp4, title: '测试视频'),
        ),
      ),
    );
    await _wait(3500);
    await _shot('播放页');
    final size = _size;
    await t.tapAt(Offset(size.width / 2, math.min(200, size.height / 4)));
    await _wait(700);
    await _shot('播放页-按钮');
    _nav.popUntil((r) => r.isFirst);
    await _wait(800);
    return null;
  });
  await _check('存到相册', () async {
    final a = await _native.invokeMethod<String>('saveToPhotos', {
      'path': mp4,
      'video': true,
    });
    if (a != '') return '视频：$a';
    final pic = '$tmp/喵载测试.png';
    await File(pic).writeAsBytes(await _ask('/f/icon.png'));
    final b = await _native.invokeMethod<String>('saveToPhotos', {
      'path': pic,
      'video': false,
    });
    return b == '' ? null : '图片：$b';
  });
  return mp4;
}

/// 真的去 B站 放一个、听一个、下一个（不登录，挑首页推荐里最短的）。
/// 网不通、B站 不给都不算喵载错，所以只记不算
Future<void> _online() async {
  VideoItem? v;
  var cid = 0;
  int sec(VideoItem x) =>
      x.duration.split(':').fold(0, (a, b) => a * 60 + (int.tryParse(b) ?? 0));
  await _check('B站 找个短视频', () async {
    final all = [
      for (var i = 1; i < 4; i++) ...await BiliApi.I.recommend(i),
    ].where((x) => x.bvid.isNotEmpty && sec(x) >= 20).toList();
    if (all.isEmpty) return '推荐是空的';
    all.sort((a, b) => sec(a).compareTo(sec(b)));
    v = all.first;
    cid = (await BiliApi.I.videoDetail(bvid: v!.bvid)).pages.first.cid;
    await _say('挑的是 ${v!.bvid}，${v!.duration}');
    return null;
  }, soft: true);
  final x = v;
  if (x == null) return;

  await _check('B站 在线放', () async {
    unawaited(
      _nav.push(MaterialPageRoute<void>(builder: (_) => PlayerPage.online(x))),
    );
    VideoPlayerController? c() {
      for (final e in find.byType(VideoPlayer).evaluate()) {
        return (e.widget as VideoPlayer).controller;
      }
      return null;
    }

    final ok = await _until(
      () => (c()?.value.position.inMilliseconds ?? 0) > 2000,
      sec: 30,
    );
    await _shot('B站 在线放');
    final at = c()?.value.position;
    _nav.popUntil((r) => r.isFirst);
    await _wait(800);
    return ok ? null : '30 秒只走到 $at';
  }, soft: true);

  await _check(
    'B站 在线听',
    () async {
      final p = AudioHub.I.player;
      final errs = <String>[];
      final sub = p.playbackEventStream.listen(
        (_) {},
        onError: (Object e) => errs.add('$e'),
      );
      try {
        unawaited(
          AudioHub.I
              .play([
                AudioEntry(
                  id: x.bvid,
                  title: x.title,
                  artist: x.upName,
                  cover: x.cover,
                  bvid: x.bvid,
                  cid: cid,
                ),
              ])
              .catchError((Object e) => errs.add('$e')),
        );
        // 播放器里可能还是刚才那段测试音频，等换成这一首再看
        final ready = await _until(
          () =>
              AudioHub.I.current?.id == x.bvid &&
              (p.duration ?? Duration.zero) > const Duration(seconds: 10),
          sec: 40,
        );
        final ok =
            ready &&
            await _until(
              () => p.position > const Duration(seconds: 3),
              sec: 30,
            );
        await _say(
          '声音总长 ${p.duration}，应该是 ${sec(x)} 秒；地址 '
          '${(p.audioSource as dynamic)?.runtimeType}；出过的错 $errs',
        );
        // 往后跳一截，还接得上
        final to = Duration(seconds: sec(x) ~/ 2);
        await p.seek(to);
        final on = await _until(
          () => p.position > to + const Duration(seconds: 2),
          sec: 20,
        );
        unawaited(
          _nav.push(MaterialPageRoute<void>(builder: (_) => const AudioPage())),
        );
        await _wait(2500);
        await _shot('B站 在线听');
        _nav.popUntil((r) => r.isFirst);
        await AudioHub.I.stop();
        return !ready
            ? '40 秒没换上这一首：${AudioHub.I.current?.title}，$errs'
            : !ok
            ? '30 秒只走到 ${p.position}'
            : on
            ? null
            : '跳到一半以后不走了';
      } finally {
        await sub.cancel();
      }
    },
    soft: true,
    sec: 130,
  );

  await _check(
    'B站 下载视频',
    () async {
      // 头一次下载会问「允许通知吗」，模拟器上没人点，会一直盖着喵载
      Store.I.dlNotify = false;
      Batch.I.add([x], JobKind.video);
      final j = Batch.I.jobs.lastWhere((j) => j.v.bvid == x.bvid);
      await _wait(1500);
      unawaited(
        _nav.push(
          MaterialPageRoute<void>(builder: (_) => const DownloadsPage()),
        ),
      );
      final ok = await _until(() => j.finished, sec: 120);
      await _wait(1500);
      await _shot('B站 下好了');
      _nav.popUntil((r) => r.isFirst);
      await _say('${j.state} ${j.msg} ${j.files}');
      if (!ok || j.state != JobState.done) return '没下完：${j.state} ${j.msg}';
      final f = j.files.firstWhere((f) => f.endsWith('.mp4'));
      await _say('${await File(f).length()} 字节，${await Ff.duration(f)} 秒');
      final c = VideoPlayerController.file(File(f));
      try {
        await c.initialize();
        await c.play();
        return await _until(
              () => c.value.position.inMilliseconds > 1000,
              sec: 15,
            )
            ? null
            : '下好了但放不了：${c.value.errorDescription}';
      } finally {
        await c.dispose();
      }
    },
    soft: true,
    sec: 160,
  );
}
