package com.xiuzhu.bili_helper

// 陪刷「看一眼」：截一张当前屏幕，缩小，压成 JPEG，交回去。不写文件。
//
// 系统的规矩（官方文档 https://developer.android.com/media/grow/media-projection）：
//  - 截屏一定要用户在系统弹的框里点同意
//  - 安卓 13 及以下：点过一次的同意可以留着再用，所以每看完一眼就把截屏整个关掉
//  - 安卓 14+：同意一次只能开一次，关了就得重新问。所以留着那次许可、把画面出口拔掉（surface = null），
//    不看的时候一帧都不出；系统自己的「正在共享屏幕」小图标会一直亮着，直到点「忘掉」或者关掉陪刷
//
// 「自动看屏」（开发者选项里，默认关）也在这里，见下面 watch：每秒一张，先在手机里比，
// 上面要了才压成 JPEG。画面出口只在要那一帧的时候接上，平时拔掉，不会一秒画六十帧。
//
// 思路参考：EverTranslator（GPL-3.0，firemaples）把截屏许可留在内存里反复用；代码自己写。

import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.PixelFormat
import android.graphics.Rect
import android.hardware.display.DisplayManager
import android.hardware.display.VirtualDisplay
import android.media.Image
import android.media.ImageReader
import android.media.projection.MediaProjection
import android.media.projection.MediaProjectionConfig
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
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

        /** 自己的窗口涂成这个灰：模型知道别管它，指纹里算 0（不比） */
        val VEIL = Color.rgb(127, 127, 127)

        /**
         * 缩成 [cols]×[rows] 个灰点，用来看画面换没换。每格抽 16 个点平均；
         * 1~255 是亮度，0 = 这格被自己的窗口 [own] 挡了一半以上，不比
         */
        fun sig(b: Bitmap, cols: Int, rows: Int, own: Rect?): ByteArray {
            val out = ByteArray(cols * rows)
            val px = IntArray(b.width)
            // 一行一行读，比一个点一个点问快得多
            val sum = IntArray(cols)
            val n = IntArray(cols)
            for (r in 0 until rows) {
                sum.fill(0)
                n.fill(0)
                for (j in 0 until 4) {
                    val y = ((r + (j + 0.5f) / 4) * b.height / rows).toInt().coerceIn(0, b.height - 1)
                    b.getPixels(px, 0, b.width, 0, y, b.width, 1)
                    for (c in 0 until cols) for (i in 0 until 4) {
                        val x = ((c + (i + 0.5f) / 4) * b.width / cols).toInt().coerceIn(0, b.width - 1)
                        if (own != null && own.contains(x, y)) continue
                        val p = px[x]
                        sum[c] += (((p shr 16) and 255) * 77 + ((p shr 8) and 255) * 150 + (p and 255) * 29) shr 8
                        n[c]++
                    }
                }
                for (c in 0 until cols) {
                    out[r * cols + c] = if (n[c] < 8) 0 else (sum[c] / n[c]).coerceIn(1, 255).toByte()
                }
            }
            return out
        }

        /** 压到 [max] 字节以内：先降画质，还不行再缩小 */
        fun jpeg(src: Bitmap, max: Int): ByteArray {
            var b = src
            var q = 82
            while (true) {
                val o = ByteArrayOutputStream(256 * 1024)
                b.compress(Bitmap.CompressFormat.JPEG, q, o)
                if (max <= 0 || o.size() <= max || (q <= 50 && minOf(b.width, b.height) <= 240)) {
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
                    if (watching) endWatch("系统把看屏幕的许可收回去了，自动看停了")
                    onGone()
                }
            }
        }
    }

    // ---------------- 自动看屏：每秒一眼 ----------------

    /** 一秒一次的结果：[sig] 灰点；null = 这一秒没截（不在让看的 App 里） */
    class Peek(val sig: ByteArray?, val black: Boolean)

    class Watch(
        val every: Long,
        val side: Int,
        val cols: Int,
        val rows: Int,
        /** 自己的窗口占着屏幕哪一块 */
        val own: () -> Rect?,
        /** 现在让不让看 */
        val allow: () -> Boolean,
        val seen: (Peek) -> Unit,
        /** 自己断了，说一句为什么 */
        val ended: (String) -> Unit,
    )

    private var w: Watch? = null
    val watching: Boolean get() = w != null
    private var hand: HandlerThread? = null
    private var worker: Handler? = null
    private var wr: ImageReader? = null

    /** 接上出口等画面、或者正在后面算灰点 */
    private var peeking = false
    private var misses = 0

    /** 有的机器拔掉再接上不给画面：那就一直接着，只是费点电 */
    private var pinned = false

    /** 刚才那一眼；中间留的小图，最多两张 */
    private var now: Bitmap? = null
    private val kept = ArrayDeque<Bitmap>()

    private val beat = object : Runnable {
        override fun run() {
            val x = w ?: return
            main.postDelayed(this, x.every)
            if (peeking || busy) return
            if (!x.allow()) {
                forget()
                x.seen(Peek(null, false))
                return
            }
            peek(x)
        }
    }

    /** 开始。要先 [ready]，安卓 10+ 前台服务也要先转好类型。返回空串 = 开始了；"again" = 许可过期了 */
    fun watch(x: Watch): String {
        stopWatch()
        try {
            if (proj == null && open() == null) return "again"
        } catch (e: SecurityException) {
            drop()
            data = null
            return "again"
        } catch (e: IllegalStateException) {
            drop()
            data = null
            return "again"
        }
        w = x
        misses = 0
        pinned = false
        val t = HandlerThread("miaozai-watch", android.os.Process.THREAD_PRIORITY_BACKGROUND)
        t.start()
        hand = t
        worker = Handler(t.looper)
        main.post(beat)
        return ""
    }

    private fun peek(x: Watch) {
        val m = real(ctx)
        val (pw, ph) = fit(m.widthPixels, m.heightPixels, x.side)
        val r: ImageReader
        try {
            var q = wr
            if (q == null || q.width != pw || q.height != ph) {
                try { vd?.surface = null } catch (_: Throwable) {}
                q?.close()
                q = ImageReader.newInstance(pw, ph, PixelFormat.RGBA_8888, 2)
                wr = q
            }
            r = q
            // 上一秒剩下的先倒掉，要的是现在这一帧
            r.acquireLatestImage()?.close()
            val p = proj ?: return endWatch("看屏幕的许可没了，自动看停了")
            val dpi = maxOf(120, m.densityDpi * pw / maxOf(1, m.widthPixels))
            val v = vd
            if (v == null) {
                vd = p.createVirtualDisplay(
                    "miaozai-watch", pw, ph, dpi,
                    DisplayManager.VIRTUAL_DISPLAY_FLAG_AUTO_MIRROR, r.surface, null, main,
                )
            } else {
                if (size != pw to ph) v.resize(pw, ph, dpi)
                v.surface = r.surface
            }
            size = pw to ph
        } catch (e: Throwable) {
            return endWatch("截屏断了：${e.message ?: e.javaClass.simpleName}")
        }
        peeking = true
        val t0 = SystemClock.elapsedRealtime()
        val poll = object : Runnable {
            override fun run() {
                if (w !== x) {
                    peeking = false
                    return
                }
                val i = try {
                    r.acquireLatestImage()
                } catch (e: Throwable) {
                    null
                }
                if (i == null) {
                    if (SystemClock.elapsedRealtime() - t0 < 600) {
                        main.postDelayed(this, 25)
                        return
                    }
                    peeking = false
                    unplug()
                    // 一直接着的时候没有新帧 = 画面没动，拿上一张算
                    if (pinned && now != null) return x.seen(Peek(last, false))
                    if (++misses == 3) pinned = true
                    if (misses > 8) endWatch("看不到画面，自动看停了。这台机器可能不让一直看")
                    return
                }
                misses = 0
                unplug()
                val own = x.own()?.let { o ->
                    Rect(
                        o.left * pw / maxOf(1, m.widthPixels), o.top * ph / maxOf(1, m.heightPixels),
                        o.right * pw / maxOf(1, m.widthPixels), o.bottom * ph / maxOf(1, m.heightPixels),
                    )
                }
                worker?.post {
                    val got = try {
                        val b = i.use(::toBitmap)
                        val dark = isBlack(b)
                        if (own != null) Canvas(b).drawRect(own, Paint().apply { color = VEIL })
                        Triple(b, dark, if (dark) ByteArray(0) else sig(b, x.cols, x.rows, own))
                    } catch (_: Throwable) {
                        null
                    }
                    main.post {
                        peeking = false
                        if (w !== x) {
                            got?.first?.recycle()
                        } else if (got != null) {
                            // 黑的不留：没什么好发的
                            now?.recycle()
                            now = null
                            if (got.second) got.first.recycle() else now = got.first
                            last = got.third
                            x.seen(Peek(got.third, got.second))
                        }
                    }
                }
            }
        }
        main.postDelayed(poll, 25)
    }

    private var last = ByteArray(0)

    private fun unplug() {
        if (pinned || busy) return
        try { vd?.surface = null } catch (_: Throwable) {}
    }

    /** 把刚才那一眼留一张小的 */
    fun keep() {
        val b = now ?: return
        kept.addLast(Bitmap.createScaledBitmap(b, maxOf(2, b.width / 2), maxOf(2, b.height / 2), true))
        while (kept.size > 2) kept.removeFirst().recycle()
    }

    /** 取走留着的小图和现在这张，压好从 [done] 回（主线程） */
    fun take(max: Int, done: (List<Shot>) -> Unit) {
        val h = worker
        val b = now
        if (h == null || b == null) return done(emptyList())
        val all = kept.toList() + b.copy(Bitmap.Config.ARGB_8888, false)
        kept.clear()
        h.post {
            val out = all.map { p ->
                val s = Shot(jpeg(p, max), p.width, p.height, false)
                p.recycle()
                s
            }
            main.post { done(if (watching) out else emptyList()) }
        }
    }

    /** 图全扔掉（切到别的 App、停下来） */
    private fun forget() {
        now?.recycle()
        now = null
        kept.forEach { it.recycle() }
        kept.clear()
        last = ByteArray(0)
    }

    private fun endWatch(why: String) {
        val x = w
        stopWatch()
        x?.ended?.invoke(why)
    }

    /** 停下。许可还留着，要还就再 [close] */
    fun stopWatch() {
        w = null
        main.removeCallbacks(beat)
        peeking = false
        try { if (!busy) vd?.surface = null } catch (_: Throwable) {}
        // 后面那条线手上的活干完再关，别把正在读的画面抽走
        val r = wr
        wr = null
        val h = worker
        worker = null
        if (h != null) h.post { try { r?.close() } catch (_: Throwable) {} } else r?.close()
        hand?.quitSafely()
        hand = null
        forget()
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
            // 安卓 14+ 只拔掉画面出口，留着许可；老系统整个关掉。自动看着的时候都留着
            if ((Build.VERSION.SDK_INT >= 34 || watching) && proj != null) {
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
        size = 0 to 0
        try {
            p?.unregisterCallback(gone)
            p?.stop()
        } catch (_: Throwable) {}
    }

    /** 连同意一起还回去，下次重新问 */
    fun close() {
        stopWatch()
        drop()
        data = null
        code = 0
    }
}
