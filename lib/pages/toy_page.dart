// 整个项目都还用 material.dart（Flutter 3.47 起标了弃用），等统一迁到 material_ui 再一起换
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../online.dart';
import 'net_err.dart';
import '../api.dart';
import '../native.dart';
import '../plat.dart';
import '../toy.dart';
import '../ui.dart';
import '../widgets.dart';
import 'toy_play_page.dart';
import '../adapt.dart';
import '../desk_keys.dart';

/// v1.5.0：B站 Toy 广场（互动小游戏 / 测试 / 工具），点一个就在 App 里玩。
/// 数据是广场网页自己用的公开只读接口，不用登录。
class ToyHubPage extends StatefulWidget {
  const ToyHubPage({super.key});
  @override
  State<ToyHubPage> createState() => _ToyHubPageState();
}

/// 上面一排标签：本周必玩 / 今日推荐 / 各分类 / 搜索
const _tabs = <(String, String, IconData)>[
  ('weekly', '本周必玩', Icons.star_rounded),
  ('recommend', '今日推荐', Icons.auto_awesome),
  ('GAME', '游戏', Icons.sports_esports_outlined),
  ('INTERACTIVE_PLAY', '互动玩法', Icons.touch_app_outlined),
  ('TEST', '测试', Icons.quiz_outlined),
  ('TOOL', '工具', Icons.build_outlined),
  ('GUIDE', '攻略', Icons.menu_book_outlined),
  ('COLLECTION', '合集', Icons.collections_bookmark_outlined),
  ('OTHER', '其他', Icons.more_horiz),
  ('search', '搜索', Icons.search),
];

class _ToyHubPageState extends State<ToyHubPage> with BackOnline {
  @override
  bool get stuck => _err.isNotEmpty;
  @override
  void again() => _more();

  String _tab = 'weekly';
  final Map<String, List<ToyWork>> _lists = {};
  final Map<String, int> _page = {};
  final Map<String, bool> _end = {};
  final Map<String, String> _label = {};
  final _scroll = ScrollController();
  final _kw = TextEditingController();
  String _keyword = '';
  bool _loading = false;
  String _err = '';

  List<ToyWork> get _items => _lists[_tab] ?? const [];

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (_scroll.position.pixels > _scroll.position.maxScrollExtent - 400)
        _more();
    });
    _more();
  }

  @override
  void dispose() {
    _scroll.dispose();
    _kw.dispose();
    super.dispose();
  }

  /// 本周必玩、今日推荐只有一页
  bool _paged(String t) => t != 'weekly' && t != 'recommend';

  Future<void> _more({bool reset = false}) async {
    final t = _tab;
    if (reset) {
      _lists[t] = [];
      _page[t] = 0;
      _end[t] = false;
    }
    if (_loading || (_end[t] ?? false) || (t == 'search' && _keyword.isEmpty)) {
      if (reset) setState(() {});
      return;
    }
    setState(() {
      _loading = true;
      _err = '';
    });
    final kw = _keyword;
    try {
      final pn = (_page[t] ?? 0) + 1;
      final api = ToyApi.I;
      final got = switch (t) {
        'weekly' => await api.weekly(),
        'recommend' => await api.recommend(),
        'search' => await api.search(kw, pn),
        _ => await api.category(t, pn),
      };
      // v1.5.1：等结果时换了搜索词 / 点了刷新：这批是旧的，扔掉
      if (t == 'search' && kw != _keyword) throw const _Stale();
      if (pn != (_page[t] ?? 0) + 1) throw const _Stale();
      _page[t] = pn;
      final list = _lists.putIfAbsent(t, () => []);
      final seen = list.map((w) => w.slug).toSet();
      list.addAll(got.items.where((w) => seen.add(w.slug)));
      if (got.label.isNotEmpty) _label[t] = got.label;
      if (got.total >= 0) _label[t] = '共 ${got.total} 个';
      final done =
          !_paged(t) ||
          got.items.length < ToyApi.pageSize ||
          (got.total >= 0 && list.length >= got.total) ||
          pn >= 25;
      if (done) _end[t] = true;
    } on _Stale {
      // 旧结果，不显示
    } on ApiError catch (e) {
      _err = e.isRiskControl ? '被 B站风控了（${e.code}），过一会儿再试' : '加载失败：$e';
    } catch (e) {
      _err = friendly(e);
    }
    if (!mounted) return;
    setState(() => _loading = false);
    // v1.5.1：加载途中换了标签 / 搜了新词 / 点了刷新，那次请求被挡掉了，这里补上
    if (_items.isEmpty && !(_end[_tab] ?? false) && _err.isEmpty) _more();
  }

  void _switch(String t) {
    if (t == _tab) return;
    setState(() {
      _tab = t;
      _err = '';
    });
    if (_items.isEmpty) _more();
  }

  void _submit(String v) {
    _keyword = v.trim();
    if (_keyword.isEmpty) return;
    setState(() => _tab = 'search');
    _more(reset: true);
  }

  Future<void> _open(ToyWork w) async {
    // v1.4 电脑版：没有内置网页，交给默认浏览器
    if (Plat.desktop) {
      final err = await Native.openLink(w.url);
      if (mounted) toast(context, err ?? '已在浏览器里打开');
      return;
    }
    if (!mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => ToyPlayPage(work: w)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bottom = MediaQuery.paddingOf(context).bottom;
    Widget chip((String, String, IconData) t) {
      final on = _tab == t.$1;
      final text = t.$1 == 'search' && _keyword.isNotEmpty
          ? '搜「$_keyword」'
          : t.$2;
      return Padding(
        padding: const EdgeInsets.only(right: 8),
        child: Material(
          color: on ? cs.onSurface : glassFill(context, 0.9),
          shape: StadiumBorder(
            side: BorderSide(color: on ? cs.onSurface : glassEdge(context)),
          ),
          child: InkWell(
            customBorder: const StadiumBorder(),
            onTap: () => _switch(t.$1),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    t.$3,
                    size: 16,
                    color: on ? cs.surface : cs.onSurfaceVariant,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    text,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: on ? FontWeight.w700 : FontWeight.w500,
                      color: on ? cs.surface : cs.onSurface,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    final hint = switch (_tab) {
      'weekly' => '本周必玩 ${_label['weekly'] ?? ''} · 运营每周一选',
      'recommend' => '今日推荐 ${_label['recommend'] ?? ''} · 按游玩量自动选',
      _ => '${_label[_tab] ?? '已加载 ${_items.length} 个'} · 按游玩量排',
    };

    return Scaffold(
      appBar: HueBar(
        (z) => z.home,
        title: const Text('B站 Toy 小游戏'),
        actions: [
          IconButton(
            tooltip: '刷新',
            icon: const Icon(Icons.refresh),
            onPressed: _loading ? null : () => _more(reset: true),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 4, 14, 10),
            child: TextField(
              controller: _kw,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: '搜 Toy，比如：人格测试 / 2048 / 抽卡',
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: IconButton(
                  icon: const Icon(Icons.arrow_forward_rounded),
                  onPressed: () => _submit(_kw.text),
                ),
              ),
              onSubmitted: _submit,
            ),
          ),
          SizedBox(
            height: tallFor(context, 40),
            child: HDrag(
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                children: [for (final t in _tabs) chip(t)],
              ),
            ),
          ),
          const SizedBox(height: 6),
          HintBar(_tab == 'search' && _keyword.isEmpty ? '输入关键词搜作品' : hint),
          if (_err.isNotEmpty && _items.isNotEmpty)
            NetErr(_err, slim: true, onAgain: _more),
          Expanded(
            child: _items.isEmpty
                ? CenterScroll(
                    child: _loading
                        ? const MzLoading()
                        : _err.isNotEmpty
                        ? NetErr(_err, onAgain: _more)
                        : MzEmpty(
                            title: _tab == 'search' ? '输入关键词搜一搜' : '没有内容',
                            sub: _tab == 'search' ? null : '点右上角刷新',
                            icon: _tab == 'search'
                                ? Icons.search_rounded
                                : Icons.toys_rounded,
                          ),
                  )
                : RefreshIndicator(
                    onRefresh: () => _more(reset: true),
                    child: CustomScrollView(
                      controller: _scroll,
                      physics: const AlwaysScrollableScrollPhysics(),
                      slivers: [
                        SliverPadding(
                          padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
                          sliver: SliverGrid.builder(
                            gridDelegate: videoGridDelegate(context),
                            itemCount: _items.length,
                            itemBuilder: (_, i) => ToyCard(
                              _items[i],
                              onTap: () => _open(_items[i]),
                            ),
                          ),
                        ),
                        SliverToBoxAdapter(
                          child: listFooter(
                            context,
                            loading: _loading,
                            end: _end[_tab] ?? false,
                          ),
                        ),
                        SliverToBoxAdapter(
                          child: SizedBox(height: bottom + 16),
                        ),
                      ],
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

/// 一个 Toy 作品的卡片：海报 + 标题 + 作者 · 分类 · 游玩次数
class ToyCard extends StatelessWidget {
  final ToyWork w;
  final VoidCallback onTap;
  const ToyCard(this.w, {super.key, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bg = cs.surfaceContainerHighest;
    final meta = [
      if (w.author.isNotEmpty) w.author,
      w.categoryName,
      '${toyPlays(w.plays)}次玩',
    ].join(' · ');
    return DecoratedBox(
      decoration: BoxDecoration(
        color: ticketFill(context),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: glassEdge(context)),
        boxShadow: softShadow(context),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(15),
                ),
                child: AspectRatio(
                  aspectRatio: 16 / 10,
                  child: w.poster.isEmpty
                      ? Container(
                          color: bg,
                          child: const Icon(Icons.videogame_asset_outlined),
                        )
                      : Image.network(
                          w.poster,
                          fit: BoxFit.cover,
                          cacheWidth: 360, // 老机器省内存
                          errorBuilder: (_, _, _) => Container(
                            color: bg,
                            child: const Icon(Icons.videogame_asset_outlined),
                          ),
                        ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(9, 7, 9, 0),
                child: Text(
                  w.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13.5,
                    height: 1.32,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              const Spacer(),
              Padding(
                padding: const EdgeInsets.fromLTRB(9, 0, 9, 8),
                child: Text(
                  meta,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 等结果期间条件变了，这次结果作废
class _Stale implements Exception {
  const _Stale();
}
