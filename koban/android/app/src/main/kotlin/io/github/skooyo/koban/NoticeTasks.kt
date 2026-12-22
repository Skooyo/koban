package io.github.skooyo.koban

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Handler
import android.os.Looper
import com.expensetracker.app.listener.CaptureSignal
import java.util.Calendar

/**
 * What the background Dart engine must do for a notification: a button that the owner pressed
 * ("save:<payment id>", "drop:<payment id>") or the evening message ("evening:<time in ms>").
 * A task stays stored until Dart finished it, so a stop of the app loses no tap.
 */
object NoticeTasks {
    private const val PREFS = "notice_tasks"
    private const val KEY = "tasks"

    @Synchronized
    fun all(context: Context): Set<String> = prefs(context).getStringSet(KEY, null)?.toSet() ?: emptySet()

    @Synchronized
    fun add(context: Context, task: String) = prefs(context).edit().putStringSet(KEY, all(context) + task).apply()

    @Synchronized
    fun remove(context: Context, task: String) = prefs(context).edit().putStringSet(KEY, all(context) - task).apply()

    private fun prefs(context: Context) = context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
}

/** Stores [task] and wakes the Dart engine for it. */
private fun BroadcastReceiver.runInDart(context: Context, task: String) {
    NoticeTasks.add(context, task)
    CaptureSignal.wakeIfQueued(context)
    // With tracking off no service holds the process. The open broadcast does, while the engine starts and works.
    // Android allows 10 seconds. A task that needs more stays stored for the next wake.
    val pending: BroadcastReceiver.PendingResult? = goAsync()
    if (pending != null) Handler(Looper.getMainLooper()).postDelayed({ pending.finish() }, 9_000)
}

/** Takes a tap on a notification button that needs no screen. */
class NoticeTaskReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        val task = intent?.getStringExtra(EXTRA_TASK) ?: return
        // The buttons go at once, so a second tap is not possible. Dart then shows the result in its place.
        showNotice(
            context,
            Notice(
                NoticeChannel.valueOf(intent.getStringExtra(EXTRA_CHANNEL)!!),
                intent.getStringExtra(EXTRA_TAG)!!,
                intent.getStringExtra(EXTRA_TITLE)!!,
                listOf(context.getString(R.string.notice_working)),
                intent.getStringExtra(EXTRA_TARGET)!!,
                intent.getStringExtra(EXTRA_LOCK_TITLE)!!,
                silent = true,
            ),
        )
        runInDart(context, task)
    }

    companion object {
        private const val EXTRA_TASK = "task"
        private const val EXTRA_CHANNEL = "channel"
        private const val EXTRA_TAG = "tag"
        private const val EXTRA_TITLE = "title"
        private const val EXTRA_LOCK_TITLE = "lock_title"
        private const val EXTRA_TARGET = "target"

        fun intent(app: Context, task: String, n: Notice): PendingIntent = PendingIntent.getBroadcast(
            app,
            task.hashCode(),
            Intent(app, NoticeTaskReceiver::class.java)
                .putExtra(EXTRA_TASK, task)
                .putExtra(EXTRA_CHANNEL, n.channel.name)
                .putExtra(EXTRA_TAG, n.tag)
                .putExtra(EXTRA_TITLE, n.title)
                .putExtra(EXTRA_LOCK_TITLE, n.lockTitle)
                .putExtra(EXTRA_TARGET, n.target),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }
}

/**
 * One alarm each evening, at an hour of the phone clock. It says nothing itself: it wakes Dart, which reads
 * the database and decides what to say, so the message is never old.
 * The alarm is inexact, as the subscription reminders are: it can come late and needs no special permission.
 */
// ponytail: a new time zone or clock counts from the next evening on. Upgrade: a receiver for TIMEZONE_CHANGED.
object EveningAlarm {
    const val ACTION = "io.github.skooyo.koban.EVENING"
    private const val PREFS = "evening_alarm"
    private const val KEY_HOUR = "hour"

    /** Sets the alarm to [hour], or turns it off with null. The same hour again leaves a late alarm alone. */
    fun schedule(context: Context, hour: Int?) {
        val app = context.applicationContext
        val prefs = app.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val old = pending(app, PendingIntent.FLAG_NO_CREATE)
        if (hour == null) {
            prefs.edit().remove(KEY_HOUR).apply()
            if (old != null) {
                app.getSystemService(AlarmManager::class.java)?.cancel(old)
                old.cancel()
            }
            return
        }
        if (old != null && prefs.getInt(KEY_HOUR, -1) == hour) return
        prefs.edit().putInt(KEY_HOUR, hour).apply()
        restore(app)
    }

    /** Sets the alarm for the next evening, when the owner wants one. */
    fun restore(context: Context) {
        val app = context.applicationContext
        val hour = app.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getInt(KEY_HOUR, -1)
        if (hour < 0) return
        app.getSystemService(AlarmManager::class.java)
            ?.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, next(Calendar.getInstance(), hour), pending(app, PendingIntent.FLAG_UPDATE_CURRENT)!!)
    }

    /** The first time after [now] that the phone clock shows [hour]:00. */
    internal fun next(now: Calendar, hour: Int): Long {
        val at = (now.clone() as Calendar).apply {
            set(Calendar.HOUR_OF_DAY, hour)
            set(Calendar.MINUTE, 0)
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
        }
        if (!at.after(now)) at.add(Calendar.DAY_OF_MONTH, 1)
        return at.timeInMillis
    }

    private fun pending(app: Context, flag: Int): PendingIntent? = PendingIntent.getBroadcast(
        app, 0, Intent(app, EveningAlarmReceiver::class.java).setAction(ACTION), flag or PendingIntent.FLAG_IMMUTABLE,
    )
}

/** Asks Dart for the evening message and sets the alarm of tomorrow. */
class EveningAlarmReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        if (intent?.action != EveningAlarm.ACTION) return
        EveningAlarm.restore(context)
        runInDart(context, "evening:${System.currentTimeMillis()}")
    }
}
