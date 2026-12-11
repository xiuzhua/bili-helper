package com.xiuzhu.bili_helper

// 这台手机能硬解哪些视频编码，用来自动挑 AVC / HEVC / AV1。
// canDecode 移植自 link-downloader（https://github.com/MoyerZhang-Claude/link-downloader，GPL-3.0）
// android/app/src/main/java/com/videodl/app/MediaCaps.kt。
// 去掉了 MediaMuxer 相关部分（本 App 用 FFmpeg 合并，不依赖系统封装器），HDR 档位换成 B站 会给的 HEVC / AV1 Main10。

import android.media.MediaCodecInfo
import android.media.MediaCodecList

object MediaCaps {
    const val AVC = "video/avc"
    const val HEVC = "video/hevc"
    const val AV1 = "video/av01"

    private val decoders: List<MediaCodecInfo> by lazy {
        try {
            MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos.filter { !it.isEncoder }
        } catch (_: Throwable) {
            emptyList()
        }
    }

    fun mimeOf(codec: String): String = when (codec) {
        "hevc" -> HEVC
        "av1" -> AV1
        else -> AVC
    }

    /** 软解码器（名字里带 google / android / ffmpeg 的）只在万不得已时算数：4K AV1 软解基本卡成幻灯片 */
    private fun isSoftware(info: MediaCodecInfo): Boolean {
        val n = info.name.lowercase()
        return n.startsWith("omx.google.") || n.startsWith("c2.android.") || n.contains("ffmpeg") ||
            n.startsWith("c2.google.")
    }

    /**
     * 有没有解码器能播放这个分辨率和帧率（横竖都试，竖屏视频的宽高是反的）；
     * hdr：还要支持 10 位规格；hwOnly：只算硬件解码器
     */
    fun canDecode(mime: String, w: Int, h: Int, fps: Double, hdr: Boolean = false, hwOnly: Boolean = false): Boolean {
        val rate = if (fps > 1) fps else 30.0
        val hdrProfiles: Set<Int> = when (mime) {
            HEVC -> setOf(
                MediaCodecInfo.CodecProfileLevel.HEVCProfileMain10,
                MediaCodecInfo.CodecProfileLevel.HEVCProfileMain10HDR10,
            )
            AV1 -> if (android.os.Build.VERSION.SDK_INT >= 29) setOf(
                MediaCodecInfo.CodecProfileLevel.AV1ProfileMain10,
                MediaCodecInfo.CodecProfileLevel.AV1ProfileMain10HDR10,
            ) else emptySet()
            else -> emptySet()
        }
        return decoders.any { info ->
            if (hwOnly && isSoftware(info)) return@any false
            info.supportedTypes.any { it.equals(mime, true) } && try {
                val caps = info.getCapabilitiesForType(mime)
                val vc = caps.videoCapabilities ?: return@any false
                val sizeOk = if (w > 0 && h > 0) {
                    vc.areSizeAndRateSupported(w, h, rate) || vc.areSizeAndRateSupported(h, w, rate)
                } else true
                sizeOk && (!hdr || caps.profileLevels.any { it.profile in hdrProfiles })
            } catch (_: Throwable) {
                false
            }
        }
    }

    /** 给 Dart 用：{"avc": true, "hevc": true, "av1": false} 以及硬解情况 */
    fun summary(w: Int, h: Int, fps: Double): Map<String, Boolean> = mapOf(
        "avc" to canDecode(AVC, w, h, fps),
        "hevc" to canDecode(HEVC, w, h, fps),
        "av1" to canDecode(AV1, w, h, fps),
        "avcHw" to canDecode(AVC, w, h, fps, hwOnly = true),
        "hevcHw" to canDecode(HEVC, w, h, fps, hwOnly = true),
        "av1Hw" to canDecode(AV1, w, h, fps, hwOnly = true),
    )
}
