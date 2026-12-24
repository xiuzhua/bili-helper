package com.xiuzhu.bili_helper

// 后台下载用的前台服务。
// 移植自 link-downloader（https://github.com/MoyerZhang-Claude/link-downloader，GPL-3.0）
// android/app/src/main/java/com/videodl/app/DownloadService.kt：前台服务 + 唤醒锁 + Wi-Fi 锁 + 通知栏进度。
// 改动：任务队列在 Dart 端，所以进度由 Dart 每秒推过来（update），服务只负责保活和显示通知；
//      不用协程（Flutter 工程里没有 kotlinx.coroutines），改用主线程 Handler；兼容安卓 7.0（API 24）。

import android.annotation.SuppressLint
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import java.io.File

class DownloadService : Service() {
    companion object {
        private const val ONGOING_ID = 1
        private const val WAKE_MS = 30 * 60 * 1000L
        private const val CH_PROGRESS = "progress"
        private const val CH_RESULT = "result"

        @Volatile private var title = "准备中…"
        @Volatile private var text = ""
        @Volatile private var pct = -1 // -1 = 不确定进度
        @Volatile private var active = false // Dart 端还有没有任务
        @Volatile private var lastPing = 0L
        @Volatile private var running = false
        private var resultSeq = 0

        /** 有任务了：起服务（已经在跑就只刷新一下） */
        fun start(ctx: Context, t: String, x: String): String {
            title = t
            text = x
            pct = -1
            active = true
            lastPing = SystemClock.elapsedRealtime()
            return try {
                ContextCompat.startForegroundService(ctx, Intent(ctx, DownloadService::class.java))
                ""
            } catch (e: Exception) {
                // 安卓 12+ 不允许 App 在后台时启动前台服务；下载照常进行，只是没有保活
                e.message ?: e.toString()
            }
        }

        fun update(ctx: Context, t: String, x: String, p: Int) {
            title = t
            text = x
            pct = p
            lastPing = SystemClock.elapsedRealtime()
            if (running) post(ctx, ONGOING_ID, progress(ctx))
        }

        /** 没任务了：服务自己在下一秒停掉（不直接 stopService，避免「启动后没来得及 startForeground」的崩溃） */
        fun stop() {
            active = false
        }

        fun ensureChannels(ctx: Context) {
            if (Build.VERSION.SDK_INT < 26) return
            val nm = ctx.getSystemService(NotificationManager::class.java) ?: return
            nm.createNotificationChannel(
                NotificationChannel(CH_PROGRESS, "下载进度", NotificationManager.IMPORTANCE_LOW)
                    .apply { description = "正在下载 / 批量操作时的进度"; setShowBadge(false) }
            )
            nm.createNotificationChannel(
                NotificationChannel(CH_RESULT, "下载完成", NotificationManager.IMPORTANCE_DEFAULT)
                    .apply { description = "下载完成或失败时提醒" }
            )
        }

        private fun openApp(ctx: Context): PendingIntent = PendingIntent.getActivity(
            ctx, 0,
            Intent(ctx, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )

        fun progress(ctx: Context): Notification {
            val b = NotificationCompat.Builder(ctx, CH_PROGRESS)
                .setSmallIcon(android.R.drawable.stat_sys_download)
                .setContentTitle(title)
                .setContentText(text)
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setSilent(true)
                .setPriority(NotificationCompat.PRIORITY_LOW)
                .setContentIntent(openApp(ctx))
            if (pct in 0..100) b.setProgress(100, pct, false) else b.setProgress(0, 0, true)
            return b.build()
        }

        /** 下载完成 / 失败提醒；[path] 不为空时点通知直接打开这个文件 */
        fun result(ctx: Context, t: String, x: String, path: String) {
            ensureChannels(ctx)
            var pi = openApp(ctx)
            val f = File(path)
            if (path.isNotEmpty() && f.exists()) {
                try {
                    val uri = androidx.core.content.FileProvider.getUriForFile(ctx, "${ctx.packageName}.files", f)
                    val view = Intent(Intent.ACTION_VIEW).setDataAndType(uri, mimeOfPath(path))
                        .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
                    pi = PendingIntent.getActivity(ctx, 100 + resultSeq, view, PendingIntent.FLAG_IMMUTABLE)
                } catch (_: Exception) {
                }
            }
            val n = NotificationCompat.Builder(ctx, CH_RESULT)
                .setSmallIcon(android.R.drawable.stat_sys_download_done)
                .setContentTitle(t)
                .setContentText(x)
                .setStyle(NotificationCompat.BigTextStyle().bigText(x))
                .setContentIntent(pi)
                .setAutoCancel(true)
                .build()
            post(ctx, 2000 + (resultSeq++ % 500), n)
        }

        @SuppressLint("MissingPermission")
        private fun post(ctx: Context, id: Int, n: Notification) {
            val nm = NotificationManagerCompat.from(ctx)
            if (!nm.areNotificationsEnabled()) return
            try {
                nm.notify(id, n)
            } catch (_: SecurityException) {
                // 用户没给通知权限：不提醒，不影响下载
            }
        }
    }

    private val handler = Handler(Looper.getMainLooper())
    private var wakeLock: PowerManager.WakeLock? = null
    private var wifiLocks: List<WifiManager.WifiLock> = emptyList()
    private var lastStartId = 0
    private var idle = 0
    private var wakeAt = 0L

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        CrashCatcher.install(applicationContext) // v1.8：界面没开、只有下载在跑时也记得到
        super.onCreate()
        ensureChannels(this)
        running = goForeground()
        // 锁屏后 CPU 也保持运行，下载不会被系统挂起。
        // v1.4-B：每次只拿 30 分钟，还有任务就续期（tick 里），App 卡死也不会一直占着
        wakeLock = try {
            (getSystemService(POWER_SERVICE) as PowerManager)
                .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "bili_helper:download")
                .apply {
                    setReferenceCounted(false)
                    acquire(WAKE_MS)
                }
        } catch (_: Exception) {
            null
        }
        wakeAt = SystemClock.elapsedRealtime()
        // 锁屏后 Wi-Fi 也保持高性能，避免后台下载被限速。
        // v1.4-B：安卓 10+ 只用 LOW_LATENCY（HIGH_PERF 从安卓 14 起没效果）；老系统只用 HIGH_PERF
        val wifi = applicationContext.getSystemService(WIFI_SERVICE) as? WifiManager
        val modes = if (Build.VERSION.SDK_INT >= 29) listOf(4 /* FULL_LOW_LATENCY */) else listOf(3 /* FULL_HIGH_PERF */)
        @Suppress("DEPRECATION")
        wifiLocks = if (wifi == null) emptyList() else modes.mapNotNull { mode ->
            try {
                wifi.createWifiLock(mode, "bili_helper:download:$mode").apply {
                    setReferenceCounted(false)
                    acquire()
                }
            } catch (_: Exception) {
                null
            }
        }
        handler.postDelayed(tick, 1000)
    }

    /**
     * 返回 false = 系统不让转前台：安卓 12+ App 在后台、安卓 15+ 当天 6 小时用完。
     * 这时服务停掉，下载在 App 里照常进行，只是没有保活；不接住的话整个 App 会崩
     */
    private fun goForeground(): Boolean = try {
        val type = if (Build.VERSION.SDK_INT >= 29) ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC else 0
        ServiceCompat.startForeground(this, ONGOING_ID, progress(this), type)
        true
    } catch (e: Exception) {
        android.util.Log.w("DownloadService", "startForeground 失败", e)
        false
    }

    private val tick = object : Runnable {
        override fun run() {
            val silent = SystemClock.elapsedRealtime() - lastPing > 30_000 // Dart 端 30 秒没动静（被杀了）也停
            if (!active || silent) {
                if (++idle >= 2) { // 连续 2 秒没任务才停，避免刚加入的任务还没登记
                    running = false
                    ServiceCompat.stopForeground(this@DownloadService, ServiceCompat.STOP_FOREGROUND_REMOVE)
                    if (stopSelfResult(lastStartId)) return
                    // 停的同时又来了新任务（startId 变了）：接着跑
                    running = goForeground()
                    if (!running) {
                        stopSelf()
                        return
                    }
                    idle = 0
                }
            } else {
                idle = 0
                // 还在下：快到期就续 30 分钟
                val now = SystemClock.elapsedRealtime()
                if (now - wakeAt > WAKE_MS - 5 * 60_000L) {
                    try {
                        wakeLock?.acquire(WAKE_MS)
                        wakeAt = now
                    } catch (_: Exception) {
                    }
                }
            }
            handler.postDelayed(this, 1000)
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        lastStartId = startId
        // 每次 startForegroundService 之后都要在 5 秒内 startForeground，否则系统会让 App 崩溃
        running = goForeground()
        idle = 0
        if (!running) stopSelf()
        return START_NOT_STICKY
    }

    /** 安卓 15+：dataSync 前台服务每天最多跑 6 小时，到点必须马上停，否则系统会让 App 崩溃 */
    override fun onTimeout(startId: Int, fgsType: Int) {
        running = false
        ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    override fun onDestroy() {
        running = false
        handler.removeCallbacks(tick)
        try {
            wakeLock?.takeIf { it.isHeld }?.release()
        } catch (_: Exception) {
        }
        wifiLocks.forEach {
            try {
                if (it.isHeld) it.release()
            } catch (_: Exception) {
            }
        }
        super.onDestroy()
    }
}
