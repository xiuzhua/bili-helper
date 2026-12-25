package com.xiuzhu.bili_helper

// 现在最前面是哪个 App、哪一页。自动看屏默认只在 B站 里看，靠的就是它。
// 用系统的「使用情况访问」（UsageStatsManager），要用户自己去设置里打开；只查最近几秒，不存。

import android.app.AppOpsManager
import android.app.usage.UsageEvents
import android.app.usage.UsageStatsManager
import android.content.Context
import android.os.Build
import android.os.Process

class FrontApp(private val ctx: Context) {
    companion object {
        val BILI = setOf("tv.danmaku.bili", "com.bilibili.app.in", "tv.danmaku.bilibilihd", "com.bilibili.app.blue")

        /**
         * B站 自己的私信、付款、登录这些页也不看。只能按页面的名字猜，猜不中就漏，
         * 所以设置页上也写了：这种时候自己先停一下
         */
        private val SECRET = Regex(
            "(?i)(\\.im\\.|conversation|chatroom|privatemsg|bilipay|cashier|\\.pay\\.|payment|wallet|recharge|login|passport|password|account\\.verify|realname)",
        )

        fun secret(cls: String) = SECRET.containsMatchIn(cls)

        fun ok(c: Context): Boolean = try {
            val m = c.getSystemService(Context.APP_OPS_SERVICE) as AppOpsManager
            @Suppress("DEPRECATION")
            val r = if (Build.VERSION.SDK_INT >= 29) {
                m.unsafeCheckOpNoThrow(AppOpsManager.OPSTR_GET_USAGE_STATS, Process.myUid(), c.packageName)
            } else {
                m.checkOpNoThrow(AppOpsManager.OPSTR_GET_USAGE_STATS, Process.myUid(), c.packageName)
            }
            r == AppOpsManager.MODE_ALLOWED
        } catch (_: Exception) {
            false
        }
    }

    private var pkg = ""
    private var cls = ""
    private var till = 0L

    /** 在 B站 里，而且不是私信、付款、登录页。说不准就当不在 */
    fun bili(): Boolean {
        look()
        return pkg in BILI && !secret(cls)
    }

    private fun look() {
        val now = System.currentTimeMillis()
        // 头一次往回找六个小时，之后只看上次以后的；留两秒重叠，系统记得会慢半拍
        val from = if (till == 0L) now - 6 * 3600_000L else till - 2000
        val m = ctx.getSystemService(Context.USAGE_STATS_SERVICE) as UsageStatsManager
        val q = try { m.queryEvents(from, now + 1000) } catch (_: Exception) { null }
        if (q == null) {
            pkg = ""
            return
        }
        val e = UsageEvents.Event()
        while (q.hasNextEvent()) {
            q.getNextEvent(e)
            // 1 = 这一页到前面来了（安卓 10 起改名 ACTIVITY_RESUMED，数还是 1）
            if (e.eventType == 1) {
                pkg = e.packageName ?: ""
                cls = e.className ?: ""
            }
        }
        till = now
    }
}
