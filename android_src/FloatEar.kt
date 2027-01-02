package com.xiuzhu.bili_helper

// 陪刷的耳朵和嘴：
//  - 录音：一小段一小段的 16 位单声道，直接交给 Dart（听写、语音模型都用它），不写文件
//  - 手机自带的听写（SpeechRecognizer）：边说边出字，不花钱；国产手机不一定给别的 App 用
//  - 放声音：语音模型回来的裸声音接着放，说停就停
//  - 说话时借一下音频焦点，B站 会自己暂停；说完还回去，它接着放
//
// 参考：RokidAIAssistant（Apache-2.0）和 opendroid（Apache-2.0）的录音 + 识别状态处理；代码自己写。

import android.annotation.SuppressLint
import android.content.Context
import android.content.Intent
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioRecord
import android.media.AudioTrack
import android.media.MediaRecorder
import android.media.audiofx.AcousticEchoCanceler
import android.media.audiofx.NoiseSuppressor
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import java.util.concurrent.LinkedBlockingQueue

class FloatEar(private val ctx: Context) {
    private val main = Handler(Looper.getMainLooper())
    private val am = ctx.getSystemService(Context.AUDIO_SERVICE) as AudioManager

    // ---------------- 音频焦点 ----------------

    private var focus: Any? = null
    private val onFocus = AudioManager.OnAudioFocusChangeListener { }

    @Suppress("DEPRECATION")
    private fun hush(on: Boolean) {
        if (on == (focus != null)) return
        if (on) {
            val gain = AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_EXCLUSIVE
            if (Build.VERSION.SDK_INT >= 26) {
                val r = AudioFocusRequest.Builder(gain).setAudioAttributes(voice()).build()
                am.requestAudioFocus(r)
                focus = r
            } else {
                am.requestAudioFocus(onFocus, AudioManager.STREAM_MUSIC, gain)
                focus = onFocus
            }
        } else {
            val f = focus
            focus = null
            if (Build.VERSION.SDK_INT >= 26 && f is AudioFocusRequest) am.abandonAudioFocusRequest(f)
            else am.abandonAudioFocus(onFocus)
        }
    }

    private fun voice() = AudioAttributes.Builder()
        .setUsage(if (Build.VERSION.SDK_INT >= 26) AudioAttributes.USAGE_ASSISTANT else AudioAttributes.USAGE_MEDIA)
        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
        .build()

    // ---------------- 录音 ----------------

    @Volatile private var rec: AudioRecord? = null
    private var aec: AcousticEchoCanceler? = null
    private var ns: NoiseSuppressor? = null
    val micOn: Boolean get() = rec != null

    /** 返回空串 = 开了；其他 = 为什么没开 */
    @SuppressLint("MissingPermission")
    fun micOpen(rate: Int, echo: Boolean, quiet: Boolean, onPcm: (ByteArray) -> Unit, onDead: () -> Unit): String {
        micClose()
        val min = AudioRecord.getMinBufferSize(rate, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT)
        if (min <= 0) return "这台手机录不了 $rate 赫兹的声音"
        val src = if (echo) MediaRecorder.AudioSource.VOICE_COMMUNICATION else MediaRecorder.AudioSource.VOICE_RECOGNITION
        val r = try {
            AudioRecord(src, rate, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT, maxOf(min * 2, rate / 5 * 2))
        } catch (e: Throwable) {
            return "麦克风开不了：${e.message ?: e.javaClass.simpleName}"
        }
        if (r.state != AudioRecord.STATE_INITIALIZED) {
            r.release()
            return "麦克风开不了，可能别的 App 正在用"
        }
        if (echo) {
            // 免得把它自己的声音又听进去
            try {
                if (AcousticEchoCanceler.isAvailable()) {
                    aec = AcousticEchoCanceler.create(r.audioSessionId)?.apply { enabled = true }
                }
                if (NoiseSuppressor.isAvailable()) {
                    ns = NoiseSuppressor.create(r.audioSessionId)?.apply { enabled = true }
                }
            } catch (_: Throwable) {}
        }
        if (quiet) hush(true)
        try {
            r.startRecording()
        } catch (e: Throwable) {
            r.release()
            hush(false)
            return "麦克风开不了：${e.message ?: e.javaClass.simpleName}"
        }
        if (r.recordingState != AudioRecord.RECORDSTATE_RECORDING) {
            r.release()
            hush(false)
            return "麦克风被别的 App 占着（打电话、录屏的时候会这样）"
        }
        rec = r
        val chunk = rate / 10 * 2 // 一次 0.1 秒
        Thread({
            val buf = ByteArray(chunk)
            var bad = 0
            while (rec === r) {
                var n = 0
                while (n < chunk && rec === r) {
                    val k = r.read(buf, n, chunk - n)
                    if (k <= 0) {
                        bad++
                        break
                    }
                    n += k
                    bad = 0
                }
                if (rec !== r) break
                if (n > 0) {
                    val out = buf.copyOf(n / 2 * 2)
                    main.post { if (rec === r) onPcm(out) }
                }
                if (bad > 5) {
                    main.post {
                        if (rec === r) {
                            micClose()
                            onDead()
                        }
                    }
                    break
                }
            }
            try { r.stop() } catch (_: Throwable) {}
            r.release()
        }, "miaozai-ear").start()
        return ""
    }

    fun micClose() {
        rec = null // 录音线程看到变了，自己停、自己放掉
        try { aec?.release() } catch (_: Throwable) {}
        try { ns?.release() } catch (_: Throwable) {}
        aec = null
        ns = null
        if (sr == null) hush(false)
    }

    // ---------------- 手机自带的听写 ----------------

    private var sr: SpeechRecognizer? = null

    fun canHear(): Boolean = try {
        SpeechRecognizer.isRecognitionAvailable(ctx)
    } catch (_: Throwable) {
        false
    }

    /** [done](听到的字, 出错的话)：只叫一次 */
    fun hear(quiet: Boolean, onHalf: (String) -> Unit, onLevel: (Float) -> Unit, done: (String, String?) -> Unit) {
        hearStop(true)
        val s = try {
            SpeechRecognizer.createSpeechRecognizer(ctx)
        } catch (e: Throwable) {
            return done("", "手机自带的听写起不来")
        }
        sr = s
        var ended = false
        var last = ""
        fun end(t: String, e: String?) {
            if (ended) return
            ended = true
            if (sr === s) sr = null
            try { s.destroy() } catch (_: Throwable) {}
            if (rec == null) hush(false)
            done(t, e)
        }
        fun best(b: Bundle?): String =
            b?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull().orEmpty()
        cancelHear = { end("", null) }
        s.setRecognitionListener(object : RecognitionListener {
            override fun onReadyForSpeech(p: Bundle?) {}
            override fun onBeginningOfSpeech() {}
            override fun onRmsChanged(v: Float) = onLevel(((v + 2f) / 12f).coerceIn(0f, 1f))
            override fun onBufferReceived(b: ByteArray?) {}
            override fun onEndOfSpeech() {}
            override fun onPartialResults(b: Bundle?) {
                val t = best(b)
                if (t.isNotEmpty()) {
                    last = t
                    onHalf(t)
                }
            }
            override fun onResults(b: Bundle?) = end(best(b).ifEmpty { last }, null)
            override fun onEvent(t: Int, b: Bundle?) {}
            override fun onError(code: Int) = when (code) {
                // 没听到、没听清：不算坏，已经出来的半句照样用
                SpeechRecognizer.ERROR_NO_MATCH, SpeechRecognizer.ERROR_SPEECH_TIMEOUT -> end(last, null)
                SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS -> end("", "没有麦克风权限，或者手机自带的听写不给别的 App 用。可以在陪刷设置里填一个听写模型")
                SpeechRecognizer.ERROR_NETWORK, SpeechRecognizer.ERROR_NETWORK_TIMEOUT -> end(last, if (last.isEmpty()) "手机自带的听写要联网，现在连不上" else null)
                SpeechRecognizer.ERROR_RECOGNIZER_BUSY -> end("", "手机自带的听写正忙，等一下再说")
                else -> end(last, if (last.isEmpty()) "手机自带的听写出错了（$code）。老这样的话，在陪刷设置里填一个听写模型" else null)
            }
        })
        if (quiet) hush(true)
        val i = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
            .putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
            .putExtra(RecognizerIntent.EXTRA_LANGUAGE, "zh-CN")
            .putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
            .putExtra(RecognizerIntent.EXTRA_CALLING_PACKAGE, ctx.packageName)
        try {
            s.startListening(i)
        } catch (e: Throwable) {
            end("", "手机自带的听写起不来")
        }
    }

    private var cancelHear: (() -> Unit)? = null

    fun hearStop(cancel: Boolean) {
        val s = sr ?: return
        try {
            if (cancel) s.cancel() else s.stopListening()
        } catch (_: Throwable) {}
        if (cancel) cancelHear?.invoke()
    }

    // ---------------- 放声音 ----------------

    private var track: AudioTrack? = null
    private var rate = 24000

    /** 每个喇叭一条队。共用一条的话，刚停又开时旧线程会把新的第一句拿走扔掉 */
    private var q = LinkedBlockingQueue<ByteArray>()
    private val lock = Any()
    @Volatile private var gen = 0
    @Volatile private var written = 0L
    @Volatile private var pending = 0L

    fun play(pcm: ByteArray, r: Int) {
        if (pcm.isEmpty()) return
        // 语音朗读各家给的采样率不一样：换了就重开一个，不然快慢、音高全不对
        if (track != null && r != rate) playStop()
        val t = track ?: make(r) ?: return
        if (t.playState != AudioTrack.PLAYSTATE_PLAYING) t.play()
        synchronized(lock) { pending += pcm.size }
        q.put(pcm)
    }

    private fun make(r: Int): AudioTrack? {
        rate = r
        val min = AudioTrack.getMinBufferSize(r, AudioFormat.CHANNEL_OUT_MONO, AudioFormat.ENCODING_PCM_16BIT)
        if (min <= 0) return null
        val t = try {
            AudioTrack(
                voice(),
                AudioFormat.Builder().setSampleRate(r).setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                    .setChannelMask(AudioFormat.CHANNEL_OUT_MONO).build(),
                maxOf(min * 2, r / 2), AudioTrack.MODE_STREAM, AudioManager.AUDIO_SESSION_ID_GENERATE,
            )
        } catch (_: Throwable) {
            return null
        }
        if (t.state != AudioTrack.STATE_INITIALIZED) {
            t.release()
            return null
        }
        track = t
        written = 0
        val g = ++gen
        val mine = LinkedBlockingQueue<ByteArray>()
        q = mine
        Thread({
            while (gen == g) {
                val b = mine.poll(200, java.util.concurrent.TimeUnit.MILLISECONDS) ?: continue
                var n = 0
                while (n < b.size && gen == g) {
                    val k = try { t.write(b, n, b.size - n) } catch (_: Throwable) { -1 }
                    if (k <= 0) break
                    n += k
                    // 写进去多少减多少：一句话有十来秒，整段写完才减的话会把它算两遍
                    synchronized(lock) {
                        if (gen == g) {
                            written += k
                            pending = maxOf(0, pending - k)
                        }
                    }
                }
                // 写到一半写不进去的，剩下的也不算了
                if (n < b.size) {
                    synchronized(lock) {
                        if (gen == g) {
                            pending = maxOf(0, pending - (b.size - n))
                        }
                    }
                }
            }
            try {
                t.pause()
                t.flush()
            } catch (_: Throwable) {}
            t.release()
        }, "miaozai-voice").start()
        return t
    }

    fun playStop() {
        val t = track ?: return
        track = null
        gen++
        q.clear()
        synchronized(lock) { pending = 0 }
        // 马上静下来，放掉的事交给播放线程
        try { t.pause() } catch (_: Throwable) {}
    }

    /** 还有多少毫秒没放完 */
    fun playLeft(): Int {
        val t = track ?: return 0
        val head = try { t.playbackHeadPosition.toLong() and 0xffffffffL } catch (_: Throwable) { return 0 }
        val left = maxOf(0L, written / 2 - head) + synchronized(lock) { pending } / 2
        return (left * 1000 / rate).toInt()
    }

    fun close() {
        micClose()
        hearStop(true)
        playStop()
        hush(false)
    }
}
