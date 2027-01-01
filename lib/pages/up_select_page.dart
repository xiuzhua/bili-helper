import 'package:flutter/material.dart';

import '../online.dart';
import 'net_err.dart';
import '../api.dart';
import '../plat.dart';
import '../store.dart';
import '../ui.dart';

/// 从关注列表里勾选要自动关照的 UP
class UpSelectPage extends StatefulWidget {
  final int myMid;
  const UpSelectPage({super.key, required this.myMid});
  @override
  State<UpSelectPage> createState() => _UpSelectPageState();
}

class _UpSelectPageState extends State<UpSelectPage> with BackOnline {
  @override
  bool get stuck => _err.isNotEmpty;
  @override
  void again() => _load();

  List<UpInfo> _all = [];
  final Set<int> _picked = {};
  final Set<int> _noCoin = {};
  bool _loading = true;
  String _err = '';
  String _filter = '';

  @override
  void initState() {
    super.initState();
    _picked.addAll(Store.I.selectedUps.map((u) => u.mid));
    _noCoin.addAll(Store.I.noCoinMids);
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
      _err = '没拿到关注列表，先列出已经选的：${friendly(e)}';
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
    await Store.I.setSelectedUps(
      _picked.where(map.containsKey).map((m) => map[m]!).toList(),
    );
    for (final m in {..._noCoin, ...Store.I.noCoinMids}) {
      await Store.I.setNoCoin(m, _noCoin.contains(m) && _picked.contains(m));
    }
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final shown = _filter.isEmpty
        ? _all
        : _all
              .where(
                (u) => u.name.toLowerCase().contains(_filter.toLowerCase()),
              )
              .toList();
    return Scaffold(
      appBar: HueBar(
        (z) => z.home,
        title: Text('选择 UP（已选 ${_picked.length}）'),
        actions: [TextButton(onPressed: _save, child: const Text('保存'))],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
            child: TextField(
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: '搜索关注的 UP',
                isDense: true,
              ),
              onChanged: (v) => setState(() => _filter = v.trim()),
            ),
          ),
          if (_err.isNotEmpty) NetErr(_err, slim: true, onAgain: _load),
          Expanded(
            child: _loading
                ? const MzListSkel(count: 8, thumb: 48)
                : shown.isEmpty
                ? const Center(
                    child: MzEmpty(
                      title: '关注列表是空的',
                      sub: '先用这个号关注几个 UP 吧',
                      icon: Icons.group_rounded,
                    ),
                  )
                : ListView.builder(
                    itemCount: shown.length,
                    itemBuilder: (_, i) {
                      final u = shown[i];
                      final picked = _picked.contains(u.mid);
                      final noCoin = _noCoin.contains(u.mid);
                      void toggle() => setState(
                        () =>
                            picked ? _picked.remove(u.mid) : _picked.add(u.mid),
                      );
                      return ListTile(
                        onTap: toggle,
                        leading: CircleAvatar(
                          backgroundImage: u.face.isEmpty
                              ? null
                              : NetworkImage(
                                  '${u.face.replaceFirst('http:', 'https:')}@80w_80h.webp',
                                ),
                        ),
                        title: Text(u.name),
                        subtitle: Text(
                          picked && noCoin && !Plat.ios
                              ? '只点赞，不投币'
                              : 'UID ${u.mid}',
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (picked && !Plat.ios)
                              IconButton(
                                tooltip: noCoin
                                    ? '当前：只点赞，点一下恢复投币'
                                    : '当前：会投币，点一下改为只点赞',
                                icon: Icon(
                                  noCoin
                                      ? Icons.money_off
                                      : Icons.monetization_on,
                                  color: noCoin
                                      ? Colors.grey
                                      : Colors.amber[700],
                                ),
                                onPressed: () => setState(
                                  () => noCoin
                                      ? _noCoin.remove(u.mid)
                                      : _noCoin.add(u.mid),
                                ),
                              ),
                            Checkbox(value: picked, onChanged: (_) => toggle()),
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
