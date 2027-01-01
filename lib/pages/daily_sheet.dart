// 隔天推荐弹出来的那张：三个视频，点哪个就让 AI 去分析哪个（逻辑在 ai_daily.dart）。
import 'package:flutter/material.dart';

import '../adapt.dart';
import '../plat.dart';
import '../ai.dart';
import '../ai_daily.dart';
import '../catfood.dart';
import '../ui.dart';
import '../widgets.dart';

/// 弹出来。点了哪个返回哪个；没点返回 null
Future<DailyPick?> showDaily(BuildContext context, {AiDaily? daily}) =>
    showModalBottomSheet<DailyPick>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: Plat.ios, // 别伸到刘海底下，不然抓不到上面那道横条、关不掉
      constraints: const BoxConstraints(maxWidth: 560),
      builder: (_) => DailySheet(daily ?? AiDaily.I),
    );

class DailySheet extends StatelessWidget {
  final AiDaily d;
  const DailySheet(this.d, {super.key});

  @override
  Widget build(BuildContext context) => SafeArea(
    child: SheetScroll(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(Sp.page, 0, Sp.page, Sp.s),
        child: ListenableBuilder(
          listenable: d,
          builder: (context, _) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                CatFood.say(d.gap > 1 ? '${d.gap} 天没见啦' : '又是新的一天'),
                style: Ty.card(context),
              ),
              const SizedBox(height: 4),
              Text('从你的推荐里挑了三个，点哪个我就去分析哪个', style: Ty.sub(context)),
              const SizedBox(height: Sp.m),
              for (final (i, p) in d.picks.indexed)
                Padding(
                  key: ValueKey(p.v.bvid),
                  padding: const EdgeInsets.only(bottom: Sp.s),
                  child: AnimatedOpacity(
                    opacity: d.loading ? 0.45 : 1,
                    duration: calmDur(context),
                    child: StaggerIn(
                      index: i,
                      child: _card(context, p, d.loading),
                    ),
                  ),
                ),
              Row(
                children: [
                  TextButton.icon(
                    onPressed: d.loading
                        ? null
                        : () async {
                            if (!await d.prepare() && context.mounted) {
                              toast(context, '没拿到新的推荐，过会儿再换');
                            }
                          },
                    icon: d.loading
                        ? const SizedBox(
                            width: 15,
                            height: 15,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.refresh_rounded, size: 17),
                    label: const Text('换三个'),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('先不看'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );

  Duration calmDur(BuildContext c) => calm(c) ? Duration.zero : Mo.fast;

  Widget _card(BuildContext context, DailyPick p, bool busy) {
    final z = context.mz, v = p.v;
    return MzCard(
      padding: const EdgeInsets.all(10),
      onTap: busy ? null : () => Navigator.pop(context, p),
      child: Row(
        children: [
          SizedBox(width: 116, child: Cover(v, w: null)),
          const SizedBox(width: Sp.m),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  v.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Ty.row(context),
                ),
                const SizedBox(height: 4),
                Text(
                  p.why,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Ty.sub(context, color: z.ai.ink),
                ),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        v.upName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Ty.sub(context).copyWith(fontSize: 11.5),
                      ),
                    ),
                    // 不想听分析，想直接看
                    if (AiAgent.I.onPlay != null)
                      Semantics(
                        button: true,
                        label: '直接放「${v.title}」',
                        child: InkResponse(
                          radius: 20,
                          onTap: () {
                            Navigator.pop(context);
                            AiAgent.I.onPlay!(v, 0);
                          },
                          child: SizedBox(
                            width: 36,
                            height: tallFor(context, 26),
                            child: Icon(
                              Icons.play_circle_outline_rounded,
                              size: 21,
                              color: z.ai.base,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
