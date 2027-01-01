// v1.7.2：打开 App 时要不要弹「新手教程」或「更新公告」。
//  - 刚装好：弹教程，不弹公告
//  - 更新上来：弹一次公告，同一版只弹一次
// 公告写在 App 里，不联网也能看。发新版时改 newsVersion 和 newsNotes（test/v172_test.dart 会查版本号）。
import 'plat.dart';
import 'store.dart';
import 'updater.dart';
import 'version.dart';

enum Intro { none, guide, news }

class WhatsNew {
  WhatsNew._();

  static const _seen = 'newsSeen'; // 看过哪一版的公告
  static const _todo = 'guideTodo'; // 刚装好，教程还没看

  /// Store.init 之后马上调，要赶在别的代码往里写东西之前：
  /// 里面什么都没有就是刚装好的，有东西又没记录就是从旧版升上来的
  static Future<void> prepare() async {
    if (Store.I.rawAll().isEmpty) await markFresh();
  }

  /// 当成刚装好（「清空全部数据」以后也用它）
  static Future<void> markFresh() async {
    await Store.I.setFlag(_todo, true);
    await Store.I.setStr(_seen, appVersion);
  }

  static Intro get pending {
    if (Store.I.flag(_todo)) return Intro.guide;
    if (newsVersion != appVersion) return Intro.none; // 这一版没写公告
    final s = Store.I.str(_seen);
    return s.isEmpty || Updater.newer(appVersion, s) ? Intro.news : Intro.none;
  }

  static Future<void> done(Intro i) async {
    if (i == Intro.guide) await Store.I.drop(_todo);
    if (i == Intro.news) await Store.I.setStr(_seen, appVersion);
  }
}

/// 下面这份公告是写给哪一版的
const newsVersion = '1.7.2';

String newsNotes({bool? desktop, bool? ios}) {
  final pc = desktop ?? Plat.desktop, apple = !pc && (ios ?? Plat.ios);
  return [
    // 会影响老用户的放最上面，很多人只扫一眼
    if (!pc && !apple) ...[
      '### 升级后先看这两条喵',
      '- **自动点赞现在默认关着**。以前没动过这个开关的，升级后会停下来；想让它接着干活，去 设置 → 自动化 打开',
      '- 巡检点赞、投币之前会先列清单，你点「同意」，喵载才伸爪子',
      '',
    ],
    '### 这一版',
    '- **新手教程**：几页看完怎么登录、找视频、下载、听歌，第一次用也不迷路喵',
    '- **使用说明**：按功能分好类，常见问题也在里面',
    '- 以后更新完第一次打开，喵载会像这样探头告诉你改了什么',
    '- 想再看：设置 → 帮助，都给你留着嗷',
    '',
    '### 很久没更新的话，还多了这些',
    '- **学习**：专注模式、网课笔记、每日单词卡、高考打卡、边看边测、每周学习计划',
    '- **听歌**：听歌区、歌单、睡前模式'
        '${pc
            ? ''
            : apple
            ? '；锁屏和控制中心能切歌'
            : '；锁屏和通知栏能切歌，安卓 9 及以下的通知栏也有进度条了'}',
    '- **下载**：长按能多选清晰度，旁边标了大概多大；可以只下其中一段；能抓取评论',
    '- **AI 助手**：能管歌单、控制播放、用视频出题、一步步讲题',
    '- **猫粮模式**：设置 → 外观，界面会换成猫娘贴纸喵',
    apple
        ? '- **检查更新**：设置首页就有；新版要自己去 GitHub 下 ipa 装'
        : '- **检查更新**：设置首页就有，一天最多自动看一次',
  ].join('\n');
}
