package com.expensetracker.app.listener

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import io.github.skooyo.koban.EveningAlarm
import io.github.skooyo.koban.SubscriptionReminders

class BootCompletedReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        when (intent?.action) {
            Intent.ACTION_BOOT_COMPLETED,
            Intent.ACTION_MY_PACKAGE_REPLACED -> {
                NotificationAccessHelper.ensureListenerActive(context.applicationContext)
                CaptureSignal.wakeIfQueued(context.applicationContext)
                // Alarms do not survive a reboot or an app update: set the stored reminders again.
                runCatching { SubscriptionReminders.restore(context.applicationContext) }
                runCatching { EveningAlarm.restore(context.applicationContext) }
            }
        }
    }
}
