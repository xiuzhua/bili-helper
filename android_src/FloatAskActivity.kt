package com.xiuzhu.bili_helper

// 陪刷要问用户的两件事：能不能用麦克风、能不能看屏幕。系统规定这两个框只能从界面里弹，
// 所以开一个透明的界面，问完就走。悬浮窗权限是去系统设置里开的，也在这里跳。

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Bundle
import android.provider.Settings

object FloatAsk {
    const val MIC = "mic"
    const val EYE = "eye"

    /** 透明界面真的起来了没：国产系统会悄悄拦掉「后台弹出界面」，不报错 */
    @Volatile var seen = 0L

    fun intent(c: Context, kind: String): Intent =
        Intent(c, FloatAskActivity::class.java).putExtra("kind", kind)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_NO_ANIMATION)

    fun go(c: Context, kind: String, blocked: () -> Unit) {
        val was = seen
        try {
            c.startActivity(intent(c, kind))
        } catch (_: Exception) {
            return blocked()
        }
        FloatHub.post(2000) { if (seen == was) blocked() }
    }

    private fun first(c: Context, l: List<Intent>): Boolean {
        for (i in l) {
            try {
                c.startActivity(i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                return true
            } catch (_: Exception) {
                // 这台没有这一页，换下一个
            }
        }
        return false
    }

    private fun details(c: Context) =
        Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:${c.packageName}"))

    /** 「显示在其他应用上层」那一页 */
    fun overlayPage(c: Context) = first(
        c,
        listOf(
            Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, Uri.parse("package:${c.packageName}")),
            Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION),
            details(c),
        ),
    )

    /** 「使用情况访问」：自动看屏靠它知道现在是不是在 B站 */
    fun usagePage(c: Context) = first(
        c,
        listOf(
            Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS, Uri.parse("package:${c.packageName}")),
            Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS),
            details(c),
        ),
    )

    /** 小米的「后台弹出界面」在它自己的权限页里；别家没有这一项，去应用详情 */
    fun popupPage(c: Context) = first(
        c,
        listOf(
            Intent("miui.intent.action.APP_PERM_EDITOR").putExtra("extra_pkgname", c.packageName),
            details(c),
        ),
    )
}

class FloatAskActivity : Activity() {
    private var kind = ""

    override fun onCreate(b: Bundle?) {
        super.onCreate(b)
        FloatAsk.seen++
        // 转屏重建：框还开着，等它的结果就行
        if (b == null) ask(intent) else kind = b.getString("kind").orEmpty()
    }

    override fun onNewIntent(i: Intent) {
        super.onNewIntent(i)
        FloatAsk.seen++
        ask(i)
    }

    override fun onSaveInstanceState(o: Bundle) {
        super.onSaveInstanceState(o)
        o.putString("kind", kind)
    }

    private fun ask(i: Intent) {
        kind = i.getStringExtra("kind").orEmpty()
        when {
            !FloatHub.on && kind == FloatAsk.EYE -> {
                FloatHub.eyeDone("")
                finish()
            }
            kind == FloatAsk.MIC ->
                requestPermissions(arrayOf(android.Manifest.permission.RECORD_AUDIO), 1)
            kind == FloatAsk.EYE -> try {
                @Suppress("DEPRECATION")
                startActivityForResult(ScreenEye.ask(this), 2)
            } catch (_: Exception) {
                FloatHub.eyeDone("这台机器没有系统自带的截屏许可，看不了屏幕")
                finish()
            }
            else -> finish()
        }
    }

    override fun onRequestPermissionsResult(code: Int, p: Array<out String>, r: IntArray) {
        val ok = r.isNotEmpty() && r[0] == PackageManager.PERMISSION_GRANTED
        // 趁界面还在前台，把服务加上麦克风类型：安卓 11+ 过了这会儿就不让加了
        if (ok) FloatHub.svc?.types()
        FloatHub.micDone(ok)
        bye()
    }

    @Deprecated("系统自带的老办法，够用")
    override fun onActivityResult(code: Int, result: Int, data: Intent?) {
        val s = FloatHub.svc
        if (code == 2) {
            if (result == RESULT_OK && data != null && s != null) {
                s.granted(result, data)
                // 等这个透明界面走了再截，免得截到它
                FloatHub.post(450) { FloatHub.eyeDone(null) }
            } else {
                FloatHub.eyeDone("")
            }
        }
        bye()
    }

    private fun bye() {
        finish()
        @Suppress("DEPRECATION")
        overridePendingTransition(0, 0)
    }
}
