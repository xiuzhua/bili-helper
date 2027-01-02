package com.xiuzhu.bili_helper

// CI 会把这个文件（以及同目录的其他 .kt）复制到 android/app/src/main/kotlin/com/xiuzhu/bili_helper/
// 提供：下载完的文件 打开 / 分享 / 删除 / 让相册扫到、读本机系统信息、手机里的歌、
//      后台下载前台服务、登录信息加密、解码能力检测、电池优化引导、接收别的 App 分享过来的链接、壁纸主色

import android.annotation.SuppressLint
import android.app.PictureInPictureParams
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.net.wifi.WifiManager
import android.util.Rational
import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.Context
import android.content.Intent
import android.media.AudioManager
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.provider.Settings
import android.webkit.MimeTypeMap
import androidx.core.content.FileProvider
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

/** 自己的子类，避免和插件里的 FileProvider 在 Manifest 合并时撞名 */
class BiliFileProvider : FileProvider()

fun mimeOfPath(path: String): String {
    val ext = path.substringAfterLast('.', "").lowercase()
    return when (ext) {
        "mp4" -> "video/mp4"
        "mp3" -> "audio/mpeg"
        "jpg", "jpeg" -> "image/jpeg"
        "png" -> "image/png"
        "webp" -> "image/webp"
        "gif" -> "image/gif"
        else -> MimeTypeMap.getSingleton().getMimeTypeFromExtension(ext) ?: "*/*"
    }
}

// v1.2.0：继承 AudioServiceActivity（它本身就是 FlutterActivity），App 内听音频才能在后台和通知栏里控制
class MainActivity : AudioServiceActivity() {
    companion object {
        /** 从下拉开关点进来的：开好陪刷就退到后面去 */
        const val FLOAT = "mz_float"
    }

    private var channel: MethodChannel? = null
    private var pendingShare: String? = null
    private val worker = Executors.newSingleThreadExecutor()
    // v1.7：朗读一段可能要几十秒，单独一个线程，不堵住别的后台活
    private val ttsWorker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    override fun onCreate(savedInstanceState: Bundle?) {
        CrashCatcher.install(applicationContext) // v1.8：越早越好，后面哪里崩了都记得到
        super.onCreate(savedInstanceState)
        // 从别的 App 分享进来时冷启动：先存着，等 Dart 准备好了来取
        if (savedInstanceState == null) {
            takeShare(intent)
            // 界面被划掉过、引擎还在的话 Dart 早就启动完了，不会再来取，所以也推一下
            if (intent?.getBooleanExtra(FLOAT, false) == true) FloatHub.pushStart()
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        takeShare(intent)
        if (intent.getBooleanExtra(FLOAT, false)) FloatHub.pushStart()
        // App 已经开着：直接推给 Dart
        val s = pendingShare ?: return
        channel?.let {
            pendingShare = null
            it.invokeMethod("shared", s)
        }
    }

    /** 读分享过来的文字（B站分享一般是「【标题】 https://b23.tv/xxxx」） */
    private fun takeShare(i: Intent?) {
        if (i?.action != Intent.ACTION_SEND) return
        val parts = listOfNotNull(
            i.getStringExtra(Intent.EXTRA_SUBJECT),
            i.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString(),
        ).filter { it.isNotBlank() }
        if (parts.isNotEmpty()) pendingShare = parts.joinToString("\n")
        // 处理过就清掉，转屏 / 重建时不会再弹一次
        i.action = Intent.ACTION_MAIN
    }

    /** 慢的活（Keystore、遍历解码器）放后台线程，做完回主线程回结果 */
    private fun bg(result: MethodChannel.Result, block: () -> Any?) {
        worker.execute {
            try {
                val r = block()
                main.post { result.success(r) }
            } catch (e: Throwable) {
                main.post { result.error("ERR", e.message ?: e.toString(), null) }
            }
        }
    }

    private fun bgTts(result: MethodChannel.Result, block: () -> Any?) {
        ttsWorker.execute {
            try {
                val r = block()
                main.post { result.success(r) }
            } catch (e: Throwable) {
                main.post { result.error("ERR", e.message ?: e.toString(), null) }
            }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        FloatHub.attach(this, flutterEngine.dartExecutor.binaryMessenger)
        val ch = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "bili_helper/files")
        channel = ch
        ch.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "scan" -> {
                        scan(call.argument<List<String>>("paths") ?: emptyList())
                        result.success(true)
                    }
                    "open" -> result.success(open(call.argument<String>("path") ?: ""))
                    "share" -> result.success(share(call.argument<List<String>>("paths") ?: emptyList()))
                    "delete" -> result.success(delete(call.argument<List<String>>("paths") ?: emptyList()))
                    "device" -> result.success(
                        mapOf(
                            "sdk" to Build.VERSION.SDK_INT,
                            "release" to (Build.VERSION.RELEASE ?: ""),
                            "brand" to (Build.BRAND ?: ""),
                            "manufacturer" to (Build.MANUFACTURER ?: ""),
                            "model" to (Build.MODEL ?: ""),
                            "harmony" to harmonyVersion(),
                            "abis" to Build.SUPPORTED_ABIS.joinToString(","),
                        )
                    )

                    // ---- 本地歌：问系统的媒体库。几千首要好一会儿，单开一个线程，不占着别的后台活 ----
                    "localSongs" -> Thread {
                        try {
                            val r = LocalMusic.list(applicationContext)
                            main.post { result.success(r) }
                        } catch (e: Throwable) {
                            main.post { result.error("ERR", e.message ?: e.toString(), null) }
                        }
                    }.start()

                    // ---- 分享进来的链接 ----
                    "sharedText" -> {
                        val s = pendingShare
                        pendingShare = null
                        result.success(s)
                    }

                    // ---- 后台下载（前台服务 + 通知栏进度） ----
                    "svcStart" -> result.success(
                        DownloadService.start(
                            applicationContext,
                            call.argument<String>("title") ?: "", call.argument<String>("text") ?: ""
                        )
                    )
                    "svcUpdate" -> {
                        DownloadService.update(
                            applicationContext,
                            call.argument<String>("title") ?: "", call.argument<String>("text") ?: "",
                            call.argument<Int>("pct") ?: -1
                        )
                        result.success(true)
                    }
                    "svcStop" -> {
                        DownloadService.stop()
                        result.success(true)
                    }
                    "notifyResult" -> {
                        DownloadService.result(
                            applicationContext,
                            call.argument<String>("title") ?: "", call.argument<String>("text") ?: "",
                            call.argument<String>("path") ?: ""
                        )
                        result.success(true)
                    }

                    // ---- 电池优化 / 后台运行 ----
                    "batteryIgnored" -> result.success(batteryIgnored())
                    "requestBattery" -> result.success(requestBattery())
                    "appSettings" -> result.success(appSettings())
                    "launchManager" -> result.success(launchManager())
                    "openLink" -> result.success(openLink(call.argument<String>("url") ?: ""))
                    // ---- 登录：跳到 B站 App 点确认、挡截屏、B站 自己的登录页 ----
                    "biliConfirm" -> result.success(BiliLogin.confirm(this, call.argument<String>("url") ?: ""))
                    "secureScreen" -> {
                        BiliLogin.secure(this, call.argument<Boolean>("on") ?: false)
                        result.success(null)
                    }
                    "webLogin" -> result.success(BiliLogin.webLogin())
                    "webLogout" -> {
                        BiliLogin.webLogout()
                        result.success(null)
                    }
                    // v1.3.0：画中画 / 投屏找设备
                    "pipSupported" -> result.success(pipSupported())
                    "pipEnter" -> result.success(
                        pipEnter(call.argument<Int>("w") ?: 16, call.argument<Int>("h") ?: 9)
                    )
                    "pipArm" -> {
                        pipArmed = call.argument<Boolean>("on") ?: false
                        pipW = call.argument<Int>("w") ?: 16
                        pipH = call.argument<Int>("h") ?: 9
                        result.success(null)
                    }
                    // v1.4-B：下载前查剩余空间（文件夹还没建时往上找）
                    "freeBytes" -> bg(result) {
                        var f: File? = File(call.argument<String>("path") ?: "")
                        while (f != null && !f.exists()) f = f.parentFile
                        if (f == null) null else android.os.StatFs(f.path).availableBytes
                    }
                    "metered" -> result.success(metered())
                    // 隔空手势：大拇指调音量，和按音量键一样
                    "volumeStep" -> result.success(volumeStep(call.argument<Boolean>("up") ?: true))
                    "multicastLock" -> {
                        multicast(call.argument<Boolean>("on") ?: false)
                        result.success(null)
                    }

                    // ---- v1.8：上次是不是闪退了 ----
                    "bootAt" -> result.success(CrashCatcher.bootAt())
                    "exits" -> {
                        val since = call.argument<Number>("since")?.toLong() ?: 0L
                        bg(result) { CrashCatcher.exits(applicationContext, since) }
                    }

                    // ---- 登录信息加密 ----
                    "secureOk" -> bg(result) { SecureStore.selfTest() }
                    "encrypt" -> {
                        val d = call.argument<String>("data") ?: ""
                        bg(result) { SecureStore.encrypt(d) }
                    }
                    "decrypt" -> {
                        val d = call.argument<String>("data") ?: ""
                        bg(result) { SecureStore.decrypt(d) }
                    }

                    // ---- 主题：壁纸主色（拿不到返回 null） ----
                    "wallpaperColor" -> bg(result) { WallpaperColor.get(applicationContext) }

                    // ---- 解码能力 ----
                    "codecs" -> {
                        val w = call.argument<Int>("w") ?: 1920
                        val h = call.argument<Int>("h") ?: 1080
                        val fps = call.argument<Double>("fps") ?: 30.0
                        bg(result) { MediaCaps.summary(w, h, fps) }
                    }
                    "canDecode" -> {
                        val mime = MediaCaps.mimeOf(call.argument<String>("codec") ?: "avc")
                        val w = call.argument<Int>("w") ?: 0
                        val h = call.argument<Int>("h") ?: 0
                        val fps = call.argument<Double>("fps") ?: 30.0
                        val hdr = call.argument<Boolean>("hdr") ?: false
                        bg(result) { MediaCaps.canDecode(mime, w, h, fps, hdr) }
                    }
                    // ---- v1.7：手机自带的语音朗读（复习音频） ----
                    "ttsStatus" -> bgTts(result) { SysTts.status(applicationContext) }
                    "ttsToFile" -> {
                        val text = call.argument<String>("text") ?: ""
                        val path = call.argument<String>("path") ?: ""
                        val rate = (call.argument<Double>("rate") ?: 1.0).toFloat()
                        val pitch = (call.argument<Double>("pitch") ?: 1.0).toFloat()
                        bgTts(result) { SysTts.toFile(applicationContext, text, path, rate, pitch) }
                    }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.error("ERR", e.message ?: e.toString(), null)
            }
        }
    }

    /** 媒体音量加 / 减一格，返回现在百分之几 */
    private fun volumeStep(up: Boolean): Int {
        val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
        val s = AudioManager.STREAM_MUSIC
        am.adjustStreamVolume(
            s,
            if (up) AudioManager.ADJUST_RAISE else AudioManager.ADJUST_LOWER,
            AudioManager.FLAG_SHOW_UI,
        )
        return am.getStreamVolume(s) * 100 / maxOf(1, am.getStreamMaxVolume(s))
    }

    // ---------------- v1.3.0：画中画 ----------------
    private var pipArmed = false
    private var pipW = 16
    private var pipH = 9
    private var mcLock: WifiManager.MulticastLock? = null

    private fun pipSupported(): Boolean =
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)

    private fun pipEnter(w: Int, h: Int): Boolean {
        if (!pipSupported()) return false
        // 安卓限制小窗宽高比在 1:2.39 到 2.39:1 之间
        var ww = w.coerceAtLeast(1)
        var hh = h.coerceAtLeast(1)
        if (ww * 100 > hh * 239) ww = hh * 239 / 100
        if (hh * 100 > ww * 239) hh = ww * 239 / 100
        return try {
            enterPictureInPictureMode(
                PictureInPictureParams.Builder().setAspectRatio(Rational(ww, hh)).build()
            )
        } catch (e: Exception) {
            false
        }
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        if (pipArmed) pipEnter(pipW, pipH)
    }

    override fun onPictureInPictureModeChanged(inPip: Boolean, newConfig: Configuration) {
        super.onPictureInPictureModeChanged(inPip, newConfig)
        channel?.invokeMethod("pip", inPip)
    }

    /** 安卓默认丢掉局域网多播包，找投屏设备时临时打开 */
    private fun multicast(on: Boolean) {
        try {
            if (on) {
                if (mcLock == null) {
                    val wm = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
                    mcLock = wm.createMulticastLock("bili_helper_dlna").apply { setReferenceCounted(false) }
                }
                mcLock?.acquire()
            } else {
                mcLock?.release()
            }
        } catch (_: Exception) {
        }
    }

    override fun onDestroy() {
        multicast(false)
        channel = null
        worker.shutdown() // v1.4-B2：后台线程池跟着关
        ttsWorker.shutdown()
        if (!FloatHub.on) SysTts.shutdown() // 陪刷还开着就留给它念
        super.onDestroy()
    }

    private fun batteryIgnored(): Boolean {
        val pm = getSystemService(Context.POWER_SERVICE) as? PowerManager ?: return true
        return pm.isIgnoringBatteryOptimizations(packageName)
    }

    /**
     * 申请「不受电池优化限制」（照 link-downloader 的做法）：先弹系统的允许框，
     * 有些系统（部分华为 / 小米）不给弹，就打开电池优化列表让用户自己找。
     * 返回：空串 = 弹出了允许框；"list" = 打开了列表；其他 = 错误说明
     */
    @SuppressLint("BatteryLife")
    private fun requestBattery(): String {
        if (batteryIgnored()) return ""
        return try {
            startActivity(Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, Uri.parse("package:$packageName")))
            ""
        } catch (e: Exception) {
            try {
                startActivity(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))
                "list"
            } catch (e2: Exception) {
                "这台手机打不开电池优化设置，请到系统设置里手动找"
            }
        }
    }

    /** 打开本 App 的系统设置页（华为「应用启动管理」、通知权限都从这里进） */
    /**
     * 华为 / 鸿蒙 2～4 的「应用启动管理」。没有公开接口，各版本的页面名字不一样，从新到旧挨个试；
     * 页面不在或不让打开就换下一个，都不行就开本 App 的设置页。返回空 = 打开了，"app" = 开的是设置页
     */
    private fun launchManager(): String {
        val pkg = "com.huawei.systemmanager"
        for (cls in listOf(
            "startupmgr.ui.StartupNormalAppListActivity",
            "appcontrol.activity.StartupAppControlActivity",
            "optimize.process.ProtectActivity",
        )) {
            try {
                startActivity(
                    Intent().setClassName(pkg, "$pkg.$cls").addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                )
                return ""
            } catch (_: Exception) {
            }
        }
        return appSettings().ifEmpty { "app" }
    }

    private fun appSettings(): String = try {
        startActivity(
            Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName"))
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        )
        ""
    } catch (e: Exception) {
        e.message ?: "打不开"
    }

    private fun uriOf(path: String): Uri {
        // v1.4-B2：App 私有目录（登录文件、设置、数据库）不许打开 / 分享出去；只放行缓存目录（分享卡片图片）
        require(shareable(path)) { "这个文件在 App 私有目录里，不能打开或分享" }
        return FileProvider.getUriForFile(this, "$packageName.files", File(path))
    }

    private fun shareable(path: String): Boolean {
        val c = File(path).canonicalPath
        fun under(d: File?) = d != null && (c + "/").startsWith(d.canonicalPath + "/")
        if (under(cacheDir) || under(externalCacheDir)) return true
        val data = File(applicationInfo.dataDir)
        return !(under(data) || under(filesDir.parentFile) || under(noBackupFilesDir))
    }

    /** v1.4-B2：现在是不是按流量计费的网络（手机流量、个人热点） */
    private fun metered(): Boolean {
        val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as? android.net.ConnectivityManager
        return cm?.isActiveNetworkMetered ?: false
    }

    private fun scan(paths: List<String>) {
        if (paths.isEmpty()) return
        MediaScannerConnection.scanFile(
            applicationContext, paths.toTypedArray(), paths.map { mimeOfPath(it) }.toTypedArray(), null
        )
    }

    /** 返回空串 = 成功，否则是错误说明 */
    private fun open(path: String): String {
        val f = File(path)
        if (!f.exists()) return "文件不在了（可能被删了或移走了）"
        if (!shareable(path)) return "这个文件在 App 私有目录里，不能打开"
        val intent = Intent(Intent.ACTION_VIEW)
            .setDataAndType(uriOf(path), mimeOfPath(path))
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        return try {
            startActivity(intent)
            ""
        } catch (e: ActivityNotFoundException) {
            "手机上没有能打开这种文件的应用"
        }
    }

    /** v1.5.0：交给系统打开 B站 链接（装了 B站 App 一般由它接手，没装就是浏览器）。空串 = 成功。
     *  v1.8：喵载自己的 GitHub 仓库也放行 */
    private fun openLink(url: String): String {
        val u = Uri.parse(url)
        val scheme = u.scheme ?: ""
        val host = u.host ?: ""
        val path = u.path ?: ""
        val repo = "/xiuzhua/bili-helper"
        val ok = scheme == "bilibili" ||
            (scheme == "https" && (host == "bilibili.com" || host.endsWith(".bilibili.com") || host == "b23.tv")) ||
            (scheme == "https" && host == "github.com" && (path == repo || path.startsWith("$repo/")))
        if (!ok) return "只能打开 B站 和喵载仓库的链接"
        val intent = Intent(Intent.ACTION_VIEW, u).addCategory(Intent.CATEGORY_BROWSABLE)
        return try {
            startActivity(intent)
            ""
        } catch (e: ActivityNotFoundException) {
            if (scheme == "bilibili") "没装 B站 App" else "手机上没有能打开链接的应用"
        }
    }

    private fun share(paths: List<String>): String {
        val files = paths.filter { File(it).exists() && shareable(it) }
        if (files.isEmpty()) return "文件都不在了，或在 App 私有目录里不能分享"
        val uris = ArrayList(files.map { uriOf(it) })
        val mimes = files.map { mimeOfPath(it) }.distinct()
        val type = when {
            mimes.size == 1 -> mimes[0]
            mimes.all { it.startsWith("video/") } -> "video/*"
            mimes.all { it.startsWith("audio/") } -> "audio/*"
            mimes.all { it.startsWith("image/") } -> "image/*"
            else -> "*/*"
        }
        val intent = if (uris.size == 1) {
            Intent(Intent.ACTION_SEND).putExtra(Intent.EXTRA_STREAM, uris[0])
        } else {
            Intent(Intent.ACTION_SEND_MULTIPLE).putParcelableArrayListExtra(Intent.EXTRA_STREAM, uris)
        }
        intent.type = type
        val clip = ClipData.newRawUri("", uris[0])
        for (i in 1 until uris.size) clip.addItem(ClipData.Item(uris[i]))
        intent.clipData = clip
        intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        return try {
            startActivity(Intent.createChooser(intent, "分享到"))
            ""
        } catch (e: ActivityNotFoundException) {
            "没有可以分享的应用"
        }
    }

    private fun delete(paths: List<String>): Int {
        var n = 0
        for (p in paths) {
            val f = File(p)
            if (!f.exists() || f.delete()) n++
        }
        scan(paths) // 让相册 / 音乐把删掉的条目也去掉
        return n
    }

    /** 鸿蒙 2~4（兼容安卓）返回版本号，不是鸿蒙返回空串 */
    private fun harmonyVersion(): String {
        return try {
            val c = Class.forName("com.huawei.system.BuildEx")
            val brand = c.getMethod("getOsBrand").invoke(null)?.toString() ?: ""
            if (!brand.equals("harmony", ignoreCase = true)) return ""
            try {
                val sp = Class.forName("android.os.SystemProperties")
                val v = sp.getMethod("get", String::class.java).invoke(null, "hw_sc.build.platform.version")?.toString()
                if (v.isNullOrEmpty()) "鸿蒙" else "鸿蒙 $v"
            } catch (e: Exception) {
                "鸿蒙"
            }
        } catch (e: Throwable) {
            ""
        }
    }
}
