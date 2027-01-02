import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../api.dart';
import '../ai.dart';
import '../memory.dart';
import 'memory_page.dart';
import '../ai_daily.dart';
import '../ai_home.dart';
import '../ai_img.dart';
import '../ai_next.dart';
import '../aloud.dart';
import '../batch.dart';
import '../mcp.dart';
import '../plat.dart';
import 'image_viewer.dart';
import '../store.dart';
import '../ui.dart';
import '../widgets.dart';
import '../md_view.dart';
import 'dsh_page.dart';
import '../catfood.dart';
import '../voice_out.dart';
import '../adapt.dart';
import 'chat_parts.dart';
import 'daily_sheet.dart';
import 'study_kit.dart';
import 'voice_page.dart';
import '../desk_keys.dart';

/// AI 模式的主页：Claude 手机端那样的对话页（消息流 + 底部输入框）
class AiChatView extends StatefulWidget {
  final String uname;
  final VoidCallback onSettings;
  final VoidCallback onPlus;
  final VoidCallback onMode;
  const AiChatView({
    super.key,
    required this.uname,
    required this.onSettings,
    required this.onPlus,
    required this.onMode,
  });

  @override
  State<AiChatView> createState() => _AiChatViewState();
}

class _AiChatViewState extends State<AiChatView> with WidgetsBindingObserver {
  final _scroll = ScrollController();

  /// 往上翻了多远才出「回到最新」
  bool _away = false;
  final String _hello = CatFood.hello ?? aiGreeting();

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    WidgetsBinding.instance.addObserver(this);
    AiIdeas.I.ensure();
    _chat = AiAgent.I.cur;
    AiAgent.I.addListener(_onAgent);
    Aloud.I.onFail = _onMute;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 别的标签页盖着的时候是关着的
    final on = TickerMode.valuesOf(context).enabled;
    if (on == _shown) return;
    _shown = on;
    if (on) {
      unawaited(_daily());
    } else {
      // 在画界面的时候不能通知别人重画，等这一帧画完
      WidgetsBinding.instance.addPostFrameCallback((_) => Aloud.I.stop());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    _front = s == AppLifecycleState.resumed;
    if (_front) unawaited(_daily());
    if (s == AppLifecycleState.paused) Aloud.I.stop();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    AiAgent.I.removeListener(_onAgent);
    if (Aloud.I.onFail == _onMute) Aloud.I.onFail = null;
    // 正在拆页面，同上
    WidgetsBinding.instance.addPostFrameCallback((_) => Aloud.I.stop());
    _scroll.dispose();
    super.dispose();
  }

  // ---------------- 念出来 ----------------

  AiChat? _chat;
  AiRun? _heardRun;

  void _onAgent() {
    final ag = AiAgent.I, a = Aloud.I;
    final c = ag.cur, r = ag.runs[c];
    // 换了个对话：上一个别念了
    if (c != _chat) {
      _chat = c;
      a.stop();
    }
    if (c == null || r == null || r == _heardRun) return;
    // 刚发出去、还没开始回：上一句闭嘴，开着自动念就跟着这一轮
    _heardRun = r;
    a.stop();
    if (_shown && a.auto && c.msgs.isNotEmpty && c.msgs.last.role == 'user') {
      unawaited(a.follow(c, r));
    }
  }

  void _onMute(String why) {
    if (mounted) toast(context, '没念出来：$why');
  }

  Future<void> _say(AiMsg m) async {
    final a = Aloud.I;
    if (a.reading(m)) return a.stop();
    if (await a.say(m, m.text) || !mounted) return;
    // 填好回来了：刚才点的那条接着念，不用再点一次
    if (await _needVoice() && mounted && !a.on) await a.say(m, m.text);
  }

  /// 还没有能念的：带去填。返回 true = 填好了
  Future<bool> _needVoice() async {
    toast(
      context,
      Plat.desktop
          ? '电脑没有自带的朗读，填一个语音模型就能念了'
          : '${Plat.words('这台手机')}没有能用的朗读，填一个语音模型就能念了',
    );
    await Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => const VoicePage()),
    );
    return VoiceOut.ready;
  }

  Future<void> _flipAuto() async {
    final a = Aloud.I;
    if (a.auto) {
      await a.setAuto(false);
      if (mounted) toast(context, '不自动念了。想听哪句，点它下面的喇叭');
      return;
    }
    final sys = await Aloud.pick();
    if (!mounted) return;
    if (sys == null && !await _needVoice()) return;
    await a.setAuto(true);
    if (!mounted) return;
    toast(
      context,
      VoiceOut.ready
          ? '以后回答边写边念，用的是 ${VoiceOut.label}'
          : '以后回答边写边念，用的是${Plat.ios ? '系统' : '手机'}自带的声音',
    );
  }

  /// 输入框里的小喇叭：自动念开没开
  Widget _autoSay(BuildContext context) => ListenableBuilder(
    listenable: Aloud.I,
    builder: (context, _) {
      final on = Aloud.I.auto;
      final cs = Theme.of(context).colorScheme;
      return IconButton(
        key: const ValueKey('autoSay'),
        tooltip: on ? '自动念开着，点一下关掉' : '回答自动念出来',
        isSelected: on,
        visualDensity: VisualDensity.compact,
        icon: Icon(
          on ? Icons.volume_up_rounded : Icons.volume_off_rounded,
          size: 20,
          color: on ? cs.primary : cs.onSurfaceVariant,
        ),
        onPressed: _flipAuto,
      );
    },
  );

  // ---------------- 隔天推荐 ----------------

  bool _shown = false, _front = true, _dailyBusy = false;

  /// 这次进来以后已经自己开口了：有正事，不弹
  bool _spoke = false;

  bool get _calm =>
      _shown &&
      _front &&
      !AiAgent.I.busy &&
      ModalRoute.of(context)?.isCurrent != false &&
      !_typing;

  /// 光标在哪个输入框里
  bool get _typing {
    final c = FocusManager.instance.primaryFocus?.context;
    return c != null &&
        (c.widget is EditableText ||
            c.findAncestorWidgetOfExactType<EditableText>() != null);
  }

  Future<void> _daily() async {
    final d = AiDaily.I;
    if (!_shown || !_front) return;
    d.enter();
    if (_dailyBusy || !d.due) return;
    _dailyBusy = true;
    _spoke = false;
    try {
      if (!d.ready && !await d.prepare()) return; // 没网，下次进来再试
      // 教程、剪贴板那些框先让它们走完；你在打字也先等着
      for (var i = 0; ; i++) {
        if (!mounted || _spoke || !d.due || i > 60) return;
        if (_calm) break;
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
      d.shown();
      await _openDaily();
    } finally {
      _dailyBusy = false;
    }
  }

  Future<void> _openDaily() async {
    final p = await showDaily(context);
    if (p == null || !mounted) return;
    AiAgent.I.newChat();
    _send(p.ask);
  }

  // v1.3：列表倒着排（最新的在最下面、偏移 0），打开对话就停在最新一条；
  // 生成时如果你在底部会自动跟着走，往上翻了就不打扰你，右下角给个「回到最新」
  void _onScroll() {
    final away = _scroll.hasClients && _scroll.offset > 240;
    if (away != _away) setState(() => _away = away);
  }

  void _toLatest() {
    if (!_scroll.hasClients) return;
    _scroll.animateTo(
      0,
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOut,
    );
  }

  void _send(String t) {
    _spoke = true;
    AiAgent.I.send(t);
    WidgetsBinding.instance.addPostFrameCallback((_) => _toLatest());
  }

  Future<void> _pickImg() async {
    final err = await AiImages.pick();
    if (err != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final ag = AiAgent.I;
    return ListenableBuilder(
      listenable: ag,
      builder: (context, _) {
        final c = ag.cur;
        final msgs = c?.msgs ?? const <AiMsg>[];
        final tail = msgs.isEmpty ? null : msgs.last;
        final items = <Widget>[
          ..._flow(context, msgs, ag.busy),
          // 答完了：下面三句能点的
          if (!ag.busy &&
              tail != null &&
              tail.role == 'assistant' &&
              AiNext.on &&
              (tail.next.isNotEmpty || ag.nexting(tail)))
            KeyedSubtree(
              key: ValueKey('next-${msgs.length}'),
              child: FollowUps(
                items: tail.next,
                waiting: ag.nexting(tail),
                onTap: _send,
                onEdit: (s) => Composer.fill.value = s,
              ),
            ),
          if (ag.ask != null)
            KeyedSubtree(
              key: const ValueKey('ask'),
              child: _askCard(context, ag.ask!),
            ),
          if (ag.busy && ag.ask == null)
            KeyedSubtree(
              key: const ValueKey('busy'),
              child: _thinking(context, ag.status),
            ),
        ];
        // 列表是倒着排的，来新消息时靠 key 认出老的，展开的步骤不会错位
        final at = {
          for (final (i, w) in items.indexed) ?w.key: items.length - 1 - i,
        };
        return Column(
          children: [
            Expanded(
              child: msgs.isEmpty
                  ? _empty(context)
                  : Stack(
                      children: [
                        Align(
                          alignment: Alignment.topCenter,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 760),
                            child: ListView.builder(
                              key: PageStorageKey('aiChat-${c?.id}'),
                              controller: _scroll,
                              reverse: true,
                              padding: const EdgeInsets.fromLTRB(18, 8, 18, 20),
                              itemCount: items.length,
                              findChildIndexCallback: (k) => at[k],
                              itemBuilder: (_, i) =>
                                  items[items.length - 1 - i],
                            ),
                          ),
                        ),
                        Positioned(
                          right: 16,
                          bottom: 12,
                          child: AnimatedScale(
                            scale: _away ? 1 : 0,
                            duration: const Duration(milliseconds: 160),
                            child: FloatingActionButton.small(
                              heroTag: 'aiLatest',
                              tooltip: '回到最新',
                              onPressed: _toLatest,
                              child: const Icon(
                                Icons.keyboard_double_arrow_down_rounded,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
            ),
            const AiDlBar(),
            _pending(context),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 784),
              child: Composer(
                lift: false,
                hint: AiImages.pending.value.isEmpty
                    ? '跟 AI 说你想做什么…'
                    : '说说想让 AI 看图做什么…',
                tag: _tagText(),
                onTag: () => _modelSheet(context),
                onPlus: widget.onPlus,
                busy: ag.busy,
                extra: _autoSay(context),
                onStop: () {
                  Aloud.I.stop();
                  ag.stop();
                },
                sendAction: TextInputAction.newline,
                onSubmit: _send,
              ),
            ),
          ],
        );
      },
    );
  }

  String _tagText() {
    final c = AiConfig.current;
    final e = c.effort.isEmpty ? '' : ' · 思考${AiConfig.efforts[c.effort]}';
    return '${c.label}$e';
  }

  /// 输入框上面：等着发的图片 + 加图按钮
  Widget _pending(BuildContext context) {
    return ValueListenableBuilder<List<String>>(
      valueListenable: AiImages.pending,
      builder: (context, l, _) {
        if (l.isEmpty) return const SizedBox.shrink();
        return SizedBox(
          height: 72,
          child: HDrag(
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              children: [
                for (final p in l)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: Image.file(
                            File(p),
                            width: 60,
                            height: 60,
                            fit: BoxFit.cover,
                            cacheWidth: 180,
                          ),
                        ),
                        Positioned(
                          right: -6,
                          top: -6,
                          child: InkWell(
                            onTap: () => AiImages.drop(p),
                            child: const CircleAvatar(
                              radius: 10,
                              child: Icon(Icons.close_rounded, size: 14),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                if (l.length < AiImages.max)
                  IconButton.outlined(
                    tooltip: '再加一张',
                    onPressed: _pickImg,
                    icon: const Icon(Icons.add_photo_alternate_outlined),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// v1.3：点输入框上的模型标签：切模型、思考强度、发图片
  Future<void> _modelSheet(BuildContext context) async {
    final cfg = AiConfig.current;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: Plat.ios, // 别伸到刘海底下，不然抓不到上面那道横条、关不掉
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) {
          final cs = Theme.of(ctx).colorScheme;
          final all = cfg.allModels;
          return SafeArea(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(ctx).height * 0.8,
              ),
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
                children: [
                  const ListTile(dense: true, title: Text('模型')),
                  if (all.isEmpty) const ListTile(title: Text('还没配置模型')),
                  for (final m in all)
                    ListTile(
                      leading: Icon(
                        m == cfg.label
                            ? Icons.radio_button_checked
                            : Icons.radio_button_off,
                        color: m == cfg.label ? cs.primary : null,
                      ),
                      title: Text(
                        m,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      onTap: () async {
                        if (cfg.provider == AiProvider.azure) {
                          final old = cfg.deployment;
                          cfg.deployment = m;
                          cfg.models = [
                            old,
                            ...cfg.models.where((e) => e != m && e != old),
                          ];
                        } else {
                          final old = cfg.model;
                          cfg.model = m;
                          cfg.models = [
                            old,
                            ...cfg.models.where((e) => e != m && e != old),
                          ];
                        }
                        await cfg.save();
                        set(() {});
                        if (mounted) setState(() {});
                      },
                    ),
                  ListTile(
                    leading: const Icon(Icons.add_rounded),
                    title: const Text('添加模型名'),
                    subtitle: const Text('同一个接口地址和 Key 下的其它模型'),
                    onTap: () async {
                      final name = await _ask(
                        ctx,
                        '模型名',
                        '比如 deepseek-reasoner、qwen-vl-max',
                      );
                      if (name == null || name.isEmpty) return;
                      cfg.models = [
                        ...cfg.models.where((e) => e != name),
                        name,
                      ];
                      await cfg.save();
                      set(() {});
                    },
                  ),
                  const Divider(),
                  ListTile(
                    dense: true,
                    title: const Text('思考强度'),
                    subtitle: Text(
                      cfg.provider == AiProvider.anthropic
                          ? 'Claude 等模型会先想一想再回答，强度越高越慢、越费 token'
                          : '只对支持的模型有效（如 o 系列、带推理的模型）；不支持的选「自动」',
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: SegmentedButton<String>(
                      segments: [
                        for (final e in AiConfig.efforts.entries)
                          ButtonSegment(value: e.key, label: Text(e.value)),
                      ],
                      selected: {cfg.effort},
                      onSelectionChanged: (v) async {
                        cfg.effort = v.first;
                        await cfg.save();
                        set(() {});
                        if (mounted) setState(() {});
                      },
                    ),
                  ),
                  const ListTile(
                    dense: true,
                    title: Text('AI 看视频时抽几张截图'),
                    subtitle: Text('越多看得越细，也越费 token；要模型能看图'),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: SegmentedButton<int>(
                      segments: [
                        for (final n in [4, 8, 12, 16])
                          ButtonSegment(value: n, label: Text('$n')),
                      ],
                      selected: {Store.I.integer('aiFrames', 8)},
                      onSelectionChanged: (v) async {
                        await Store.I.setInteger('aiFrames', v.first);
                        set(() {});
                      },
                    ),
                  ),
                  const Divider(height: 24),
                  ListTile(
                    leading: const Icon(Icons.add_photo_alternate_outlined),
                    title: const Text('发图片给 AI'),
                    subtitle: const Text('要模型支持看图'),
                    onTap: () {
                      Navigator.pop(ctx);
                      _pickImg();
                    },
                  ),
                  ListTile(
                    leading: const Icon(Icons.tune_rounded),
                    title: const Text('模型设置 / 切回普通模式'),
                    onTap: () {
                      Navigator.pop(ctx);
                      widget.onMode();
                    },
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  static Future<String?> _ask(BuildContext context, String title, String hint) {
    final t = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: Text(title),
        content: TextField(
          controller: t,
          autofocus: true,
          decoration: InputDecoration(hintText: hint),
          onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, t.text.trim()),
            child: const Text('好'),
          ),
        ],
      ),
    );
  }

  Widget _empty(BuildContext context) {
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
          children: [
            // 一块夜色，猫趴在上沿
            Stack(
              children: [
                Positioned(
                  right: 22,
                  top: 0,
                  child: CatFood.on
                      ? const ClipOval(child: CatSticker('hi', size: 64))
                      : const MzPeek(width: 108),
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 62),
                  child: MzBlock(
                    hue: context.mz.ai,
                    radius: 24,
                    reach: 0.5,
                    padding: const EdgeInsets.fromLTRB(20, 18, 20, 19),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          _hello,
                          style: Ty.title(
                            context,
                            31,
                            color: context.mz.ai.on,
                          ).copyWith(height: 1.2),
                        ),
                        const SizedBox(height: 7),
                        Text(
                          '一句话交给我：找 UP、批量下载、读字幕总结、看图片',
                          style: TextStyle(
                            color: context.mz.ai.on.withValues(alpha: 0.82),
                            fontSize: 13.5,
                            height: 1.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            ListenableBuilder(
              listenable: AiDaily.I,
              builder: (context, _) => !AiDaily.I.ready
                  ? const SizedBox.shrink()
                  : Padding(
                      padding: const EdgeInsets.only(bottom: 14),
                      child: MzGroup(
                        children: [
                          MzRow(
                            key: const ValueKey('dailyAgain'),
                            icon: Icons.wb_sunny_rounded,
                            hue: context.mz.ai,
                            title: '今天给你挑的三个视频',
                            sub: AiDaily.I.picks
                                .map((p) => p.v.title)
                                .join('、'),
                            onTap: _openDaily,
                          ),
                        ],
                      ),
                    ),
            ),
            ListenableBuilder(
              listenable: AiIdeas.I,
              builder: (context, _) => _ideas(context, AiIdeas.I),
            ),
          ],
        ),
      ),
    );
  }

  /// v1.3：「试试这样问」——第一张大卡带封面，中间两张并排，后面是小胶囊
  Widget _ideas(BuildContext context, AiIdeas s) {
    final cs = Theme.of(context).colorScheme;
    final l = s.list;
    void use(AiIdea i) => Composer.fill.value = i.prompt;
    final head = Row(
      children: [
        Text(
          s.fromFeed ? '从你的推荐里挑的' : '试试这样问',
          style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12.5),
        ),
        const Spacer(),
        s.loading
            ? const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : TextButton.icon(
                onPressed: s.refresh,
                icon: const Icon(Icons.refresh_rounded, size: 16),
                label: const Text('换一批'),
              ),
      ],
    );
    final hero = l.isNotEmpty ? l.first : null;
    final pair = l.skip(1).take(2).toList();
    final chips = l.skip(3).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        head,
        const SizedBox(height: 6),
        if (hero != null) _heroCard(context, hero, () => use(hero)),
        if (pair.isNotEmpty) ...[
          const SizedBox(height: 10),
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < pair.length; i++) ...[
                  if (i > 0) const SizedBox(width: 10),
                  Expanded(
                    child: _tileCard(context, pair[i], () => use(pair[i])),
                  ),
                ],
              ],
            ),
          ),
        ],
        if (chips.isNotEmpty) ...[
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final c in chips)
                ActionChip(
                  avatar: Icon(c.icon, size: 18, color: cs.primary),
                  label: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 260),
                    child: Text(
                      c.prompt,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  onPressed: () => use(c),
                ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _heroCard(BuildContext context, AiIdea i, VoidCallback onTap) {
    final cs = Theme.of(context).colorScheme;
    final v = i.video;
    return MzCard(
      padding: EdgeInsets.zero,
      radius: 20,
      onTap: onTap,
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (v != null)
              ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 98),
                child: SizedBox(
                  width: 138,
                  child: SlantEdge(
                    color: context.mz.card,
                    child: Image.network(
                      httpsImg(v.cover, '320w_200h_1c'),
                      fit: BoxFit.cover,
                      cacheWidth: 320,
                      gaplessPlayback: true,
                      errorBuilder: (_, _, _) =>
                          ColoredBox(color: context.mz.sunk),
                    ),
                  ),
                ),
              ),
            Expanded(
              child: Padding(
                padding: EdgeInsets.fromLTRB(v == null ? 16 : 4, 12, 14, 12),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(i.icon, size: 16, color: cs.primary),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            i.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Ty.title(context, 15, color: cs.primary),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 5),
                    Text(
                      i.prompt,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        height: 1.4,
                        color: cs.onSurface,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _tileCard(BuildContext context, AiIdea i, VoidCallback onTap) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: context.mz.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: context.mz.edge),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              MzIcon(i.icon, size: 36, hue: context.mz.ai),
              const SizedBox(height: 8),
              Text(i.label, style: Ty.title(context, 16)),
              const SizedBox(height: 4),
              Text(
                i.prompt,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.4,
                  color: cs.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 把消息排成一条流：连着的思考和工具调用合成一串步骤，正文单独放
  List<Widget> _flow(BuildContext context, List<AiMsg> all, bool busy) {
    final out = <Widget>[];
    final steps = <ChatStep>[];
    void flush() {
      if (steps.isEmpty) return;
      out.add(ChatSteps([...steps], key: ValueKey('steps-${steps.first.id}')));
      steps.clear();
    }

    for (var i = 0; i < all.length; i++) {
      final m = all[i];
      if (m.role == 'tool') continue;
      if (m.role != 'assistant') {
        flush();
        out.addAll([
          for (final (k, w) in _msg(context, m).indexed)
            KeyedSubtree(key: ValueKey('m$i-$k'), child: w),
        ]);
        continue;
      }
      final end = i == all.length - 1;
      if (m.think.isNotEmpty) {
        steps.add(
          ChatStep.think(
            'think$i',
            m.think,
            live: end && m.text.isEmpty && m.calls.isEmpty && busy,
          ),
        );
      }
      if (m.text.isNotEmpty) {
        flush();
        final plain = CatFood.strip(m.text);
        // 这一轮说完了才给复制按钮，写到一半不闪
        final last =
            m.calls.isEmpty && (end ? !busy : all[i + 1].role != 'assistant');
        out.add(
          Padding(
            key: ValueKey('m$i'),
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // v1.3：长按弹菜单（复制全文 / 选一部分）。以前直接在气泡里拖选，
                // 多段文字 + 列表滚动时复制出来会缺字、尾巴重复好几遍
                GestureDetector(
                  onSecondaryTap: () => copyMenu(context, plain),
                  onLongPress: () => copyMenu(context, plain),
                  child: _catMd(m.text),
                ),
                if (last)
                  ListenableBuilder(
                    listenable: Aloud.I,
                    builder: (context, _) => AnswerActions(
                      text: plain,
                      saying: Aloud.I.reading(m),
                      onSay: () => _say(m),
                      onMore: () => copyMenu(context, plain),
                    ),
                  ),
              ],
            ),
          ),
        );
      }
      for (final k in m.calls) {
        steps.add(
          ChatStep.call(
            k,
            all
                .skip(i + 1)
                .firstWhere(
                  (e) => e.role == 'tool' && e.callId == k.id,
                  orElse: () => AiMsg('tool', ''),
                )
                .text,
          ),
        );
      }
    }
    flush();
    return out;
  }

  /// 你说的话、压缩提示、出错
  List<Widget> _msg(BuildContext context, AiMsg m) {
    final cs = Theme.of(context).colorScheme;
    switch (m.role) {
      case 'user':
        return [
          Align(
            alignment: Alignment.centerRight,
            child: Container(
              margin: const EdgeInsets.only(top: 20, bottom: 10, left: 44),
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 11),
              // 你说的话：一块夜色
              decoration: BoxDecoration(
                color: context.mz.ai.vivid,
                borderRadius: const BorderRadius.only(
                  topLeft: Radius.circular(18),
                  topRight: Radius.circular(18),
                  bottomLeft: Radius.circular(18),
                  bottomRight: Radius.circular(4),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (m.imgs.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final (k, p) in m.imgs.indexed)
                            GestureDetector(
                              // v1.4：点开全屏看，能放大、左右滑、存相册
                              onTap: () => openImages(context, m.imgs, k),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(10),
                                child: Image.file(
                                  File(p),
                                  width: 96,
                                  height: 96,
                                  fit: BoxFit.cover,
                                  cacheWidth: 240,
                                  errorBuilder: (_, _, _) => const SizedBox(
                                    width: 96,
                                    height: 96,
                                    child: Icon(Icons.broken_image_outlined),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  SelectableText(
                    m.text,
                    style: TextStyle(
                      fontSize: 15.5,
                      height: 1.55,
                      color: context.mz.ai.on,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ];
      case 'note':
        return [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Row(
              children: [
                const Expanded(child: Divider()),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Text(
                    '已自动压缩上下文',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ),
                const Expanded(child: Divider()),
              ],
            ),
          ),
        ];
      case 'error':
        return [
          Container(
            margin: const EdgeInsets.symmetric(vertical: 8),
            padding: const EdgeInsets.fromLTRB(14, 11, 14, 12),
            decoration: BoxDecoration(
              color: washOf(context, badColor(context), 0.07),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: Icon(
                    Icons.error_outline_rounded,
                    size: 18,
                    color: badColor(context),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: SelectableText(
                    m.text,
                    style: TextStyle(
                      color: cs.onSurface,
                      fontSize: 13.5,
                      height: 1.55,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ];
    }
    return const [];
  }

  Widget _thinking(BuildContext context, String s) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          const BreathDots(),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              s,
              style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }

  Widget _askCard(BuildContext context, AiAsk a) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: chatSheet(
        context,
        line: cs.primary.withValues(alpha: 0.45),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 16, 16, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.task_alt_rounded, size: 20, color: cs.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'AI 想要：${a.title}',
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (a.items.isEmpty)
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 220),
                  child: SingleChildScrollView(
                    child: Text(
                      a.detail,
                      style: TextStyle(
                        fontSize: 13,
                        height: 1.5,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              // v1.3：批量操作逐个列出来，不想要的取消勾选
              StatefulBuilder(
                builder: (context, set) => Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (a.items.isNotEmpty) ...[
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '会影响这 ${a.items.length} 项，不要的取消勾选：',
                              style: TextStyle(
                                fontSize: 13,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                          ),
                          TextButton(
                            style: TextButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                            ),
                            onPressed: () => set(() {
                              if (a.picked.length == a.items.length) {
                                a.picked.clear();
                              } else {
                                a.picked.addAll([
                                  for (var i = 0; i < a.items.length; i++) i,
                                ]);
                              }
                            }),
                            child: Text(
                              a.picked.length == a.items.length ? '全不选' : '全选',
                            ),
                          ),
                        ],
                      ),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 260),
                        child: ListView.builder(
                          shrinkWrap: true,
                          itemCount: a.items.length,
                          itemBuilder: (_, i) => CheckboxListTile(
                            dense: true,
                            visualDensity: VisualDensity.compact,
                            contentPadding: EdgeInsets.zero,
                            controlAffinity: ListTileControlAffinity.leading,
                            value: a.picked.contains(i),
                            onChanged: (v) => set(
                              () => v == true
                                  ? a.picked.add(i)
                                  : a.picked.remove(i),
                            ),
                            title: Text(
                              a.items[i],
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 13),
                            ),
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 6),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        TextButton(
                          onPressed: () => AiAgent.I.answer(false),
                          child: const Text('不要'),
                        ),
                        const SizedBox(width: 6),
                        FilledButton(
                          onPressed: a.items.isNotEmpty && a.picked.isEmpty
                              ? null
                              : () => AiAgent.I.answer(true),
                          child: Text(
                            a.items.isEmpty
                                ? '确认执行'
                                : '确认（${a.picked.length} 项）',
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 极简 Markdown：标题 / 列表 / **粗体** / `代码`，够看就行（不引第三方包）
/// v1.4 猫粮模式：AI 回复里的 [喵:开心]（大肥鱼是 [鱼:开心]）换成贴纸；模式关着就把标记去掉
Widget _catMd(String text) {
  if (!CatFood.tagRe.hasMatch(text)) return MdView(text);
  if (!CatFood.on) return MdView(CatFood.strip(text));
  final parts = CatFood.split(text);
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      for (final p in parts)
        if (p.sticker != null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: CatSticker(p.sticker!, size: 110),
          )
        else if (p.text!.trim().isNotEmpty)
          MdView(p.text!.trim()),
    ],
  );
}

// =====================================================================
// AI 设置：接口格式 + 地址 + Key + 模型
// =====================================================================

class AiSettingsPage extends StatefulWidget {
  const AiSettingsPage({super.key});
  @override
  State<AiSettingsPage> createState() => _AiSettingsPageState();
}

class _AiSettingsPageState extends State<AiSettingsPage> {
  late final AiConfig _c = AiConfig(
    provider: AiConfig.current.provider,
    base: AiConfig.current.base,
    key: AiConfig.current.key,
    model: AiConfig.current.model,
    deployment: AiConfig.current.deployment,
    apiVersion: AiConfig.current.apiVersion,
    // v1.4-C1：以前这里没带上，保存设置会把「其它模型」和思考强度清掉
    models: List.of(AiConfig.current.models),
    effort: AiConfig.current.effort,
    fastModel: AiConfig.current.fastModel,
  );
  late final _fast = TextEditingController(text: _c.fastModel);
  late final _asr = TextEditingController(text: Store.I.str('aiAsrModel', ''));
  late final _base = TextEditingController(text: _c.base);
  late final _key = TextEditingController(text: _c.key);
  late final _model = TextEditingController(text: _c.model);
  late final _dep = TextEditingController(text: _c.deployment);
  late final _ver = TextEditingController(text: _c.apiVersion);
  bool _show = false;
  bool _testing = false;
  String _msg = '';

  // 常见的 OpenAI 兼容服务（地址 + 默认模型），点一下填进去
  static const _presets = <(String, AiProvider, String, String)>[
    ('OpenAI', AiProvider.openai, 'https://api.openai.com/v1', 'gpt-4o-mini'),
    (
      'DeepSeek',
      AiProvider.openai,
      'https://api.deepseek.com/v1',
      'deepseek-chat',
    ),
    (
      '硅基流动',
      AiProvider.openai,
      'https://api.siliconflow.cn/v1',
      'Qwen/Qwen2.5-72B-Instruct',
    ),
    (
      '通义千问',
      AiProvider.openai,
      'https://dashscope.aliyuncs.com/compatible-mode/v1',
      'qwen-plus',
    ),
    (
      'Kimi',
      AiProvider.openai,
      'https://api.moonshot.cn/v1',
      'moonshot-v1-32k',
    ),
    (
      '智谱',
      AiProvider.openai,
      'https://open.bigmodel.cn/api/paas/v4',
      'glm-4-flash',
    ),
    (
      'Anthropic',
      AiProvider.anthropic,
      'https://api.anthropic.com',
      'claude-sonnet-4-5',
    ),
  ];

  @override
  void dispose() {
    for (final c in [_base, _key, _model, _dep, _ver]) {
      c.dispose();
    }
    super.dispose();
  }

  void _pull() {
    _c
      ..base = _base.text.trim()
      ..key = _key.text.trim()
      ..model = _model.text.trim()
      ..deployment = _dep.text.trim()
      ..apiVersion = _ver.text.trim()
      ..fastModel = _fast.text.trim();
  }

  Future<void> _save() async {
    _pull();
    await _c.save();
    await Store.I.setStr('aiAsrModel', _asr.text.trim());
    if (!mounted) return;
    Navigator.pop(context, true);
  }

  Future<void> _test() async {
    _pull();
    if (!_c.ready) {
      setState(() => _msg = '先把地址、Key、模型填完整');
      return;
    }
    setState(() {
      _testing = true;
      _msg = '';
    });
    try {
      final (t, _) = await AiClient(
        _c,
      ).chat('你是测试助手，只回复「连接成功」四个字。', [AiMsg('user', '测试')], const []);
      _msg = '✓ 通了：${t.isEmpty ? '（模型返回空）' : t}';
    } catch (e) {
      _msg = '✗ ${friendly(e)}';
    }
    if (mounted) setState(() => _testing = false);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final azure = _c.provider == AiProvider.azure;
    InputDecoration dec(String label, {String? hint, String? helper}) =>
        InputDecoration(
          labelText: label,
          hintText: hint,
          helperText: helper,
          helperMaxLines: 3,
        );
    return Scaffold(
      appBar: HueBar(
        (z) => z.ai,
        title: const Text('AI 模型'),
        actions: [
          TextButton(onPressed: _save, child: const Text('保存')),
          const SizedBox(width: 6),
        ],
      ),
      body: ListView(
        padding: padWide(context, const EdgeInsets.fromLTRB(16, 4, 16, 32)),
        children: [
          MzCard(
            hue: context.mz.ai,
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 13),
            child: Text(
              'App 直接从手机请求你填的接口，不经过任何中转服务器。Key 用${Plat.ios ? '系统钥匙串' : '手机 Keystore '}加密保存。',
              style: TextStyle(
                fontSize: 13,
                color: context.mz.ai.ink,
                height: 1.6,
              ),
            ),
          ),
          const MzSection('用哪家的接口'),
          // 接口格式（窄屏也不挤：用一排可换行的小标签）
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              for (final p in AiProvider.values)
                ChoiceChip(
                  label: Text(p.label),
                  selected: _c.provider == p,
                  showCheckmark: false,
                  onSelected: (_) => setState(() => _c.provider = p),
                ),
            ],
          ),
          const SizedBox(height: 12),
          if (!azure)
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final p in _presets)
                  ActionChip(
                    label: Text(p.$1),
                    onPressed: () => setState(() {
                      _c.provider = p.$2;
                      _base.text = p.$3;
                      _model.text = p.$4;
                    }),
                  ),
              ],
            ),
          const MzSection('地址和 Key'),
          TextField(
            controller: _base,
            keyboardType: TextInputType.url,
            decoration: azure
                ? dec('Endpoint', hint: 'https://xxx.openai.azure.com')
                : dec(
                    'Base URL',
                    hint: 'https://api.openai.com/v1',
                    helper: _c.provider == AiProvider.anthropic
                        ? '会请求 {Base}/v1/messages'
                        : '会请求 {Base}/chat/completions；中转站一般填到 /v1',
                  ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _key,
            obscureText: !_show,
            decoration: dec('API Key').copyWith(
              suffixIcon: IconButton(
                icon: Icon(
                  _show
                      ? Icons.visibility_off_outlined
                      : Icons.visibility_outlined,
                ),
                onPressed: () => setState(() => _show = !_show),
              ),
            ),
          ),
          const SizedBox(height: 12),
          if (azure) ...[
            TextField(
              controller: _dep,
              decoration: dec('部署名（deployment）', hint: 'gpt-4o'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _ver,
              decoration: dec('api-version', hint: '2024-10-21'),
            ),
          ] else
            TextField(
              controller: _model,
              decoration: dec(
                '模型',
                hint: 'gpt-4o-mini',
                helper: '要选支持工具调用（function calling）的模型',
              ),
            ),
          const MzSection('省钱和语音', sub: '都可以空着，用到了再填'),
          TextField(
            controller: _fast,
            decoration: dec(
              azure ? '小活用的部署名（可空）' : '小活用的模型（可空）',
              hint: azure ? 'gpt-4o-mini' : 'deepseek-chat / gpt-4o-mini',
              helper: '总结、翻译、压缩对话、记忆用它，便宜又快；空着就都用上面的模型',
            ),
          ),
          if (_c.provider != AiProvider.anthropic) ...[
            const SizedBox(height: 12),
            TextField(
              controller: _asr,
              decoration: dec(
                azure ? '语音转文字的部署名（可空）' : '语音转文字模型（可空）',
                hint: 'whisper-1',
                helper: '没字幕的视频先用它把声音转成文字，再做总结、笔记、测验',
              ),
            ),
          ],
          const SizedBox(height: 12),
          // 声音单独一页：能用别家的，也能跟上面用同一个 Key
          MzGroup(
            margin: EdgeInsets.zero,
            children: [
              MzRow(
                key: const ValueKey('aiVoice'),
                icon: Icons.record_voice_over_rounded,
                hue: context.mz.ai,
                title: '语音朗读（文字转语音）',
                sub: VoiceOut.ready
                    ? '现在用：${VoiceOut.label}'
                    : '还没填。填了就能把回答念出来，不用实时语音模型',
                onTap: () async {
                  await Navigator.push<void>(
                    context,
                    MaterialPageRoute(builder: (_) => const VoicePage()),
                  );
                  if (mounted) setState(() {});
                },
              ),
            ],
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              OutlinedButton.icon(
                onPressed: _testing ? null : _test,
                icon: _testing
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.wifi_tethering),
                label: const Text('测试连接'),
              ),
              const SizedBox(width: 10),
              Expanded(child: MzButton('保存', onTap: _save)),
            ],
          ),
          if (_msg.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: SelectableText(
                _msg,
                style: TextStyle(
                  height: 1.6,
                  color: _msg.startsWith('✓')
                      ? goodColor(context)
                      : badColor(context),
                ),
              ),
            ),
          const SizedBox(height: 22),
          Text(
            '${Plat.ios ? '安全说明：下载 / 回复评论 / 改设置都会先弹确认卡片；回复单次最多 15 条，按间隔慢慢发。' : '安全说明：下载 / 点赞 / 投币 / 评论 / @ / 私信 / 改设置都会先弹确认卡片；投币单次最多 10 个视频，评论最多 20 条、私信最多 10 条，按间隔慢慢发。'}'
            '${Plat.ios ? '回复得太多' : '自动评论'}有被 B站 判定刷屏的风险，建议用小号、少量使用。',
            style: TextStyle(
              fontSize: 12,
              color: cs.onSurfaceVariant,
              height: 1.6,
            ),
          ),
        ],
      ),
    );
  }
}

// ----------------------------- 插件（MCP） -----------------------------

class McpPage extends StatefulWidget {
  const McpPage({super.key});
  @override
  State<McpPage> createState() => _McpPageState();
}

class _McpPageState extends State<McpPage> {
  final Set<String> _busy = {};
  final Map<String, String> _err = {};

  /// v1.4：切到「只读」时让用户亲手勾哪些工具免确认。插件说的只读不能全信，
  /// 名字像会改东西的默认不勾。取消返回 null（不切换）
  Future<List<String>?> _pickReadTools(McpServer s) async {
    final ro = s.ro.where((n) => s.tools.any((t) => t.name == n)).toList();
    final pick = <String>{
      for (final n in ro)
        if (s.ok.contains(n) || !Mcp.looksWrite(n)) n,
    };
    return showDialog<List<String>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: Text('「${s.name}」哪些工具可以不问就用？'),
          content: SizedBox(
            width: 420,
            child: ro.isEmpty
                ? const Text('这个插件没有标只读的工具。切到只读后 AI 一个都用不了。')
                : ListView(
                    shrinkWrap: true,
                    children: [
                      const Text('插件自己标了只读，但不一定可信。只勾你确定只是读数据的：'),
                      for (final n in ro)
                        CheckboxListTile(
                          dense: true,
                          value: pick.contains(n),
                          onChanged: (v) => set(
                            () => v == true ? pick.add(n) : pick.remove(n),
                          ),
                          title: Text(n),
                          subtitle: Mcp.looksWrite(n)
                              ? const Text(
                                  '名字像会改东西',
                                  style: TextStyle(color: Colors.red),
                                )
                              : null,
                        ),
                    ],
                  ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, [
                for (final n in ro)
                  if (pick.contains(n)) n,
              ]),
              child: const Text('确定'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _refresh(McpServer s) async {
    setState(() {
      _busy.add(s.id);
      _err.remove(s.id);
    });
    try {
      await Mcp.refresh(s);
    } catch (e) {
      _err[s.id] = friendly(e);
    }
    if (mounted) setState(() => _busy.remove(s.id));
  }

  Future<void> _edit({McpServer? s, McpPreset? p}) async {
    final name = TextEditingController(text: s?.name ?? p?.name ?? '');
    final url = TextEditingController(
      text: s?.url ?? (p != null && p.url != '{key}' ? p.url : ''),
    );
    final key = TextEditingController();
    final head = TextEditingController(
      text:
          s?.headers.entries.map((e) => '${e.key}: ${e.value}').join('\n') ??
          '',
    );
    final needKey = s == null && p != null && p.keyHint.isNotEmpty;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(s == null ? '添加插件' : '编辑插件'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (p != null && p.help.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(p.help, style: const TextStyle(fontSize: 12.5)),
                ),
              TextField(
                controller: name,
                decoration: const InputDecoration(labelText: '名字'),
              ),
              if (needKey)
                TextField(
                  controller: key,
                  decoration: InputDecoration(labelText: p.keyHint),
                )
              else ...[
                TextField(
                  controller: url,
                  keyboardType: TextInputType.url,
                  decoration: const InputDecoration(
                    labelText: 'MCP 地址（Streamable HTTP）',
                  ),
                ),
                TextField(
                  controller: head,
                  maxLines: 3,
                  minLines: 1,
                  decoration: const InputDecoration(
                    labelText: '请求头（可选，一行一个）',
                    hintText: 'Authorization: Bearer xxx',
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('连接'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    var u = url.text.trim();
    var h = Mcp.parseHeaders(head.text);
    if (needKey) {
      final k = key.text.trim();
      if (k.isEmpty) return;
      u = p.url.replaceAll('{key}', Uri.encodeComponent(k));
      if (p.url == '{key}') u = k;
      if (p.header.isNotEmpty)
        h = Mcp.parseHeaders(p.header.replaceAll('{key}', k));
    }
    if (!u.startsWith('http')) return;
    final srv = s ?? McpServer(id: Mcp.newId(), name: '', url: '');
    srv
      ..name = name.text.trim().isEmpty ? Uri.parse(u).host : name.text.trim()
      ..url = u
      ..headers = h;
    if (s == null) Mcp.servers.add(srv);
    await Mcp.save();
    if (!mounted) return;
    setState(() {});
    await _refresh(srv);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final sub = TextStyle(
      fontSize: 12.5,
      color: cs.onSurfaceVariant,
      height: 1.5,
    );
    return Scaffold(
      appBar: HueBar(
        (z) => z.ai,
        title: const Text('AI 插件'),
        actions: [
          IconButton(
            tooltip: '手动添加',
            icon: const Icon(Icons.add),
            onPressed: () => _edit(),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: ListView(
        padding: padWide(context, const EdgeInsets.fromLTRB(16, 4, 16, 32)),
        children: [
          Text(
            '插件用的是 MCP 协议（Claude / Cursor / Dify 都在用的那套）。手机上只能接「远程 MCP」（填网址就能连的），'
            '需要电脑跑 npx / uvx 的本地插件用不了。连上后 AI 对话里会自动多出插件的工具。',
            style: sub,
          ),
          const SizedBox(height: 14),
          if (Mcp.servers.isNotEmpty) ...[
            Text('已添加', style: Ty.title(context, 17)),
            const SizedBox(height: 6),
            for (final s in Mcp.servers)
              Card(
                margin: const EdgeInsets.only(bottom: 8),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 6, 6, 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              s.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 15.5),
                            ),
                          ),
                          if (_busy.contains(s.id))
                            const Padding(
                              padding: EdgeInsets.all(12),
                              child: SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              ),
                            )
                          else
                            IconButton(
                              tooltip: '重新连接',
                              icon: const Icon(Icons.refresh_rounded),
                              onPressed: () => _refresh(s),
                            ),
                          PopupMenuButton<String>(
                            onSelected: (v) async {
                              if (v == 'edit') {
                                await _edit(s: s);
                              } else {
                                Mcp.servers.remove(s);
                                await Mcp.save();
                                if (mounted) setState(() {});
                              }
                            },
                            itemBuilder: (_) => const [
                              PopupMenuItem(value: 'edit', child: Text('编辑')),
                              PopupMenuItem(value: 'del', child: Text('删除')),
                            ],
                          ),
                          Switch(
                            value: s.on,
                            onChanged: (v) async {
                              setState(() => s.on = v);
                              await Mcp.save();
                            },
                          ),
                        ],
                      ),
                      Text(
                        _err[s.id] != null
                            ? '连接失败：${_err[s.id]}'
                            : s.tools.isEmpty
                            ? '还没拿到工具，点刷新重连'
                            : '${s.tools.length} 个工具：${s.tools.map((t) => t.name).join('、')}'
                                  '${s.blocked.isEmpty ? '' : '\n按约定没接 ${s.blocked.length} 个（点赞 / 投币 / 评论 / @ / 私信类）'}',
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: _err[s.id] != null
                            ? sub.copyWith(color: cs.error)
                            : sub,
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Text('权限', style: sub),
                          const SizedBox(width: 10),
                          Expanded(
                            child: SegmentedButton<String>(
                              key: ValueKey('perm_${s.id}'),
                              showSelectedIcon: false,
                              style: const ButtonStyle(
                                visualDensity: VisualDensity.compact,
                              ),
                              segments: [
                                for (final e in McpPerm.labels.entries)
                                  ButtonSegment(
                                    value: e.key,
                                    label: Text(e.value),
                                  ),
                              ],
                              selected: {s.perm},
                              onSelectionChanged: (v) async {
                                if (v.first == 'read') {
                                  final pick = await _pickReadTools(s);
                                  if (pick == null) return;
                                  s.ok = pick;
                                }
                                setState(() => s.perm = v.first);
                                await Mcp.save();
                              },
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${McpPerm.help[s.perm]}'
                        '${s.perm == 'read' ? '（你确认了 ${s.ok.where(s.ro.contains).length} 个）' : ''}',
                        style: sub,
                      ),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 10),
          ],
          Card(
            margin: const EdgeInsets.only(bottom: 14),
            child: ListTile(
              leading: const Icon(Icons.hub_outlined),
              title: const Text('Dsh 插件库'),
              subtitle: Text('DeepSeek Harness 社区插件：搜插件、连电脑上的 DSH', style: sub),
              trailing: const Icon(Icons.chevron_right),
              onTap: () async {
                await Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const DshHubPage()),
                );
                if (mounted) setState(() {});
              },
            ),
          ),
          Text('插件市场 · 国内直连', style: Ty.title(context, 17)),
          const SizedBox(height: 6),
          for (final p in mcpMarket)
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 4),
              title: Text(p.name),
              subtitle: Text(p.desc, style: sub),
              trailing: FilledButton.tonal(
                onPressed: () => _edit(p: p),
                child: const Text('添加'),
              ),
            ),
          const SizedBox(height: 10),
          Text('插件会拿到你发给它的参数；Key 只存在本机。插件工具不弹确认卡，别接来路不明的插件。', style: sub),
        ],
      ),
    );
  }
}

/// 设置页里「AI 助手」那一组多出来的两行：插件 + 自动压缩
class AiExtraTiles extends StatefulWidget {
  const AiExtraTiles({super.key});
  @override
  State<AiExtraTiles> createState() => _AiExtraTilesState();
}

class _AiExtraTilesState extends State<AiExtraTiles> {
  @override
  Widget build(BuildContext context) {
    final n = Mcp.servers.where((s) => s.on).length;
    return Column(
      children: [
        ListTile(
          leading: const Icon(Icons.extension_outlined),
          title: const Text('AI 插件（MCP）'),
          subtitle: Text(n == 0 ? '接地图、联网搜索等远程插件；内置国内插件市场' : '已启用 $n 个'),
          trailing: Icon(
            Icons.chevron_right_rounded,
            size: 20,
            color: Theme.of(context).colorScheme.outline,
          ),
          onTap: () async {
            await Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const McpPage()),
            );
            if (mounted) setState(() {});
          },
        ),
        ListTile(
          leading: const Icon(Icons.psychology_alt_outlined),
          title: const Text('AI 记忆'),
          subtitle: Text(
            !AiMemory.I.on
                ? '已关闭'
                : AiMemory.I.items.isEmpty
                ? '聊着聊着自己写，能写几千字；只存在本机'
                : '写了 ${AiMemory.I.length} 字，随时能看、能改',
          ),
          trailing: Icon(
            Icons.chevron_right_rounded,
            size: 20,
            color: Theme.of(context).colorScheme.outline,
          ),
          onTap: () async {
            await Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const MemoryPage()),
            );
            if (mounted) setState(() {});
          },
        ),
        SwitchListTile(
          secondary: const Icon(Icons.stream_rounded),
          title: const Text('流式输出'),
          subtitle: const Text('边想边显示；个别接口不支持时自动改回一次性返回'),
          value: Store.I.flag('aiStream', true),
          onChanged: (v) async {
            await Store.I.setFlag('aiStream', v);
            if (mounted) setState(() {});
          },
        ),
        SwitchListTile(
          secondary: const Icon(Icons.compress_rounded),
          title: const Text('自动压缩上下文'),
          subtitle: const Text('对话太长时让 AI 把前面的内容总结成摘要，省 token、不会忘事'),
          value: Store.I.flag('aiCompress', true),
          onChanged: (v) async {
            await Store.I.setFlag('aiCompress', v);
            if (mounted) setState(() {});
          },
        ),
      ],
    );
  }
}

/// v1.3：AI 聊天里看下载进度。有下载在跑时，输入框上面显示一条：
/// 正在下哪个、百分比、还剩几个。
class AiDlBar extends StatelessWidget {
  const AiDlBar({super.key});

  static const _dl = {
    JobKind.video,
    JobKind.mp3,
    JobKind.cover,
    JobKind.subtitle,
    JobKind.danmaku,
  };

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Batch.I,
      builder: (context, _) {
        final l = Batch.I.jobs
            .where(
              (j) =>
                  _dl.contains(j.kind) &&
                  !j.finished &&
                  j.state != JobState.paused,
            )
            .toList();
        if (l.isEmpty) return const SizedBox.shrink();
        final cur = l.firstWhere(
          (j) => j.state == JobState.running,
          orElse: () => l.first,
        );
        final cs = Theme.of(context).colorScheme;
        final pct = (cur.progress.clamp(0.0, 1.0) * 100).round();
        return ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
            child: Material(
              color: cs.secondaryContainer.withValues(alpha: 0.6),
              borderRadius: BorderRadius.circular(14),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.download_rounded, size: 16),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            '${cur.kind.label}：${cur.v.title}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 13),
                          ),
                        ),
                        Text(
                          l.length > 1
                              ? '$pct% · 还有 ${l.length - 1} 个'
                              : '$pct%',
                          style: TextStyle(
                            fontSize: 12,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: cur.state == JobState.running && cur.progress > 0
                            ? cur.progress
                            : null,
                        minHeight: 4,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// v1.3：AI 回复的长按菜单。复制用原文，选文字放在单独一页的一整块里，不会乱
Future<void> copyMenu(BuildContext context, String text) =>
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.copy_rounded),
              title: const Text('复制全文'),
              onTap: () {
                Clipboard.setData(ClipboardData(text: text));
                Navigator.pop(ctx);
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('已复制'),
                    duration: Duration(seconds: 1),
                  ),
                );
              },
            ),
            ListTile(
              leading: const Icon(Icons.text_fields_rounded),
              title: const Text('选择部分文字'),
              onTap: () {
                Navigator.pop(ctx);
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (c) => Scaffold(
                      appBar: HueBar((z) => z.ai, title: const Text('选择文字')),
                      body: SingleChildScrollView(
                        padding: padHome(c, const EdgeInsets.all(16)),
                        child: SelectableText(
                          text,
                          style: const TextStyle(fontSize: 16, height: 1.6),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
