import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart'
    show openAppSettings;

import '../adapt.dart';
import '../gesture/gesture_ctl.dart';
import '../gesture/hand_cam.dart';
import '../gesture/hand_glyph.dart';
import '../gesture/hand_net.dart' show Sign;
import '../kit.dart';
import '../oops.dart';
import '../plat.dart';
import '../store.dart';
import '../ui.dart';
import '../widgets.dart';

/// 开发者选项 → 隔空手势：开关、试一试、每个手势做什么
class GesturePage extends StatefulWidget {
  final GestureCtl? ctl;
  const GesturePage({super.key, this.ctl});

  static bool _open = false;

  /// 右边的小标签点进来：已经在这页就不再叠一层
  static void show(NavigatorState? nav) {
    if (nav == null || _open) return;
    nav.push(MaterialPageRoute(builder: (_) => const GesturePage()));
  }

  @override
  State<GesturePage> createState() => _GesturePageState();
}

class _GesturePageState extends State<GesturePage> {
  late final _g = widget.ctl ?? GestureCtl.I;
  bool _try = false;
  List<CamChoice> _cams = const [];

  @override
  void initState() {
    super.initState();
    GesturePage._open = true;
  }

  @override
  void dispose() {
    GesturePage._open = false;
    // 正在拆页面时不能通知别处重画，等拆完
    if (_try) scheduleMicrotask(_g.leave);
    super.dispose();
  }

  Future<void> _begin() async {
    if (_try) return;
    if (!await _g.ask()) {
      if (mounted) setState(() {});
      return;
    }
    if (!mounted) return;
    setState(() => _try = true);
    _g.enter();
    await _loadCams();
  }

  void _end() {
    if (!_try) return;
    setState(() => _try = false);
    _g.leave();
  }

  Future<void> _loadCams() async {
    try {
      final l = await _g.cams();
      if (mounted) setState(() => _cams = l);
    } catch (e) {
      Oops.note('隔空手势', '没列出摄像头', e);
    }
  }

  Future<void> _toggle(bool v) async {
    final ok = await _g.turn(v);
    if (!mounted) return;
    if (!ok) {
      toast(context, '没有摄像头权限，手势用不了');
    } else if (v && _cams.isEmpty) {
      _loadCams();
    }
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: HueBar((z) => z.ai, title: const Text('隔空手势')),
      body: ListenableBuilder(
        listenable: _g,
        builder: (context, _) => ListView(
          padding: padWide(
            context,
            const EdgeInsets.fromLTRB(Sp.page, Sp.s, Sp.page, Sp.xl),
          ),
          children: [
            HeadLap((z) => z.ai, child: _stage(context)),
            const SizedBox(height: Sp.m),
            MzGroup(
              children: [
                MzRow(
                  icon: Icons.waving_hand_rounded,
                  title: '放歌、放视频时认手势',
                  sub: '只在播放的时候开摄像头，停下两分钟就关',
                  trailing: Switch(value: _g.enabled, onChanged: _toggle),
                  onTap: () => _toggle(!_g.enabled),
                ),
                if (_g.state == CamState.noPermission)
                  MzRow(
                    icon: Icons.no_photography_outlined,
                    title: '没有摄像头权限',
                    sub: '点这里去系统设置里打开',
                    onTap: openAppSettings,
                  ),
                if (_cams.length > 1) _pickRow(context),
              ],
            ),
            const MzSection('比什么，做什么'),
            MzGroup(
              children: [
                for (final e in signInfo.entries)
                  MzRow(
                    leading: _glyph(context, e.key),
                    title: e.value.$1,
                    trailing: Text(
                      e.value.$2,
                      style: Ty.row(context).copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
              ],
            ),
            const MzSection('怎么比才认得准'),
            MzCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final t in [
                    '手指朝上，对着镜头停住一秒。晃过去的不算。',
                    '离镜头两米以内最稳，三米开外常常看不见。',
                    '太暗、背对着窗户都会认不出来。',
                    Plat.words('要停在喵载里，锁屏或者切到别的 App 就不认了。'),
                    '大拇指一直竖着，音量会一格一格接着变。往上一次最多五格，还要就放下再举。',
                  ])
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('·  ', style: Ty.row(context)),
                          Expanded(child: Text(t, style: Ty.row(context))),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: Sp.m),
            Text(
              Plat.words(
                '画面只在这台手机里看一眼就扔，不拍照、不录像、不上传，也不开麦克风。'
                '摄像头开着的时候，屏幕右边会有个带绿点的小标签。',
              ),
              style: Ty.sub(context),
            ),
            if (Plat.ios) ...[
              const SizedBox(height: Sp.s),
              Text(
                '还没在 iPhone 上试过：认不准、发烫、费电都有可能。不对劲就关掉它，再告诉作者一声。'
                '竖排方向锁定开着的话，要竖着拿。音量调的是喵载自己的，不是手机的。',
                style: Ty.sub(context),
              ),
            ],
            const SizedBox(height: Sp.s),
            Text(
              '认手的模型来自 Google MediaPipe（Apache 2.0）',
              style: Ty.sub(context),
            ),
          ],
        ),
      ),
    );
  }

  Widget _glyph(BuildContext context, Sign s) {
    final h = context.mz.find;
    return Container(
      width: 40,
      height: 40,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: h.soft,
        borderRadius: BorderRadius.circular(Rd.m),
      ),
      child: HandGlyph(s, color: h.ink, size: 26),
    );
  }

  Widget _pickRow(BuildContext context) {
    final now = Store.I.str(GestureCtl.camKey);
    final front = _cams.where((c) => c.front);
    final at = _cams.any((c) => c.id == now)
        ? now
        : (front.isEmpty ? _cams.first : front.first).id;
    return MzRow(
      icon: Icons.cameraswitch_rounded,
      title: '用哪个摄像头',
      trailing: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: math.min(260, MediaQuery.sizeOf(context).width * .42),
        ),
        child: DropdownButton<String>(
          value: at,
          isExpanded: true,
          underline: const SizedBox.shrink(),
          items: [
            for (final c in _cams)
              DropdownMenuItem(
                value: c.id,
                child: Text(
                  c.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged: (v) async {
            if (v == null || v == at) return;
            await _g.pick(v);
            if (mounted) setState(() {});
          },
        ),
      ),
    );
  }

  // ---------------- 上面那块：试一试 ----------------

  Widget _stage(BuildContext context) {
    final z = context.mz;
    final cs = Theme.of(context).colorScheme;
    if (!_try) {
      return MzCard(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        child: Column(
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (final s in const [Sign.palm, Sign.victory, Sign.up])
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    child: HandGlyph(s, color: z.find.base, size: 44),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            Text(
              '先试试认不认得你的手',
              textAlign: TextAlign.center,
              style: Ty.card(context),
            ),
            const SizedBox(height: 6),
            Text(
              '这里只认不做，不会真的暂停或者切歌',
              textAlign: TextAlign.center,
              style: Ty.sub(context),
            ),
            const SizedBox(height: 16),
            MzButton('打开摄像头试试', icon: Icons.videocam_rounded, onTap: _begin),
          ],
        ),
      );
    }
    final cam = _g.cam;
    final view = _g.state == CamState.on ? cam?.preview() : null;
    final look = _g.last, hand = look?.hand;
    final tall = MediaQuery.sizeOf(context).height * .52;
    return MzCard(
      padding: const EdgeInsets.all(10),
      child: Column(
        children: [
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: tall),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(Rd.m),
              child: AspectRatio(
                aspectRatio: view == null ? 1 : cam!.aspect,
                child: ColoredBox(
                  color: Colors.black,
                  child: view == null
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Text(
                              switch (_g.state) {
                                CamState.failed => '${_g.why}\n过几秒会自己再试',
                                CamState.noPermission => '没有摄像头权限',
                                _ => '正在打开摄像头…',
                              },
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: Colors.white70),
                            ),
                          ),
                        )
                      : Stack(
                          fit: StackFit.expand,
                          children: [
                            view,
                            if (hand != null)
                              CustomPaint(
                                painter: HandLines(
                                  hand.pts,
                                  flip: cam!.flipped,
                                  color: z.find.base,
                                ),
                              ),
                          ],
                        ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              MzRing(
                _g.judge.progress,
                size: 44,
                child: HandGlyph(
                  _g.judge.sign,
                  color: signInfo.containsKey(_g.judge.sign)
                      ? cs.onSurface
                      : cs.outlineVariant,
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ValueListenableBuilder(
                      valueListenable: _g.said,
                      builder: (context, t, _) => Text(
                        t.isNotEmpty ? t : _seen(),
                        style: Ty.row(context),
                      ),
                    ),
                    if (look != null)
                      Text(
                        '认一帧 ${look.ms} 毫秒 · 画面亮度 ${look.light.round()}',
                        style: Ty.sub(context),
                      ),
                  ],
                ),
              ),
              TextButton(onPressed: _end, child: const Text('关掉')),
            ],
          ),
        ],
      ),
    );
  }

  /// 现在看到了什么，看不到时说为什么
  String _seen() {
    final l = _g.last, h = l?.hand;
    if (l == null) return '等画面…';
    if (h == null) {
      return l.light < 28 ? '太暗了，看不清手' : '没看到手，伸到镜头前试试';
    }
    final n = signInfo[h.sign];
    if (n == null) return '看到手了，比一个下面的手势';
    return '${n.$1}，${(h.score * 100).round()} 分把握';
  }
}
