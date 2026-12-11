package com.xiuzhu.bili_helper

// CI 会把这个文件复制到 android/app/src/main/kotlin/com/xiuzhu/bili_helper/MainActivity.kt
// 提供：下载完的文件 打开 / 分享 / 删除 / 让相册扫到，以及读本机系统信息

import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.Intent
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.webkit.MimeTypeMap
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

/** 自己的子类，避免和插件里的 FileProvider 在 Manifest 合并时撞名 */
class BiliFileProvider : FileProvider()

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "bili_helper/files")
            .setMethodCallHandler { call, result ->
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
                        else -> result.notImplemented()
                    }
                } catch (e: Exception) {
                    result.error("ERR", e.message ?: e.toString(), null)
                }
            }
    }

    private fun mimeOf(path: String): String {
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

    private fun uriOf(path: String): Uri =
        FileProvider.getUriForFile(this, "$packageName.files", File(path))

    private fun scan(paths: List<String>) {
        if (paths.isEmpty()) return
        MediaScannerConnection.scanFile(
            applicationContext, paths.toTypedArray(), paths.map { mimeOf(it) }.toTypedArray(), null
        )
    }

    /** 返回空串 = 成功，否则是错误说明 */
    private fun open(path: String): String {
        val f = File(path)
        if (!f.exists()) return "文件不在了（可能被删了或移走了）"
        val intent = Intent(Intent.ACTION_VIEW)
            .setDataAndType(uriOf(path), mimeOf(path))
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        return try {
            startActivity(intent)
            ""
        } catch (e: ActivityNotFoundException) {
            "手机上没有能打开这种文件的应用"
        }
    }

    private fun share(paths: List<String>): String {
        val files = paths.filter { File(it).exists() }
        if (files.isEmpty()) return "文件都不在了"
        val uris = ArrayList(files.map { uriOf(it) })
        val mimes = files.map { mimeOf(it) }.distinct()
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
