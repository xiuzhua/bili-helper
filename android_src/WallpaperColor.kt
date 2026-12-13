package com.xiuzhu.bili_helper

// 「壁纸取色」主题用：读系统壁纸的主色，拿不到就返回 null，Dart 那边退回自选色。
// - Android 12+：系统 Material You 强调色 system_accent1_500（和系统设置里取的颜色一致）
// - Android 8.1 ~ 11：WallpaperManager.getWallpaperColors 的主色（不需要任何权限）
// - Android 7 ~ 8.0：系统没有这个接口，直接 null
// 鸿蒙 2 ~ 4 跑的是安卓应用，按它报的安卓版本走同样的分支；定制系统抛异常或返回 null 都当拿不到。

import android.app.WallpaperManager
import android.content.Context
import android.os.Build

object WallpaperColor {
    fun get(ctx: Context): Map<String, Any>? {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            try {
                val c = ctx.resources.getColor(android.R.color.system_accent1_500, ctx.theme)
                return mapOf("color" to c, "source" to "system")
            } catch (e: Throwable) {
                // 有的系统没有这组颜色资源，继续试壁纸
            }
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            try {
                val wc = WallpaperManager.getInstance(ctx).getWallpaperColors(WallpaperManager.FLAG_SYSTEM)
                val c = wc?.primaryColor?.toArgb()
                if (c != null) return mapOf("color" to c, "source" to "wallpaper")
            } catch (e: Throwable) {
                // 动态壁纸 / 定制系统可能拿不到
            }
        }
        return null
    }
}
