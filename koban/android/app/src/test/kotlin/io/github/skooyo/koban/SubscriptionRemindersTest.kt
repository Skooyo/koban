package io.github.skooyo.koban

import android.app.AlarmManager
import android.content.Context
import android.content.Intent
import com.expensetracker.app.listener.BootCompletedReceiver
import androidx.test.core.app.ApplicationProvider
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class SubscriptionRemindersTest {
    private val context: Context = ApplicationProvider.getApplicationContext()
    private val alarms = shadowOf(context.getSystemService(AlarmManager::class.java))
    private val soon = System.currentTimeMillis() + 3_600_000L

    private fun reminder(id: Int, at: Long, text: String = "About RM 89.00 on 15 Jan. Cancel before then if you don't use it.") =
        SubscriptionReminder(id, at, "ChatGPT renews in 3 days", text, "sub-$id")

    @Test fun storedListComesBackExactlyAsSent() {
        val list = listOf(reminder(7, soon), reminder(2_000_000_000, 1_900_000_000_000L, "Line with \"quotes\" and é"))
        assertEquals(list, SubscriptionReminders.decode(SubscriptionReminders.encode(list)))
        assertEquals(emptyList<SubscriptionReminder>(), SubscriptionReminders.decode(SubscriptionReminders.encode(emptyList())))
        assertEquals(emptyList<SubscriptionReminder>(), SubscriptionReminders.decode(null))
    }

    @Test fun scheduleSetsOneAlarmForEachFutureReminderAndReplacesTheOldList() {
        SubscriptionReminders.schedule(context, listOf(reminder(1, soon), reminder(2, soon + 1000), reminder(3, 1L)))
        assertEquals(listOf(soon, soon + 1000), drainAlarms())

        SubscriptionReminders.schedule(context, listOf(reminder(1, soon)))
        SubscriptionReminders.schedule(context, listOf(reminder(2, soon + 5000)))
        assertEquals(listOf(soon + 5000), drainAlarms())
        assertEquals(listOf(2), SubscriptionReminders.stored(context).map { it.id })
    }

    /** The times of the reminder alarms, taken out. The listener watchdog sets alarms too: they stay out. */
    private fun drainAlarms(): List<Long> = generateSequence { alarms.nextScheduledAlarm }
        .filter { shadowOf(it.operation).savedIntent.action == SubscriptionReminders.ACTION }
        .map { it.triggerAtTime }
        .toList()

    @Test fun aRebootLosesTheAlarmsAndTheBootReceiverSetsTheFutureOnesAgain() {
        SubscriptionReminders.schedule(context, listOf(reminder(1, soon), reminder(2, 1L)))
        assertEquals(listOf(soon), drainAlarms())
        assertEquals(emptyList<Long>(), drainAlarms())

        BootCompletedReceiver().onReceive(context, Intent(Intent.ACTION_BOOT_COMPLETED))
        assertEquals(listOf(soon), drainAlarms())
    }
}
