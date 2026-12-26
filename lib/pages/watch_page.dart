// 开发者选项 → 自动看屏陪聊：开关、在哪儿看、话多话少、花多少、它看得到什么。
// 真正干活的在 talk_watch.dart；这里只是把话说清楚，再替人把悬浮窗打开。
import 'dart:async';

import 'package:flutter/material.dart';

import '../adapt.dart';
import '../plat.dart';
import '../talk.dart';
import '../talk_cfg.dart';
import '../talk_host.dart';
import '../talk_watch.dart';
import '../ui.dart';
import '../widgets.dart';
import 'talk_page.dart';

class WatchPage extends StatefulWidget {
  const WatchPage({super.key});
  @override
  State<WatchPage> createState() => _WatchPageState();
}

class _WatchPageState extends State<WatchPage> with WidgetsBindingObserver {
  FloatState? _s;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    TalkCtl.on.addListener(_load);
    Talk.I.addListener(_redraw);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    TalkCtl.on.removeListener(_load);
    Talk.I.removeListener(_redraw);
    super.dispose();
  }

  void _redraw() {
    if (mounted) setState(() {});
  }

  /// 从系统设置里开完权限回来，马上变成打勾的
  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) _load();
  }

  Future<void> _load() async {
    final s = await TalkCtl.state();
    if (mounted) setState(() => _s = s);
  }

  Future<void> _set(String k, Object? v) async {
    await TalkCfg.set(k, v);
    if (Talk.I.on) Talk.I.refresh();
    if (mounted) setState(() {});
  }

  /// 打开之前把话说清楚，点了才算
  Future<void> _turn(bool v) async {
    if (!v) {
      await Talk.I.watch.stop('自动看关掉了');
      return _set('auto', false);
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        scrollable: true,
        title: const Text('打开之前先说清楚'),
        content: Text(
          '开始以后，它每秒看一眼你的屏幕，画面变了就把截图发给你填的模型。\n\n'
          '在 B站 里能看到的，它都可能看到：视频、弹幕、评论、你的主页，'
          '还有从顶上弹下来的消息通知。\n\n'
          '付钱、输密码、看别人的私信之前，先${Plat.desktop ? '点「停」' : '长按小球'}让它停。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('先不开'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('知道了，打开'),
          ),
        ],
      ),
    );
    if (ok == true) await _set('auto', true);
  }

  bool get _usageMissing =>
      !Plat.desktop && TalkCfg.autoOnly && !(_s?.usage ?? false);

  Future<void> _go() async {
    if (_busy) return;
    final w = Talk.I.watch;
    if (w.on || w.opening) return w.stop();
    if (!(_s?.overlay ?? false)) return TalkCtl.overlayPage();
    if (_usageMissing) return TalkCtl.usagePage();
    setState(() => _busy = true);
    try {
      if (!TalkCtl.on.value) {
        final why = await TalkCtl.open();
        if (!mounted) return;
        if (why.isNotEmpty) return toast(context, why);
      }
      if (Plat.desktop) {
        // 电脑上整个窗口就是那块面板，开始和停都在它上面
        unawaited(w.start());
        await Navigator.push(
          context,
          MaterialPageRoute<void>(builder: (_) => const TalkDeskPage()),
        );
        return;
      }
      await w.start();
      if (!mounted) return;
      if (!w.on) {
        final l = Talk.I.lines;
        return toast(context, l.isEmpty ? '没开起来' : l.last.text);
      }
      if (!await TalkCtl.openBili() && mounted) {
        toast(context, '没找到 B站 App，自己切过去就行');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: HueBar((z) => z.ai, title: const Text('自动看屏陪聊')),
    body: ListView(
      padding: padWide(
        context,
        const EdgeInsets.fromLTRB(Sp.page, Sp.s, Sp.page, 40),
      ),
      children: [
        HeadLap((z) => z.ai, child: _hero(context)),
        if (TalkCfg.auto) ...[
          const MzSection('在哪儿看'),
          _where(context),
          const MzSection('话多还是话少'),
          _pace(context),
          const MzSection('花多少'),
          _cost(context),
        ],
        const MzSection('它看得到什么'),
        _privacy(context),
      ],
    ),
  );

  Widget _hero(BuildContext context) {
    final w = Talk.I.watch, on = w.on || w.opening;
    return MzCard(
      padding: const EdgeInsets.all(Sp.l),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  on ? '正看着呢' : '你刷你的，它自己接话',
                  style: Ty.card(context),
                ),
              ),
              Switch(
                key: const ValueKey('watchSwitch'),
                value: TalkCfg.auto,
                onChanged: _turn,
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            on
                ? w.status
                : '每秒看一眼屏幕，在${Plat.desktop ? '电脑' : '手机'}里比一比；换了画面才发给模型，让它随口聊一句。'
                      '还在试验，默认关着。',
            style: Ty.sub(context),
          ),
          if (TalkCfg.auto) ...[
            const SizedBox(height: Sp.l),
            MzButton(
              on
                  ? '停下'
                  : !(_s?.overlay ?? false)
                  ? '先打开悬浮窗权限'
                  : _usageMissing
                  ? '先打开「使用情况访问」'
                  : (_s?.bili ?? false)
                  ? '开始，去 B站'
                  : '开始看',
              icon: on ? Icons.stop_rounded : Icons.remove_red_eye_rounded,
              wide: true,
              onTap: _s == null || _busy ? null : _go,
            ),
            const SizedBox(height: Sp.s),
            Text(
              Plat.desktop
                  ? '点小窗上面的「停」马上停。'
                  : '开着的时候小球一直是绿的。长按小球、点面板上的「停」、点通知里的「别看了」、锁屏，都马上停。',
              style: Ty.sub(context),
            ),
          ],
        ],
      ),
    );
  }

  Widget _where(BuildContext context) {
    final z = context.mz, only = TalkCfg.autoOnly;
    return MzGroup(
      children: [
        MzRow(
          key: const ValueKey('watchOnly'),
          icon: Icons.filter_center_focus_rounded,
          hue: z.down,
          title: '只在 B站 里看',
          sub: only
              ? '切到微信、桌面就闭眼，一张都不截。私信、付款、登录页认得出的也不看'
              : '关着：切到哪儿它都看，聊天、付钱的画面也会发出去',
          trailing: Switch(value: only, onChanged: (v) => _set('autoOnly', v)),
          onTap: () => _set('autoOnly', !only),
        ),
        if (only && !Plat.desktop)
          MzRow(
            icon: Icons.query_stats_rounded,
            hue: z.study,
            title: '使用情况访问',
            sub: '靠它知道你在不在 B站。在系统那张单子里找到喵载，打开',
            trailing: Text(
              (_s?.usage ?? false) ? '开着' : '去打开',
              style: Ty.sub(
                context,
                color: (_s?.usage ?? false) ? z.down.ink : z.find.ink,
              ).copyWith(fontWeight: FontWeight.w700),
            ),
            onTap: TalkCtl.usagePage,
          ),
      ],
    );
  }

  static const _gaps = [45, 20, 10], _sides = [540, 720];
  static const _caps = [50, 100, 300, 0];

  Widget _pace(BuildContext context) => MzCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        MzSeg(
          labels: const ['安静点', '一般', '话痨'],
          index: _gaps.indexOf(TalkCfg.autoGap),
          onTap: (i) => _set('autoGap', _gaps[i]),
        ),
        const SizedBox(height: Sp.s),
        Text(
          '两次开口至少隔 ${TalkCfg.autoGap} 秒。画面没变、没什么好说的，它就不吭声。'
          '嫌吵就跟它说「别吵」，十分钟不说话。改了以后，下次开始才算。',
          style: Ty.sub(context),
        ),
        const SizedBox(height: Sp.m),
        MzSeg(
          labels: const ['看个大概', '看清楚点'],
          index: _sides.indexOf(TalkCfg.autoSide),
          onTap: (i) => _set('autoSide', _sides[i]),
        ),
        const SizedBox(height: Sp.s),
        Text(
          '图的短边缩到 ${TalkCfg.autoSide} 像素。弹幕小字想让它看清，用右边那个，贵一点。',
          style: Ty.sub(context),
        ),
      ],
    ),
  );

  Widget _cost(BuildContext context) {
    Widget row(String a, String b, [Key? k]) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: Text(a, style: Ty.row(context))),
          const SizedBox(width: Sp.m),
          Text(b, key: k, style: Ty.sub(context)),
        ],
      ),
    );
    final side = TalkCfg.autoSide;
    return MzCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('一天最多花', style: Ty.row(context)),
          const SizedBox(height: Sp.s),
          MzSeg(
            labels: const ['5 毛', '1 块', '3 块', '不管'],
            index: _caps.indexOf(TalkCfg.autoCap),
            onTap: (i) => _set('autoCap', _caps[i]),
          ),
          const SizedBox(height: Sp.m),
          row('开一小时，最多', WatchUse.yuan(WatchUse.hour(TalkCfg.autoGap, side))),
          row('要是每秒都发给模型', WatchUse.yuan(WatchUse.everySecond(side))),
          row(
            '今天看了 ${WatchUse.looks} 眼，发了 ${WatchUse.sends} 次',
            WatchUse.sends == 0 ? '还没花' : WatchUse.yuan(WatchUse.today),
            const ValueKey('watchToday'),
          ),
          const SizedBox(height: 4),
          Text(
            '花的是你自己的 Key。按通义 qwen3-vl-plus 的单价估的，换了别的模型就不准，以账单为准。'
            '到了上限它自己停。',
            style: Ty.sub(context),
          ),
        ],
      ),
    );
  }

  Widget _privacy(BuildContext context) => MzCard(
    child: Text(
      '每秒那一眼只在${Plat.desktop ? '电脑' : '手机'}里比，比完就扔。换了画面，才把现在这张和前面一两张小图发给你填的模型。\n'
      '图不存；它自己说的那几句也不进「AI 对话」、不写长记忆。\n'
      '${Plat.desktop ? '' : 'B站 的私信、付款、登录页是按名字认的，可能认漏。从顶上弹下来的消息通知，它也看得到。\n'}'
      '付钱、输密码之前，先让它停。\n'
      '画面十分钟没动、离开 B站 十分钟、看满两个小时，它自己停。',
      style: Ty.sub(context).copyWith(height: 1.7),
    ),
  );
}
