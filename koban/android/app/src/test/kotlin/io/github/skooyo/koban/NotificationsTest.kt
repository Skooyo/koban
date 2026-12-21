package io.github.skooyo.koban

import android.app.NotificationManager
import android.content.Context
import androidx.test.core.app.ApplicationProvider
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class NotificationsTest {
    private val context: Context = ApplicationProvider.getApplicationContext()
    private val manager = context.getSystemService(NotificationManager::class.java)

    private fun shown(id: Int): Triple<String, String, String?> {
        val n = shadowOf(manager).getNotification(id)
        val target = shadowOf(n.contentIntent).savedIntent.getStringExtra(MainActivity.EXTRA_OPEN_TARGET)
        return Triple(n.channelId, n.extras.getCharSequence("android.title").toString(), target)
    }

    @Test fun budgetAndSubscriptionAlertsUseTheirOwnChannelAndTapTarget() {
        showBudgetAlert(context, 5, "Food is near its limit", "RM 80.00 of RM 100.00 this month.", "food")
        SubscriptionReminders.notify(context, 6, "ChatGPT renews in 3 days", "About RM 89.00", "sub-1")
        assertEquals(Triple("budget_alerts", "Food is near its limit", "budget:food"), shown(5))
        assertEquals(Triple("subscription_reminders", "ChatGPT renews in 3 days", "subscription:sub-1"), shown(6))

        showBudgetAlert(context, 5, "Food is over its limit", "RM 120.00 of RM 100.00 this month.", "food")
        assertEquals(2, shadowOf(manager).size())
        assertEquals("Food is over its limit", shown(5).second)
    }
}
