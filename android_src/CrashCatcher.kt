package com.xiuzhu.bili_helper

// v1.8：安卓系统这一层的闪退也留个底。以前只记得到 Dart 里的错误，原生代码（插件、前台服务、播放器）崩了一条都没有。
//  - Java / Kotlin 没接住的异常：崩的那一刻写进 App 私有目录的 native_crash.log，再交还给系统照常处理
//  - 更底层的（C++ 库、卡死无响应）：崩的时候来不及写，下次打开时问系统要（安卓 11 起系统会留记录）
// 都只存在本机。Dart 那边（crash_watch.dart）下次打开时读走、打码，再问用户要不要发给作者。

import android.app.ActivityManager
import android.app.ApplicationExitInfo
import android.content.Context
import android.os.Build
import android.os.SystemClock
import androidx.annotation.RequiresApi
import java.io.File
import java.io.FileOutputStream
import java.io.PrintWriter
import java.io.StringWriter
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

object CrashCatcher {
    private const val FILE = "native_crash.log"
    private const val MAX_LINES = 70
    private const val MAX_CHARS = 6000
    private const val MAX_FILE = 64 * 1024L

    /** 网址问号后面常带登录签名，整段换掉。提前编译好，崩的时候少做事 */
    private val query = Regex("""\?[^\s"')]+""")

    @Volatile private var on = false

    /** 页面和下载服务起来时都调一下，只会装一次 */
    fun install(c: Context) {
        if (on) return
        val ver = try {
            c.packageManager.getPackageInfo(c.packageName, 0).versionName ?: ""
        } catch (_: Exception) {
            ""
        }
        install(c.filesDir, "v$ver", "安卓 ${Build.VERSION.RELEASE}")
    }

    /** 不碰安卓的部分单独放，电脑上也能测 */
    @Synchronized
    fun install(dir: File, ver: String, os: String) {
        if (on) return
        on = true
        val prev = Thread.getDefaultUncaughtExceptionHandler()
        Thread.setDefaultUncaughtExceptionHandler { t, e ->
            try {
                write(dir, ver, os, t, e)
            } catch (_: Throwable) {
                // 连记录都写不了（比如内存满了），也不能耽误系统收尾
            }
            prev?.uncaughtException(t, e) // 原来怎么处理还怎么处理：弹「已停止运行」、关掉进程
        }
    }

    private fun write(dir: File, ver: String, os: String, t: Thread, e: Throwable) {
        val sw = StringWriter()
        e.printStackTrace(PrintWriter(sw))
        val stack = sw.toString().lineSequence().take(MAX_LINES).joinToString("\n")
            .replace(query, "?***").take(MAX_CHARS)
        val at = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss", Locale.US).format(Date())
        val f = File(dir, FILE)
        FileOutputStream(f, f.length() < MAX_FILE).use {
            it.write("[$at] $ver\n安卓层闪退（线程 ${t.name}，$os）\n$stack\n␞\n".toByteArray())
            it.fd.sync()
        }
    }

    /** 手机是什么时候开机的（毫秒）：用来分清「App 突然没了」和「手机重启了」 */
    fun bootAt(): Long = System.currentTimeMillis() - SystemClock.elapsedRealtime()

    /** [since] 以后系统记下的闪退和卡死。安卓 10 及以下没有这份记录，返回空 */
    fun exits(c: Context, since: Long): List<Map<String, Any?>> =
        if (Build.VERSION.SDK_INT < 30) emptyList() else exits30(c, since)

    @RequiresApi(30)
    private fun exits30(c: Context, since: Long): List<Map<String, Any?>> {
        val am = c.getSystemService(Context.ACTIVITY_SERVICE) as? ActivityManager ?: return emptyList()
        return am.getHistoricalProcessExitReasons(c.packageName, 0, 10)
            .filter { it.timestamp > since }
            .mapNotNull { x ->
                val kind = when (x.reason) {
                    ApplicationExitInfo.REASON_CRASH -> "java"
                    ApplicationExitInfo.REASON_CRASH_NATIVE -> "native"
                    ApplicationExitInfo.REASON_ANR -> "anr"
                    else -> return@mapNotNull null
                }
                mapOf(
                    "at" to x.timestamp,
                    "kind" to kind,
                    "status" to x.status,
                    "desc" to (x.description ?: ""),
                    "trace" to trace(x),
                )
            }
    }

    /** 卡死时是一段文字，C++ 崩了是一份 protobuf（安卓 12 起才有）；最多拿 2 MB */
    @RequiresApi(30)
    private fun trace(x: ApplicationExitInfo): ByteArray? = try {
        x.traceInputStream?.use { s ->
            val out = java.io.ByteArrayOutputStream()
            val buf = ByteArray(16 * 1024)
            while (out.size() < 2 * 1024 * 1024) {
                val n = s.read(buf)
                if (n < 0) break
                out.write(buf, 0, n)
            }
            out.toByteArray()
        }
    } catch (_: Exception) {
        null
    }
}
