package com.xiuzhu.bili_helper

// 陪刷的前台服务和总机。
//
// 主界面那个引擎（Talk，聊天、联网、存记录都在那边）⇄ FloatHub ⇄ 悬浮窗里的引擎（只画画，什么插件都没有）
// 服务只管：窗口在不在、通知栏那条、截屏许可、麦克风。通知一直在，点「关掉」什么都停。
//
// 前台服务的类型是一步步加的（安卓 14+ 每种都要先有对应的权限，不然系统直接让 App 崩）：
//   窗口 specialUse → 给了麦克风权限再加 microphone → 点了同意截屏再加 mediaProjection

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.content.res.Configuration
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.provider.Settings
import io.flutter.FlutterInjector
import io.flutter.embedding.android.FlutterTextureView
import io.flutter.embedding.android.FlutterView
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

object FloatHub {
    const val CH = "bili_helper/float"
    private val handler = Handler(Looper.getMainLooper())
    private var app: Context? = null
    private var main: MethodChannel? = null
    var svc: FloatService? = null

    /** 悬浮窗没开着时，「AI 对话」里念回答用的喇叭。只放声音，不录音 */
    private var mouth: FloatEar? = null
    val on: Boolean get() = svc != null

    /** 从快捷开关点进来的：主界面准备好了来取 */
    var wantStart = false

    /** 最近一份要显示的东西，悬浮窗那头晚到了也拿得到 */
    var vm: String = "{}"

    /** 有谁在等：权限、截屏同意、服务起来 */
    private var waitMic: ((Boolean) -> Unit)? = null
    private var waitEye: ((String?) -> Unit)? = null
    private var waitOpen: MethodChannel.Result? = null

    /** 主界面，只用来退到后面 */
    private var act = java.lang.ref.WeakReference<android.app.Activity>(null)

    fun attach(ctx: android.app.Activity, m: BinaryMessenger) {
        app = ctx.applicationContext
        act = java.lang.ref.WeakReference(ctx)
        main = MethodChannel(m, CH).apply { setMethodCallHandler(::onMain) }
    }

    fun tell(method: String, arg: Any? = null) {
        main?.invokeMethod(method, arg)
    }

    fun pushStart() {
        wantStart = true
        tell("start")
    }

    /** 安卓 8 有个老毛病：刚给完权限，系统还说没给，要过一阵才改口。真放一个看不见的试试 */
    fun overlayOk(c: Context): Boolean {
        if (Settings.canDrawOverlays(c)) return true
        if (Build.VERSION.SDK_INT !in 26..27) return false
        val wm = c.getSystemService(Context.WINDOW_SERVICE) as android.view.WindowManager
        val v = android.view.View(c)
        return try {
            wm.addView(
                v,
                android.view.WindowManager.LayoutParams(
                    0, 0, FloatWindow.type(),
                    android.view.WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE or
                        android.view.WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE,
                    android.graphics.PixelFormat.TRANSPARENT,
                ),
            )
            wm.removeViewImmediate(v)
            true
        } catch (_: Throwable) {
            false
        }
    }

    fun micOk(c: Context) =
        c.checkSelfPermission(android.Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED

    private fun onMain(call: MethodCall, r: MethodChannel.Result) {
        val c = app ?: return r.error("gone", "没有界面", null)
        val s = svc
        try {
            when (call.method) {
                "state" -> r.success(
                    mapOf(
                        "sdk" to Build.VERSION.SDK_INT,
                        "brand" to "${Build.BRAND} ${Build.MANUFACTURER}".lowercase(),
                        "overlay" to overlayOk(c),
                        "mic" to micOk(c),
                        "on" to on,
                        "hear" to android.speech.SpeechRecognizer.isRecognitionAvailable(c),
                        "bili" to (biliIntent(c) != null),
                        "usage" to FrontApp.ok(c),
                    )
                )
                "overlay" -> r.success(FloatAsk.overlayPage(c))
                "popup" -> r.success(FloatAsk.popupPage(c))
                "usage" -> r.success(FloatAsk.usagePage(c))
                "askMic" -> askMic(c) { r.success(it) }
                "bili" -> {
                    val i = biliIntent(c)
                    if (i != null) c.startActivity(i)
                    r.success(i != null)
                }
                "back" -> r.success(act.get()?.moveTaskToBack(true) ?: false)
                "takeStart" -> {
                    r.success(wantStart)
                    wantStart = false
                }
                "open" -> {
                    vm = call.argument<String>("vm") ?: "{}"
                    if (on) return r.success("")
                    if (!overlayOk(c)) return r.success("还没有悬浮窗权限")
                    waitOpen?.success("又点了一次")
                    waitOpen = r
                    try {
                        val i = Intent(c, FloatService::class.java)
                        if (Build.VERSION.SDK_INT >= 26) c.startForegroundService(i) else c.startService(i)
                    } catch (e: Exception) {
                        opened("系统不让起悬浮窗：${e.message ?: e.javaClass.simpleName}")
                    }
                }
                "close" -> {
                    s?.quit()
                    r.success(true)
                }
                "show" -> {
                    vm = call.arguments as? String ?: "{}"
                    s?.ui?.invokeMethod("vm", vm)
                    r.success(null)
                }
                "tail", "lite" -> {
                    s?.ui?.invokeMethod(call.method, call.arguments)
                    r.success(null)
                }
                "look" -> {
                    if (s == null) return r.error("off", "陪刷没开着", null)
                    s.look(call.argument<Int>("side") ?: 720, call.argument<Int>("max") ?: 0, r)
                }
                "unlook" -> {
                    s?.unlook()
                    r.success(null)
                }
                "watchOn" -> {
                    if (s == null) return r.error("off", "陪刷没开着", null)
                    s.watch(
                        call.argument<Int>("side") ?: 540,
                        call.argument<Boolean>("only") != false,
                        call.argument<Int>("cols") ?: 18,
                        call.argument<Int>("rows") ?: 32,
                        r,
                    )
                }
                "watchKeep" -> {
                    s?.keep()
                    r.success(null)
                }
                "watchTake" -> {
                    if (s == null) return r.success(emptyList<Any>())
                    s.take(call.arguments as? Int ?: 0, r)
                }
                "watchOff" -> {
                    s?.unwatch(null)
                    r.success(null)
                }
                "micOpen" -> {
                    if (s == null) return r.error("off", "陪刷没开着", null)
                    askMic(c) { ok ->
                        if (!ok) return@askMic r.error("mic", "没给麦克风权限，听不到你说话。再点一次会重新问你；要是不问了，去 设置 → 应用 → 喵载 → 权限 里打开麦克风", null)
                        s.types()
                        val e = s.ear.micOpen(
                            call.argument<Int>("rate") ?: 16000,
                            call.argument<Boolean>("echo") == true,
                            call.argument<Boolean>("hush") != false,
                            { tell("pcm", it) },
                            { tell("micDead") },
                        )
                        s.note()
                        if (e.isEmpty()) r.success(null) else r.error("mic", e, null)
                    }
                }
                "micClose" -> {
                    s?.ear?.micClose()
                    s?.note()
                    r.success(null)
                }
                "canHear" -> r.success(s?.ear?.canHear() == true)
                "hear" -> {
                    if (s == null) return r.error("off", "陪刷没开着", null)
                    askMic(c) { ok ->
                        if (!ok) return@askMic r.error("mic", "没给麦克风权限，听不到你说话。再点一次会重新问你；要是不问了，去 设置 → 应用 → 喵载 → 权限 里打开麦克风", null)
                        s.types()
                        s.ear.hear(
                            call.argument<Boolean>("hush") != false,
                            { tell("half", it) },
                            { tell("level", it.toDouble()) },
                        ) { t, e ->
                            s.note()
                            if (e == null) r.success(t) else r.error("hear", e, null)
                        }
                        s.note()
                    }
                }
                "hearStop" -> {
                    s?.ear?.hearStop(call.arguments == true)
                    r.success(null)
                }
                "play" -> {
                    val e = s?.ear ?: mouth ?: FloatEar(c).also { mouth = it }
                    e.play(call.argument<ByteArray>("pcm") ?: ByteArray(0), call.argument<Int>("rate") ?: 24000)
                    r.success(null)
                }
                "playStop" -> {
                    s?.ear?.playStop()
                    mouth?.playStop()
                    r.success(null)
                }
                "playLeft" -> r.success(maxOf(s?.ear?.playLeft() ?: 0, mouth?.playLeft() ?: 0))
                "say" -> {
                    SysTts.say(c, call.arguments as? String ?: "")
                    r.success(null)
                }
                "sayStop" -> {
                    SysTts.hush()
                    r.success(null)
                }
                "saying" -> r.success(SysTts.busy())
                else -> r.notImplemented()
            }
        } catch (e: Throwable) {
            r.error("float", e.message ?: e.javaClass.simpleName, null)
        }
    }

    private fun biliIntent(c: Context): Intent? {
        for (p in listOf("tv.danmaku.bili", "com.bilibili.app.in", "tv.danmaku.bilibilihd", "com.bilibili.app.blue")) {
            c.packageManager.getLaunchIntentForPackage(p)?.let { return it.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK) }
        }
        return null
    }

    // ---------------- 问用户要权限 ----------------

    private fun askMic(c: Context, done: (Boolean) -> Unit) {
        if (micOk(c)) return done(true)
        waitMic?.invoke(false)
        waitMic = done
        FloatAsk.go(c, FloatAsk.MIC) { if (waitMic === done) micDone(false) }
    }

    fun micDone(ok: Boolean) {
        val f = waitMic ?: return
        waitMic = null
        f(ok)
    }

    /** null = 同意了；空串 = 用户没同意；别的 = 出了什么事 */
    fun askEye(c: Context, done: (String?) -> Unit) {
        waitEye?.invoke("")
        waitEye = done
        FloatAsk.go(c, FloatAsk.EYE) {
            if (waitEye === done) {
                eyeDone("系统没让我弹出询问框。点一下通知栏里喵载那条就能继续；想以后不用这样，去 设置 → 应用 → 喵载 → 权限，打开「后台弹出界面」")
            }
        }
    }

    fun eyeDone(why: String?) {
        val f = waitEye ?: return
        waitEye = null
        f(why)
    }

    fun opened(why: String) {
        val r = waitOpen ?: return
        waitOpen = null
        r.success(why)
    }

    fun closed() {
        opened("悬浮窗没开起来")
        micDone(false)
        eyeDone("")
        tell("closed")
    }

    fun post(ms: Long, f: () -> Unit) = handler.postDelayed(f, ms)
}

class FloatService : Service(), FloatWindow.Callback {
    companion object {
        private const val ID = 71
        private const val CHAN = "float"
        const val STOP = "com.xiuzhu.bili_helper.FLOAT_STOP"
        const val BLIND = "com.xiuzhu.bili_helper.FLOAT_BLIND"
    }

    private var engine: FlutterEngine? = null
    private var view: FlutterView? = null
    private var win: FloatWindow? = null
    var ui: MethodChannel? = null
        private set
    lateinit var ear: FloatEar
        private set
    private lateinit var eye: ScreenEye
    private var fgs = 0

    /** 询问框弹不出来时，通知栏那条变成「点我继续」 */
    private var stuck = false

    override fun onBind(i: Intent?): IBinder? = null

    override fun onCreate() {
        CrashCatcher.install(applicationContext)
        super.onCreate()
        ear = FloatEar(this)
        eye = ScreenEye(this) {
            types()
            FloatHub.tell("unlooked")
        }
    }

    override fun onStartCommand(i: Intent?, flags: Int, id: Int): Int {
        if (i?.action == STOP) {
            // 先转前台再停：安卓 8+ 起了服务不转前台会崩
            types()
            quit()
            return START_NOT_STICKY
        }
        if (i?.action == BLIND) {
            // 通知栏上的「别看了」：只停自动看，聊天还在
            types()
            unwatch("你在通知栏点了停，不看了")
            if (win == null) quit()
            return START_NOT_STICKY
        }
        if (!types()) {
            FloatHub.opened("系统不让起悬浮窗。回到喵载里再点一次")
            stopSelf()
            return START_NOT_STICKY
        }
        if (win == null) {
            val e = try {
                build()
            } catch (t: Throwable) {
                "悬浮窗画不出来：${t.message ?: t.javaClass.simpleName}"
            }
            if (e.isNotEmpty()) {
                FloatHub.opened(e)
                quit()
                return START_NOT_STICKY
            }
            FloatHub.svc = this
            com.ryanheise.audioservice.AudioServicePlugin.holdEngine(true)
            FloatHub.opened("")
        }
        return START_NOT_STICKY
    }

    private fun build(): String {
        val loader = FlutterInjector.instance().flutterLoader()
        loader.startInitialization(applicationContext)
        loader.ensureInitializationComplete(applicationContext, null)
        // 第三个参数 false：不带任何插件。带了的话 audio_service 会以为来了第二个主界面
        val e = FlutterEngine(this, null, false)
        engine = e
        ui = MethodChannel(e.dartExecutor.binaryMessenger, FloatHub.CH).apply { setMethodCallHandler(::onUi) }
        e.dartExecutor.executeDartEntrypoint(
            DartExecutor.DartEntrypoint(loader.findAppBundlePath(), "package:bili_helper/float_main.dart", "floatMain")
        )
        e.lifecycleChannel.appIsResumed()
        val tv = FlutterTextureView(this).apply { isOpaque = false }
        val v = FlutterView(this, tv)
        view = v
        v.attachToFlutterEngine(e)
        val w = FloatWindow(this, v, this)
        win = w
        return w.show().let { if (it.isEmpty()) "" else "系统不让放悬浮窗：$it" }
    }

    // ---------------- 悬浮窗那头按了什么 ----------------

    private fun onUi(call: MethodCall, r: MethodChannel.Result) {
        val w = win
        when (call.method) {
            "ready" -> r.success(
                mapOf("vm" to FloatHub.vm, "mode" to (w?.mode ?: FloatMode.BALL).name.lowercase(), "left" to (w?.left ?: false))
            )
            "act" -> {
                FloatHub.tell("act", call.arguments)
                r.success(null)
            }
            "mini" -> {
                w?.setMode(FloatMode.BALL)
                r.success(null)
            }
            "strip" -> {
                if (w != null && w.mode != FloatMode.PANEL) {
                    w.setMode(if (call.arguments == true) FloatMode.STRIP else FloatMode.BALL)
                }
                r.success(null)
            }
            "focus" -> if (call.arguments == true && w != null) {
                w.typeOn { r.success(it) }
            } else {
                w?.typeOff()
                r.success(true)
            }
            else -> r.notImplemented()
        }
    }

    override fun onMode(m: FloatMode, left: Boolean) {
        ui?.invokeMethod("mode", mapOf("mode" to m.name.lowercase(), "left" to left))
    }

    override fun onBlur() {
        ui?.invokeMethod("blur", null)
    }

    override fun onHold() {
        // 自动看着的时候长按 = 马上停。先在这边停，不等那头回话
        if (eye.watching) return unwatch("不看了，看屏幕的许可也还给系统了")
        FloatHub.tell("act", mapOf("a" to "hold", "arg" to ""))
    }

    // ---------------- 看一眼 ----------------

    fun look(side: Int, max: Int, r: MethodChannel.Result, again: Boolean = false) {
        if (!eye.ready) {
            stuck = false
            FloatHub.askEye(this) { why ->
                if (why == null) return@askEye look(side, max, r, true)
                if (why.isNotEmpty()) {
                    stuck = true
                    note()
                }
                r.error(if (why.isEmpty()) "no" else "eye", why.ifEmpty { "你没点同意，那我就不看" }, null)
            }
            return
        }
        stuck = false
        if (!types(eyeOn = true)) return r.error("eye", "系统不让开截屏，回到喵载里重新开一次陪刷", null)
        val w = win
        w?.hide(true)
        // 等窗口真的从屏幕上消失（两三帧）
        FloatHub.post(120) {
            eye.look(side, max) { s, e ->
                w?.hide(false)
                if (Build.VERSION.SDK_INT < 34 && !eye.watching) types()
                when {
                    s != null -> {
                        w?.flash()
                        ui?.invokeMethod("flash", null)
                        r.success(mapOf("jpg" to s.jpg, "w" to s.w, "h" to s.h, "black" to s.black))
                    }
                    // 同意过期了：重新问一次，再不行就不缠着了
                    e == "again" && !again -> {
                        eye.close()
                        look(side, max, r, true)
                    }
                    else -> r.error("eye", if (e == "again") "系统把看屏幕的许可收回去了，再点一次" else e, null)
                }
            }
        }
    }

    fun granted(code: Int, data: Intent) {
        eye.grant(code, data)
        // 安卓 10+：先把服务转成 mediaProjection 类型，才能真的开始截
        types(eyeOn = true)
    }

    fun unlook() {
        if (eye.watching) return
        eye.close()
        types()
    }

    // ---------------- 自动看屏（开发者选项里，默认关） ----------------

    /** 锁屏就停：没人在看了，亮屏以后也不会自己接着看 */
    private var dark: BroadcastReceiver? = null

    fun watch(side: Int, only: Boolean, cols: Int, rows: Int, r: MethodChannel.Result, again: Boolean = false) {
        if (only && !FrontApp.ok(this)) {
            return r.error("usage", "还没给「使用情况访问」权限，我不知道你在不在 B站。去 设置 → 开发者选项 → 自动看屏陪聊 里打开，或者改成什么都看", null)
        }
        if (!eye.ready) {
            stuck = false
            FloatHub.askEye(this) { why ->
                if (why == null) return@askEye watch(side, only, cols, rows, r, true)
                if (why.isNotEmpty()) {
                    stuck = true
                    note()
                }
                r.error(if (why.isEmpty()) "no" else "eye", why.ifEmpty { "你没点同意，那我就不看" }, null)
            }
            return
        }
        stuck = false
        if (!types(eyeOn = true)) return r.error("eye", "系统不让开截屏，回到喵载里重新开一次陪刷", null)
        val front = FrontApp(this)
        val e = eye.watch(
            ScreenEye.Watch(
                1000, side, cols, rows,
                own = { win?.rect() },
                allow = { !only || front.bili() },
                seen = { FloatHub.tell("seen", mapOf("sig" to it.sig, "away" to (it.sig == null), "black" to it.black)) },
                ended = { unwatch(it) },
            )
        )
        if (e == "again") {
            if (again) return r.error("eye", "系统把看屏幕的许可收回去了，再点一次", null)
            eye.close()
            return watch(side, only, cols, rows, r, true)
        }
        if (dark == null) {
            dark = object : BroadcastReceiver() {
                override fun onReceive(c: Context, i: Intent) = unwatch("锁屏了，自动看停了。想接着看再点一下")
            }.also { registerReceiver(it, IntentFilter(Intent.ACTION_SCREEN_OFF)) }
        }
        note()
        r.success(null)
    }

    fun keep() = eye.keep()

    fun take(max: Int, r: MethodChannel.Result) =
        eye.take(max) { l -> r.success(l.map { mapOf("jpg" to it.jpg, "w" to it.w, "h" to it.h) }) }

    /** 停下，许可还给系统。[why] 不空 = 这边先停的，告诉那头一声 */
    fun unwatch(why: String?) {
        dark?.let { try { unregisterReceiver(it) } catch (_: Exception) {} }
        dark = null
        val was = eye.watching
        eye.close()
        types()
        if (why != null) FloatHub.tell("watchEnd", why)
        if (was) note()
    }

    // ---------------- 前台服务 ----------------

    /** 按现在手里有的权限转前台。false = 系统不让 */
    fun types(eyeOn: Boolean = eye.watching || Build.VERSION.SDK_INT >= 34 && eye.ready): Boolean {
        val n = notice()
        if (Build.VERSION.SDK_INT < 29) {
            return try {
                startForeground(ID, n)
                true
            } catch (_: Exception) {
                false
            }
        }
        val base = if (Build.VERSION.SDK_INT >= 34) ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE else 0
        val mic = if (Build.VERSION.SDK_INT >= 30 && FloatHub.micOk(this)) ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE else 0
        val scr = if (eyeOn) ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION else 0
        // 要不到的就退一步，只要窗口还在就行
        for (t in listOf(base or mic or scr, base or scr, base or mic, base).distinct()) {
            try {
                startForeground(ID, n, t)
                fgs = t
                return !eyeOn || t and scr == scr
            } catch (_: Exception) {
            }
        }
        return false
    }

    fun note() {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        try { nm.notify(ID, notice()) } catch (_: Exception) {}
    }

    @Suppress("DEPRECATION")
    private fun notice(): Notification {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val b = if (Build.VERSION.SDK_INT >= 26) {
            nm.createNotificationChannel(
                NotificationChannel(CHAN, "陪刷悬浮窗", NotificationManager.IMPORTANCE_LOW).apply {
                    description = "陪刷开着的时候一直在，点「关掉」全部停下"
                    setShowBadge(false)
                }
            )
            Notification.Builder(this, CHAN)
        } else {
            Notification.Builder(this).setPriority(Notification.PRIORITY_LOW)
        }
        val fl = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        val tap = if (stuck) {
            PendingIntent.getActivity(this, 72, FloatAsk.intent(this, FloatAsk.EYE), fl)
        } else {
            PendingIntent.getActivity(
                this, 73, Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP), fl,
            )
        }
        val stop = PendingIntent.getService(this, 74, Intent(this, FloatService::class.java).setAction(STOP), fl)
        val mic = ::ear.isInitialized && ear.micOn
        val auto = ::eye.isInitialized && eye.watching
        if (auto) {
            val blind = PendingIntent.getService(this, 76, Intent(this, FloatService::class.java).setAction(BLIND), fl)
            b.addAction(Notification.Action.Builder(null, "别看了", blind).build())
        }
        return b
            .setSmallIcon(if (mic) android.R.drawable.ic_btn_speak_now else android.R.drawable.ic_menu_view)
            .setContentTitle(
                when {
                    stuck -> "点我继续：允许看屏幕"
                    auto -> "喵载正在自动看你的屏幕"
                    else -> "喵载在旁边陪你刷"
                }
            )
            .setContentText(
                when {
                    stuck -> "系统没让询问框弹出来，点这条就能弹"
                    mic -> "麦克风开着"
                    auto -> "每秒看一眼，画面变了发给你填的模型"
                    else -> "你点了眼睛才看屏幕，点了麦克风才听"
                }
            )
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setShowWhen(false)
            .setContentIntent(tap)
            .addAction(Notification.Action.Builder(null, "关掉", stop).build())
            .build()
    }

    // ---------------- 收摊 ----------------

    fun quit() {
        if (Build.VERSION.SDK_INT >= 24) stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
        clean()
    }

    private var done = false
    private fun clean() {
        if (done) return
        done = true
        ear.close()
        SysTts.hush()
        dark?.let { try { unregisterReceiver(it) } catch (_: Exception) {} }
        dark = null
        eye.close()
        win?.remove()
        win = null
        try { view?.detachFromFlutterEngine() } catch (_: Throwable) {}
        view = null
        ui?.setMethodCallHandler(null)
        ui = null
        try { engine?.destroy() } catch (_: Throwable) {}
        engine = null
        if (FloatHub.svc === this) FloatHub.svc = null
        FloatHub.closed()
        // 主引擎再留一小会儿，让它把聊天记录和记忆存完。这中间又开了就不放
        FloatHub.post(1500) {
            if (!FloatHub.on) com.ryanheise.audioservice.AudioServicePlugin.holdEngine(false)
        }
    }

    override fun onConfigurationChanged(c: Configuration) {
        super.onConfigurationChanged(c)
        win?.screenChanged()
    }

    override fun onDestroy() {
        clean()
        super.onDestroy()
    }
}
