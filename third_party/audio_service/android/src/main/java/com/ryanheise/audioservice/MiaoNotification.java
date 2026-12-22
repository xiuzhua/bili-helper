package com.ryanheise.audioservice;

import android.content.Context;
import android.content.SharedPreferences;
import android.graphics.Bitmap;
import android.os.Build;
import android.support.v4.media.session.PlaybackStateCompat;
import android.view.View;
import android.widget.RemoteViews;

import androidx.core.app.NotificationCompat;

/**
 * 喵载 v1.7.1：自己画的播放通知（带进度条）。
 *
 * 安卓 9 及以下（比如小米 6）系统的媒体通知没有进度条，MIUI 锁屏上也常常只剩标题。
 * 这里改用 RemoteViews 自己画：封面、歌名、UP、进度条和时间、上一首 / 快退 / 暂停 / 快进 / 下一首 / 关闭，
 * 播放时每秒刷新一次进度（屏幕关着不刷，省电）。
 * 思路参考 StarrySky（https://github.com/EspoirX/StarrySky ，MIT License）的 CustomNotification，代码是自己写的。
 *
 * 用哪种样式由 App 设置决定（Flutter 的 SharedPreferences，键 notifStyle）：
 * auto（默认）= 安卓 9 及以下用这个，安卓 10 起用系统的；custom = 一直用这个；system = 一直用系统的。
 */
final class MiaoNotification {
    private MiaoNotification() {}

    private static final String PREFS = "FlutterSharedPreferences";
    private static final String KEY_STYLE = "flutter.notifStyle";
    /** 给通知里的小封面用的边长（整张大图塞进两个 RemoteViews 会超过系统传通知的大小上限） */
    private static final int THUMB = 160;
    /** 图标统一染成中灰色：MIUI 的通知底色有白有黑，灰色两边都看得见 */
    private static final int ICON_COLOR = 0xFF808080;

    private static Bitmap thumbSrc;
    private static Bitmap thumb;

    static boolean useCustom(Context c) {
        String s = "auto";
        try {
            SharedPreferences p = c.getSharedPreferences(PREFS, Context.MODE_PRIVATE);
            s = p.getString(KEY_STYLE, "auto");
        } catch (Exception e) {
            // 读不到设置就按默认来
        }
        if ("custom".equals(s)) return true;
        if ("system".equals(s)) return false;
        return Build.VERSION.SDK_INT < 29;
    }

    static String clock(long ms) {
        long s = Math.max(0, ms / 1000);
        long h = s / 3600, m = s % 3600 / 60, sec = s % 60;
        if (h > 0) return String.format(java.util.Locale.ROOT, "%d:%02d:%02d", h, m, sec);
        return String.format(java.util.Locale.ROOT, "%02d:%02d", m, sec);
    }

    private static synchronized Bitmap thumbOf(Bitmap art) {
        if (art == null) return null;
        if (art == thumbSrc && thumb != null) return thumb;
        Bitmap t = art;
        try {
            int w = art.getWidth(), h = art.getHeight();
            if (w > THUMB || h > THUMB) {
                // 先裁成正方形再缩小，封面不变形
                int side = Math.min(w, h);
                Bitmap sq = Bitmap.createBitmap(art, (w - side) / 2, (h - side) / 2, side, side);
                t = Bitmap.createScaledBitmap(sq, THUMB, THUMB, true);
            }
        } catch (Exception e) {
            t = null;
        }
        thumbSrc = art;
        thumb = t;
        return t;
    }

    /** 把自己画的两个视图装到 builder 上 */
    static void apply(AudioService s, NotificationCompat.Builder b, CharSequence title, CharSequence sub,
                      Bitmap art, boolean playing, long pos, long dur) {
        Bitmap small = thumbOf(art);
        b.setCustomContentView(views(s, R.layout.miao_notif_small, false, title, sub, small, playing, pos, dur));
        b.setCustomBigContentView(views(s, R.layout.miao_notif_big, true, title, sub, small, playing, pos, dur));
    }

    private static RemoteViews views(AudioService s, int layout, boolean big, CharSequence title,
                                     CharSequence sub, Bitmap art, boolean playing, long pos, long dur) {
        RemoteViews v = new RemoteViews(s.getPackageName(), layout);
        v.setTextViewText(R.id.miao_title, title == null ? "" : title);
        boolean hasSub = sub != null && sub.length() > 0;
        v.setTextViewText(R.id.miao_sub, hasSub ? sub : "");
        v.setViewVisibility(R.id.miao_sub, hasSub ? View.VISIBLE : View.GONE);
        if (art != null) {
            v.setImageViewBitmap(R.id.miao_art, art);
            v.setViewVisibility(R.id.miao_art, View.VISIBLE);
        } else {
            v.setViewVisibility(R.id.miao_art, View.GONE);
        }
        int max = 1000;
        long p = Math.max(0, dur > 0 ? Math.min(pos, dur) : 0);
        int prog = dur > 0 ? (int) (p * max / dur) : 0;
        v.setProgressBar(R.id.miao_progress, max, prog, false);
        v.setViewVisibility(R.id.miao_progress, dur > 0 ? View.VISIBLE : View.INVISIBLE);
        if (big) {
            v.setTextViewText(R.id.miao_pos, dur > 0 ? clock(p) : "");
            v.setTextViewText(R.id.miao_dur, dur > 0 ? clock(dur) : "");
        }
        v.setImageViewResource(R.id.miao_play,
                playing ? R.drawable.audio_service_pause : R.drawable.audio_service_play_arrow);
        button(s, v, R.id.miao_play, playing ? PlaybackStateCompat.ACTION_PAUSE : PlaybackStateCompat.ACTION_PLAY);
        button(s, v, R.id.miao_prev, PlaybackStateCompat.ACTION_SKIP_TO_PREVIOUS);
        button(s, v, R.id.miao_next, PlaybackStateCompat.ACTION_SKIP_TO_NEXT);
        if (big) {
            button(s, v, R.id.miao_rewind, PlaybackStateCompat.ACTION_REWIND);
            button(s, v, R.id.miao_ff, PlaybackStateCompat.ACTION_FAST_FORWARD);
            button(s, v, R.id.miao_close, PlaybackStateCompat.ACTION_STOP);
        }
        return v;
    }

    private static void button(AudioService s, RemoteViews v, int id, long action) {
        v.setInt(id, "setColorFilter", ICON_COLOR);
        android.app.PendingIntent pi = s.buildMediaButtonPendingIntent(action);
        if (pi != null) v.setOnClickPendingIntent(id, pi);
    }
}
