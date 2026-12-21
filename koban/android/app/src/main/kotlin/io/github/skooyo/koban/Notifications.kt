package io.github.skooyo.koban

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import androidx.annotation.StringRes
import androidx.core.app.NotificationCompat

/** The channel of the budget alerts. It is a channel of its own, so the owner can turn off only these in Android. */
const val BUDGET_CHANNEL_ID = "budget_alerts"

/** Shows a budget alert. A tap opens the app on the category [categoryId]. */
fun showBudgetAlert(context: Context, id: Int, title: String, text: String, categoryId: String) = showNotification(
    context, BUDGET_CHANNEL_ID, R.string.budget_channel, R.string.budget_channel_description,
    id, title, text, "budget:$categoryId",
)

/** Shows a notification on [channelId]. A tap opens the app with the open target [target]. */
fun showNotification(
    context: Context,
    channelId: String,
    @StringRes channelName: Int,
    @StringRes channelDescription: Int,
    id: Int,
    title: String,
    text: String,
    target: String,
) {
    val app = context.applicationContext
    val manager = app.getSystemService(NotificationManager::class.java) ?: return
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
        manager.createNotificationChannel(
            NotificationChannel(channelId, app.getString(channelName), NotificationManager.IMPORTANCE_DEFAULT).apply {
                description = app.getString(channelDescription)
            },
        )
    }
    val open = PendingIntent.getActivity(
        app,
        id,
        Intent(app, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
            putExtra(MainActivity.EXTRA_OPEN_TARGET, target)
        },
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
    )
    val notification = NotificationCompat.Builder(app, channelId)
        .setSmallIcon(R.drawable.ic_stat_koban)
        .setContentTitle(title)
        .setContentText(text)
        .setStyle(NotificationCompat.BigTextStyle().bigText(text))
        .setAutoCancel(true)
        .setContentIntent(open)
        .build()
    manager.notify(id, notification)
}
