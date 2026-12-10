import 'package:flutter/material.dart';

import '../api.dart';
import '../store.dart';

/// 从关注列表里勾选要自动关照的 UP
class UpSelectPage extends StatefulWidget {
  final int myMid;
  const UpSelectPage({super.key, required this.myMid});
  @override
  State<UpSelectPage> createState() => _UpSelectPageState();
}

class _UpSelectPageState extends State<UpSelectPage> {
  List<UpInfo> _all = [];
  final Set<int> _picked = {};
  bool _loading = true;
  String _err = '';
  String _filter = '';

  @override
  void initState() {
    super.initState();
    _picked.addAll(Store.I.selectedUps.map((u) => u.mid));
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _err = '';
    });
    try {
      _all = await BiliApi.I.followings(widget.myMid);
    } catch (e) {
      _err = '拉取关注列表失败：$e';
      // 拉取失败时至少展示已选的
      _all = Store.I.selectedUps;
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _save() async {
    final map = {for (final u in _all) u.mid: u};
    for (final u in Store.I.selectedUps) {
      map.putIfAbsent(u.mid, () => u);
    }
    await Store.I.setSelectedUps(_picked.where(map.containsKey).map((m) => map[m]!).toList());
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final shown = _filter.isEmpty
        ? _all
        : _all.where((u) => u.name.toLowerCase().contains(_filter.toLowerCase())).toList();
    return Scaffold(
      appBar: AppBar(
        title: Text('选择 UP（已选 ${_picked.length}）'),
        actions: [TextButton(onPressed: _save, child: const Text('保存'))],
      ),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
          child: TextField(
            decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search), hintText: '搜索关注的 UP', isDense: true),
            onChanged: (v) => setState(() => _filter = v.trim()),
          ),
        ),
        if (_err.isNotEmpty)
          Padding(
              padding: const EdgeInsets.all(8),
              child: Text(_err, style: const TextStyle(color: Colors.red))),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : shown.isEmpty
                  ? const Center(child: Text('关注列表是空的，先用这个号关注几个 UP 吧'))
                  : ListView.builder(
                      itemCount: shown.length,
                      itemBuilder: (_, i) {
                        final u = shown[i];
                        return CheckboxListTile(
                          value: _picked.contains(u.mid),
                          title: Text(u.name),
                          subtitle: Text('UID ${u.mid}'),
                          secondary: CircleAvatar(
                            backgroundImage: u.face.isEmpty
                                ? null
                                : NetworkImage(
                                    '${u.face.replaceFirst('http:', 'https:')}@80w_80h.webp'),
                          ),
                          onChanged: (v) => setState(
                              () => v == true ? _picked.add(u.mid) : _picked.remove(u.mid)),
                        );
                      },
                    ),
        ),
      ]),
    );
  }
}
