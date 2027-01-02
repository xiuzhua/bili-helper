import 'package:file_picker/file_picker.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../ai.dart';
import '../ai_daily.dart';
import '../ai_next.dart';
import '../app_font.dart';
import '../api.dart';
import '../media.dart';
import '../batch.dart';
import '../ff.dart';
import '../plat.dart';
import '../native.dart';
import '../net_guard.dart';
import '../sched.dart';
import 'dl_stats_page.dart';
import 'accounts_page.dart';
import '../tray.dart';
import '../store.dart';
import '../theme.dart';
import '../theme_ctl.dart';
import '../updater.dart';
import '../version.dart';
import '../ui.dart';
import 'trouble_page.dart';
import 'update_page.dart';
import '../wipe.dart';
import '../accounts.dart' show appReboot;
import 'ai_chat_page.dart';
import 'ai_usage_page.dart';
import 'backup_page.dart';
import 'cache_page.dart';
import 'guide_page.dart';
import 'home_watch.dart' show HomeWatch;
import 'ios_notes_page.dart';
import 'dev_page.dart';
import 'subs_page.dart';
import 'theme_page.dart';
import '../bigfish.dart';
import '../catfood.dart';
import '../audio_cache.dart';
import '../dl_recover.dart';
import 'assist_page.dart';
import 'music_page.dart';
import 'notebook_page.dart';
import '../adapt.dart';
import '../desk_keys.dart';
import '../talk_host.dart';
import '../voice_out.dart';
import 'talk_page.dart';
import 'voice_page.dart';

// v1.6.0：设置从一长页拆成「设置中心」：顶上搜索框 + 7 个分类，各分类一页。
// 结构参考 Seal（设置首页按类别分组，点进二级页）。侧栏、主页都没动。
// 下载相关选项参考了 PiliPlus / BBDown / yt-dlp 的常用设置：清晰度、编码、音质、并发、目录、命名、跳过已存在、分 P

/// 设置的 7 个分类（顺序就是设置首页上的顺序）
enum SettingsCat {
  look('外观', Icons.palette_outlined, '主题风格、深色模式'),
  ai('AI 助手', Icons.auto_awesome_outlined, '模型、插件、对话模式'),
  download('下载', Icons.download_outlined, '画质、格式、弹幕、目录、加速'),
  auto('自动化', Icons.autorenew_rounded, '自动点赞投币、巡检、操作间隔'),
  tools('订阅与工具', Icons.subscriptions_outlined, '订阅 UP 主、小窗、备份恢复、合并缓存'),
  background('后台与通知', Icons.notifications_none_rounded, '下载完通知、电池优化、自启动'),
  device('本机与账号', Icons.phone_android_rounded, '本机信息、登录信息、退出登录');

  const SettingsCat(this.label, this.icon, this.summary);
  final String label;
  final IconData icon;
  final String summary;
}

/// 每一类一种颜色，首页的图标和里面的图标用同一种，一眼认得出在哪一类
Hue hueOf(BuildContext c, SettingsCat cat) => switch (cat) {
  SettingsCat.look => c.mz.find,
  SettingsCat.ai => c.mz.ai,
  SettingsCat.download => c.mz.down,
  SettingsCat.auto => c.mz.data,
  SettingsCat.tools => c.mz.music,
  SettingsCat.background => c.mz.study,
  SettingsCat.device => c.mz.data,
};

/// 分类底下那行小字。iPhone 版没有的东西不写
String catSummary(SettingsCat c) => !Plat.ios
    ? c.summary
    : switch (c) {
        SettingsCat.download => '画质、格式、弹幕、存在哪、加速',
        SettingsCat.tools => '订阅 UP 主、边听边存、备份恢复、合并缓存',
        SettingsCat.background => '下载完通知、切到后台会怎样',
        SettingsCat.device => '本机信息、只读模式、登录信息、退出登录',
        _ => c.summary,
      };

/// iPhone 版不带自动点赞投币、巡检，那一类整个不出现
List<SettingsCat> catsHere(List<SettingsCat> l) => [
  for (final c in l)
    if (!Plat.ios || c != SettingsCat.auto) c,
];

/// 设置首页上分成三组卡片
const settingsHubGroups = <(String, List<SettingsCat>)>[
  ('常用', [SettingsCat.look, SettingsCat.ai, SettingsCat.download]),
  ('自动与后台', [SettingsCat.auto, SettingsCat.tools, SettingsCat.background]),
  ('本机', [SettingsCat.device]),
];

/// 一个设置项：[text] 是搜索用的文字（标题 + 说明 + 别名），[w] 是画出来的那一行
class SettingItem {
  const SettingItem(this.text, this.w);
  final String text;
  final Widget w;
}

/// 分类页里的一组（一张圆角卡片）
class SettingGroup {
  const SettingGroup(this.title, this.items);
  final String title;
  final List<SettingItem> items;
}

/// 搜索：空格分开的每个词都要出现（不分大小写）
bool settingMatches(String query, String text) {
  final t = text.toLowerCase();
  final words = query
      .toLowerCase()
      .split(RegExp(r'\s+'))
      .where((w) => w.isNotEmpty);
  return words.isNotEmpty && words.every(t.contains);
}

/// 设置首页（设置中心）
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> with _SettingsKit {
  final _q = TextEditingController();
  String _query = '';

  /// 平板、电脑上右边显示哪一类
  SettingsCat _side = SettingsCat.look;

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  String _summary(SettingsCat c) => switch (c) {
    SettingsCat.look =>
      '${ThemeCtl.I.prefs.style.label} · ${themeModeLabel(ThemeCtl.I.prefs.mode)}'
          '${ThemeCtl.I.prefs.pureBlack ? ' · 纯黑' : ''}',
    SettingsCat.ai =>
      AiConfig.current.ready
          ? '${AiConfig.current.provider.label} · ${AiConfig.current.label}'
          : '未配置 · ${c.summary}',
    _ => catSummary(c),
  };

  Future<void> _open(SettingsCat c, bool wide) async {
    if (wide) {
      setState(() => _side = c);
      return;
    }
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => SettingsCategoryPage(cat: c)),
    );
    if (mounted) setState(() {});
  }

  Widget _catTile(SettingsCat c, bool wide) => MzRow(
    key: ValueKey('cat_${c.name}'),
    icon: Plat.ios && c == SettingsCat.device
        ? Icons.phone_iphone_rounded
        : c.icon,
    hue: hueOf(context, c),
    title: c.label,
    sub: _summary(c),
    selected: wide && c == _side,
    onTap: () => _open(c, wide),
  );

  /// v1.7.2：教程、说明、更新内容，搜索也找得到
  List<SettingItem> _help() => [
    if (Plat.ios)
      _link(
        Icons.phone_iphone_rounded,
        'iPhone 版的不同',
        '哪些做不了、哪些要换个用法',
        () => _push(const IosNotesPage()),
        keys: '苹果 iOS iPad 悬浮窗 画中画 小窗 后台 投屏 相册 文件 7 天 重签 巡检 点赞 投币 分享',
        key: const ValueKey('iosNotes'),
        hue: context.mz.find,
      ),
    _link(
      Icons.flag_outlined,
      '新手教程',
      '几页看完怎么登录、下载、听歌',
      () => _push(const GuidePage()),
      keys: '帮助 入门 怎么用',
      hue: context.mz.study,
    ),
    _link(
      Icons.menu_book_outlined,
      '使用说明',
      '按功能查，常见问题也在里面',
      () => _push(const ManualPage()),
      keys: '帮助 教程 怎么用',
      hue: context.mz.find,
    ),
    _link(
      Icons.campaign_outlined,
      '更新内容',
      '这一版改了什么',
      () => _push(const WhatsNewPage()),
      keys: '帮助 公告 新功能',
      hue: context.mz.music,
    ),
    _link(
      Icons.healing_rounded,
      '出错记录',
      '闪退、出错都记在这里，可以发给作者看',
      () => _push(const TroublePage()),
      keys: '帮助 日志 崩溃 闪退 反馈 bug 原件',
      key: const ValueKey('trouble'),
      hue: context.mz.data,
    ),
    _repo(),
  ];

  /// 点一下打开仓库，长按复制地址；打不开（没装浏览器）就直接帮忙复制
  SettingItem _repo() {
    void copy(String why) {
      Clipboard.setData(const ClipboardData(text: Updater.repoUrl));
      _snack('$why仓库地址复制好了');
    }

    return SettingItem(
      'GitHub 仓库 源码 开源 代码 地址 项目主页 ${Updater.repoUrl}',
      ListTile(
        key: const ValueKey('repo'),
        leading: MzIcon(Icons.code_rounded, hue: context.mz.ai, size: 38),
        title: const Text('GitHub 仓库'),
        subtitle: const Text('github.com/${Updater.repo}'),
        trailing: Icon(
          Icons.open_in_new_rounded,
          size: 18,
          color: Theme.of(context).colorScheme.outline,
        ),
        onTap: () async {
          final e = await Native.openLink(Updater.repoUrl);
          if (e != null && mounted) copy('打不开（$e），');
        },
        onLongPress: () => copy(''),
      ),
    );
  }

  List<Widget> _results() {
    final out = <Widget>[];
    final help = [
      for (final it in _help())
        if (settingMatches(_query, it.text)) it.w,
    ];
    if (help.isNotEmpty) out.add(section('帮助', help));
    for (final c in catsHere(SettingsCat.values)) {
      for (final g in groupsOf(c)) {
        final hit = [
          for (final it in g.items)
            if (settingMatches(_query, '${c.label} ${g.title} ${it.text}'))
              it.w,
        ];
        if (hit.isNotEmpty) {
          out.add(
            section('${c.label} · ${g.title}', hit, hue: hueOf(context, c)),
          );
        }
      }
    }
    if (out.isEmpty) {
      out.add(
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 40, 24, 0),
          child: Column(
            children: [
              if (CatFood.on) ...[
                const ClipOval(child: CatSticker('search', size: 120)),
                const SizedBox(height: 14),
              ],
              Text(
                '没找到「$_query」相关的设置，换个说法试试，比如「弹幕」「目录」「${Plat.ios ? '字体' : '投币'}」',
                textAlign: TextAlign.center,
                style: TextStyle(
                  height: 1.6,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      );
    }
    return out;
  }

  /// 搜索框固定在标题下面，往下滑也一直在
  Widget _search(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Sp.page, 0, Sp.page, 8),
      child: TextField(
        key: const ValueKey('settingsSearch'),
        controller: _q,
        textInputAction: TextInputAction.search,
        onChanged: (v) => setState(() => _query = v.trim()),
        decoration: InputDecoration(
          hintText: tightText(context) ? '搜设置' : '搜设置，比如「弹幕」',
          prefixIcon: Icon(Icons.search_rounded, color: cs.onSurfaceVariant),
          suffixIcon: _query.isEmpty
              ? null
              : IconButton(
                  tooltip: '清除',
                  icon: const Icon(Icons.close_rounded),
                  onPressed: () => setState(() {
                    _q.clear();
                    _query = '';
                  }),
                ),
          filled: true,
          fillColor: context.mz.card,
          contentPadding: const EdgeInsets.symmetric(vertical: 13),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: BorderSide(color: context.mz.edge),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: BorderSide(color: context.mz.edge),
          ),
        ),
      ),
    );
  }

  List<Widget> _hub(bool wide) => [
    for (final (title, cats) in settingsHubGroups)
      section(
        Plat.ios && cats.contains(SettingsCat.auto) ? '工具与通知' : title,
        [for (final c in catsHere(cats)) _catTile(c, wide)],
        rows: true,
      ),
    section('帮助', [for (final it in _help()) it.w]), // v1.7.2
    section('更新', [const UpdateTile()]), // v1.5
    aboutLine(),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: HueBar((z) => z.data, title: const Text('设置')),
      body: LayoutBuilder(
        builder: (context, box) {
          // 宽屏左边列表、右边直接看内容，不用来回进出
          final wide = box.maxWidth >= 840 && _query.isEmpty;
          final list = Column(
            children: [
              HeadLap((z) => z.data, bite: 28, child: _search(context)),
              Expanded(
                child: ListView(
                  key: const PageStorageKey('settingsHub'),
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: padSafe(context, const EdgeInsets.only(bottom: 24)),
                  children: _query.isNotEmpty ? _results() : _hub(wide),
                ),
              ),
            ],
          );
          if (!wide) {
            return Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 760),
                child: list,
              ),
            );
          }
          return Row(
            children: [
              SizedBox(width: 340, child: list),
              VerticalDivider(width: 1, color: context.mz.edge),
              Expanded(
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 760),
                    child: SettingsCategoryBody(
                      key: ValueKey('side_${_side.name}'),
                      cat: _side,
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// 一个分类的二级页
class SettingsCategoryPage extends StatelessWidget {
  const SettingsCategoryPage({super.key, required this.cat});
  final SettingsCat cat;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: HueBar((z) => z.data, title: Text(cat.label)),
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: SettingsCategoryBody(cat: cat),
      ),
    ),
  );
}

/// 一个分类里的全部设置；二级页和宽屏右半边共用
class SettingsCategoryBody extends StatefulWidget {
  const SettingsCategoryBody({super.key, required this.cat});
  final SettingsCat cat;
  @override
  State<SettingsCategoryBody> createState() => _SettingsCategoryBodyState();
}

class _SettingsCategoryBodyState extends State<SettingsCategoryBody>
    with _SettingsKit {
  @override
  Widget build(BuildContext context) => ListView(
    padding: padSafe(context, const EdgeInsets.only(bottom: 24)),
    children: [
      for (final g in groupsOf(widget.cat))
        section(g.title, [
          for (final it in g.items) it.w,
        ], hue: hueOf(context, widget.cat)),
      if (widget.cat == SettingsCat.device) aboutLine(),
    ],
  );
}

/// 设置项怎么画、每个分类有哪些项。首页（搜索）和分类页共用，所以改一个开关两边都会刷新。
mixin _SettingsKit<T extends StatefulWidget> on State<T> {
  final st = Store.I;

  // ---------------- 画一行 ----------------

  SettingItem _switch(
    String title,
    String sub,
    bool value,
    void Function(bool) set, {
    IconData? icon,
    String keys = '',
    bool enabled = true,
  }) => SettingItem(
    '$title $sub $keys',
    SwitchListTile(
      secondary: icon == null ? null : Icon(icon),
      title: Text(title),
      subtitle: sub.isEmpty ? null : Text(sub),
      value: value,
      onChanged: enabled ? (v) => setState(() => set(v)) : null,
    ),
  );

  SettingItem _link(
    IconData icon,
    String title,
    String sub,
    VoidCallback onTap, {
    String keys = '',
    Key? key,
    Hue? hue,
  }) => SettingItem(
    '$title $sub $keys',
    ListTile(
      key: key,
      leading: hue == null ? Icon(icon) : MzIcon(icon, hue: hue, size: 38),
      title: Text(title),
      subtitle: Text(sub),
      trailing: const _Chev(),
      onTap: onTap,
    ),
  );

  SettingItem _stepper(
    String title,
    String sub,
    int value,
    int min,
    int max,
    void Function(int) set,
  ) {
    return SettingItem(
      '$title $sub',
      ListTile(
        title: Text(title),
        subtitle: Text(sub),
        trailing: Container(
          decoration: BoxDecoration(
            color: context.mz.sunk,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                tooltip: '减一',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.remove_rounded, size: 18),
                onPressed: value > min
                    ? () => setState(() => set(value - 1))
                    : null,
              ),
              ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 20),
                child: Text(
                  '$value',
                  textAlign: TextAlign.center,
                  style: Ty.num(
                    15,
                    color: Theme.of(context).colorScheme.onSurface,
                  ),
                ),
              ),
              IconButton(
                tooltip: '加一',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.add_rounded, size: 18),
                onPressed: value < max
                    ? () => setState(() => set(value + 1))
                    : null,
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 点一下弹出输入框，数字随便填
  SettingItem _numberTile(
    String title,
    String sub,
    int value,
    String unit,
    int max,
    void Function(int) set,
  ) {
    return SettingItem(
      '$title $sub',
      ListTile(
        title: Text(title),
        subtitle: Text(sub),
        trailing: _value('$value $unit'),
        onTap: () async {
          final v = await _askNumber(title, value, max);
          if (v != null) setState(() => set(v));
        },
      ),
    );
  }

  /// 右边那个能改的值
  Widget _value(String t) => ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 150),
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: context.mz.sunk,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Text(
        t,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 13.5,
          height: 1.25,
          fontWeight: FontWeight.w700,
          color: Theme.of(context).colorScheme.onSurface,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    ),
  );

  /// v1.3：按时刻定时巡检（每天 / 每周几的几点）
  SettingItem _scheduleTile() {
    final sc = PatrolSchedule.load();
    return SettingItem(
      '按时刻定时巡检 每天 几点 周日 定时',
      ListTile(
        title: const Text('按时刻定时巡检'),
        subtitle: const Text('比如每天 20:00、每周日；App 开着时到点跑，没开着就等下次打开当天补跑'),
        trailing: _value(sc.label()),
        onTap: () async {
          final r = await _askSchedule(sc);
          if (r == null) return;
          await r.save();
          if (mounted) setState(() {});
        },
      ),
    );
  }

  Future<PatrolSchedule?> _askSchedule(PatrolSchedule sc) async {
    var at = sc.on ? sc.at : 20 * 60;
    var days = sc.days;
    return showDialog<PatrolSchedule>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          scrollable: true,
          title: const Text('按时刻定时巡检'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              OutlinedButton.icon(
                icon: const Icon(Icons.schedule_rounded),
                label: Text(
                  PatrolSchedule(at, 0).label().replaceFirst('每天 ', ''),
                ),
                onPressed: () async {
                  final t = await showTimePicker(
                    context: ctx,
                    initialTime: TimeOfDay(hour: at ~/ 60, minute: at % 60),
                  );
                  if (t != null) set(() => at = t.hour * 60 + t.minute);
                },
              ),
              const SizedBox(height: 12),
              const Text('哪几天（都不选 = 每天）'),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (var i = 0; i < 7; i++)
                    FilterChip(
                      label: Text('周${PatrolSchedule.names[i]}'),
                      selected: (days >> i) & 1 == 1,
                      onSelected: (v) => set(
                        () => days = v ? days | (1 << i) : days & ~(1 << i),
                      ),
                    ),
                ],
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, const PatrolSchedule(-1, 0)),
              child: const Text('关掉'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, PatrolSchedule(at, days)),
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
  }

  Future<int?> _askNumber(String title, int current, int max) {
    final ctl = TextEditingController(text: '$current');
    return showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: Text(title),
        content: TextField(
          controller: ctl,
          autofocus: true,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: InputDecoration(helperText: '0 ～ $max'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              final n = int.tryParse(ctl.text.trim());
              Navigator.pop(ctx, n?.clamp(0, max).toInt());
            },
            child: const Text('确定'),
          ),
        ],
      ),
    );
  }

  /// 下拉选择
  SettingItem _dropdown<V>(
    String title,
    String sub,
    V value,
    Map<V, String> items,
    void Function(V) set,
  ) {
    return SettingItem(
      '$title $sub ${items.values.join(' ')}',
      ListTile(
        title: Text(title),
        subtitle: sub.isEmpty ? null : Text(sub),
        trailing: DropdownButton<V>(
          value: items.containsKey(value) ? value : items.keys.first,
          underline: const SizedBox(),
          items: [
            for (final e in items.entries)
              DropdownMenuItem(value: e.key, child: Text(e.value)),
          ],
          onChanged: (v) {
            if (v != null) setState(() => set(v));
          },
        ),
      ),
    );
  }

  /// 多选小标签（字幕格式 / 弹幕格式）
  SettingItem _chips(
    IconData icon,
    String title,
    String sub,
    List<String> all,
    Set<String> Function() get,
    void Function(Set<String>) set,
  ) {
    return SettingItem(
      '$title $sub ${all.join(' ')}',
      ListTile(
        leading: Icon(icon),
        title: Text(title),
        subtitle: Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [
            SizedBox(width: double.infinity, child: Text(sub)),
            for (final f in all)
              FilterChip(
                label: Text(f.toUpperCase()),
                selected: get().contains(f),
                visualDensity: VisualDensity.compact,
                onSelected: (on) => setState(() {
                  final s = get();
                  on ? s.add(f) : s.remove(f);
                  if (s.isNotEmpty) set(s);
                }),
              ),
          ],
        ),
      ),
    );
  }

  /// 分组卡片（借鉴 link-downloader：圆角大卡 + 细边框）
  /// 一组：小标题 + 一张卡。[rows] = 里面已经是 [MzRow]（图标垫着浅底）
  Widget section(
    String title,
    List<Widget> children, {
    Hue? hue,
    bool rows = false,
  }) {
    final cs = Theme.of(context).colorScheme;
    final body = rows
        ? MzGroup(margin: EdgeInsets.zero, children: children)
        : MzCard(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: ListTileTheme.merge(
              iconColor: (hue ?? context.mz.find).base,
              titleTextStyle: Theme.of(
                context,
              ).textTheme.bodyLarge?.merge(Ty.row(context)),
              subtitleTextStyle: Theme.of(
                context,
              ).textTheme.bodyMedium?.merge(Ty.sub(context)),
              contentPadding: const EdgeInsets.fromLTRB(16, 2, 14, 2),
              horizontalTitleGap: 12,
              minLeadingWidth: 28,
              child: Column(
                children: [
                  for (final (i, w) in children.indexed) ...[
                    if (i > 0)
                      Divider(
                        height: 1,
                        thickness: 1,
                        indent: 16,
                        endIndent: 16,
                        color: context.mz.edge,
                      ),
                    w,
                  ],
                ],
              ),
            ),
          );
    return Padding(
      padding: const EdgeInsets.fromLTRB(Sp.page, 14, Sp.page, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(6, 0, 6, 8),
            child: Text(
              title,
              style: TextStyle(
                color: cs.onSurfaceVariant,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          body,
        ],
      ),
    );
  }

  int _taps = 0;

  /// v1.2.0：版本号点 7 次打开开发者选项（和安卓系统一样）
  void _tapVersion() {
    if (st.devMode) {
      _snack('开发者选项已经打开了，在「本机与账号」最下面');
      return;
    }
    _taps++;
    if (_taps >= 7) {
      _taps = 0;
      setState(() => st.devMode = true);
      _snack('开发者选项已打开，在「本机与账号」最下面');
    } else if (_taps >= 4) {
      _snack('再点 ${7 - _taps} 次打开开发者选项');
    }
  }

  Widget aboutLine() => InkWell(
    onTap: _tapVersion,
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Text(
        '开源小工具（GPL-3.0）· 仅调用 B站 网页接口 · v$appVersion',
        key: const ValueKey('aboutLine'),
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.bodySmall,
      ),
    ),
  );

  Future<void> _pickFont() async {
    final fs = await FilePicker.pickFiles(dialogTitle: '选字体文件（.ttf / .otf）');
    if (fs.isEmpty || !mounted) return;
    final f = fs.first;
    final low = f.name.toLowerCase();
    if (!low.endsWith('.ttf') && !low.endsWith('.otf')) {
      _snack('要选 .ttf / .otf 字体文件');
      return;
    }
    try {
      final name = await AppFont.install(await f.readAsBytes(), f.name);
      if (mounted) setState(() {});
      _snack('已换成「$name」');
    } catch (e) {
      _snack('换不了：$e');
    }
  }

  // ---------------- 动作 ----------------

  Future<void> _push(Widget page) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => page));
    if (mounted) setState(() {});
  }

  Future<void> _pickDir() async {
    // ignore: deprecated_member_use
    final raw = await FilePicker.getDirectoryPath(dialogTitle: '选下载目录');
    if (raw == null || raw.isEmpty || !mounted) return;
    final dir = Plat.norm(raw);
    if (dir.startsWith('content://')) {
      _snack('这个位置拿不到真实路径（比如 SD 卡 / 云盘），换个手机内部存储的文件夹吧');
      return;
    }
    final ok = await Batch.ensureWritable(dir);
    if (!mounted) return;
    if (!ok) {
      _snack(
        Plat.desktop
            ? '这个文件夹写不进去（可能是系统文件夹或只读），换一个吧'
            : '没有写入权限：请在系统设置里给本 App「所有文件访问」权限后再选一次',
      );
      return;
    }
    setState(() => st.dlDir = dir);
    _snack('以后下载都存到：$dir');
    // v1.4-C1：新目录里有以前下的文件就顺手找回记录
    try {
      final r = await DlRecover.run();
      if (r.added > 0 && mounted) _snack('在这个目录里找回了 ${r.added} 条以前的下载记录');
    } catch (_) {}
  }

  /// v1.4 电脑版：手动选 ffmpeg.exe
  Future<void> _pickFfmpeg() async {
    final fs = await FilePicker.pickFiles(dialogTitle: '选 ffmpeg.exe');
    if (fs.isEmpty || !mounted) return;
    final p = fs.first.path;
    if (p == null || !p.toLowerCase().endsWith('ffmpeg.exe')) {
      _snack('要选名字叫 ffmpeg.exe 的文件');
      return;
    }
    await st.setStr(Ff.prefKey, p);
    await Ff.exe(fresh: true);
    if (mounted) setState(() {});
    _snack('以后用这个 ffmpeg：$p');
  }

  void _snack(String s) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));

  void _formatHelp() {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('画质 / 格式怎么选'),
        content: const SingleChildScrollView(
          child: Text(
            '【视频编码】\n'
            '· AVC（H.264）：兼容性最好，老手机、电视、学习机、车载基本都能放。默认选这个。\n'
            '· HEVC（H.265）：同样画质体积小 30～50%，近几年的手机电脑都能放，老设备可能只有声音没画面。\n'
            '· AV1：体积最小、画质最好，但需要较新的手机 / 电脑硬解，老设备基本放不了。\n'
            '\n【清晰度】\n'
            '· 1080P 登录就能下；1080P+ / 1080P60 / 4K / HDR / 杜比视界 / 8K 一般要大会员。\n'
            '· 选得比 B站 给的高时，会自动拿能拿到的最高档，任务里会显示实际清晰度。\n'
            '· 4K、杜比视界、HDR 往往只有 HEVC / AV1，选 AVC 时会自动换成有的编码。\n'
            '\n【声音】\n'
            '· 普通音轨一般是 AAC 192kbps 左右。\n'
            '· 打开「无损 / 杜比音轨」后，有 Hi-Res 无损（FLAC）或杜比全景声时优先用，要大会员，文件会大很多。\n'
            '\n【MP3】\n'
            '· 固定码率（CBR）+ 44.1kHz + 立体声 + ID3v2.3 标签，几十块的 MP3、学习机、复读机都认。\n'
            '· 192kbps 音质和体积比较平衡；很老的机器选 128kbps 最稳。\n'
            '\n下载的视频都是原画直接封装（不重新压缩），画质和 B站 网页上一样。',
            style: TextStyle(height: 1.5),
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }

  Future<bool> _sure(String title, String body, String yes) async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          scrollable: true,
          title: Text(title),
          content: Text(body),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Colors.red),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(yes),
            ),
          ],
        ),
      ) ==
      true;

  /// v1.4：只退出登录。这份登录在 B站 服务器上也会失效；设置、AI、记录都留着
  Future<void> _logout() async {
    if (!await _sure(
      '确定退出登录？',
      '这台设备上的登录会在 B站 那边一起失效。设置、AI 对话和下载记录都保留。',
      '退出',
    )) {
      return;
    }
    Batch.I.cancelAll();
    final done = await BiliApi.I.logout();
    await st.clearAll();
    if (!done) {
      _snack('这台设备退出了，但没联上 B站，那边的登录没注销掉。想彻底失效，去 B站 App 的账号安全里退出其他设备');
    }
    // 回到主页（主页发现没登录会显示登录页）
    if (mounted) Navigator.of(context).popUntil((r) => r.isFirst);
  }

  /// v1.4：清空全部数据（退出登录 + 删掉 App 里存的一切，下载好的文件不删）
  Future<void> _wipe() async {
    if (!await _sure(
      '清空全部数据？',
      '会退出登录，并删掉：所有设置、存着的其他账号、AI Key、AI 对话和记忆、插件、WebDAV、'
          '下载和观看记录、草稿、缓存。\n\n已经下载到手机 / 电脑里的视频和音乐不会删。删了找不回来。',
      '全部删掉',
    )) {
      return;
    }
    await wipeAllData();
    if (!mounted) return;
    Navigator.of(context).popUntil((r) => r.isFirst);
    appReboot?.call();
  }

  // ---------------- 每个分类有哪些项 ----------------

  List<SettingGroup> groupsOf(SettingsCat c) => switch (c) {
    SettingsCat.look => _look(),
    SettingsCat.ai => _ai(),
    SettingsCat.download => _download(),
    SettingsCat.auto => Plat.ios ? const [] : _auto(),
    SettingsCat.tools => _tools(),
    SettingsCat.background => _background(),
    SettingsCat.device => _device(),
  };

  List<SettingGroup> _look() => [
    SettingGroup('主题', [
      _link(
        Icons.palette_outlined,
        '主题风格',
        '${ThemeCtl.I.prefs.style.label} · ${themeModeLabel(ThemeCtl.I.prefs.mode)}'
            '${ThemeCtl.I.prefs.pureBlack ? ' · 纯黑' : ''}',
        () => _push(const ThemePage()),
        keys: '外观 配色 颜色 深色 暗色 夜间 纯黑${Plat.ios ? '' : ' 壁纸取色'}',
        key: const ValueKey('themeEntry'),
      ),
      _switch(
        '主页放「在线看」',
        '搜索条下面那一排推荐视频，点一下就播。专注时会自己藏起来',
        HomeWatch.shown,
        HomeWatch.show,
        icon: Icons.smart_display_outlined,
        keys: '主页 首页 推荐 视频 在线',
      ),
    ]),
    SettingGroup('看板娘', [
      _switch(
        '猫粮模式',
        '界面换成猫娘贴纸和口吻，AI 也会发表情包',
        CatFood.cat,
        (v) => CatFood.cat = v,
        icon: Icons.pets_rounded,
        keys: '猫娘 表情包 贴纸 看板娘',
      ),
      _switch(
        '大肥鱼模式',
        'Q 版鲸鱼娘来陪你，AI 也换成她的口气。和猫粮模式只能开一个',
        BigFish.on,
        (v) => BigFish.on = v,
        icon: Icons.water_drop_outlined,
        keys: '鲸鱼娘 DS 娘 DeepSeek 拟人 表情包 贴纸 看板娘',
      ),
      if (BigFish.on)
        _link(
          Icons.brush_outlined,
          '大肥鱼是谁画的',
          '作者、出处和授权',
          () => showDialog<void>(
            context: context,
            builder: (ctx) => AlertDialog(
              scrollable: true,
              icon: const CatSticker('hi', size: 88),
              title: const Text('大肥鱼是谁画的'),
              content: const SelectableText(BigFish.credits),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('知道了'),
                ),
              ],
            ),
          ),
          keys: '画师 署名 授权 CC 大肥鱼',
          key: const ValueKey('fishCredits'),
        ),
    ]),
    // v1.2.0：自定义字体（字体文件只留在这台手机上）
    SettingGroup('字体', [
      _link(
        Icons.font_download_outlined,
        '自定义字体',
        st.fontName.isEmpty || AppFont.family.isEmpty
            ? Plat.ios
                  ? '默认：Noto Serif + 思源宋体。点这里从「文件」里选 .ttf / .otf，整个 App 都换'
                  : Plat.words('默认：Noto Serif + 思源宋体。点这里从手机里选 .ttf / .otf，整个 App 都换')
            : '正在用「${st.fontName}」· 点这里换一个',
        _pickFont,
        keys: '字体 字形 宋体 ttf otf',
        key: const ValueKey('fontEntry'),
      ),
      if (AppFont.family.isNotEmpty)
        SettingItem(
          '恢复默认字体',
          ListTile(
            leading: const Icon(Icons.restart_alt_rounded),
            title: const Text('恢复默认字体'),
            subtitle: const Text('删掉复制进来的字体文件，换回 Noto Serif + 思源宋体'),
            onTap: () async {
              await AppFont.reset();
              if (mounted) setState(() {});
            },
          ),
        ),
    ]),
  ];

  List<SettingGroup> _ai() => [
    SettingGroup('模型', [
      _link(
        Icons.auto_awesome_outlined,
        'AI 模型',
        AiConfig.current.ready
            ? '${AiConfig.current.provider.label} · ${AiConfig.current.label}'
            : '未配置：填上 OpenAI 兼容 / Azure / Anthropic 的地址和 Key 就能用对话操控',
        () => _push(const AiSettingsPage()),
        keys: 'Key 密钥 DeepSeek Claude OpenAI Dsh 插件库',
      ),
      _link(
        Icons.record_voice_over_outlined,
        '语音朗读',
        VoiceOut.ready
            ? '把 AI 的回答念出来，现在用 ${VoiceOut.label}'
            : '把 AI 的回答念出来。有文字转语音的模型就能用，不用实时语音模型',
        () => _push(const VoicePage()),
        keys: '语音 朗读 念 读出来 文字转语音 TTS 语音合成 声音 音色 试听 复习音频',
        key: const ValueKey('voiceEntry'),
      ),
      // 苹果不许 App 浮在别的 App 上面
      if (!Plat.ios)
        _link(
          Icons.picture_in_picture_alt_outlined,
          '陪刷悬浮窗',
          TalkCtl.on.value ? '正在旁边陪着' : '刷 B站 时浮在旁边：打字、说话都能聊，点一下看一眼屏幕',
          () => _push(const TalkPage()),
          keys: '悬浮窗 小窗 陪刷 识屏 截屏 看屏幕 语音 说话 听写 实时 小球',
          key: const ValueKey('talkEntry'),
        ),
      _switch(
        '主页用 AI 对话模式',
        '关掉就是原来的概览页；主页标题也能点开切换',
        st.aiMode && AiConfig.current.ready,
        (v) => st.aiMode = v,
        icon: Icons.chat_bubble_outline,
        enabled: AiConfig.current.ready,
      ),
      _link(
        Icons.auto_awesome_outlined,
        'AI 工具箱',
        '深度调研、按意思搜下过的、关注更新摘要',
        () => _push(const AssistHubPage()),
        keys: 'AI 调研 报告 搜索 已下载 关注 摘要 更新 定时',
      ),
      _link(
        Icons.library_music_outlined,
        '听歌区',
        '歌单、本地歌、AI 按心情挑歌',
        () => _push(const MusicHomePage()),
        keys: '听歌 音乐 歌单 合集 MP3 喜欢 随机 循环 本地歌 扫描 导入 m3u',
      ),
      _link(
        Icons.school_outlined,
        '学习',
        '笔记本、今天要复习的视频、错题本',
        () => _push(const NotebooksPage()),
        keys: '学习 笔记本 复习 错题 测验 计划',
      ),
      _switch(
        '复习提醒',
        '学完的视频按第 1、2、4、7、15 天提醒复习，每天最多一条通知',
        st.flag('studyRemind', true),
        (v) => st.setFlag('studyRemind', v),
        icon: Icons.event_repeat,
        keys: '复习 提醒 通知 遗忘曲线',
      ),
      _link(
        Icons.bar_chart_outlined,
        'AI 用量和缓存',
        '每天用了多少 token、各模型占多少；清空 AI 结果缓存',
        () => _push(const AiUsagePage()),
        keys: '用量 token 花费 缓存 账单',
      ),
      _switch(
        '多步操作先给我看计划',
        Plat.ios
            ? 'AI 一次要下载、改设置等两样以上时，先列出来让你勾选'
            : 'AI 一次要下载、改设置、点赞等两样以上时，先列出来让你勾选',
        st.flag('aiPlan', true),
        (v) => st.setFlag('aiPlan', v),
        icon: Icons.checklist_outlined,
        keys: '计划 确认 批量',
      ),
      _switch(
        '答完给三个接着聊的选项',
        '点一下就发出去，长按可以改。每次多用几百到两千多 token',
        AiNext.on,
        (v) => st.setFlag(AiNext.key, v),
        icon: Icons.quickreply_outlined,
        keys: '追问 建议 选项 接着聊 下一句 快捷回复',
      ),
      _switch(
        '隔天来的时候推荐视频',
        '新的一天第一次进 AI 对话，弹三个视频给你挑，点了就帮你分析',
        AiDaily.on,
        (v) => st.setFlag(AiDaily.key, v),
        icon: Icons.wb_sunny_outlined,
        keys: '每天 推荐 弹出 视频 分析 第二天',
      ),
    ]),
    const SettingGroup('插件 / 对话', [
      SettingItem('AI 插件 MCP 远程插件 插件市场 自动压缩上下文 摘要 token', AiExtraTiles()),
    ]),
  ];

  /// iPhone 版没有「自动化」那一类，它挪到「本机与账号」里
  SettingItem _readOnly() => _switch(
    '只读模式',
    Plat.ios
        ? '开着时不点赞、不投币、不评论，AI 也不能做这些。只看和下载'
        : '开着时不点赞、不投币、不评论、不发私信，巡检也停；AI 也不能做这些。只看和下载',
    st.readOnly,
    (v) => st.setFlag('readOnly', v),
  );

  List<SettingGroup> _auto() => [
    SettingGroup('自动点赞 / 投币', [
      _switch('自动点赞', '', st.autoLike, (v) => st.autoLike = v),
      _switch(
        '自动投币',
        '单个 UP 可在「选择 UP」里设为只点赞',
        st.autoCoin,
        (v) => st.autoCoin = v,
      ),
      _numberTile(
        '每天最多自动投币',
        '点一下随便填；硬币不够会自动停',
        st.coinPerDay,
        '个',
        9999,
        (v) => st.coinPerDay = v,
      ),
      _stepper(
        '每个视频投几个币',
        '原创最多 2，转载只能 1（自动降）',
        st.coinPerVideo,
        1,
        2,
        (v) => st.coinPerVideo = v,
      ),
      _numberTile(
        '保留硬币',
        '账户至少留这么多个不投（批量投币也遵守）',
        st.coinReserve,
        '个',
        9999,
        (v) => st.coinReserve = v,
      ),
    ]),
    SettingGroup('巡检（自动轮询）', [
      _stepper(
        '每位 UP 看最新几个',
        '1 = 只关照最新那一个',
        st.perUp,
        1,
        10,
        (v) => st.perUp = v,
      ),
      _stepper(
        '每次最多处理几个',
        '越少越不容易被风控',
        st.maxPerRun,
        1,
        50,
        (v) => st.maxPerRun = v,
      ),
      _numberTile(
        '打开 App 时自动巡检',
        '打开 / 切回 App 时距上次超过这么久就跑一次；0 = 关',
        st.autoGapMin,
        '分钟',
        1440,
        (v) => st.autoGapMin = v,
      ),
      _numberTile(
        '开着 App 时定时巡检',
        '屏幕亮着、App 在前台时每隔多久跑一次；0 = 关（建议 ≥15）',
        st.pollMin,
        '分钟',
        1440,
        (v) => st.pollMin = v,
      ),
      _scheduleTile(),
      _readOnly(),
      _switch(
        '自动做每日任务',
        '巡检时顺手完成「观看」「分享」，各 +5 经验',
        st.dailyTask,
        (v) => st.dailyTask = v,
      ),
    ]),
    SettingGroup('批量操作 / @ 评论', [
      _numberTile(
        '批量操作间隔',
        '每个视频之间至少等几秒，太快容易被风控（建议 ≥3）',
        st.batchGapSec,
        '秒',
        120,
        (v) => st.batchGapSec = v,
      ),
      _numberTile(
        '评论 @ 间隔',
        '每条评论之间至少隔几秒，发太快会被吞评 / 禁言（建议 ≥30）',
        st.atGapSec,
        '秒',
        600,
        (v) => st.atGapSec = v,
      ),
    ]),
  ];

  List<SettingGroup> _download() {
    final qns = <int, String>{
      for (final q in const [127, 126, 125, 120, 116, 112, 80, 64, 32, 16])
        q: q > 80 ? '${qnLabel(q)} ★' : qnLabel(q),
    };
    return [
      SettingGroup('画质', [
        _dropdown<int>(
          '清晰度',
          '★ 一般要大会员；拿不到会自动降到最高可用',
          st.dlQn,
          qns,
          (v) => st.dlQn = v,
        ),
        _dropdown<String>('视频编码', '不懂就选 AVC，所有设备都能放', st.dlCodec, const {
          'avc': 'AVC 兼容',
          'hevc': 'HEVC 省空间',
          'av1': 'AV1 最小',
        }, (v) => st.dlCodec = v),
        _switch(
          '无损 / 杜比音轨',
          '有 Hi-Res 无损或杜比全景声时优先用（要大会员，文件更大）',
          st.dlHiRes,
          (v) => st.dlHiRes = v,
        ),
        if (st.dlHiRes)
          _switch(
            '顺带一条 AAC 兼容音轨',
            '无损 / 杜比很多播放器放不出声，打开后 MP4 里有两条音轨，默认放 AAC',
            st.dlAacCompat,
            (v) => st.dlAacCompat = v,
          ),
        _dropdown<int>(
          'MP3 码率',
          '固定码率 44.1kHz，老 MP3 机 / 学习机都能放',
          st.mp3Kbps,
          const {128: '128k 最稳', 192: '192k 推荐', 256: '256k', 320: '320k 最好'},
          (v) => st.mp3Kbps = v,
        ),
        // v1.2.0：转码提速
        _dropdown<String>(
          '只要音频时存成',
          'M4A 不转码最快，但老 MP3 机可能放不了',
          st.audioFmt,
          const {'mp3': 'MP3（要转码）', 'm4a': 'M4A（不转码）'},
          (v) => st.audioFmt = v,
        ),
        if (st.audioFmt == 'mp3') ...[
          _switch(
            '快速转 MP3',
            '编码算法降一档，快不少，听感几乎没差',
            st.mp3Fast,
            (v) => st.mp3Fast = v,
            keys: '转码 加速',
          ),
          _switch(
            '长音频分段并行转',
            '10 分钟以上切成几段同时转，多核手机快 2～4 倍；接缝处可能有极短停顿',
            st.mp3Parallel,
            (v) => st.mp3Parallel = v,
            keys: '转码 加速 多线程',
          ),
          _switch(
            '保持原采样率',
            '不转成 44.1kHz，省一道运算；极老的 MP3 机可能不认 48kHz',
            st.mp3KeepRate,
            (v) => st.mp3KeepRate = v,
            keys: '转码 加速',
          ),
          _switch(
            '单声道',
            '讲课 / 有声书够用，转得更快、文件小一半',
            st.mp3Mono,
            (v) => st.mp3Mono = v,
            keys: '转码 加速',
          ),
        ],
        _switch(
          '多 P 视频全部下载',
          '关掉就只下 P1',
          st.dlAllParts,
          (v) => st.dlAllParts = v,
          keys: '分P',
        ),
        _chips(
          Icons.subtitles_outlined,
          '字幕格式',
          'TXT 纯文字 · MD 带时间戳 · SRT 能挂到播放器',
          const ['txt', 'md', 'srt'],
          () => st.subFormats,
          (s) => st.subFormats = s,
        ),
        _switch(
          '没有人工字幕时用 AI 字幕',
          'B站 自动生成的字幕，偶尔有错字',
          st.subUseAi,
          (v) => st.subUseAi = v,
        ),
        _switch(
          '双语字幕',
          '下载的字幕一句里放两种语言（上原文、下另一种），B站 有第二种语言时直接用',
          st.subBilingual,
          (v) => st.subBilingual = v,
          keys: '中英 对照 翻译 英文',
        ),
        if (st.subBilingual) ...[
          _dropdown<String>('第二种语言', '和主字幕配对的语言', st.subSecondLang, const {
            'auto': '自动（中文配英文）',
            'en': '英文',
            'zh': '中文',
            'ja': '日文',
          }, (v) => st.subSecondLang = v),
          _switch(
            '没有时用 AI 翻译',
            AiConfig.current.ready
                ? '用你在 AI 助手里配置的模型翻，会花你自己的额度'
                : '要先在「AI 助手」里配好模型',
            st.subAiTranslate,
            (v) => st.subAiTranslate = v,
            enabled: AiConfig.current.ready,
          ),
        ],
        _link(
          Icons.help_outline,
          '画质 / 格式怎么选？',
          '编码、清晰度、音轨、MP3 的区别',
          _formatHelp,
        ),
      ]),
      SettingGroup('封装 / 媒体库', [
        // iPhone 上固定 MP4：自带的播放器和相册都放不了 MKV
        if (Store.canMkv)
          _dropdown<String>(
            '视频格式',
            'MKV 能把字幕、弹幕一起封进去；相册 / 车机放不了就选 MP4',
            st.dlContainer,
            const {'mp4': 'MP4 兼容', 'mkv': 'MKV 全能'},
            (v) => st.dlContainer = v,
          ),
        if (st.dlContainer == 'mkv') ...[
          _switch(
            'MKV 里封字幕',
            '有 CC 字幕就一起封进去，播放器里能开关、切语言',
            st.mkvSubs,
            (v) => st.mkvSubs = v,
          ),
          _switch(
            'MKV 里封弹幕',
            '弹幕转成一条字幕轨，默认不显示，想看时在播放器里选「弹幕」',
            st.mkvDanmaku,
            (v) => st.mkvDanmaku = v,
          ),
        ],
        _switch(
          '封面嵌进视频',
          '相册、文件管理器、播放器里的缩略图就是视频封面',
          st.dlCoverEmbed,
          (v) => st.dlCoverEmbed = v,
        ),
        _switch(
          '写入章节',
          'UP 分了段落的视频，播放器里能按章节跳（MX、VLC、mpv、Kodi 都支持）',
          st.dlChapters,
          (v) => st.dlChapters = v,
        ),
        _switch(
          '写 NFO（Jellyfin / Emby / Kodi）',
          '视频旁边放同名 .nfo 和海报，媒体库直接认出标题、简介、UP、标签${Plat.ios ? '' : '。安卓 11+ 要给「所有文件访问」'}',
          st.dlNfo,
          (v) => st.dlNfo = v,
        ),
      ]),
      SettingGroup('弹幕', [
        _chips(
          Icons.chat_bubble_outline,
          '弹幕格式',
          'ASS 能挂到本地播放器 · XML 是 B站 原始格式，弹幕工具能用',
          const ['ass', 'xml'],
          () => st.dmFormats,
          (s) => st.dmFormats = s,
        ),
        _switch(
          '弹幕存到视频旁边',
          Plat.ios
              ? '和视频同名，VLC 这类播放器能自动加载'
              : '和视频同名，MX / VLC 等播放器自动加载；安卓 11+ 要给「所有文件访问」',
          st.dmBesideVideo,
          (v) => st.dmBesideVideo = v,
        ),
        _dropdown<int>('显示区域', '滚动弹幕最多铺到屏幕哪里', st.dmArea, const {
          25: '上 1/4',
          50: '上半屏',
          75: '上 3/4',
          100: '全屏',
        }, (v) => st.dmArea = v),
        _dropdown<int>('不透明度', '弹幕', st.dmOpacity, const {
          100: '100%',
          80: '80%',
          60: '60%',
          40: '40%',
        }, (v) => st.dmOpacity = v),
        _dropdown<int>('滚动速度', '一条弹幕从右飘到左要几秒', st.dmSpeed, const {
          6: '快 6 秒',
          8: '8 秒',
          10: '标准 10 秒',
          12: '慢 12 秒',
        }, (v) => st.dmSpeed = v),
        _dropdown<int>('字号', '弹幕', st.dmFontPct, const {
          80: '小',
          100: '标准',
          120: '大',
          150: '特大',
        }, (v) => st.dmFontPct = v),
      ]),
      SettingGroup('文件', [
        // v1.5：用流量时先问我 / 照常下载 / 只用 Wi-Fi
        _dropdown<NetMode>(
          '用手机流量时',
          NetGuard.desc(NetGuard.mode),
          NetGuard.mode,
          {for (final m in NetMode.values) m: NetGuard.label(m)},
          (v) => NetGuard.setMode(v),
        ),
        _stepper(
          '同时下载几个',
          '太多会抢网速，手机也会烫（1～6）',
          st.dlConcurrency,
          1,
          6,
          (v) => st.dlConcurrency = v,
        ),
        // iPhone 上只能存在喵载自己的文件夹里，没得选，告诉他去哪找
        if (Plat.ios)
          const SettingItem(
            '下载目录 文件夹 路径 存到哪 文件 App 相册',
            ListTile(
              key: ValueKey('iosDlDir'),
              title: Text('下载存在哪'),
              subtitle: Text(
                '系统自带的「文件」App → 我的 iPhone（或 iPad）→ 喵载。'
                '想放进相册，在「已下载」里点那一条右边的「⋮」→「存到相册」',
              ),
            ),
          )
        else
          SettingItem(
            '下载目录 文件夹 路径 存到哪 恢复默认',
            ListTile(
              title: const Text('下载目录'),
              subtitle: Text(
                st.dlDir.isEmpty
                    ? Plat.desktop
                          ? '默认：「下载\\${Batch.album}」里的 视频 / 音乐 / 封面… 文件夹'
                          : '默认：视频 → Movies/${Batch.album}，MP3 → Music/${Batch.album}，图片 → Pictures/${Batch.album}（相册 / 音乐 App 都能看到）'
                    : st.dlDir,
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (st.dlDir.isNotEmpty)
                    IconButton(
                      tooltip: '恢复默认',
                      icon: const Icon(Icons.restart_alt),
                      onPressed: () => setState(() => st.dlDir = ''),
                    ),
                  const Icon(Icons.folder_open),
                ],
              ),
              onTap: _pickDir,
            ),
          ),
        if (Plat.desktop)
          _switch(
            '关窗口时缩到托盘',
            '开着：点 × 只是藏到右下角「^」里，下载和定时巡检接着跑；关掉：点 × 直接退出',
            st.flag('closeToTray', true),
            (v) => st.setFlag('closeToTray', v),
          ),
        if (Plat.desktop)
          SettingItem(
            '快捷键 键盘 鼠标 右键 电脑版',
            ExpansionTile(
              title: const Text('键盘和鼠标怎么用'),
              subtitle: const Text('Esc 返回，右键等于长按，Ctrl+1～5 切换页面'),
              shape: const Border(),
              childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              children: [
                for (final (k, v) in DeskKeys.help)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Row(
                      children: [
                        SizedBox(width: 120, child: Text(k, style: Ty.num(13))),
                        Expanded(child: Text(v)),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        if (Plat.desktop)
          _switch(
            '开机自动启动',
            '登录 Windows 后自动打开，安静待在右下角「^」里',
            st.flag('autoStart', false),
            (v) => DeskTray.I.setAutoStart(v),
          ),
        if (Plat.desktop)
          SettingItem(
            'ffmpeg 合并 转码 电脑版',
            ListTile(
              title: const Text('ffmpeg.exe（合并音视频、转 MP3 用）'),
              subtitle: FutureBuilder<String?>(
                future: Ff.exe(),
                builder: (context, s) => Text(
                  s.connectionState != ConnectionState.done
                      ? '查找中…'
                      : (s.data ?? '没找到：下载包里的 ffmpeg 文件夹被删了？点这里选一下 ffmpeg.exe'),
                ),
              ),
              trailing: st.str(Ff.prefKey).isEmpty
                  ? const Icon(Icons.folder_open)
                  : IconButton(
                      tooltip: '用自带的',
                      icon: const Icon(Icons.restart_alt),
                      onPressed: () async {
                        await st.drop(Ff.prefKey);
                        await Ff.exe(fresh: true);
                        if (mounted) setState(() {});
                      },
                    ),
              onTap: _pickFfmpeg,
            ),
          ),
        _switch(
          '已存在就跳过',
          '目录里已有同名文件时不重复下载',
          st.dlSkipExist,
          (v) => st.dlSkipExist = v,
        ),
        if (st.dlDir.isNotEmpty && !Plat.ios)
          _switch(
            '按类型分文件夹',
            '视频 / 音乐 / 封面 / 头像 各放一个子文件夹',
            st.dlSubDirs,
            (v) => st.dlSubDirs = v,
          ),
        _dropdown<int>('文件命名', '文件名', st.dlNaming, const {
          0: '标题',
          1: 'UP主 - 标题',
          2: '标题 [BV号]',
        }, (v) => st.dlNaming = v),
        _switch(
          '按收藏夹 / 合集分文件夹',
          '从收藏夹、合集、订阅下的视频放进以它名字命名的子文件夹；多 P 视频也单独一个',
          st.dlGroupDirs,
          (v) => st.dlGroupDirs = v,
        ),
        _switch(
          '按 UP 主分文件夹',
          '再按 UP 主名字分一层，整个收藏夹一起下时好找',
          st.flag('dlByUp', false),
          (v) => st.setFlag('dlByUp', v),
        ),
        _link(
          Icons.bar_chart,
          '统计',
          '每天流量${Plat.ios ? '' : '和投币'}、最常看的 UP 主、下载按月数一数',
          () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const DlStatsPage()),
          ),
        ),
        _switch(
          '合集按顺序编号',
          '文件名前面加 01、02…，按合集里的顺序排',
          st.dlNumber,
          (v) => st.dlNumber = v,
        ),
      ]),
      SettingGroup('加速', [
        _stepper(
          '每个文件几条连接',
          '把一个文件切成几段同时下，CDN 限速时提速明显；1 = 不切（1～8）',
          st.dlConns,
          1,
          8,
          (v) => st.dlConns = v,
        ),
        _dropdown<int>(
          '失败自动重试',
          '断网、CDN 抽风时自动再下，间隔 10 秒、30 秒、90 秒…越来越长',
          st.dlRetry,
          const {0: '不重试', 1: '1 次', 3: '3 次', 5: '5 次'},
          (v) => st.dlRetry = v,
        ),
        _switch(
          '先测速再选线路',
          'B站 每个视频给好几条 CDN，先各下一小段比比快慢，挑最快的',
          st.dlSpeedTest,
          (v) => st.dlSpeedTest = v,
        ),
        if (!Plat.ios) // iPhone 上一直是开的
          _switch(
            '按手机能力自动换编码',
            '选了 HEVC / AV1 但这台手机硬解不了时，自动换成能流畅放的编码',
            st.dlAutoCodec,
            (v) => st.dlAutoCodec = v,
          ),
        const SettingItem('本机解码能力 硬解 软解 AVC HEVC AV1 4K', _CodecTile()),
      ]),
    ];
  }

  List<SettingGroup> _tools() => [
    SettingGroup('订阅', [
      _link(
        Icons.subscriptions_outlined,
        '订阅 UP 主',
        '有新投稿自动下载',
        () => _push(const SubsPage()),
        keys: '新投稿 自动下载 追更',
      ),
    ]),
    SettingGroup('播放', [
      if (!Plat.ios)
        _switch(
          '按 Home 键自动小窗',
          '在 App 里看视频时切出去，自动变成画中画小窗（系统要支持）',
          st.flag('pipAuto', true),
          (v) => st.setFlag('pipAuto', v),
          icon: Icons.picture_in_picture_alt_outlined,
          keys: '画中画 小窗 悬浮',
        ),
      _switch(
        '边听边存',
        '只听声音时顺手存一份，再听不用联网；最多占 300 MB，满了先删最久没听的',
        st.flag('audioCache', true),
        (v) => st.setFlag('audioCache', v),
        icon: Icons.offline_pin_outlined,
        keys: '缓存 离线 音频 听过',
      ),
      _switch(
        '用流量时也边听边存',
        '默认只在 Wi-Fi 下存，打开后用手机流量时也会多下一份',
        st.flag('audioCacheMetered', false),
        (v) => st.setFlag('audioCacheMetered', v),
        icon: Icons.signal_cellular_alt,
        keys: '缓存 流量 移动数据 音频',
      ),
      _link(Icons.cleaning_services_outlined, '清空听过的缓存', '', () async {
        await AudioCache.clear();
        if (mounted) _snack('缓存清空了');
      }, keys: '缓存 清理 音频'),
    ]),
    SettingGroup('工具', [
      _link(
        Icons.settings_backup_restore_rounded,
        '备份与恢复',
        '设置导出到文件或 WebDAV，换手机导回去（不含登录和 Key）',
        () => _push(const BackupPage()),
        keys: '导出 导入 换手机 迁移 WebDAV 坚果云 网盘',
      ),
      _link(
        Icons.merge_type,
        '合并 B站 缓存',
        Plat.ios
            ? '把从安卓手机、电脑拷来的 B站 缓存文件夹合成 mp4。苹果不让直接读 B站 App 里的'
            : '把从 B站 App 缓存目录拷出来的文件夹合成 mp4',
        () => _push(const CachePage()),
        keys: '离线缓存 download 合成',
      ),
      _switch(
        '识别剪贴板里的 B站 链接',
        Plat.ios
            ? '打开 / 切回喵载时，发现刚复制了链接就问一句。点了「看看」，iPhone 还会问能不能粘贴，点允许就行'
            : '打开 / 切回 App 时，剪贴板里有没问过的链接就问一句要不要解析',
        st.clipDetect,
        (v) => st.clipDetect = v,
        icon: Icons.content_paste_search_outlined,
        keys: '复制 链接 分享',
      ),
    ]),
  ];

  List<SettingGroup> _background() => [
    SettingGroup('通知', [
      _switch(
        '下载完发通知',
        Plat.desktop
            ? '全部下完弹一条提醒，只下了一个时点一下就打开；下的时候任务栏图标上有进度'
            : '全部下完弹一条通知，只下了一个时点通知能直接打开',
        st.dlNotify,
        (v) => st.dlNotify = v,
      ),
      if (Plat.ios)
        _link(
          Icons.notifications_active_outlined,
          '没弹通知？',
          '到系统设置里把喵载的通知打开',
          () async {
            final r = await Native.appSettings();
            if (r != null && mounted) _snack('打不开系统设置：$r');
          },
          keys: '通知 权限 横幅 声音',
        ),
    ]),
    if (Plat.ios)
      const SettingGroup('切到后台', [
        SettingItem(
          '后台 锁屏 下载 停 继续 被杀',
          ListTile(
            key: ValueKey('iosBack'),
            leading: Icon(Icons.pause_circle_outline_rounded),
            title: Text('下载会停一停'),
            subtitle: Text(
              '锁屏或切走大约半分钟后，iPhone 会让喵载停下。下好的部分都留着，回来接着下。'
              '同时在听歌的话，后台也能继续下',
            ),
          ),
        ),
      ]),
    // v1.7.1：通知栏 / 锁屏的播放卡片
    if (!Plat.desktop && !Plat.ios)
      SettingGroup('听歌的通知栏', [
        _link(
          Icons.queue_music_rounded,
          '播放卡片样式',
          NotifStyle.label(NotifStyle.value),
          _pickNotifStyle,
          keys: '通知栏 锁屏 进度条 播放 按钮 小米 MIUI 安卓9 下一首 暂停',
          key: const ValueKey('notifStyle'),
        ),
      ]),
    if (!Plat.desktop && !Plat.ios)
      const SettingGroup('后台运行', [
        SettingItem('电池优化 后台 被杀 锁屏 应用详情 启动管理 自启动 华为 小米 OPPO', _BatteryTile()),
      ]),
  ];

  Future<void> _pickNotifStyle() async {
    final cur = NotifStyle.value;
    final v = await showModalBottomSheet<String>(
      isScrollControlled: true,
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: SheetScroll(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final x in NotifStyle.values)
                ListTile(
                  leading: Icon(
                    x == cur
                        ? Icons.radio_button_checked_rounded
                        : Icons.radio_button_unchecked_rounded,
                  ),
                  title: Text(NotifStyle.label(x)),
                  subtitle: Text(NotifStyle.sub(x)),
                  onTap: () => Navigator.pop(ctx, x),
                ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
    if (v == null || v == cur) return;
    await NotifStyle.set(v);
    if (mounted) setState(() {});
  }

  List<SettingGroup> _device() => [
    SettingGroup('本机 / 兼容性', [
      SettingItem(
        Plat.ios ? '本机信息 手机型号 系统 iOS 兼容' : '本机信息 手机型号 系统 安卓 鸿蒙 兼容 API',
        const _DeviceTile(),
      ),
      SettingItem(
        '登录信息存储 加密 密钥库 ${Plat.ios ? '钥匙串 Keychain' : 'Keystore'} Cookie 安全',
        ListTile(
          leading: Icon(
            BiliApi.I.cookieEncrypted
                ? Icons.lock_outline
                : Icons.lock_open_outlined,
          ),
          title: const Text('登录信息存储'),
          subtitle: Text(
            BiliApi.I.cookieEncrypted
                ? Plat.desktop
                      ? '已用 Windows 数据保护（DPAPI）按你的 Windows 账号加密，拷到别的电脑解不开'
                      : Plat.ios
                      ? '已加密保存，钥匙放在系统的钥匙串里，只有这台设备解得开'
                      : '已用系统密钥库（Android Keystore）加密保存，换手机 / 拷文件也拿不走'
                : Plat.ios
                ? '系统的钥匙串用不了，登录信息按普通文件保存（只有喵载能读）'
                : '这台手机的系统密钥库不可用，登录信息按普通文件保存（只有本 App 能读）',
          ),
        ),
      ),
    ]),
    SettingGroup('账号', [
      if (Plat.ios) _readOnly(),
      _link(
        Icons.switch_account_outlined,
        '切换账号',
        '存好几个账号，点一下切换（只切换，不跨号操作）',
        () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const AccountsPage()),
        ),
        keys: '多账号 小号',
      ),
      SettingItem(
        '退出登录 注销 账号',
        ListTile(
          key: const ValueKey('logout'),
          leading: const Icon(Icons.logout, color: Colors.red),
          title: const Text('退出登录', style: TextStyle(color: Colors.red)),
          subtitle: const Text('B站 那边的登录也一起失效，设置都留着'),
          onTap: _logout,
        ),
      ),
      SettingItem(
        '清空全部数据 删除 重置 隐私',
        ListTile(
          key: const ValueKey('wipe'),
          leading: const Icon(Icons.delete_forever_outlined, color: Colors.red),
          title: const Text('清空全部数据', style: TextStyle(color: Colors.red)),
          subtitle: const Text('退出登录并删掉 App 里存的一切，下载好的文件不删'),
          onTap: _wipe,
        ),
      ),
    ]),
    if (st.devMode)
      SettingGroup('开发者', [
        _link(
          Icons.developer_mode_outlined,
          '开发者选项',
          '日志（打码）、崩溃记录、缓存大小和清理',
          () => _push(const DevPage()),
          keys: '日志 崩溃 缓存 清理 调试',
          key: const ValueKey('devEntry'),
        ),
      ]),
  ];
}

/// 行尾的小箭头，永远是灰的，不跟着分类的颜色走
class _Chev extends StatelessWidget {
  const _Chev();
  @override
  Widget build(BuildContext context) => Icon(
    Icons.chevron_right_rounded,
    size: 20,
    color: Theme.of(context).colorScheme.outline,
  );
}

/// 电池优化状态 + 一键去关；从系统设置回来自动刷新
class _BatteryTile extends StatefulWidget {
  const _BatteryTile();
  @override
  State<_BatteryTile> createState() => _BatteryTileState();
}

class _BatteryTileState extends State<_BatteryTile>
    with WidgetsBindingObserver {
  bool? _ignored;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    final v = await Native.batteryIgnored();
    if (mounted) setState(() => _ignored = v);
  }

  void _snack(String s) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));

  @override
  Widget build(BuildContext context) {
    final ok = _ignored;
    return Column(
      children: [
        ListTile(
          leading: Icon(
            ok == true ? Icons.battery_charging_full : Icons.battery_alert,
            color: ok == false ? Theme.of(context).colorScheme.error : null,
          ),
          title: const Text('电池优化'),
          subtitle: Text(
            ok == null
                ? '读取中…'
                : ok
                ? '已关闭：锁屏 / 切后台时下载不容易被系统掐断'
                : '开着：锁屏久了系统可能暂停下载。点右边去关掉（只影响本 App）',
          ),
          trailing: ok == false
              ? FilledButton.tonal(
                  onPressed: () async {
                    final r = await Native.requestBattery();
                    if (!mounted) return;
                    if (r == 'list') {
                      _snack('在列表里找到「喵载」，改成「不优化 / 允许」');
                    } else if (r != null) {
                      _snack('打不开系统设置：$r');
                    }
                  },
                  child: const Text('去关闭'),
                )
              : null,
        ),
        FutureBuilder<DeviceInfo>(
          future: Native.device(),
          builder: (context, s) => s.data?.isHuawei == true
              ? _huawei()
              : ListTile(
                  leading: const Icon(Icons.settings_applications_outlined),
                  title: const Text('应用详情 / 启动管理'),
                  subtitle: const Text('小米、OPPO、vivo 等还要在这里允许「自启动 / 后台活动」'),
                  trailing: const Icon(Icons.open_in_new, size: 18),
                  onTap: () async {
                    final r = await Native.appSettings();
                    if (r != null && mounted) _snack('打不开系统设置：$r');
                  },
                ),
        ),
      ],
    );
  }

  /// 华为、鸿蒙锁屏后会自己关后台，「电池优化」那一项管不到它，要去「应用启动管理」里放行。
  /// 步骤照华为官网「应用无法后台运行怎么办」写
  Widget _huawei() => ListTile(
    leading: const Icon(Icons.settings_applications_outlined),
    title: const Text('华为 / 鸿蒙：允许在后台下载'),
    subtitle: const Text(
      '点进去找到「喵载」，关掉「自动管理」，弹出来的三项都打开。\n'
      '下大文件时再把喵载在多任务里往下拉一下锁住，别开省电模式',
    ),
    isThreeLine: true,
    trailing: const Icon(Icons.open_in_new, size: 18),
    onTap: () async {
      final r = await Native.launchManager();
      if (!mounted || r == null) return;
      _snack(r == 'app' ? '没找到启动管理，在这一页点「耗电详情 → 启动管理」' : '打不开系统设置：$r');
    },
  );
}

/// 显示这台手机能硬解哪些编码（1080P / 4K 各查一次）
class _CodecTile extends StatelessWidget {
  const _CodecTile();

  static String _fmt(Map<String, bool> m) {
    String one(String k, String name) {
      if (m['${k}Hw'] == true) return '$name 硬解';
      if (m[k] == true) return '$name 仅软解';
      return '$name ×';
    }

    return '${one('avc', 'AVC')} · ${one('hevc', 'HEVC')} · ${one('av1', 'AV1')}';
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<Map<String, bool>>>(
      future: Future.wait([Native.codecs(), Native.codecs(w: 3840, h: 2160)]),
      builder: (context, snap) {
        final d = snap.data;
        return ListTile(
          leading: const Icon(Icons.memory),
          title: const Text('本机解码能力'),
          subtitle: Text(
            d == null
                ? '检测中…'
                : '1080P：${_fmt(d[0])}\n4K：${_fmt(d[1])}\n「仅软解」能放但费电发烫，大视频可能卡',
            style: const TextStyle(height: 1.5),
          ),
          isThreeLine: true,
        );
      },
    );
  }
}

/// 显示手机系统信息，并说明能不能正常用
class _DeviceTile extends StatelessWidget {
  const _DeviceTile();

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<DeviceInfo>(
      future: Native.device(),
      builder: (context, snap) {
        final d = snap.data;
        if (d == null) {
          return const ListTile(title: Text('读取中…'));
        }
        if (d.desktop) {
          return ListTile(
            leading: const Icon(Icons.desktop_windows_outlined),
            title: const Text('本机信息'),
            subtitle: Text(
              '${d.release}\n电脑版：下载默认存到「下载\\${Batch.album}」，合并 / 转 MP3 用自带的 ffmpeg',
              style: const TextStyle(height: 1.5),
            ),
            isThreeLine: true,
          );
        }
        if (Plat.ios) {
          final pad = d.model.toLowerCase().contains('ipad');
          return ListTile(
            leading: Icon(
              pad ? Icons.tablet_mac_rounded : Icons.phone_iphone_rounded,
            ),
            title: const Text('本机信息'),
            subtitle: Text(
              '${d.model} · ${pad ? 'iPadOS' : 'iOS'} ${d.release}\n'
              '下载存在「文件」App → 我的 ${pad ? 'iPad' : 'iPhone'} → 喵载，不用给权限',
              style: const TextStyle(height: 1.5),
            ),
            isThreeLine: true,
          );
        }
        final lines = <String>[];
        final sys = d.harmony.isNotEmpty
            ? '${d.harmony}（兼容安卓 ${d.release}）'
            : '安卓 ${d.release}';
        lines.add('${d.brand} ${d.model} · $sys · API ${d.sdk}');
        if (d.sdk > 0 && d.sdk < 24) {
          lines.add('系统太老（低于安卓 7.0），下载合并功能用不了');
        } else if (d.sdk <= 28) {
          lines.add('安卓 9 及以下：第一次下载会要「存储」权限，给了就行');
        } else if (d.sdk >= 30) {
          lines.add('下载默认存到 Movies / Music / Pictures，不用额外权限；自定义目录才要「所有文件访问」');
        }
        if (d.isHuawei) {
          lines.add(
            d.harmony.isNotEmpty
                ? '鸿蒙 4 及以下可以直接用。下载完如果相册里没马上出现，过几秒或者重启相册就有'
                : '华为 / 荣耀手机：可以正常用',
          );
          lines.add(
            '下载时会挂一个常驻通知保持后台运行；华为手机管家仍可能杀后台，'
            '建议在下面「后台运行」里关掉电池优化，并在「应用启动管理」里把本 App 改成手动管理、允许后台活动',
          );
        }
        return ListTile(
          leading: Icon(d.isHuawei ? Icons.phone_android : Icons.android),
          title: const Text('本机信息'),
          subtitle: Text(lines.join('\n'), style: const TextStyle(height: 1.5)),
          isThreeLine: true,
        );
      },
    );
  }
}
