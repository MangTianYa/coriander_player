package com.mangtianya.coriander_player

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.os.Build

/// 接收 PackageInstaller 会话的安装结果（应用内检查更新 / 覆盖安装）：
/// - STATUS_PENDING_USER_ACTION：启动系统安装确认界面，由用户点击「更新」；
/// - STATUS_SUCCESS：新版本已覆盖安装，自动重新打开应用；
/// - 其它状态：记录日志（系统安装界面通常会提示失败原因）。
class InstallResultReceiver : BroadcastReceiver() {
    companion object {
        const val ACTION_INSTALL_RESULT = "com.mangtianya.coriander_player.INSTALL_RESULT"
    }

    override fun onReceive(context: Context, intent: Intent) {
        val status = intent.getIntExtra(
            PackageInstaller.EXTRA_STATUS,
            PackageInstaller.STATUS_FAILURE
        )
        when (status) {
            PackageInstaller.STATUS_PENDING_USER_ACTION -> {
                val confirm: Intent? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    intent.getParcelableExtra(Intent.EXTRA_INTENT, Intent::class.java)
                } else {
                    @Suppress("DEPRECATION")
                    intent.getParcelableExtra(Intent.EXTRA_INTENT) as? Intent
                }
                if (confirm == null) {
                    android.util.Log.w(
                        "CorianderPlayer",
                        "install confirm intent missing in PendingIntent"
                    )
                    return
                }
                confirm.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                try {
                    context.startActivity(confirm)
                } catch (e: Throwable) {
                    android.util.Log.e(
                        "CorianderPlayer",
                        "start install confirm failed: ${e.message}"
                    )
                }
            }
            PackageInstaller.STATUS_SUCCESS -> {
                // 覆盖安装成功后旧进程已被系统结束，这里在新版本中重新拉起主界面
                val launch = context.packageManager.getLaunchIntentForPackage(context.packageName)
                    ?: Intent(context, MainActivity::class.java)
                launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
                try {
                    context.startActivity(launch)
                } catch (e: Throwable) {
                    android.util.Log.e(
                        "CorianderPlayer",
                        "relaunch after update failed: ${e.message}"
                    )
                }
            }
            else -> {
                val message = intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE)
                android.util.Log.w(
                    "CorianderPlayer",
                    "install failed: status=$status message=$message"
                )
            }
        }
    }
}
