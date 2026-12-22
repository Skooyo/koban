package com.expensetracker.app.listener

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import io.github.skooyo.koban.MainActivity
import io.github.skooyo.koban.R
import io.github.skooyo.koban.WaitingPayments
import io.github.skooyo.koban.openIntent

/**
 * Keeps the app process alive so the system does not drop the notification listener
 * when the user swipes the app away from recents.
 */
class ListenerKeepAliveService : Service() {

    private val healthHandler = Handler(Looper.getMainLooper())
    private val healthCheckIntervalMs = 90_000L

    private val healthCheckRunnable = object : Runnable {
        override fun run() {
            if (!NotificationAccessHelper.isNotificationAccessGranted(this@ListenerKeepAliveService)) {
                return
            }
            if (!NotificationAccessHelper.isListenerConnected()) {
                NotificationAccessHelper.logDebug("Health check: listener down, scheduling burst")
                ListenerReconnectScheduler.scheduleBurst(
                    applicationContext,
                    allowComponentReset = false
                )
            }
            healthHandler.postDelayed(this, healthCheckIntervalMs)
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        ensureChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (!NotificationAccessHelper.isNotificationAccessGranted(this)) {
            ListenerWatchdog.cancel(this)
            stopSelf()
            return START_NOT_STICKY
        }

        promoteToForeground()
        NotificationAccessHelper.requestRebind(this)
        ListenerWatchdog.schedule(this)
        healthHandler.removeCallbacks(healthCheckRunnable)
        healthHandler.postDelayed(healthCheckRunnable, healthCheckIntervalMs)
        return START_STICKY
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        super.onTaskRemoved(rootIntent)
        if (NotificationAccessHelper.isNotificationAccessGranted(this)) {
            NotificationAccessHelper.logDebug("Task removed — restarting keep-alive")
            start(applicationContext)
        }
    }

    override fun onDestroy() {
        running = false
        healthHandler.removeCallbacks(healthCheckRunnable)
        if (NotificationAccessHelper.isNotificationAccessGranted(this)) {
            NotificationAccessHelper.logDebug("Keep-alive destroyed — scheduling restart")
            ListenerWatchdog.scheduleSoon(applicationContext)
        }
        super.onDestroy()
    }

    private fun promoteToForeground() {
        running = true
        val notification = notification(this)

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            ServiceCompat.startForeground(
                this,
                NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE
            )
        } else {
            @Suppress("DEPRECATION")
            startForeground(NOTIFICATION_ID, notification)
        }
    }

    private fun ensureChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = getSystemService(NotificationManager::class.java) ?: return
        val channel = NotificationChannel(
            CHANNEL_ID,
            getString(R.string.keepalive_channel_name),
            NotificationManager.IMPORTANCE_LOW
        ).apply {
            description = getString(R.string.keepalive_channel_description)
            setShowBadge(false)
        }
        manager.createNotificationChannel(channel)
    }

    companion object {
        private const val CHANNEL_ID = "listener_keepalive"
        internal const val NOTIFICATION_ID = 1001

        /** True while the service shows its notification. */
        private var running = false

        /** The tracking notification. It says how many payments wait, and then a tap opens Check payments. */
        private fun notification(context: Context): Notification {
            val waiting = WaitingPayments.count(context)
            val builder = NotificationCompat.Builder(context, CHANNEL_ID)
                .setSmallIcon(R.drawable.ic_stat_koban)
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setPriority(NotificationCompat.PRIORITY_LOW)
                .setCategory(NotificationCompat.CATEGORY_SERVICE)
            return if (waiting > 0) {
                builder
                    .setContentTitle(context.resources.getQuantityString(R.plurals.payments_to_check, waiting, waiting))
                    .setContentText(context.getString(R.string.keepalive_waiting_text))
                    .setContentIntent(openIntent(context, NOTIFICATION_ID, "check:"))
            } else {
                builder
                    .setContentTitle(context.getString(R.string.keepalive_notification_title))
                    .setContentText(context.getString(R.string.keepalive_notification_text))
                    .setContentIntent(
                        PendingIntent.getActivity(
                            context,
                            0,
                            Intent(context, MainActivity::class.java),
                            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                        )
                    )
            }.build()
        }

        /**
         * Shows the new number of waiting payments. Android 14 lets the owner swipe the notification away:
         * then it comes back for a payment that waits, but not to say that none does.
         */
        fun refreshText(context: Context) {
            if (!running) return
            val manager = context.getSystemService(NotificationManager::class.java) ?: return
            if (WaitingPayments.count(context) == 0 && manager.activeNotifications.none { it.id == NOTIFICATION_ID }) return
            manager.notify(NOTIFICATION_ID, notification(context))
        }

        fun start(context: Context) {
            if (!NotificationAccessHelper.isNotificationAccessGranted(context)) return
            val intent = Intent(context, ListenerKeepAliveService::class.java)
            try {
                context.startForegroundService(intent)
            } catch (e: IllegalStateException) {
                // Android 12+ refuses this when the system starts the app in the background
                // (ForegroundServiceStartNotAllowedException). The next start from the foreground retries it.
                android.util.Log.w("ListenerKeepAlive", "Foreground service start refused", e)
            }
        }

        fun stop(context: Context) {
            ListenerWatchdog.cancel(context)
            context.stopService(Intent(context, ListenerKeepAliveService::class.java))
        }

        fun sync(context: Context) {
            if (NotificationAccessHelper.isNotificationAccessGranted(context)) {
                start(context)
            } else {
                stop(context)
            }
        }
    }
}
