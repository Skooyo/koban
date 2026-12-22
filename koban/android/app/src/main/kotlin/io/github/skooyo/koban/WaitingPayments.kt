package io.github.skooyo.koban

import android.app.NotificationManager
import android.content.Context
import com.expensetracker.app.listener.ListenerKeepAliveService

/**
 * The payments that wait in Check payments, as the Dart side last counted them. The tracking notification
 * shows the number, and the notifications about payments that no longer wait go away.
 */
object WaitingPayments {
    private const val PREFS = "waiting_payments"
    private const val KEY_COUNT = "count"

    /** The tag of the notification about one payment is this and the id of the payment. */
    const val PAYMENT_TAG = "payment:"

    fun count(context: Context): Int =
        context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getInt(KEY_COUNT, 0)

    fun set(context: Context, ids: Set<String>) {
        val app = context.applicationContext
        app.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putInt(KEY_COUNT, ids.size).apply()
        val manager = app.getSystemService(NotificationManager::class.java) ?: return
        for (n in manager.activeNotifications) {
            val tag = n.tag ?: continue
            // A result such as "Saved" goes away by itself, so its payment does not have to wait.
            if (n.notification.timeoutAfter > 0) continue
            val done = when (n.notification.channelId) {
                NoticeChannel.PAYMENT.id -> tag.removePrefix(PAYMENT_TAG) !in ids
                NoticeChannel.CHECK.id -> ids.isEmpty()
                else -> false
            }
            if (done) manager.cancel(tag, n.id)
        }
        ListenerKeepAliveService.refreshText(app)
    }
}
