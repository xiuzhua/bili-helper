package com.xiuzhu.bili_helper

// v1.7：用手机自带的语音朗读（系统 TTS 引擎，比如小米 / 讯飞 / 谷歌的）把复习稿读成音频文件。
// 不花钱、不用联网（引擎支持离线的话），AI 服务不支持语音合成时用它。
// 用的是安卓自带的 TextToSpeech.synthesizeToFile，出来的是 WAV，Dart 那边再用 ffmpeg 转成 MP3。

import android.content.Context
import android.os.Bundle
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import java.io.File
import java.util.Locale
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

object SysTts {
    private var tts: TextToSpeech? = null
    private val waits = ConcurrentHashMap<String, Pair<CountDownLatch, BooleanArray>>()

    /** 等引擎起来（最多 10 秒）。只在后台线程调 */
    @Synchronized
    private fun engine(ctx: Context): TextToSpeech? {
        tts?.let { return it }
        val latch = CountDownLatch(1)
        val ok = BooleanArray(1)
        val t = TextToSpeech(ctx.applicationContext) { st ->
            ok[0] = st == TextToSpeech.SUCCESS
            latch.countDown()
        }
        latch.await(10, TimeUnit.SECONDS)
        if (!ok[0]) {
            try { t.shutdown() } catch (_: Throwable) {}
            return null
        }
        t.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
            override fun onStart(id: String?) {}
            override fun onDone(id: String?) = finish(id, true)
            @Deprecated("old API")
            override fun onError(id: String?) = finish(id, false)
            override fun onError(id: String?, code: Int) = finish(id, false)
        })
        tts = t
        return t
    }

    private fun finish(id: String?, ok: Boolean) {
        val w = waits.remove(id ?: return) ?: return
        w.second[0] = ok
        w.first.countDown()
    }

    /** 能不能用：{ok, zh（有没有中文）, engine（引擎包名）} */
    fun status(ctx: Context): Map<String, Any?> {
        val t = engine(ctx) ?: return mapOf("ok" to false, "zh" to false, "engine" to null)
        val zh = try {
            t.isLanguageAvailable(Locale.SIMPLIFIED_CHINESE) >= TextToSpeech.LANG_AVAILABLE
        } catch (_: Throwable) { false }
        return mapOf("ok" to true, "zh" to zh, "engine" to t.defaultEngine)
    }

    /** 读一段字写进 [path]（WAV）。成功返回 true。一次只读一段 */
    @Synchronized
    fun toFile(ctx: Context, text: String, path: String, rate: Float, pitch: Float): Boolean {
        val t = engine(ctx) ?: return false
        try {
            val zh = t.isLanguageAvailable(Locale.SIMPLIFIED_CHINESE)
            if (zh >= TextToSpeech.LANG_AVAILABLE) t.setLanguage(Locale.SIMPLIFIED_CHINESE)
        } catch (_: Throwable) {}
        t.setSpeechRate(rate)
        t.setPitch(pitch)
        val f = File(path)
        f.parentFile?.mkdirs()
        val id = "mz_" + System.nanoTime()
        val latch = CountDownLatch(1)
        val ok = BooleanArray(1)
        waits[id] = latch to ok
        val max = TextToSpeech.getMaxSpeechInputLength()
        val s = if (text.length > max) text.substring(0, max) else text
        if (t.synthesizeToFile(s, Bundle(), f, id) != TextToSpeech.SUCCESS) {
            waits.remove(id)
            return false
        }
        // 一般一千字十几秒能读完；慢的引擎多等一会
        val sec = (60 + s.length / 5).toLong()
        if (!latch.await(sec, TimeUnit.SECONDS)) {
            waits.remove(id)
            try { t.stop() } catch (_: Throwable) {}
            return false
        }
        return ok[0] && f.exists() && f.length() > 44
    }

    private val saying = java.util.concurrent.Executors.newSingleThreadExecutor()
    @Volatile private var round = 0

    /** 排着队、还没交给引擎的几句 */
    private val queued = java.util.concurrent.atomic.AtomicInteger()

    /** 陪刷：还在念（或者还排着）没有 */
    fun busy(): Boolean = queued.get() > 0 || try { tts?.isSpeaking == true } catch (_: Throwable) { false }

    /** 陪刷：直接念出来，一句接一句 */
    fun say(ctx: Context, text: String) {
        if (text.isBlank()) return
        val app = ctx.applicationContext
        val r = round
        queued.incrementAndGet()
        saying.execute {
            try {
                val t = engine(app) ?: return@execute
                if (r != round) return@execute // 等引擎的工夫已经喊停了
                if (t.isLanguageAvailable(Locale.SIMPLIFIED_CHINESE) >= TextToSpeech.LANG_AVAILABLE) {
                    t.setLanguage(Locale.SIMPLIFIED_CHINESE)
                }
                t.setSpeechRate(1.05f)
                t.setPitch(1f)
                t.speak(text, TextToSpeech.QUEUE_ADD, Bundle(), "say_" + System.nanoTime())
            } catch (_: Throwable) {
            } finally {
                queued.decrementAndGet()
            }
        }
    }

    /** 别念了 */
    fun hush() {
        round++
        try { tts?.stop() } catch (_: Throwable) {}
    }

    fun shutdown() {
        try { tts?.shutdown() } catch (_: Throwable) {}
        tts = null
    }
}
