package com.xiuzhu.bili_helper

// 陪刷「看一眼」：截一张当前屏幕，缩小，压成 JPEG，交回去。不写文件。
//
// 系统的规矩（官方文档 https://developer.android.com/media/grow/media-projection）：
//  - 截屏一定要用户在系统弹的框里点同意
//  - 安卓 13 及以下：点过一次的同意可以留着再用，所以每看完一眼就把截屏整个关掉
//  - 安卓 14+：同意一次只能开一次，关了就得重新问。所以留着那次许可、把画面出口拔掉（surface = null），
//    不看的时候一帧都不出；系统自己的「正在共享屏幕」小图标会一直亮着，直到点「忘掉」或者关掉陪刷
//
// 思路参考：EverTranslator（GPL-3.0，firemaples）把截屏许可留在内存里反复用；代码自己写。

import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.PixelFormat
import android.hardware.display.DisplayManager
import android.hardware.display.VirtualDisplay
import android.media.Image
import android.media.ImageReader
import android.media.projection.MediaProjection
import android.media.projection.MediaProjectionConfig
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.DisplayMetrics
import android.view.WindowManager
import java.io.ByteArrayOutputStream

class ScreenEye(private val ctx: Context, private val onGone: () -> Unit) {
    class Shot(val jpg: ByteArray, val w: Int, val h: Int, val black: Boolean)

    companion object {
        fun ask(ctx: Context): Intent {
            val m = ctx.getSystemService(Context.MEDIA_PROJECTION_SERVICE) as MediaProjectionManager
            // 安卓 14+ 默认会让人选「单个应用」，选了就只看得到那一个；这里直接要整个屏幕
            return if (Build.VERSION.SDK_INT >= 34) {
                m.createScreenCaptureIntent(MediaProjectionConfig.createConfigForDefaultDisplay())
            } else {
                m.createScreenCaptureIntent()
            }
        }

        /** 屏幕多大（把状态栏、导航条都算上，横竖屏跟着转） */
        fun real(ctx: Context): DisplayMetrics {
            val dm = DisplayMetrics()
            val wm = ctx.getSystemService(Context.WINDOW_SERVICE) as WindowManager
            @Suppress("DEPRECATION")
            wm.defaultDisplay.getRealMetrics(dm)
            return dm
        }

        /** 短边缩到 [side]，长边跟着缩；宽高都取偶数，有的机器奇数宽会花 */
        fun fit(w: Int, h: Int, side: Int): Pair<Int, Int> {
            val s = minOf(w, h)
            val k = if (s <= side || side <= 0) 1f else side.toFloat() / s
            fun e(v: Int) = maxOf(2, (v * k).toInt() / 2 * 2)
            return e(w) to e(h)
        }

        /** 抽着看几百个点，全是黑的（最亮也不到 10）就算黑 */
        fun isBlack(b: Bitmap): Boolean {
            val nx = 24
            val ny = 24
            for (i in 0 until nx) for (j in 0 until ny) {
                val c = b.getPixel(b.width * (2 * i + 1) / (2 * nx), b.height * (2 * j + 1) / (2 * ny))
                if (((c shr 16) and 255) > 10 || ((c shr 8) and 255) > 10 || (c and 255) > 10) return false
            }
            return true
        }

        /** 压到 [max] 字节以内：先降画质，还不行再缩小 */
        fun jpeg(src: Bitmap, max: Int): ByteArray {
            var b = src
            var q = 82
            while (true) {
                val o = ByteArrayOutputStream(256 * 1024)
                b.compress(Bitmap.CompressFormat.JPEG, q, o)
                if (max <= 0 || o.size() <= max || (q <= 50 && minOf(b.width, b.height) <= 360)) {
                    if (b !== src) b.recycle()
                    return o.toByteArray()
                }
                if (q > 50) {
                    q -= 12
                } else {
                    val n = Bitmap.createScaledBitmap(b, b.width * 4 / 5, b.height * 4 / 5, true)
                    if (b !== src) b.recycle()
                    b = n
                    q = 74
                }
            }
        }
    }

    private val main = Handler(Looper.getMainLooper())

    /** 用户点过的同意。安卓 14+ 用过一次就作废 */
    private var code = 0
    private var data: Intent? = null

    private var proj: MediaProjection? = null
    private var vd: VirtualDisplay? = null
    private var reader: ImageReader? = null
    private var size = 0 to 0
    private var busy = false

    /** 不用再问就能看 */
    val ready: Boolean get() = proj != null || data != null

    fun grant(code: Int, data: Intent) {
        close()
        this.code = code
        this.data = data
    }

    private val gone = object : MediaProjection.Callback() {
        override fun onStop() {
            // 用户在通知栏点了停止、锁屏（安卓 15+）、别的 App 开始录屏
            main.post {
                if (proj != null) {
                    drop()
                    onGone()
                }
            }
        }
    }

    /**
     * 看一眼。[done] 一定会在主线程叫一次：成功给图，失败给一句话。
     * 要先 [ready]；安卓 10+ 还要先把前台服务转成 mediaProjection 类型
     */
    fun look(side: Int, max: Int, done: (Shot?, String?) -> Unit) {
        if (busy) return done(null, "上一眼还没看完")
        busy = true
        var ended = false
        fun end(s: Shot?, e: String?) {
            if (ended) return
            ended = true
            busy = false
            // 安卓 14+ 只拔掉画面出口，留着许可；老系统整个关掉
            if (Build.VERSION.SDK_INT >= 34 && proj != null) {
                try { vd?.surface = null } catch (_: Throwable) {}
                reader?.close()
                reader = null
            } else {
                drop()
            }
            done(s, e)
        }
        val m = real(ctx)
        val (w, h) = fit(m.widthPixels, m.heightPixels, side)
        val dpi = maxOf(120, m.densityDpi * w / maxOf(1, m.widthPixels))
        val r: ImageReader
        try {
            r = ImageReader.newInstance(w, h, PixelFormat.RGBA_8888, 2)
            reader = r
            val p = proj ?: open() ?: return end(null, "again")
            val v = vd
            if (v == null) {
                vd = p.createVirtualDisplay(
                    "miaozai-look", w, h, dpi,
                    DisplayManager.VIRTUAL_DISPLAY_FLAG_AUTO_MIRROR, r.surface, null, main,
                )
            } else {
                if (size != w to h) v.resize(w, h, dpi)
                v.surface = r.surface
            }
            size = w to h
        } catch (e: SecurityException) {
            drop()
            data = null
            return end(null, "again")
        } catch (e: IllegalStateException) {
            drop()
            data = null
            return end(null, "again")
        } catch (e: Throwable) {
            return end(null, "截屏没开起来：${e.message ?: e.javaClass.simpleName}")
        }
        val t0 = SystemClock.elapsedRealtime()
        var black: Bitmap? = null
        // 头一两帧在有的机器上是黑的：看到不黑的马上要，一直黑到 900 毫秒才当它真是黑的
        val poll = object : Runnable {
            override fun run() {
                if (ended) return
                val past = SystemClock.elapsedRealtime() - t0
                val b = try {
                    r.acquireLatestImage()?.use(::toBitmap)
                } catch (e: Throwable) {
                    return end(null, "截下来的画面读不出来：${e.message ?: e.javaClass.simpleName}")
                }
                if (b != null) {
                    if (!isBlack(b)) return pack(b, max, false, ::end)
                    black?.recycle()
                    black = b
                }
                val k = black
                if (k != null && past > 900) return pack(k, max, true, ::end)
                if (past > 3000) return end(null, "等了三秒也没等到画面，再点一次试试")
                main.postDelayed(this, 30)
            }
        }
        main.postDelayed(poll, 30)
    }

    private fun pack(b: Bitmap, max: Int, black: Boolean, end: (Shot?, String?) -> Unit) {
        Thread {
            val s = try {
                Shot(jpeg(b, max), b.width, b.height, black)
            } catch (e: Throwable) {
                null
            }
            b.recycle()
            main.post { end(s, if (s == null) "图压不出来，再点一次试试" else null) }
        }.start()
    }

    private fun open(): MediaProjection? {
        val d = data ?: return null
        val m = ctx.getSystemService(Context.MEDIA_PROJECTION_SERVICE) as MediaProjectionManager
        val p = m.getMediaProjection(code, if (Build.VERSION.SDK_INT >= 34) d else Intent(d)) ?: return null
        if (Build.VERSION.SDK_INT >= 34) data = null // 只能用一次
        p.registerCallback(gone, main)
        proj = p
        return p
    }

    /** 每行末尾可能有补的空字节，去掉 */
    private fun toBitmap(i: Image): Bitmap {
        val p = i.planes[0]
        val full = Bitmap.createBitmap(p.rowStride / p.pixelStride, i.height, Bitmap.Config.ARGB_8888)
        p.buffer.rewind()
        full.copyPixelsFromBuffer(p.buffer)
        if (full.width == i.width) return full
        val cut = Bitmap.createBitmap(full, 0, 0, i.width, i.height)
        full.recycle()
        return cut
    }

    /** 关掉这次截屏（老系统上同意还留着） */
    private fun drop() {
        try { vd?.release() } catch (_: Throwable) {}
        vd = null
        try { reader?.close() } catch (_: Throwable) {}
        reader = null
        val p = proj
        proj = null
        try {
            p?.unregisterCallback(gone)
            p?.stop()
        } catch (_: Throwable) {}
    }

    /** 连同意一起还回去，下次重新问 */
    fun close() {
        drop()
        data = null
        code = 0
    }
}
