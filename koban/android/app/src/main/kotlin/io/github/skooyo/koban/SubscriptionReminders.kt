package io.github.skooyo.koban

import android.app.AlarmManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import androidx.core.app.NotificationCompat
import org.json.JSONArray
import org.json.JSONObject

/** One reminder: a notification that shows at [atMs] and opens the subscription [subscriptionId] when tapped. */
data class SubscriptionReminder(
    val id: Int,
    val atMs: Long,
    val title: String,
    val text: String,
    val subscriptionId: String,
)

/**
 * The reminders of the subscriptions. The Dart side sends the full list. It is stored as JSON in
 * SharedPreferences, so the alarms can be set again after a reboot or an app update.
 * Each reminder is one inexact alarm: it can come a few minutes late and needs no special permission.
 */
object SubscriptionReminders {
    const val CHANNEL_ID = "subscription_reminders"
    const val ACTION = "io.github.skooyo.koban.SUBSCRIPTION_REMINDER"
    private const val PREFS = "subscription_reminders"
    private const val KEY_LIST = "list"

    /** Replaces the stored list: cancels the alarms of the old list, stores [list], sets one alarm for each future reminder. */
    fun schedule(context: Context, list: List<SubscriptionReminder>) {
        val app = context.applicationContext
        val prefs = app.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        decode(prefs.getString(KEY_LIST, null)).forEach { cancelAlarm(app, it.id) }
        prefs.edit().putString(KEY_LIST, encode(list)).apply()
        setAlarms(app, list)
    }

    /** Sets the alarms of the stored list again. A reminder in the past is left out. */
    fun restore(context: Context) {
        val app = context.applicationContext
        setAlarms(app, decode(app.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString(KEY_LIST, null)))
    }

    internal fun stored(context: Context): List<SubscriptionReminder> =
        decode(context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString(KEY_LIST, null))

    internal fun encode(list: List<SubscriptionReminder>): String = JSONArray().also { array ->
        list.forEach {
            array.put(
                JSONObject()
                    .put("id", it.id)
                    .put("atMs", it.atMs)
                    .put("title", it.title)
                    .put("text", it.text)
                    .put("subscriptionId", it.subscriptionId),
            )
        }
    }.toString()

    internal fun decode(json: String?): List<SubscriptionReminder> {
        if (json == null) return emptyList()
        val array = JSONArray(json)
        return (0 until array.length()).map {
            val o = array.getJSONObject(it)
            SubscriptionReminder(o.getInt("id"), o.getLong("atMs"), o.getString("title"), o.getString("text"), o.getString("subscriptionId"))
        }
    }

    private fun setAlarms(app: Context, list: List<SubscriptionReminder>) {
        val manager = app.getSystemService(AlarmManager::class.java) ?: return
        val now = System.currentTimeMillis()
        for (r in list) {
            if (r.atMs <= now) continue
            manager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, r.atMs, alarmIntent(app, r, PendingIntent.FLAG_UPDATE_CURRENT)!!)
        }
    }

    private fun cancelAlarm(app: Context, id: Int) {
        val manager = app.getSystemService(AlarmManager::class.java) ?: return
        val pending = alarmIntent(app, SubscriptionReminder(id, 0, "", "", ""), PendingIntent.FLAG_NO_CREATE) ?: return
        manager.cancel(pending)
        pending.cancel()
    }

    /** The alarm intent. Only the request code ([SubscriptionReminder.id]) tells one reminder from another. */
    private fun alarmIntent(app: Context, r: SubscriptionReminder, flag: Int): PendingIntent? {
        val intent = Intent(app, SubscriptionReminderReceiver::class.java).setAction(ACTION)
            .putExtra("id", r.id)
            .putExtra("title", r.title)
            .putExtra("text", r.text)
            .putExtra("subscriptionId", r.subscriptionId)
        return PendingIntent.getBroadcast(app, r.id, intent, flag or PendingIntent.FLAG_IMMUTABLE)
    }

    /** Shows a notification on the reminders channel. A tap opens the app on the subscription. */
    fun notify(context: Context, id: Int, title: String, text: String, subscriptionId: String) {
        val app = context.applicationContext
        val manager = app.getSystemService(NotificationManager::class.java) ?: return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            manager.createNotificationChannel(
                NotificationChannel(CHANNEL_ID, app.getString(R.string.subscription_channel), NotificationManager.IMPORTANCE_DEFAULT).apply {
                    description = app.getString(R.string.subscription_channel_description)
                },
            )
        }
        val open = PendingIntent.getActivity(
            app,
            id,
            Intent(app, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
                putExtra(MainActivity.EXTRA_OPEN_TARGET, "subscription:$subscriptionId")
            },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val notification = NotificationCompat.Builder(app, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_koban)
            .setContentTitle(title)
            .setContentText(text)
            .setStyle(NotificationCompat.BigTextStyle().bigText(text))
            .setAutoCancel(true)
            .setContentIntent(open)
            .build()
        manager.notify(id, notification)
    }
}

/** Shows the notification when the alarm of a reminder goes off. */
class SubscriptionReminderReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        if (intent?.action != SubscriptionReminders.ACTION) return
        SubscriptionReminders.notify(
            context,
            intent.getIntExtra("id", 0),
            intent.getStringExtra("title") ?: return,
            intent.getStringExtra("text") ?: return,
            intent.getStringExtra("subscriptionId") ?: return,
        )
    }
}
