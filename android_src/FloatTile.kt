package com.xiuzhu.bili_helper

// 下拉通知栏里的「陪刷」开关：刷着 B站 往下一拉就能开。安卓 7+

import android.annotation.SuppressLint
import android.app.PendingIntent
import android.content.Intent
import android.os.Build
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService

class FloatTile : TileService() {
    private fun paint() {
        val t = qsTile ?: return
        t.state = if (FloatHub.on) Tile.STATE_ACTIVE else Tile.STATE_INACTIVE
        t.label = "喵载陪刷"
        t.updateTile()
    }

    override fun onStartListening() = paint()

    @SuppressLint("StartActivityAndCollapseDeprecated")
    override fun onClick() {
        if (FloatHub.on) {
            FloatHub.svc?.quit()
            return paint()
        }
        // 聊天的脑子在主界面那边：先把它叫起来，它开好悬浮窗就自己退到后面去
        val i = Intent(this, MainActivity::class.java).putExtra(MainActivity.FLOAT, true)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        if (Build.VERSION.SDK_INT >= 34) {
            startActivityAndCollapse(
                PendingIntent.getActivity(this, 75, i, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
            )
        } else {
            @Suppress("DEPRECATION")
            startActivityAndCollapse(i)
        }
    }
}
