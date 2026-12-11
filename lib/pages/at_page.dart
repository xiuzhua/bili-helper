import 'package:flutter/material.dart';

import '../api.dart';
import '../batch.dart';
import '../store.dart';
import '../widgets.dart';

/// 在选中的视频下面发评论，并 @ 几个关注的人。
/// 每个视频发一条，按「评论间隔」慢慢发；被风控自动暂停。
class AtPage extends StatefulWidget {
  final List<VideoItem> videos;
  final int myMid;
  const AtPage({super.key, required this.videos, required this.myMid});
  @override
  State<AtPage> createState() => _AtPageState();
}

class _AtPageState extends State<AtPage> {
  static const maxAt = 5; // 一条评论里 @ 太多人容易被判骚扰
  List<UpInfo> _all = [];
  final Map<int, UpInfo> _picked = {};
  late final _text = TextEditingController(text: Store.I.atTemplate);
  bool _loading = true;
  String _err = '';
  String _filter = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _err = '';
    });
    try {
      _all = await BiliApi.I.followings(widget.myMid);
    } catch (e) {
      _err = '拉关注列表失败：$e（先用已选的 UP）';
      _all = Store.I.selectedUps;
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _send() async {
    final st = Store.I;
    final text = _text.text.trim();
    if (_picked.isEmpty) return;
    final at = {for (final u in _picked.values) u.name: u.mid};
    final n = widget.videos.length;
    final ats = _picked.values.map((u) => '@${u.name}').join(' ');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('确认发送？'),
        content: SingleChildScrollView(
          child: Text([
            '会在 $n 个视频下面各发一条评论：',
            '「$ats $text」',
            '',
            '每条之间至少隔 ${st.atGapSec} 秒，一共大约 ${(n * st.atGapSec / 60).ceil()} 分钟。',
            '【风险】短时间在很多视频下发一样的评论、@ 同一批人，B站 很容易判成刷屏 / 骚扰，'
                '轻则评论被吞（只有自己看得到），重则禁言甚至封号。建议一次别超过 5 个视频，并且用小号。',
            '被 @ 的人会收到通知，请确认对方乐意。',
          ].join('\n')),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('算了')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('发送')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    st.atTemplate = text;
    final added = Batch.I.addComments(widget.videos, text, at);
    if (mounted) Navigator.pop(context, added);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final shown = _filter.isEmpty
        ? _all
        : _all.where((u) => u.name.toLowerCase().contains(_filter.toLowerCase())).toList();
    final n = widget.videos.length;
    return Scaffold(
      appBar: AppBar(title: Text('@ 关注的人（$n 个视频）')),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
          child: TextField(
            controller: _text,
            maxLines: 3,
            minLines: 1,
            maxLength: 200,
            decoration: const InputDecoration(
              labelText: '评论内容（@ 会自动加在最前面）',
              border: OutlineInputBorder(),
              isDense: true,
            ),
          ),
        ),
        if (_picked.isNotEmpty)
          SizedBox(
            height: 44,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              children: [
                for (final u in _picked.values)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: InputChip(
                      avatar: Avatar(u.face, r: 10),
                      label: Text('@${u.name}'),
                      onDeleted: () => setState(() => _picked.remove(u.mid)),
                    ),
                  ),
              ],
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
          child: TextField(
            decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search), hintText: '搜索关注的人', isDense: true),
            onChanged: (v) => setState(() => _filter = v.trim()),
          ),
        ),
        if (_err.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Text(_err, style: TextStyle(color: cs.error, fontSize: 12)),
          ),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : ListView.builder(
                  itemCount: shown.length,
                  itemBuilder: (_, i) {
                    final u = shown[i];
                    final on = _picked.containsKey(u.mid);
                    void toggle() {
                      if (!on && _picked.length >= maxAt) {
                        toast(context, '一条评论最多 @ $maxAt 个人，太多容易被判骚扰');
                        return;
                      }
                      setState(() => on ? _picked.remove(u.mid) : _picked[u.mid] = u);
                    }

                    return CheckboxListTile(
                      value: on,
                      onChanged: (_) => toggle(),
                      secondary: Avatar(u.face),
                      title: Text(u.name),
                      subtitle: Text('UID ${u.mid}'),
                    );
                  },
                ),
        ),
      ]),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 8),
          child: FilledButton.icon(
            icon: const Icon(Icons.send),
            label: Text(_picked.isEmpty ? '先选要 @ 的人' : '发到 $n 个视频（@ ${_picked.length} 人）'),
            onPressed: _picked.isEmpty ? null : _send,
          ),
        ),
      ),
    );
  }
}
