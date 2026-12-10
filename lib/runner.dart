import 'dart:math';

import 'api.dart';
import 'store.dart';

/// 一次巡检：拉关注动态里的新视频 → 过滤出选中的 UP → 点赞 / 投币
class Runner {
  static bool running = false;
  static final _rand = Random();

  static Future<void> _pause() =>
      Future.delayed(Duration(milliseconds: 4000 + _rand.nextInt(6000)));

  /// 返回本次的简短结果
  static Future<String> runOnce({void Function(String)? onProgress}) async {
    if (running) return '正在巡检中，别急嘛';
    running = true;
    final st = Store.I;
    final api = BiliApi.I;
    var liked = 0, coined = 0, skipped = 0;

    Future<void> log(String s) async {
      await st.addLog(s);
      onProgress?.call(s);
    }

    try {
      final nav = await api.nav();
      if (!nav.isLogin) {
        await log('未登录或登录已失效，请重新扫码');
        return '未登录';
      }
      final ups = st.selectedUps;
      if (ups.isEmpty) {
        await log('还没有选择要关照的 UP');
        return '没选 UP';
      }
      if (!st.autoLike && !st.autoCoin) {
        await log('点赞和投币都关着，什么也不做');
        return '功能都关着';
      }
      final upSet = ups.map((u) => u.mid).toSet();
      final since =
          DateTime.now().millisecondsSinceEpoch ~/ 1000 - st.withinHours * 3600;

      await log('开始巡检：关照 ${ups.length} 位 UP，硬币余额 ${nav.money}');
      final feed = await api.videoFeed(sinceTs: since);
      final done = st.doneAids;
      final todo = feed
          .where((v) => upSet.contains(v.upMid) && !done.contains(v.aid))
          .toList()
        ..sort((a, b) => a.pubTs.compareTo(b.pubTs));

      if (todo.isEmpty) {
        await log('没有新视频');
        return '没有新视频';
      }

      var money = nav.money;
      for (final v in todo.take(st.maxPerRun)) {
        await _pause();
        final (isLiked, coinCount) = await api.relation(v.aid);
        final name = '「${v.upName}」${v.title}';

        if (st.autoLike && !isLiked) {
          await _pause();
          await api.like(v.aid);
          liked++;
          await log('点赞 $name');
        }

        final canCoin = st.autoCoin &&
            coinCount == 0 &&
            st.coinsUsedToday < st.coinPerDay &&
            money >= 1;
        if (canCoin) {
          await _pause();
          try {
            await api.coin(v.aid);
            coined++;
            money -= 1;
            await st.addCoinUsed();
            await log('投币 $name');
          } on ApiError catch (e) {
            if (e.isRiskControl) rethrow;
            await log('投币失败 $name：${e.message}');
          }
        }

        if (isLiked && !canCoin) skipped++;
        await st.addDone(v.aid);
      }

      final left = todo.length - min(todo.length, st.maxPerRun);
      final summary =
          '完成：点赞 $liked，投币 $coined，已处理过 $skipped${left > 0 ? '，还剩 $left 个下次再处理' : ''}';
      await log(summary);
      return summary;
    } on ApiError catch (e) {
      final msg = e.isRiskControl
          ? '被 B站风控拦了（${e.code}），本次停止，过一阵再试'
          : '出错：${e.message}（${e.code}）';
      await log(msg);
      return msg;
    } catch (e) {
      await log('网络或未知错误：$e');
      return '出错了';
    } finally {
      st.lastRunMs = DateTime.now().millisecondsSinceEpoch;
      running = false;
    }
  }
}
