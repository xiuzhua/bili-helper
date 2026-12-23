// v1.7.2：新手教程、使用说明、更新公告的界面。文字在 guide.dart 和 whats_new.dart。
import 'package:flutter/material.dart';

import '../plat.dart';
import '../catfood.dart';
import '../guide.dart';
import '../md_view.dart';
import '../ui.dart';
import '../version.dart';
import '../whats_new.dart';
import '../adapt.dart';
import '../desk_keys.dart';

/// 新手教程：一页一件事，随时能跳过
class GuidePage extends StatefulWidget {
  const GuidePage({super.key});
  @override
  State<GuidePage> createState() => _GuidePageState();
}

class _GuidePageState extends State<GuidePage> {
  final _pages = PageController();
  final _steps = guideSteps();
  int _at = 0;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _go(int i) {
    if (i >= _steps.length) {
      Navigator.pop(context);
      return;
    }
    _pages.animateToPage(
      i,
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOut,
    );
  }

  Widget _step(BuildContext context, GuideStep s) {
    final cs = Theme.of(context).colorScheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (CatFood.on)
                CatSticker(s.sticker, size: 132)
              else
                Container(
                  width: 108,
                  height: 96,
                  margin: const EdgeInsets.only(top: 16),
                  decoration: ShapeDecoration(
                    shape: const EarsBorder(radius: 34, ear: 17),
                    gradient: context.mz.candyDeep,
                  ),
                  child: Icon(s.icon, size: 46, color: Colors.white),
                ),
              const SizedBox(height: 20),
              Text(
                s.title,
                textAlign: TextAlign.center,
                style: serifStyle(23, color: cs.onSurface),
              ),
              const SizedBox(height: 18),
              for (final p in s.points)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 7),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 3),
                        child: Icon(
                          Icons.check_circle_outline_rounded,
                          size: 18,
                          color: cs.primary,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          Plat.words(p),
                          style: TextStyle(
                            fontSize: 15,
                            height: 1.55,
                            color: cs.onSurface,
                          ),
                        ),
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

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final last = _at == _steps.length - 1;
    return Scaffold(
      appBar: AppBar(
        title: const Text('新手教程'),
        automaticallyImplyLeading: false,
        actions: [
          if (!last)
            TextButton(
              key: const ValueKey('guideSkip'),
              onPressed: () => Navigator.pop(context),
              child: const Text('跳过'),
            ),
          const SizedBox(width: 8),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: HDrag(
                child: PageView(
                  controller: _pages,
                  onPageChanged: (i) => setState(() => _at = i),
                  children: [for (final s in _steps) _step(context, s)],
                ),
              ),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (var i = 0; i < _steps.length; i++)
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    margin: const EdgeInsets.symmetric(horizontal: 3),
                    width: i == _at ? 20 : 7,
                    height: 7,
                    decoration: BoxDecoration(
                      color: i == _at ? cs.primary : cs.outlineVariant,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 16),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: Row(
                  children: [
                    if (_at > 0) ...[
                      TextButton(
                        onPressed: () => _go(_at - 1),
                        child: const Text('上一步'),
                      ),
                      const SizedBox(width: 12),
                    ],
                    Expanded(
                      child: FilledButton(
                        key: const ValueKey('guideNext'),
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(0, 50),
                          shape: const StadiumBorder(),
                        ),
                        onPressed: () => _go(_at + 1),
                        child: Text(last ? '开始使用' : '下一步'),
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
}

/// 使用说明：一节一张卡片，点开看
class ManualPage extends StatelessWidget {
  const ManualPage({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('使用说明')),
    body: ListView(
      padding: padWide(context, const EdgeInsets.fromLTRB(12, 8, 12, 32)),
      children: [
        Card(
          clipBehavior: Clip.antiAlias,
          child: ListTile(
            leading: const Icon(Icons.flag_outlined),
            title: const Text('第一次用？先看新手教程'),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const GuidePage()),
            ),
          ),
        ),
        for (final (icon, title, text) in manualSections())
          Card(
            clipBehavior: Clip.antiAlias,
            child: ExpansionTile(
              key: PageStorageKey('manual_$title'),
              leading: Icon(icon),
              title: Text(title),
              shape: const Border(),
              collapsedShape: const Border(),
              childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              children: [MdView(Plat.words(text), fontSize: 14.5)],
            ),
          ),
      ],
    ),
  );
}

/// 设置里再看一遍的更新内容
class WhatsNewPage extends StatelessWidget {
  const WhatsNewPage({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('更新内容')),
    body: ListView(
      padding: padWide(context, const EdgeInsets.fromLTRB(20, 8, 20, 32)),
      children: [
        Text(
          '喵载 $newsVersion',
          style: serifStyle(24, color: Theme.of(context).colorScheme.onSurface),
        ),
        const SizedBox(height: 8),
        MdView(newsNotes()),
      ],
    ),
  );
}

/// 更新完第一次打开弹的公告。返回 true = 想看教程
Future<bool> showWhatsNew(BuildContext context) async =>
    await showDialog<bool>(
      context: context,
      barrierDismissible: false, // 别一不小心点到旁边就没了
      builder: (ctx) => AlertDialog(
        icon: CatFood.on
            ? const CatSticker('party', size: 88)
            : const Icon(Icons.celebration_outlined),
        title: const Text('喵载更新到 $appVersion 啦'),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: MdView(newsNotes(), fontSize: 14),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('看新手教程'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('知道了'),
          ),
        ],
      ),
    ) ??
    false;
