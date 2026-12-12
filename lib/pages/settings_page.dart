import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../ai.dart';
import '../api.dart';
import '../batch.dart';
import '../native.dart';
import '../store.dart';
import '../theme.dart';
import '../theme_ctl.dart';
import 'ai_chat_page.dart';
import 'cache_page.dart';
import 'subs_page.dart';
import 'theme_page.dart';

// 下载相关选项参考了 PiliPlus / BBDown / yt-dlp 的常用设置：清晰度、编码、音质、并发、目录、命名、跳过已存在、分 P
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final st = Store.I;

  Widget _stepper(String title, String sub, int value, int min, int max, void Function(int) set) {
    return ListTile(
      title: Text(title),
      subtitle: Text(sub),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            icon: const Icon(Icons.remove_circle_outline),
            onPressed: value > min ? () => setState(() => set(value - 1)) : null,
          ),
          SizedBox(
            width: 24,
            child: Text(
              '$value',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          IconButton(
            icon: const Icon(Icons.add_circle_outline),
            onPressed: value < max ? () => setState(() => set(value + 1)) : null,
          ),
        ],
      ),
    );
  }

  /// 点一下弹出输入框，数字随便填
  Widget _numberTile(
    String title,
    String sub,
    int value,
    String unit,
    int max,
    void Function(int) set,
  ) {
    return ListTile(
      title: Text(title),
      subtitle: Text(sub),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('$value $unit', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(width: 4),
          const Icon(Icons.edit_outlined, size: 18),
        ],
      ),
      onTap: () async {
        final v = await _askNumber(title, value, max);
        if (v != null) setState(() => set(v));
      },
    );
  }

  Future<int?> _askNumber(String title, int current, int max) {
    final ctl = TextEditingController(text: '$current');
    return showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: ctl,
          autofocus: true,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: InputDecoration(helperText: '0 ～ $max'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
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
  Widget _dropdown<T>(
    String title,
    String sub,
    T value,
    Map<T, String> items,
    void Function(T) set,
  ) {
    return ListTile(
      title: Text(title),
      subtitle: Text(sub),
      trailing: DropdownButton<T>(
        value: items.containsKey(value) ? value : items.keys.first,
        underline: const SizedBox(),
        items: [
          for (final e in items.entries) DropdownMenuItem(value: e.key, child: Text(e.value)),
        ],
        onChanged: (v) {
          if (v != null) setState(() => set(v));
        },
      ),
    );
  }

  Widget _section(String title, List<Widget> children) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
          child: Text(
            title,
            style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 13),
          ),
        ),
        // 分组卡片（借鉴 link-downloader：圆角大卡 + 细边框）
        Card(
          margin: EdgeInsets.zero,
          elevation: 0,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
          ),
          child: Column(children: children),
        ),
      ],
    ),
  );

  Future<void> _pickDir() async {
    // ignore: deprecated_member_use
    final dir = await FilePicker.getDirectoryPath(dialogTitle: '选下载目录');
    if (dir == null || dir.isEmpty || !mounted) return;
    if (dir.startsWith('content://')) {
      _snack('这个位置拿不到真实路径（比如 SD 卡 / 云盘），换个手机内部存储的文件夹吧');
      return;
    }
    final ok = await Batch.ensureWritable(dir);
    if (!mounted) return;
    if (!ok) {
      _snack('没有写入权限：请在系统设置里给本 App「所有文件访问」权限后再选一次');
      return;
    }
    setState(() => st.dlDir = dir);
    _snack('以后下载都存到：$dir');
  }

  void _snack(String s) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));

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
        actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('知道了'))],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final qns = <int, String>{
      for (final q in const [127, 126, 125, 120, 116, 112, 80, 64, 32, 16])
        q: q > 80 ? '${qnLabel(q)} ★' : qnLabel(q),
    };
    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          _section('外观', [
            ListTile(
              key: const ValueKey('themeEntry'),
              leading: const Icon(Icons.palette_outlined),
              title: const Text('主题风格'),
              subtitle: Text(
                '${ThemeCtl.I.prefs.style.label} · ${themeModeLabel(ThemeCtl.I.prefs.mode)}'
                '${ThemeCtl.I.prefs.pureBlack ? ' · 纯黑' : ''}',
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () async {
                await Navigator.push(context, MaterialPageRoute(builder: (_) => const ThemePage()));
                if (mounted) setState(() {});
              },
            ),
          ]),
          _section('AI 助手', [
            ListTile(
              leading: const Icon(Icons.auto_awesome_outlined),
              title: const Text('AI 模型'),
              subtitle: Text(
                AiConfig.current.ready
                    ? '${AiConfig.current.provider.label} · ${AiConfig.current.label}'
                    : '未配置：填上 OpenAI 兼容 / Azure / Anthropic 的地址和 Key 就能用对话操控',
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () async {
                await Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const AiSettingsPage()),
                );
                if (mounted) setState(() {});
              },
            ),
            SwitchListTile(
              secondary: const Icon(Icons.chat_bubble_outline),
              title: const Text('主页用 AI 对话模式'),
              subtitle: const Text('关掉就是原来的概览页；主页标题也能点开切换'),
              value: st.aiMode && AiConfig.current.ready,
              onChanged: AiConfig.current.ready ? (v) => setState(() => st.aiMode = v) : null,
            ),
            const AiExtraTiles(),
          ]),
          _section('自动点赞 / 投币', [
            SwitchListTile(
              title: const Text('自动点赞'),
              value: st.autoLike,
              onChanged: (v) => setState(() => st.autoLike = v),
            ),
            SwitchListTile(
              title: const Text('自动投币'),
              subtitle: const Text('单个 UP 可在「选择 UP」里设为只点赞'),
              value: st.autoCoin,
              onChanged: (v) => setState(() => st.autoCoin = v),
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
          _section('巡检（自动轮询）', [
            _stepper('每位 UP 看最新几个', '1 = 只关照最新那一个', st.perUp, 1, 10, (v) => st.perUp = v),
            _stepper('每次最多处理几个', '越少越不容易被风控', st.maxPerRun, 1, 50, (v) => st.maxPerRun = v),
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
            SwitchListTile(
              title: const Text('自动做每日任务'),
              subtitle: const Text('巡检时顺手完成「观看」「分享」，各 +5 经验'),
              value: st.dailyTask,
              onChanged: (v) => setState(() => st.dailyTask = v),
            ),
          ]),
          _section('批量操作 / @ 评论', [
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
          _section('下载 · 画质', [
            _dropdown<int>('清晰度', '★ 一般要大会员；拿不到会自动降到最高可用', st.dlQn, qns, (v) => st.dlQn = v),
            _dropdown<String>('视频编码', '不懂就选 AVC，所有设备都能放', st.dlCodec, const {
              'avc': 'AVC 兼容',
              'hevc': 'HEVC 省空间',
              'av1': 'AV1 最小',
            }, (v) => st.dlCodec = v),
            SwitchListTile(
              title: const Text('无损 / 杜比音轨'),
              subtitle: const Text('有 Hi-Res 无损或杜比全景声时优先用（要大会员，文件更大）'),
              value: st.dlHiRes,
              onChanged: (v) => setState(() => st.dlHiRes = v),
            ),
            if (st.dlHiRes)
              SwitchListTile(
                title: const Text('顺带一条 AAC 兼容音轨'),
                subtitle: const Text('无损 / 杜比很多播放器放不出声，打开后 MP4 里有两条音轨，默认放 AAC'),
                value: st.dlAacCompat,
                onChanged: (v) => setState(() => st.dlAacCompat = v),
              ),
            _dropdown<int>('MP3 码率', '固定码率 44.1kHz，老 MP3 机 / 学习机都能放', st.mp3Kbps, const {
              128: '128k 最稳',
              192: '192k 推荐',
              256: '256k',
              320: '320k 最好',
            }, (v) => st.mp3Kbps = v),
            SwitchListTile(
              title: const Text('多 P 视频全部下载'),
              subtitle: const Text('关掉就只下 P1'),
              value: st.dlAllParts,
              onChanged: (v) => setState(() => st.dlAllParts = v),
            ),
            ListTile(
              leading: const Icon(Icons.subtitles_outlined),
              title: const Text('字幕格式'),
              subtitle: Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  const SizedBox(
                    width: double.infinity,
                    child: Text('TXT 纯文字 · MD 带时间戳 · SRT 能挂到播放器'),
                  ),
                  for (final f in const ['txt', 'md', 'srt'])
                    FilterChip(
                      label: Text(f.toUpperCase()),
                      selected: st.subFormats.contains(f),
                      visualDensity: VisualDensity.compact,
                      onSelected: (on) => setState(() {
                        final s = st.subFormats;
                        on ? s.add(f) : s.remove(f);
                        if (s.isNotEmpty) st.subFormats = s;
                      }),
                    ),
                ],
              ),
            ),
            SwitchListTile(
              title: const Text('没有人工字幕时用 AI 字幕'),
              subtitle: const Text('B站 自动生成的字幕，偶尔有错字'),
              value: st.subUseAi,
              onChanged: (v) => setState(() => st.subUseAi = v),
            ),
            ListTile(
              leading: const Icon(Icons.help_outline),
              title: const Text('画质 / 格式怎么选？'),
              onTap: _formatHelp,
            ),
          ]),
          _section('下载 · 封装 / 媒体库', [
            _dropdown<String>('视频格式', 'MKV 能把字幕、弹幕一起封进去；相册 / 车机放不了就选 MP4', st.dlContainer, const {
              'mp4': 'MP4 兼容',
              'mkv': 'MKV 全能',
            }, (v) => st.dlContainer = v),
            if (st.dlContainer == 'mkv') ...[
              SwitchListTile(
                title: const Text('MKV 里封字幕'),
                subtitle: const Text('有 CC 字幕就一起封进去，播放器里能开关、切语言'),
                value: st.mkvSubs,
                onChanged: (v) => setState(() => st.mkvSubs = v),
              ),
              SwitchListTile(
                title: const Text('MKV 里封弹幕'),
                subtitle: const Text('弹幕转成一条字幕轨，默认不显示，想看时在播放器里选「弹幕」'),
                value: st.mkvDanmaku,
                onChanged: (v) => setState(() => st.mkvDanmaku = v),
              ),
            ],
            SwitchListTile(
              title: const Text('封面嵌进视频'),
              subtitle: const Text('相册、文件管理器、播放器里的缩略图就是视频封面'),
              value: st.dlCoverEmbed,
              onChanged: (v) => setState(() => st.dlCoverEmbed = v),
            ),
            SwitchListTile(
              title: const Text('写入章节'),
              subtitle: const Text('UP 分了段落的视频，播放器里能按章节跳（MX、VLC、mpv、Kodi 都支持）'),
              value: st.dlChapters,
              onChanged: (v) => setState(() => st.dlChapters = v),
            ),
            SwitchListTile(
              title: const Text('写 NFO（Jellyfin / Emby / Kodi）'),
              subtitle: const Text('视频旁边放同名 .nfo 和海报，媒体库直接认出标题、简介、UP、标签。安卓 11+ 要给「所有文件访问」'),
              value: st.dlNfo,
              onChanged: (v) => setState(() => st.dlNfo = v),
            ),
          ]),
          _section('下载 · 弹幕', [
            ListTile(
              leading: const Icon(Icons.chat_bubble_outline),
              title: const Text('弹幕格式'),
              subtitle: Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  const SizedBox(
                    width: double.infinity,
                    child: Text('ASS 能挂到本地播放器 · XML 是 B站 原始格式，弹幕工具能用'),
                  ),
                  for (final f in const ['ass', 'xml'])
                    FilterChip(
                      label: Text(f.toUpperCase()),
                      selected: st.dmFormats.contains(f),
                      visualDensity: VisualDensity.compact,
                      onSelected: (on) => setState(() {
                        final s = st.dmFormats;
                        on ? s.add(f) : s.remove(f);
                        if (s.isNotEmpty) st.dmFormats = s;
                      }),
                    ),
                ],
              ),
            ),
            SwitchListTile(
              title: const Text('弹幕存到视频旁边'),
              subtitle: const Text('和视频同名，MX / VLC 等播放器自动加载；安卓 11+ 要给「所有文件访问」'),
              value: st.dmBesideVideo,
              onChanged: (v) => setState(() => st.dmBesideVideo = v),
            ),
            _dropdown<int>('显示区域', '滚动弹幕最多铺到屏幕哪里', st.dmArea, const {
              25: '上 1/4',
              50: '上半屏',
              75: '上 3/4',
              100: '全屏',
            }, (v) => st.dmArea = v),
            _dropdown<int>('不透明度', '', st.dmOpacity, const {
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
            _dropdown<int>('字号', '', st.dmFontPct, const {
              80: '小',
              100: '标准',
              120: '大',
              150: '特大',
            }, (v) => st.dmFontPct = v),
          ]),
          _section('下载 · 文件', [
            _stepper(
              '同时下载几个',
              '太多会抢网速，手机也会烫（1～6）',
              st.dlConcurrency,
              1,
              6,
              (v) => st.dlConcurrency = v,
            ),
            ListTile(
              title: const Text('下载目录'),
              subtitle: Text(
                st.dlDir.isEmpty
                    ? '默认：视频 → Movies/${Batch.album}，MP3 → Music/${Batch.album}，图片 → Pictures/${Batch.album}（相册 / 音乐 App 都能看到）'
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
            SwitchListTile(
              title: const Text('已存在就跳过'),
              subtitle: const Text('目录里已有同名文件时不重复下载'),
              value: st.dlSkipExist,
              onChanged: (v) => setState(() => st.dlSkipExist = v),
            ),
            if (st.dlDir.isNotEmpty) ...[
              SwitchListTile(
                title: const Text('按类型分文件夹'),
                subtitle: const Text('视频 / 音乐 / 封面 / 头像 各放一个子文件夹'),
                value: st.dlSubDirs,
                onChanged: (v) => setState(() => st.dlSubDirs = v),
              ),
            ],
            _dropdown<int>('文件命名', '', st.dlNaming, const {
              0: '标题',
              1: 'UP主 - 标题',
              2: '标题 [BV号]',
            }, (v) => st.dlNaming = v),
            SwitchListTile(
              title: const Text('按收藏夹 / 合集分文件夹'),
              subtitle: const Text('从收藏夹、合集、订阅下的视频放进以它名字命名的子文件夹；多 P 视频也单独一个'),
              value: st.dlGroupDirs,
              onChanged: (v) => setState(() => st.dlGroupDirs = v),
            ),
            SwitchListTile(
              title: const Text('合集按顺序编号'),
              subtitle: const Text('文件名前面加 01、02…，按合集里的顺序排'),
              value: st.dlNumber,
              onChanged: (v) => setState(() => st.dlNumber = v),
            ),
            SwitchListTile(
              title: const Text('识别剪贴板里的 B站 链接'),
              subtitle: const Text('打开 / 切回 App 时，剪贴板里有没问过的链接就问一句要不要解析'),
              value: st.clipDetect,
              onChanged: (v) => setState(() => st.clipDetect = v),
            ),
          ]),
          _section('下载 · 订阅 / 缓存', [
            ListTile(
              leading: const Icon(Icons.subscriptions_outlined),
              title: const Text('订阅 UP 主'),
              subtitle: const Text('有新投稿自动下载'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const SubsPage()),
              ).then((_) => setState(() {})),
            ),
            ListTile(
              leading: const Icon(Icons.merge_type),
              title: const Text('合并 B站 缓存'),
              subtitle: const Text('把从 B站 App 缓存目录拷出来的文件夹合成 mp4'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () =>
                  Navigator.push(context, MaterialPageRoute(builder: (_) => const CachePage())),
            ),
          ]),
          _section('下载 · 加速', [
            _stepper(
              '每个文件几条连接',
              '把一个文件切成几段同时下，CDN 限速时提速明显；1 = 不切（1～8）',
              st.dlConns,
              1,
              8,
              (v) => st.dlConns = v,
            ),
            _dropdown<int>('失败自动重试', '断网、CDN 抽风时自动再下，间隔 10 秒、30 秒、90 秒…越来越长', st.dlRetry, const {
              0: '不重试',
              1: '1 次',
              3: '3 次',
              5: '5 次',
            }, (v) => st.dlRetry = v),
            SwitchListTile(
              title: const Text('先测速再选线路'),
              subtitle: const Text('B站 每个视频给好几条 CDN，先各下一小段比比快慢，挑最快的'),
              value: st.dlSpeedTest,
              onChanged: (v) => setState(() => st.dlSpeedTest = v),
            ),
            SwitchListTile(
              title: const Text('按手机能力自动换编码'),
              subtitle: const Text('选了 HEVC / AV1 但这台手机硬解不了时，自动换成能流畅放的编码'),
              value: st.dlAutoCodec,
              onChanged: (v) => setState(() => st.dlAutoCodec = v),
            ),
            const _CodecTile(),
          ]),
          _section('后台运行', [
            SwitchListTile(
              title: const Text('下载完发通知'),
              subtitle: const Text('全部下完弹一条通知，只下了一个时点通知能直接打开'),
              value: st.dlNotify,
              onChanged: (v) => setState(() => st.dlNotify = v),
            ),
            const _BatteryTile(),
          ]),
          _section('本机 / 兼容性', [
            const _DeviceTile(),
            ListTile(
              leading: Icon(
                BiliApi.I.cookieEncrypted ? Icons.lock_outline : Icons.lock_open_outlined,
              ),
              title: const Text('登录信息存储'),
              subtitle: Text(
                BiliApi.I.cookieEncrypted
                    ? '已用系统密钥库（Android Keystore）加密保存，换手机 / 拷文件也拿不走'
                    : '这台手机的系统密钥库不可用，登录信息按普通文件保存（只有本 App 能读）',
              ),
            ),
          ]),
          _section('账号', [
            ListTile(
              leading: const Icon(Icons.logout, color: Colors.red),
              title: const Text('退出登录并清空数据', style: TextStyle(color: Colors.red)),
              onTap: () async {
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    title: const Text('确定退出？'),
                    content: const Text('会清掉登录状态、选好的 UP 和日志，累计统计保留。'),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(ctx, false),
                        child: const Text('取消'),
                      ),
                      FilledButton(
                        onPressed: () => Navigator.pop(ctx, true),
                        child: const Text('退出'),
                      ),
                    ],
                  ),
                );
                if (ok != true) return;
                Batch.I.cancelAll();
                await BiliApi.I.logout();
                await st.clearAll();
                if (context.mounted) Navigator.pop(context);
              },
            ),
          ]),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              '开源小工具（GPL-3.0）· 仅调用 B站 网页接口 · v1.5.1',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ],
      ),
    );
  }
}

/// 电池优化状态 + 一键去关；从系统设置回来自动刷新
class _BatteryTile extends StatefulWidget {
  const _BatteryTile();
  @override
  State<_BatteryTile> createState() => _BatteryTileState();
}

class _BatteryTileState extends State<_BatteryTile> with WidgetsBindingObserver {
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

  void _snack(String s) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));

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
                      _snack('在列表里找到「B站小助手」，改成「不优化 / 允许」');
                    } else if (r != null) {
                      _snack('打不开系统设置：$r');
                    }
                  },
                  child: const Text('去关闭'),
                )
              : null,
        ),
        ListTile(
          leading: const Icon(Icons.settings_applications_outlined),
          title: const Text('应用详情 / 启动管理'),
          subtitle: const Text('华为、小米、OPPO 等还要在这里允许「自启动 / 后台活动」'),
          trailing: const Icon(Icons.open_in_new, size: 18),
          onTap: () async {
            final r = await Native.appSettings();
            if (r != null && mounted) _snack('打不开系统设置：$r');
          },
        ),
      ],
    );
  }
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
            d == null ? '检测中…' : '1080P：${_fmt(d[0])}\n4K：${_fmt(d[1])}\n「仅软解」能放但费电发烫，大视频可能卡',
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
        final lines = <String>[];
        final sys = d.harmony.isNotEmpty ? '${d.harmony}（兼容安卓 ${d.release}）' : '安卓 ${d.release}';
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
            d.harmony.isNotEmpty ? '鸿蒙 4 及以下可以直接用。下载完如果相册里没马上出现，过几秒或者重启相册就有' : '华为 / 荣耀手机：可以正常用',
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
