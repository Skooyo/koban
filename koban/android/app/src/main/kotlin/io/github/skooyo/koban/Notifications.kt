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

/** The kinds of [Notice]. Each has a channel of its own, so the owner can turn off one kind in Android. */
enum class NoticeChannel(val id: String, @StringRes val title: Int, @StringRes val description: Int) {
    CHECK("check_payments", R.string.check_channel, R.string.check_channel_description),
    PAYMENT("each_payment", R.string.payment_channel, R.string.payment_channel_description),
    OWED("money_owed", R.string.owed_channel, R.string.owed_channel_description),
    WEEK("week_summary", R.string.week_channel, R.string.week_channel_description),
    MONTH("month_summary", R.string.month_channel, R.string.month_channel_description),
}

/** A button of a notice. It opens the page [target], or it runs [task] in the background. One of them is set. */
data class NoticeButton(val label: String, val target: String?, val task: String?)

/** A notification that the Dart side wrote. The same [tag] again replaces it. */
data class Notice(
    val channel: NoticeChannel,
    val tag: String,
    val title: String,
    val lines: List<String>,
    val target: String,
    /** Shows on a lock screen that hides private text. It has no amount and no name. */
    val lockTitle: String = title,
    val buttons: List<NoticeButton> = emptyList(),
    val silent: Boolean = false,
    /** Android removes it after this time. 0 keeps it. */
    val goneAfterMs: Long = 0,
)

/** Every notice has this number. The tag tells one from another. */
const val NOTICE_ID = 2001

/** Shows [n], or replaces the notice with the same tag. */
fun showNotice(context: Context, n: Notice) = showNotification(
    context, n.channel.id, n.channel.title, n.channel.description, NOTICE_ID, n.title, n.lines.joinToString(" · "), n.target, n,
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
    notice: Notice? = null,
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
    val builder = NotificationCompat.Builder(app, channelId)
        .setSmallIcon(R.drawable.ic_stat_koban)
        .setContentTitle(title)
        .setContentText(text)
        .setStyle(NotificationCompat.BigTextStyle().bigText(notice?.lines?.joinToString("\n") ?: text))
        .setAutoCancel(true)
        // Notices share one number, so the target tells their intents apart.
        .setContentIntent(openIntent(app, if (notice == null) id else target.hashCode(), target))
    if (notice != null) dress(app, builder, notice)
    manager.notify(notice?.tag, id, builder.build())
}

/** Opens the app on the page [target]. A button gives [cancelTag]: Android closes a notification only for a tap on its text. */
internal fun openIntent(app: Context, code: Int, target: String, cancelTag: String? = null): PendingIntent = PendingIntent.getActivity(
    app,
    code,
    Intent(app, MainActivity::class.java).apply {
        flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
        putExtra(MainActivity.EXTRA_OPEN_TARGET, target)
        putExtra(MainActivity.EXTRA_CANCEL_TAG, cancelTag)
    },
    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
)

private fun dress(app: Context, builder: NotificationCompat.Builder, n: Notice) {
    builder
        .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
        .setPublicVersion(
            NotificationCompat.Builder(app, n.channel.id).setSmallIcon(R.drawable.ic_stat_koban).setContentTitle(n.lockTitle).build(),
        )
        .setSilent(n.silent)
    if (n.goneAfterMs > 0) builder.setTimeoutAfter(n.goneAfterMs)
    for (b in n.buttons) {
        val intent = if (b.target != null) {
            openIntent(app, "${n.tag}|${b.target}".hashCode(), b.target, n.tag)
        } else {
            NoticeTaskReceiver.intent(app, b.task!!, n)
        }
        builder.addAction(0, b.label, intent)
    }
}
