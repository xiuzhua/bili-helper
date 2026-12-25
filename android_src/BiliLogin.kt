package com.xiuzhu.bili_helper

// 登录用的几样安卓活：跳到 B站 App 点确认、挡住截屏、从 B站 自己的登录页里拿登录信息

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.view.WindowManager
import android.webkit.CookieManager

object BiliLogin {
    /** B站 官方的几个 App：国内版、国际版、平板版、概念版 */
    private val APPS = listOf(
        "tv.danmaku.bili",
        "com.bilibili.app.in",
        "tv.danmaku.bilibilihd",
        "com.bilibili.app.blue",
    )

    private val NAMES = listOf("SESSDATA", "bili_jct", "DedeUserID", "DedeUserID__ckMd5", "sid")
    private const val SITE = "https://www.bilibili.com/"

    /** 只认 B站 自己给的扫码确认页 */
    fun allowed(url: String): Boolean {
        val u = Uri.parse(url)
        val h = u.host ?: return false
        return u.scheme == "https" && u.userInfo == null &&
            (h == "account.bilibili.com" || h == "passport.bilibili.com")
    }

    /**
     * 让 B站 App 用它自己的浏览器打开确认页。PiliPlus 等开源客户端也是用 bilibili://browser 这条路。
     * 一定写明交给哪个 App：链接里有登录用的钥匙，不能让别的 App 半路接走。
     * 不另开任务栈：确认完那一页关掉，露出来的就是喵载。
     */
    fun confirm(a: Activity, url: String): Boolean {
        if (!allowed(url)) return false
        val link = Uri.parse("bilibili://browser?url=" + Uri.encode(url))
        for (p in APPS) {
            val i = Intent(Intent.ACTION_VIEW, link)
                .addCategory(Intent.CATEGORY_BROWSABLE)
                .setPackage(p)
            try {
                a.startActivity(i)
                return true
            } catch (_: ActivityNotFoundException) {
                // 没装这一个，看下一个
            } catch (_: SecurityException) {
                // 被系统或安全软件拦了
            }
        }
        return false
    }

    fun secure(a: Activity, on: Boolean) {
        val f = WindowManager.LayoutParams.FLAG_SECURE
        if (on) a.window.addFlags(f) else a.window.clearFlags(f)
    }

    /** 只挑登录那几样，别的 Cookie 不往外给 */
    fun webLogin(): String {
        val all = CookieManager.getInstance().getCookie(SITE) ?: return ""
        return all.split(';').map { it.trim() }
            .filter { it.substringBefore('=') in NAMES }
            .joinToString("; ")
    }

    fun webLogout() {
        val m = CookieManager.getInstance()
        for (n in NAMES) {
            m.setCookie(SITE, "$n=; Domain=.bilibili.com; Path=/; Max-Age=0")
            m.setCookie(SITE, "$n=; Path=/; Max-Age=0")
        }
        m.flush()
    }
}
