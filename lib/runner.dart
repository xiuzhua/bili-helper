import 'dart:math';

import 'api.dart';
import 'store.dart';

/// 一次巡检：逐个 UP 拉最新投稿 → 点赞 / 投币
class Runner {
  static bool running = false;
  static final _rand = Random();

  static Future<void> _pause([int minMs = 4000, int spanMs = 6000]) =>
      Future.delayed(Duration(milliseconds: minMs + _rand.nextInt(spanMs)));

  static String _ago(int ts) {
    final s = DateTime.now().millisecondsSinceEpoch ~/ 1000 - ts;
    if (s < 3600) return '${max(1, s ~/ 60)} 分钟前';
    if (s < 86400) return '${s ~/ 3600} 小时前';
    return '${s ~/ 86400} 天前';
  }

  /// 返回本次的简短结果
  static Future<String> runOnce({void Function(String)? onProgress}) async {
    if (running) return '正在巡检中，别急嘛';
    running = true;
    final st = Store.I;
    final api = BiliApi.I;
    var liked = 0, coined = 0, already = 0, handled = 0;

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

      await log('开始巡检：${ups.length} 位 UP，每位看最新 ${st.perUp} 个；'
          '硬币 ${nav.money}，今日已投 ${st.coinsUsedToday}/${st.coinPerDay}');
      final done = st.doneAids;
      var money = nav.money;
      var coinStopNoted = false;

      for (final up in ups) {
        if (handled >= st.maxPerRun) {
          await log('本次已处理 ${st.maxPerRun} 个视频，剩下的下次再处理');
          break;
        }
        await _pause(1500, 2000);
        final videos = await api.upVideos(up.mid);
        if (videos.isEmpty) {
          await log('「${up.name}」最近没有视频');
          continue;
        }

        for (final v in videos.take(st.perUp)) {
          if (done.contains(v.aid)) {
            already++;
            continue;
          }
          if (handled >= st.maxPerRun) break;
          handled++;
          final name = '「${v.upName}」${v.title}（${_ago(v.pubTs)}）';

          await _pause();
          final (isLiked, coinCount) = await api.relation(v.aid);
          var likeOk = !st.autoLike || isLiked;
          var coinOk = !st.autoCoin || coinCount > 0;
          if (likeOk && coinOk) {
            already++;
            await log('之前已赞/已投 $name');
          }

          if (!likeOk) {
            await _pause();
            await api.like(v.aid);
            liked++;
            likeOk = true;
            await log('点赞 $name');
          }

          if (!coinOk) {
            if (st.coinsUsedToday >= st.coinPerDay || money < 1) {
              if (!coinStopNoted) {
                await log(money < 1
                    ? '硬币不够了，后面只点赞不投币'
                    : '今日投币额度（${st.coinPerDay}）用完，没投的下次补上');
                coinStopNoted = true;
              }
            } else {
              await _pause();
              try {
                await api.coin(v.aid);
                coined++;
                money -= 1;
                await st.addCoinUsed();
                await log('投币 $name');
              } on ApiError catch (e) {
                if (e.isRiskControl) rethrow;
                await log('投币失败 $name：${e.message}（${e.code}）');
              }
              coinOk = true; // 投成功或 B站 明确拒绝（如已投满），都不再重试
            }
          }

          // 点赞、投币都落实了才记为完成；因为额度满没投的，下次巡检会补
          if (likeOk && coinOk) await st.addDone(v.aid);
        }
      }

      final summary = '完成：点赞 $liked，投币 $coined，之前已处理 $already';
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
