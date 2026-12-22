package com.expensetracker.app.listener

import android.content.Context

/** What the listener needs before Dart runs, in SharedPreferences: a copy of the chosen payment apps, and how far it got. */
object PaymentAppsMirror {
    private const val FILE = "koban_capture"
    private const val KEY = "payment_apps"
    private const val HANDLED_UNTIL = "handled_until"

    /** Returns null when the copy was never written. */
    fun read(context: Context): Set<String>? =
        context.getSharedPreferences(FILE, Context.MODE_PRIVATE).getStringSet(KEY, null)?.toSet()

    fun write(context: Context, apps: Set<String>) {
        context.getSharedPreferences(FILE, Context.MODE_PRIVATE).edit().putStringSet(KEY, apps).commit()
    }

    /** The post time (epoch ms) up to which the listener handled each notification. Null before the first connection. */
    fun handledUntil(context: Context): Long? =
        context.getSharedPreferences(FILE, Context.MODE_PRIVATE).getLong(HANDLED_UNTIL, -1).takeIf { it >= 0 }

    fun setHandledUntil(context: Context, postTime: Long) {
        if (postTime <= (handledUntil(context) ?: -1)) return
        context.getSharedPreferences(FILE, Context.MODE_PRIVATE).edit().putLong(HANDLED_UNTIL, postTime).apply()
    }
}
