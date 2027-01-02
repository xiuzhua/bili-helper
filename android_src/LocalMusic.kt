package com.xiuzhu.bili_helper

// 手机里的歌：问系统的媒体库要，不自己翻存储。只查，不改。
//  - 安卓 9 及以下：有「存储」权限就能按位置直接读
//  - 安卓 10：清单里写了 requestLegacyExternalStorage，和 9 一样
//  - 安卓 11、12：有 READ_EXTERNAL_STORAGE，媒体库里查得到的歌，DATA 那一列的位置能直接读、直接放
//  - 安卓 13+：换成 READ_MEDIA_AUDIO，别的同上
// 位置读不了的（在别的 App 的私有文件夹里这类）不给出去，只数个数：给了也放不出来

import android.content.Context
import android.media.MediaCodecList
import android.media.MediaFormat
import android.provider.MediaStore
import java.io.File

object LocalMusic {
    fun list(ctx: Context): Map<String, Any?> {
        val songs = ArrayList<Map<String, Any?>>()
        var blocked = 0
        val cols = arrayOf(
            MediaStore.Audio.Media.DATA,
            MediaStore.Audio.Media.TITLE,
            MediaStore.Audio.Media.ARTIST,
            MediaStore.Audio.Media.ALBUM,
            MediaStore.Audio.Media.DURATION,
            MediaStore.Audio.Media.DATE_ADDED,
            MediaStore.Audio.Media.DATE_MODIFIED,
            MediaStore.Audio.Media.SIZE,
        )
        // IS_MUSIC：铃声、闹钟、通知音不在里面
        ctx.contentResolver.query(
            MediaStore.Audio.Media.EXTERNAL_CONTENT_URI, cols,
            "${MediaStore.Audio.Media.IS_MUSIC} != 0", null, null,
        )?.use { c ->
            while (c.moveToNext()) {
                val path = c.getString(0) ?: continue
                if (!File(path).canRead()) {
                    blocked++
                    continue
                }
                songs.add(
                    mapOf(
                        "path" to path,
                        "title" to c.getString(1),
                        "artist" to c.getString(2),
                        "album" to c.getString(3),
                        "ms" to c.getLong(4),
                        "added" to c.getLong(5),
                        "modified" to c.getLong(6),
                        "size" to c.getLong(7),
                    )
                )
            }
        }
        return mapOf(
            "songs" to songs,
            "lists" to playlists(ctx),
            "blocked" to blocked,
            "flac" to flac(),
        )
    }

    /** 歌单文件（m3u / m3u8 / pls）的位置。有的系统不让看，那就是空的 */
    private fun playlists(ctx: Context): List<String> {
        val out = ArrayList<String>()
        try {
            val data = MediaStore.Files.FileColumns.DATA
            ctx.contentResolver.query(
                MediaStore.Files.getContentUri("external"), arrayOf(data),
                "$data LIKE '%.m3u' OR $data LIKE '%.m3u8' OR $data LIKE '%.pls'", null, null,
            )?.use { c ->
                while (c.moveToNext() && out.size < 300) {
                    val p = c.getString(0) ?: continue
                    if (File(p).canRead()) out.add(p)
                }
            }
        } catch (_: Exception) {
        }
        return out
    }

    /** 安卓 8.0 及以下不一定带 FLAC 的解码，没有就放不出声 */
    private fun flac(): Boolean = try {
        MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos.any { i ->
            !i.isEncoder && i.supportedTypes.any { it.equals(MediaFormat.MIMETYPE_AUDIO_FLAC, true) }
        }
    } catch (_: Exception) {
        true
    }
}
