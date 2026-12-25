package com.xiuzhu.bili_helper

// 陪刷的窗口本身：一个能拖的小球，点开是一块面板。里面画什么由 Flutter 管（lib/float_main.dart），
// 这里只管窗口：放哪儿、多大、谁接手指、什么时候能打字。
//
// 参考：flutter_overlay_window（MIT）用第二个 Flutter 引擎画悬浮窗、FLAG_NOT_FOCUSABLE 换来换去；
//      EverTranslator（GPL-3.0）小球吸边。代码自己写，两边都没有整段抄。
// 只用安卓自带的东西，安卓 7 到 16、鸿蒙 4 及以下都是同一份。

import android.animation.ValueAnimator
import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.PixelFormat
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.view.Gravity
import android.view.HapticFeedbackConstants
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration
import android.view.WindowManager
import android.view.WindowManager.LayoutParams
import android.view.animation.DecelerateInterpolator
import android.widget.FrameLayout
import kotlin.math.abs
import kotlin.math.hypot

/** 三种样子 */
enum class FloatMode { BALL, STRIP, PANEL }

@SuppressLint("ViewConstructor")
class FloatWindow(
    private val ctx: Context,
    private val content: View,
    private val cb: Callback,
) {
    interface Callback {
        /** 样子变了、换边了，告诉 Flutter 那头 */
        fun onMode(m: FloatMode, left: Boolean)

        /** 点了外面、按了返回：不打字了 */
        fun onBlur()

        /** 长按小球：直接看一眼 */
        fun onHold()
    }

    companion object {
        const val BALL = 60
        const val STRIP_W = 232
        const val STRIP_H = 104
        const val HEAD = 48

        fun type(): Int = if (Build.VERSION.SDK_INT >= 26) {
            LayoutParams.TYPE_APPLICATION_OVERLAY
        } else {
            @Suppress("DEPRECATION") LayoutParams.TYPE_PHONE
        }

        /** 面板多大（像素）：竖屏占不到六成高，横屏（全屏看视频）尽量矮、贴边 */
        fun panel(sw: Int, sh: Int, d: Float): Pair<Int, Int> {
            val wide = sw > sh
            val w = minOf((324 * d).toInt(), sw - (24 * d).toInt())
            val h = if (wide) minOf((420 * d).toInt(), sh - (24 * d).toInt())
            else minOf((440 * d).toInt(), (sh * 0.58f).toInt())
            return w to h
        }
    }

    private val wm = ctx.getSystemService(Context.WINDOW_SERVICE) as WindowManager
    private val main = Handler(Looper.getMainLooper())
    private val d: Float get() = ctx.resources.displayMetrics.density
    private fun dp(v: Int) = (v * d).toInt()
    private val slop = ViewConfiguration.get(ctx).scaledTouchSlop

    var mode = FloatMode.BALL
        private set

    /** 小球靠左还是靠右 */
    var left = false
        private set
    var shown = false
        private set

    /** 小球的位置（左上角）。面板、小条都从它算，收回来还在原地 */
    private var bx = 0
    private var by = 0
    private var sw = 0
    private var sh = 0
    private var typing = false
    private var px = 0
    private var py = 0
    private var moved = false

    @Suppress("DEPRECATION")
    private val flags = LayoutParams.FLAG_NOT_FOCUSABLE or
        LayoutParams.FLAG_NOT_TOUCH_MODAL or
        LayoutParams.FLAG_WATCH_OUTSIDE_TOUCH or
        LayoutParams.FLAG_LAYOUT_IN_SCREEN or
        LayoutParams.FLAG_HARDWARE_ACCELERATED

    val lp = LayoutParams(0, 0, type(), flags, PixelFormat.TRANSLUCENT).apply {
        gravity = Gravity.TOP or Gravity.LEFT
        softInputMode = LayoutParams.SOFT_INPUT_ADJUST_NOTHING
        title = "喵载陪刷"
        if (Build.VERSION.SDK_INT >= 28) {
            layoutInDisplayCutoutMode = LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
        }
    }

    private val box = Box(ctx).apply {
        addView(content, FrameLayout.LayoutParams(-1, -1))
    }
    val view: View get() = box

    private fun measure() {
        val m = ScreenEye.real(ctx)
        sw = m.widthPixels
        sh = m.heightPixels
    }

    /** 返回空串 = 出来了 */
    fun show(): String {
        measure()
        by = (sh * 0.38f).toInt()
        bx = sw - dp(BALL) - dp(4)
        left = false
        place()
        return try {
            wm.addView(box, lp)
            shown = true
            ""
        } catch (e: Throwable) {
            e.message ?: e.javaClass.simpleName
        }
    }

    fun remove() {
        anim?.cancel()
        flash?.let { try { wm.removeViewImmediate(it) } catch (_: Throwable) {} }
        flash = null
        if (!shown) return
        shown = false
        try { wm.removeViewImmediate(box) } catch (_: Throwable) {}
        box.removeAllViews()
    }

    fun setMode(m: FloatMode) {
        if (mode == m) return
        anim?.cancel()
        mode = m
        moved = false
        if (m != FloatMode.PANEL) typeOff()
        place()
        update()
        cb.onMode(m, left)
    }

    /** 按现在的样子算大小和位置 */
    private fun place() {
        val b = dp(BALL)
        val top = dp(28)
        bx = bx.coerceIn(0, maxOf(0, sw - b))
        by = by.coerceIn(top, maxOf(top, sh - b - dp(24)))
        when (mode) {
            FloatMode.BALL -> {
                lp.width = b
                lp.height = b
                lp.x = bx
                lp.y = by
            }
            FloatMode.STRIP -> {
                lp.width = minOf(dp(STRIP_W) + b, sw - dp(8))
                lp.height = dp(STRIP_H)
                lp.x = if (left) bx else bx + b - lp.width
                lp.y = by.coerceAtMost(maxOf(top, sh - lp.height - dp(24)))
            }
            FloatMode.PANEL -> {
                val (w, h) = panel(sw, sh, d)
                lp.width = w
                // 打字的时候键盘要占下面一半，面板矮一点、挪到上面去
                lp.height = if (typing) minOf(h, (sh * 0.46f).toInt()) else h
                if (!moved) {
                    px = if (left) dp(8) else sw - w - dp(8)
                    py = by - dp(20)
                }
                px = px.coerceIn(0, maxOf(0, sw - w))
                val low = if (sw > sh) dp(8) else dp(28)
                py = py.coerceIn(low, maxOf(low, sh - h - dp(8)))
                lp.x = px
                lp.y = if (typing) minOf(py, low + dp(8)) else py
            }
        }
    }

    private fun update() {
        if (!shown) return
        try { wm.updateViewLayout(box, lp) } catch (_: Throwable) {}
    }

    /** 转屏、折叠屏展开：按比例挪过去，别跑到屏幕外面 */
    fun screenChanged() {
        val ow = sw
        val oh = sh
        measure()
        if (ow == sw && oh == sh) return
        by = if (oh > 0) by * sh / oh else by
        bx = if (left) dp(4) else sw - dp(BALL) - dp(4)
        moved = false
        place()
        update()
    }

    // ---------------- 打字 ----------------

    private var onReady: ((Boolean) -> Unit)? = null

    /** 要打字了：把窗口改成能拿焦点的，等系统真给了焦点再回话 */
    fun typeOn(done: (Boolean) -> Unit) {
        if (!shown || mode != FloatMode.PANEL) return done(false)
        if (typing && box.hasWindowFocus()) return done(true)
        typing = true
        onReady?.invoke(false)
        onReady = done
        lp.flags = lp.flags and LayoutParams.FLAG_NOT_FOCUSABLE.inv()
        place()
        update()
        if (box.hasWindowFocus()) return focused()
        // 有的系统不报焦点变化，等半秒就当有了
        main.postDelayed({ focused() }, 500)
    }

    private fun focused() {
        val f = onReady ?: return
        onReady = null
        content.isFocusableInTouchMode = true
        content.requestFocus()
        f(true)
    }

    fun typeOff() {
        if (!typing) return
        typing = false
        onReady?.invoke(false)
        onReady = null
        lp.flags = lp.flags or LayoutParams.FLAG_NOT_FOCUSABLE
        content.clearFocus()
        place()
        update()
        cb.onBlur()
    }

    // ---------------- 看一眼的时候 ----------------

    /** 自己占着屏幕哪一块：自动看屏时把这块涂掉，不让它看见自己说的话 */
    fun rect(): android.graphics.Rect? {
        if (!shown) return null
        val at = IntArray(2)
        box.getLocationOnScreen(at)
        val w = if (box.width > 0) box.width else lp.width
        val h = if (box.height > 0) box.height else lp.height
        return android.graphics.Rect(at[0], at[1], at[0] + w, at[1] + h)
    }

    /** 截屏前先藏起来，不然看到的全是自己 */
    fun hide(on: Boolean) {
        lp.alpha = if (on) 0f else 1f
        update()
    }

    private var flash: View? = null

    /** 看完了：整个屏幕边上亮一圈绿的，收成小球的时候也看得见 */
    fun flash() {
        if (!shown || flash != null) return
        val v = Edge(ctx, 3 * d)
        val p = LayoutParams(
            -1, -1, type(),
            LayoutParams.FLAG_NOT_FOCUSABLE or LayoutParams.FLAG_NOT_TOUCHABLE or
                LayoutParams.FLAG_LAYOUT_IN_SCREEN or LayoutParams.FLAG_LAYOUT_NO_LIMITS,
            PixelFormat.TRANSLUCENT,
        )
        p.alpha = 0.8f // 安卓 12+：盖在别人上面又不接手指的窗口，太实了会把底下的点按挡掉
        try { wm.addView(v, p) } catch (_: Throwable) { return }
        flash = v
        main.postDelayed({
            if (flash === v) {
                flash = null
                try { wm.removeViewImmediate(v) } catch (_: Throwable) {}
            }
        }, 420)
    }

    private class Edge(ctx: Context, private val w: Float) : View(ctx) {
        private val p = Paint().apply {
            style = Paint.Style.STROKE
            strokeWidth = w * 2
            color = Color.rgb(0x1F, 0x94, 0x68)
        }

        override fun onDraw(c: Canvas) = c.drawRect(0f, 0f, width.toFloat(), height.toFloat(), p)
    }

    // ---------------- 手指 ----------------

    private var anim: ValueAnimator? = null

    /** 小球松手后吸到最近的边上 */
    private fun snap() {
        val b = dp(BALL)
        left = bx + b / 2 < sw / 2
        val to = if (left) dp(4) else sw - b - dp(4)
        val from = bx
        anim?.cancel()
        anim = ValueAnimator.ofFloat(0f, 1f).apply {
            duration = 200
            interpolator = DecelerateInterpolator()
            addUpdateListener {
                bx = from + ((to - from) * (it.animatedValue as Float)).toInt()
                place()
                update()
            }
            start()
        }
        cb.onMode(mode, left)
    }

    /**
     * 小球、小条：手指全归我（点开、拖、长按）。面板：只有标题栏那一条横着拖才归我，
     * 别的都原样交给 Flutter
     */
    private inner class Box(c: Context) : FrameLayout(c) {
        private var dx = 0f
        private var dy = 0f
        private var ox = 0
        private var oy = 0
        private var drag = false
        private var head = false
        private var held = false
        private val hold = Runnable {
            held = true
            performHapticFeedback(HapticFeedbackConstants.LONG_PRESS)
            cb.onHold()
        }

        private fun down(e: MotionEvent) {
            anim?.cancel()
            dx = e.rawX
            dy = e.rawY
            drag = false
            held = false
            head = mode == FloatMode.PANEL && e.y <= dp(HEAD)
            ox = if (mode == FloatMode.PANEL) lp.x else bx
            oy = if (mode == FloatMode.PANEL) lp.y else by
        }

        private fun far(e: MotionEvent) = hypot(e.rawX - dx, e.rawY - dy) > slop

        override fun onInterceptTouchEvent(e: MotionEvent): Boolean {
            if (mode != FloatMode.PANEL) return true
            when (e.actionMasked) {
                MotionEvent.ACTION_DOWN -> down(e)
                MotionEvent.ACTION_MOVE -> if (head && far(e)) {
                    drag = true
                    return true
                }
            }
            return false
        }

        @SuppressLint("ClickableViewAccessibility")
        override fun onTouchEvent(e: MotionEvent): Boolean {
            when (e.actionMasked) {
                MotionEvent.ACTION_OUTSIDE -> {
                    typeOff() // 点了外面：键盘还给底下的 App
                    return false
                }
                MotionEvent.ACTION_DOWN -> {
                    down(e)
                    if (mode != FloatMode.PANEL) postDelayed(hold, 450)
                }
                MotionEvent.ACTION_MOVE -> {
                    if (!drag && !held && far(e)) {
                        drag = true
                        removeCallbacks(hold)
                    }
                    if (drag) {
                        val x = ox + (e.rawX - dx).toInt()
                        val y = oy + (e.rawY - dy).toInt()
                        if (mode == FloatMode.PANEL) {
                            moved = true
                            px = x
                            py = y
                        } else {
                            bx = x
                            by = y
                        }
                        place()
                        update()
                    }
                }
                MotionEvent.ACTION_UP -> {
                    removeCallbacks(hold)
                    if (mode != FloatMode.PANEL) {
                        if (drag) snap() else if (!held) {
                            performClick()
                            setMode(FloatMode.PANEL)
                        }
                    } else if (drag) {
                        // 面板拖到哪边，收起来小球就在哪边
                        this@FloatWindow.left = px + lp.width / 2 < sw / 2
                        bx = if (this@FloatWindow.left) dp(4) else sw - dp(BALL) - dp(4)
                        by = py + dp(20)
                    }
                }
                MotionEvent.ACTION_CANCEL -> removeCallbacks(hold)
            }
            return true
        }

        override fun dispatchKeyEvent(e: KeyEvent): Boolean {
            if (e.keyCode == KeyEvent.KEYCODE_BACK) {
                if (e.action == KeyEvent.ACTION_UP) typeOff()
                return true
            }
            return super.dispatchKeyEvent(e)
        }

        override fun onWindowFocusChanged(on: Boolean) {
            super.onWindowFocusChanged(on)
            if (on && typing) focused()
        }
    }
}
