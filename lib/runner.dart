import 'dart:math';

import 'api.dart';
import 'plat.dart';
import 'store.dart';

/// 一次巡检：逐个 UP 拉最新投稿 → 点赞 / 投币 → 每日经验任务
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

  /// 返回本次的简短结果。
  /// v1.4：先把要点赞 / 投币的视频列成清单，交给 [confirm] 给用户看，同意了才动手。
  /// 没传 [confirm]（或用户不同意）就一个都不点。
  static Future<String> runOnce({
    void Function(String)? onProgress,
    Future<bool> Function(List<String> plan)? confirm,
  }) async {
    if (Plat.noBulk) {
      return Plat.desktop ? '电脑版不带自动点赞投币，巡检请用手机版' : 'iPhone 版不带自动点赞投币和巡检';
    }
    if (Store.I.readOnly) return '只读模式开着，巡检不点赞也不投币（设置里可以关）';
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
        await log('未登录或登录已失效，请重新登录');
        return '未登录';
      }
      final ups = st.selectedUps;
      if (ups.isEmpty) {
        await log('还没有选择要关照的 UP');
        return '没选 UP';
      }
      await st.addRun();

      final noCoin = st.noCoinMids;
      await log(
        '开始巡检：${ups.length} 位 UP，每位看最新 ${st.perUp} 个；'
        '硬币 ${nav.money}，今日已投 ${st.coinsUsedToday}/${st.coinPerDay}'
        '${st.coinReserve > 0 ? '，保留 ${st.coinReserve} 个不动' : ''}',
      );
      final done = st.doneAids;
      var money = nav.money;
      var quota = st.coinPerDay - st.coinsUsedToday;
      var coinStopNoted = false;
      VideoItem? anyVideo; // 给每日任务用
      final plan = <_Plan>[];

      // ---- 第一步：只看不动，列清单 ----
      for (final up in ups) {
        if (!st.autoLike && !st.autoCoin) break; // 只跑每日任务
        if (handled >= st.maxPerRun) {
          await log('本次最多处理 ${st.maxPerRun} 个视频，剩下的下次再处理');
          break;
        }
        await _pause(1500, 2000);
        final videos = await api.upVideos(up.mid);
        if (videos.isEmpty) {
          await log('「${up.name}」最近没有视频');
          continue;
        }
        anyVideo ??= videos.first;
        final wantCoin = st.autoCoin && !noCoin.contains(up.mid);

        for (final v in videos.take(st.perUp)) {
          if (done.contains(v.aid)) {
            already++;
            continue;
          }
          if (handled >= st.maxPerRun) break;
          handled++;
          final name = '「${v.upName}」${v.title}（${_ago(v.pubTs)}）';

          await _pause(1500, 2500);
          final (isLiked, coinCount) = await api.relation(v.aid);

          // 这个视频应该投到几个币：设置值，且原创最多 2、转载最多 1
          var target = wantCoin ? (st.coinPerVideo >= 2 ? 2 : 1) : 0;
          if (target > coinCount && target == 2) {
            final (_, _, original) = await api.videoView(v.aid);
            if (!original) target = 1;
          }

          final like = st.autoLike && !isLiked;
          var n = 0;
          var coinLeft = false; // 因额度 / 硬币不够没投齐，下次补
          if (coinCount < target) {
            final spare = money.floor() - st.coinReserve;
            n = min(target - coinCount, min(quota, spare));
            if (n < 0) n = 0;
            coinLeft = coinCount + n < target;
            if (n == 0 && !coinStopNoted) {
              await log(
                quota <= 0
                    ? '今日投币额度（${st.coinPerDay}）用完，没投的下次补上'
                    : '硬币不够了（要保留 ${st.coinReserve} 个），后面只点赞不投币',
              );
              coinStopNoted = true;
            }
            money -= n;
            quota -= n;
          }
          if (!like && n == 0) {
            if (!coinLeft) {
              already++;
              await log('之前已赞/已投 $name');
              await st.addDone(v.aid);
            }
            continue;
          }
          plan.add(_Plan(v, name, like, n, coinLeft));
        }
      }

      // ---- 第二步：给你看清单，同意了才动手 ----
      if (plan.isNotEmpty) {
        final lines = [
          for (final p in plan)
            '${[if (p.like) '点赞', if (p.coin > 0) '投币 ×${p.coin}'].join(' + ')}  ${p.name}',
        ];
        final ok = confirm != null && await confirm(lines);
        if (!ok) {
          final msg = '清单里 ${plan.length} 个视频，你没同意，这次一个都没点';
          await log(msg);
          return msg;
        }
      }

      for (final p in plan) {
        var likeOk = !p.like, coinOk = p.coin == 0;
        if (p.like) {
          await _pause();
          try {
            await api.like(p.v.aid);
            liked++;
            await st.addLike();
            await log('点赞 ${p.name}');
          } on ApiError catch (e) {
            if (e.isRiskControl) rethrow;
            await log('点赞失败 ${p.name}：${e.message}（${e.code}）');
          }
          likeOk = true;
        }
        if (p.coin > 0) {
          await _pause();
          try {
            await api.coin(p.v.aid, multiply: p.coin);
            coined += p.coin;
            await st.addCoinUsed(p.coin);
            await log('投币 ×${p.coin} ${p.name}');
          } on ApiError catch (e) {
            if (e.isRiskControl) rethrow;
            await log('投币失败 ${p.name}：${e.message}（${e.code}）');
          }
          coinOk = true; // B站 明确拒绝（如已投满）也不再重试
        }
        // 点赞、投币都落实了才记为完成；没投齐的下次巡检会补
        if (likeOk && coinOk && !p.coinLeft) await st.addDone(p.v.aid);
      }

      if (st.dailyTask) {
        final picked = anyVideo;
        await _dailyTask(api, nav.mid, () async {
          if (picked != null) return picked;
          await _pause(1500, 2000);
          final vs = await api.upVideos(ups.first.mid);
          return vs.isEmpty ? null : vs.first;
        }, log);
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
      await log('巡检没跑成：${friendly(e)}');
      return '出错了';
    } finally {
      st.lastRunMs = DateTime.now().millisecondsSinceEpoch;
      running = false;
    }
  }

  /// 每日经验任务：观看 +5、分享 +5（登录 +5 打开 App 就有）
  static Future<void> _dailyTask(
    BiliApi api,
    int myMid,
    Future<VideoItem?> Function() pick,
    Future<void> Function(String) log,
  ) async {
    DailyReward r;
    try {
      r = await api.dailyReward();
    } on ApiError catch (e) {
      if (e.isRiskControl) rethrow;
      await log('查每日任务失败：${e.message}（${e.code}）');
      return;
    }
    if (r.watch && r.share) return;
    final v = await pick();
    if (v == null) {
      await log('每日任务：没拿到可用的视频，跳过');
      return;
    }

    if (!r.watch) {
      await _pause(2000, 3000);
      try {
        final (cid, duration, _) = await api.videoView(v.aid);
        final top = duration > 2 ? min(duration - 1, 60) : 1;
        final played = top <= 15 ? top : 15 + _rand.nextInt(top - 14);
        final startTs = DateTime.now().millisecondsSinceEpoch ~/ 1000 - played;
        await api.heartbeat(
          aid: v.aid,
          bvid: v.bvid,
          cid: cid,
          mid: myMid,
          playedTime: played,
          startTs: startTs,
        );
        await log('每日任务：观看「${v.title}」$played 秒');
      } on ApiError catch (e) {
        if (e.isRiskControl) rethrow;
        await log('每日任务观看失败：${e.message}（${e.code}）');
      }
    }

    if (!r.share) {
      await _pause(2000, 3000);
      try {
        await api.share(v.aid);
        await log('每日任务：分享「${v.title}」');
      } on ApiError catch (e) {
        if (e.isRiskControl) rethrow;
        await log(
          e.code == -403
              ? '每日任务分享被 B站拦了（-403，账号级限制），跳过'
              : '每日任务分享失败：${e.message}（${e.code}）',
        );
      }
    }
  }
}

class _Plan {
  final VideoItem v;
  final String name;
  final bool like;
  final int coin;
  final bool coinLeft;
  const _Plan(this.v, this.name, this.like, this.coin, this.coinLeft);
}
