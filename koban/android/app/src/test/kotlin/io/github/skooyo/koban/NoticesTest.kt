package io.github.skooyo.koban

import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.provider.Settings
import androidx.test.core.app.ApplicationProvider
import com.expensetracker.app.listener.BootCompletedReceiver
import com.expensetracker.app.listener.CaptureQueueTestSupport
import com.expensetracker.app.listener.CaptureSignal
import com.expensetracker.app.listener.ListenerKeepAliveService
import java.time.Instant
import java.util.Calendar
import java.util.TimeZone
import java.util.concurrent.Executor
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class NoticesTest {
    private val device = "io.github.skooyo.koban/device"
    private val capture = "io.github.skooyo.koban/capture"
    private val context: Context = ApplicationProvider.getApplicationContext()
    private val manager = context.getSystemService(NotificationManager::class.java)
    private val alarms = shadowOf(context.getSystemService(AlarmManager::class.java))
    private val messenger = FakeMessenger()
    private var wakes = 0

    @Before fun setUp() {
        CaptureQueueTestSupport.reset()
        CaptureSignal.wake = { wakes++ }
        KobanNativePlugin(Executor { it.run() }).register(context, messenger)
    }

    @After fun tearDown() {
        CaptureSignal.wake = {}
        CaptureQueueTestSupport.reset()
    }

    private fun button(label: String, target: String? = null, task: String? = null) =
        mapOf("label" to label, "target" to target, "task" to task)

    /** Sends a notice as the Dart side does. */
    private fun send(
        tag: String,
        channel: String = "PAYMENT",
        title: String = "RM 15.00 at Restoran Contoh",
        lines: List<String> = listOf("Food"),
        target: String = "check:",
        buttons: List<Map<String, String?>> = emptyList(),
        silent: Boolean = false,
        goneAfterMs: Int = 0,
    ) = messenger.call(
        device,
        "showNotice",
        mapOf(
            "channel" to channel, "tag" to tag, "title" to title, "lines" to lines, "target" to target,
            "lockTitle" to "A payment to check", "buttons" to buttons, "silent" to silent, "goneAfterMs" to goneAfterMs,
        ),
    )

    private fun shown(tag: String): Notification = shadowOf(manager).getNotification(tag, NOTICE_ID)

    private fun shownTags() = manager.activeNotifications.map { it.tag }.toSet()

    private fun Notification.extra(key: String) = extras.getCharSequence(key)?.toString()

    /** Every text that a notification holds. */
    @Suppress("DEPRECATION")
    private fun Notification.texts() = extras.keySet().mapNotNull { (extras.get(it) as? CharSequence)?.toString() }

    private fun PendingIntent.extra(key: String) = shadowOf(this).savedIntent.getStringExtra(key)

    private fun PendingIntent.target() = extra(MainActivity.EXTRA_OPEN_TARGET)

    /** The times of the evening alarms, taken out. */
    private fun drainAlarms(): List<Long> = generateSequence { alarms.nextScheduledAlarm }
        .filter { shadowOf(it.operation).savedIntent.action == EveningAlarm.ACTION }
        .map { it.triggerAtTime }
        .toList()

    private fun nextAt(hour: Int) = EveningAlarm.next(Calendar.getInstance(), hour)

    @Test fun aNoticeShowsItsTextsAndTheLockScreenShowsOnlyTheLockTitle() {
        send("payment:p1", lines = listOf("Food", "From Maybank"), target = "check:p1", silent = true, goneAfterMs = 60_000)
        val n = shown("payment:p1")
        assertEquals("each_payment", n.channelId)
        assertEquals("Each new payment", manager.getNotificationChannel("each_payment").name.toString())
        assertEquals("RM 15.00 at Restoran Contoh", n.extra(Notification.EXTRA_TITLE))
        assertEquals("Food · From Maybank", n.extra(Notification.EXTRA_TEXT))
        assertEquals("Food\nFrom Maybank", n.extra(Notification.EXTRA_BIG_TEXT))
        assertEquals(60_000L, n.timeoutAfter)
        assertEquals("check:p1", n.contentIntent.target())
        // A silent notice joins a group whose summary, which does not exist, makes the sound.
        assertEquals(Notification.GROUP_ALERT_SUMMARY, n.groupAlertBehavior)
        assertEquals(Notification.VISIBILITY_PRIVATE, n.visibility)
        assertEquals(listOf("A payment to check"), n.publicVersion.texts())

        // The same tag replaces the notice, with its sound and time limit.
        send("payment:p1", title = "RM 16.00 at Restoran Contoh")
        assertEquals(1, shadowOf(manager).size())
        assertEquals("RM 16.00 at Restoran Contoh", shown("payment:p1").extra(Notification.EXTRA_TITLE))
        assertEquals(Notification.GROUP_ALERT_ALL, shown("payment:p1").groupAlertBehavior)
        assertEquals(0L, shown("payment:p1").timeoutAfter)
    }

    @Test fun twoNoticesKeepTheirOwnTapTargetsAndButtons() {
        val checkAll = button("Check all", target = "check:")
        send("payment:p1", target = "check:p1", buttons = listOf(checkAll, button("Edit", target = "edit:p1")))
        send("payment:p2", target = "check:p2", buttons = listOf(checkAll, button("Edit", target = "edit:p2")))
        for (id in listOf("p1", "p2")) {
            val n = shown("payment:$id")
            assertEquals("check:$id", n.contentIntent.target())
            assertEquals(listOf("Check all" to "check:", "Edit" to "edit:$id"), n.actions.map { it.title.toString() to it.actionIntent.target() })
            // A button has to name the notice that it closes.
            assertEquals(List(2) { "payment:$id" }, n.actions.map { it.actionIntent.extra(MainActivity.EXTRA_CANCEL_TAG) })
        }
    }

    @Test fun aTaskButtonGoesAtOnceAndItsTaskWaitsUntilDartFinishesIt() {
        for (id in listOf("p1", "p2")) {
            send(
                "payment:$id", title = "Payment $id", target = "check:$id",
                buttons = listOf(button("Save", task = "save:$id"), button("Not an expense", task = "drop:$id")),
            )
        }
        NoticeTaskReceiver().onReceive(context, shadowOf(shown("payment:p1").actions[0].actionIntent).savedIntent)

        val n = shown("payment:p1")
        assertEquals(0, n.actions.orEmpty().size)
        assertEquals(listOf("each_payment", "Payment p1", "One moment…"), listOf(n.channelId, n.extra(Notification.EXTRA_TITLE), n.extra(Notification.EXTRA_TEXT)))
        assertEquals("check:p1", n.contentIntent.target())
        assertEquals(listOf("A payment to check"), n.publicVersion.texts())
        assertEquals(2, shown("payment:p2").actions.size)
        assertEquals(1, wakes)

        assertEquals(listOf("save:p1"), messenger.call(capture, "takeTasks"))
        NoticeTaskReceiver().onReceive(context, shadowOf(shown("payment:p2").actions[1].actionIntent).savedIntent)
        assertEquals(setOf("save:p1", "drop:p2"), (messenger.call(capture, "takeTasks") as List<*>).toSet())
        messenger.call(capture, "finishTask", mapOf("task" to "save:p1"))
        assertEquals(listOf("drop:p2"), messenger.call(capture, "takeTasks"))
    }

    @Test fun theNextEveningIsTheFirstTimeAfterNowOnThePhoneClock() {
        fun next(zone: String, now: String) =
            Instant.ofEpochMilli(
                EveningAlarm.next(Calendar.getInstance(TimeZone.getTimeZone(zone)).apply { timeInMillis = Instant.parse(now).toEpochMilli() }, 21),
            ).toString()
        // 21:00 in Kuala Lumpur is 13:00 UTC.
        assertEquals("2026-12-31T13:00:00Z", next("Asia/Kuala_Lumpur", "2026-12-31T12:59:59.999Z"))
        assertEquals("2027-01-01T13:00:00Z", next("Asia/Kuala_Lumpur", "2026-12-31T13:00:00Z"))
        assertEquals("2027-01-01T13:00:00Z", next("Asia/Kuala_Lumpur", "2026-12-31T13:00:01Z"))
        // The clock in New York goes 1 hour forward in this night: the next 21:00 comes after 23 hours.
        assertEquals("2027-03-15T01:00:00Z", next("America/New_York", "2027-03-14T02:00:00Z"))
    }

    @Test fun theEveningAlarmFollowsTheHourAndComesBackAfterAReboot() {
        messenger.call(device, "scheduleEvening", mapOf("hour" to 21))
        assertEquals(listOf(nextAt(21)), drainAlarms())
        // The alarm is out of the list but its intent still waits: the same hour must not set it again.
        messenger.call(device, "scheduleEvening", mapOf("hour" to 21))
        assertEquals(emptyList<Long>(), drainAlarms())

        BootCompletedReceiver().onReceive(context, Intent(Intent.ACTION_BOOT_COMPLETED))
        messenger.call(device, "scheduleEvening", mapOf("hour" to 20))
        assertEquals(listOf(nextAt(20)), drainAlarms())
        BootCompletedReceiver().onReceive(context, Intent(Intent.ACTION_BOOT_COMPLETED))
        assertEquals(listOf(nextAt(20)), drainAlarms())

        BootCompletedReceiver().onReceive(context, Intent(Intent.ACTION_BOOT_COMPLETED))
        messenger.call(device, "scheduleEvening", mapOf("hour" to null))
        assertEquals(emptyList<Long>(), drainAlarms())
        BootCompletedReceiver().onReceive(context, Intent(Intent.ACTION_BOOT_COMPLETED))
        assertEquals(emptyList<Long>(), drainAlarms())
    }

    @Test fun theEveningAlarmGivesDartOneTaskAndSetsTheNextEvening() {
        EveningAlarm.schedule(context, 21)
        val fired = shadowOf(alarms.nextScheduledAlarm!!.operation).savedIntent
        val before = System.currentTimeMillis()
        EveningAlarmReceiver().onReceive(context, fired)
        val (kind, time) = NoticeTasks.all(context).single().split(":")
        assertEquals("evening", kind)
        assertEquals(true, time.toLong() in before..System.currentTimeMillis())
        assertEquals(1, wakes)
        assertEquals(listOf(nextAt(21)), drainAlarms())
    }

    @Test fun noticesAboutPaymentsThatNoLongerWaitGoAway() {
        for (id in listOf("p1", "p2")) send("payment:$id")
        send("payment:saved", title = "Saved", goneAfterMs = 5_000)
        send("check", channel = "CHECK")
        send("week", channel = "WEEK")

        messenger.call(device, "setWaiting", mapOf("ids" to listOf("p2")))
        assertEquals(setOf("payment:p2", "payment:saved", "check", "week"), shownTags())
        messenger.call(device, "setWaiting", mapOf("ids" to emptyList<String>()))
        assertEquals(setOf("payment:saved", "week"), shownTags())
    }

    @Test fun theTrackingNotificationCountsThePaymentsAndStaysAwayAfterADismissUntilOneWaits() {
        val name = ComponentName(context.packageName, "com.expensetracker.app.listener.ExpenseNotificationListener")
        Settings.Secure.putString(context.contentResolver, "enabled_notification_listeners", name.flattenToString())
        fun waiting(vararg ids: String) = messenger.call(device, "setWaiting", mapOf("ids" to ids.toList()))
        fun tracking(): List<Pair<String?, String?>> = manager.activeNotifications.filter { it.id == 1001 }
            .map { it.notification.extra(Notification.EXTRA_TITLE) to it.notification.contentIntent.target() }

        waiting("p1", "p2")
        assertEquals(emptyList<Any>(), tracking())
        val service = Robolectric.buildService(ListenerKeepAliveService::class.java).create().startCommand(0, 1)
        try {
            assertEquals(listOf("2 payments to check" to "check:"), tracking())
            waiting("p1")
            assertEquals(listOf("1 payment to check" to "check:"), tracking())
            waiting()
            assertEquals(listOf("Tracking payment notifications" to null), tracking())
            waiting("p1", "p2")
            assertEquals(listOf("2 payments to check" to "check:"), tracking())

            manager.cancel(1001)
            waiting()
            assertEquals(emptyList<Any>(), tracking())
            waiting("p3")
            assertEquals(listOf("1 payment to check" to "check:"), tracking())
        } finally {
            // It also clears the static flag of the service for the next test.
            service.destroy()
        }
        manager.cancel(1001)
        waiting("p3", "p4")
        assertEquals(emptyList<Any>(), tracking())
    }
}
