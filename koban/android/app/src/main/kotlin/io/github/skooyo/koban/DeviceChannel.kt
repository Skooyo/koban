package io.github.skooyo.koban

import android.Manifest
import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Matrix
import android.media.ExifInterface
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.provider.Settings
import android.speech.RecognizerIntent
import android.text.format.DateUtils
import androidx.core.content.FileProvider
import androidx.core.graphics.drawable.toBitmap
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.io.OutputStream

/**
 * The device channel: launcher apps, permissions, gallery, receipt photo shrink, share, the online build values and relative times.
 * [work] runs a block on the plugin executor and replies on the main thread.
 * [activity] gives the attached activity, or null.
 */
internal class DeviceChannel(
    private val app: Context,
    private val work: (MethodChannel.Result, String, () -> Any?) -> Unit,
    private val activity: () -> Activity?,
) {
    private var pendingAlerts: MethodChannel.Result? = null
    private var pendingStorage: MethodChannel.Result? = null
    private var pendingSave: Pair<MethodChannel.Result, String>? = null
    private var pendingOpen: MethodChannel.Result? = null
    private var pendingSpeech: MethodChannel.Result? = null

    fun onCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "installedApps" -> work(result, "NATIVE_ERROR") { loadApps() }
            "appLabels" -> work(result, "NATIVE_ERROR") { labels(call.argument<List<String>>("packages")!!) }
            "sdkInt" -> result.success(Build.VERSION.SDK_INT)
            "onlineConfig" -> result.success(
                mapOf(
                    "supabaseUrl" to BuildConfig.SUPABASE_URL,
                    "supabaseKey" to BuildConfig.SUPABASE_KEY,
                    "googleWebClientId" to BuildConfig.GOOGLE_WEB_CLIENT_ID,
                ),
            )
            // The 0.1.1 text, for example "3 hours ago". Small numbers come over the channel as Int.
            "relativeTime" -> result.success(
                DateUtils.getRelativeTimeSpanString(
                    call.argument<Number>("time")!!.toLong(),
                    call.argument<Number>("now")!!.toLong(),
                    DateUtils.MINUTE_IN_MILLIS,
                ).toString(),
            )
            "versionName" -> work(result, "NATIVE_ERROR") { app.packageManager.getPackageInfo(app.packageName, 0).versionName }
            "notificationsAllowed" -> result.success(notificationsAllowed())
            "shouldShowNotificationRationale" -> result.success(
                Build.VERSION.SDK_INT >= 33 &&
                    activity()?.shouldShowRequestPermissionRationale(Manifest.permission.POST_NOTIFICATIONS) == true,
            )
            "requestNotificationPermission" -> {
                val host = activity()
                if (notificationsAllowed() || host == null || pendingAlerts != null) {
                    result.success(notificationsAllowed())
                } else {
                    pendingAlerts = result
                    host.requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), ALERTS_CODE)
                }
            }
            "openAppNotificationSettings" -> {
                open(
                    Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                        .putExtra(Settings.EXTRA_APP_PACKAGE, app.packageName),
                )
                result.success(null)
            }
            "openAppInfo" -> {
                open(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", app.packageName, null)))
                result.success(null)
            }
            "scheduleSubscriptionReminders" -> work(result, "NATIVE_ERROR") {
                SubscriptionReminders.schedule(
                    app,
                    (call.arguments as List<*>).map {
                        val m = it as Map<*, *>
                        SubscriptionReminder(
                            (m["id"] as Number).toInt(),
                            (m["atMs"] as Number).toLong(),
                            m["title"] as String,
                            m["text"] as String,
                            m["subscriptionId"] as String,
                        )
                    },
                )
            }
            "showSubscriptionAlert" -> work(result, "NATIVE_ERROR") {
                SubscriptionReminders.notify(
                    app,
                    call.argument<Number>("id")!!.toInt(),
                    call.argument<String>("title")!!,
                    call.argument<String>("text")!!,
                    call.argument<String>("subscriptionId")!!,
                )
            }
            "showBudgetAlert" -> work(result, "NATIVE_ERROR") {
                showBudgetAlert(
                    app,
                    call.argument<Number>("id")!!.toInt(),
                    call.argument<String>("title")!!,
                    call.argument<String>("text")!!,
                    call.argument<String>("categoryId")!!,
                )
            }
            "showNotice" -> work(result, "NATIVE_ERROR") { showNotice(app, notice(call)) }
            "setWaiting" -> work(result, "NATIVE_ERROR") {
                WaitingPayments.set(app, call.argument<List<String>>("ids")!!.toSet())
            }
            "scheduleEvening" -> work(result, "NATIVE_ERROR") {
                EveningAlarm.schedule(app, call.argument<Number>("hour")?.toInt())
            }
            "shrinkReceipt" -> work(result, "NATIVE_ERROR") { shrinkReceipt(call.argument<String>("path")!!) }
            "storageAllowed" -> result.success(storageAllowed())
            "requestStoragePermission" -> {
                val host = activity()
                if (storageAllowed() || host == null || pendingStorage != null) {
                    result.success(storageAllowed())
                } else {
                    pendingStorage = result
                    host.requestPermissions(arrayOf(Manifest.permission.WRITE_EXTERNAL_STORAGE), STORAGE_CODE)
                }
            }
            "saveImageToGallery" -> work(result, "GALLERY") {
                saveToGallery(call.argument<String>("path")!!, call.argument<String>("displayName")!!).toString()
            }
            "saveDocument" -> {
                val pick = Intent(Intent.ACTION_CREATE_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE)
                    .setType(call.argument<String>("mimeType")!!)
                    .putExtra(Intent.EXTRA_TITLE, call.argument<String>("name")!!)
                if (startPicker(pick, SAVE_CODE, result)) pendingSave = result to call.argument<String>("path")!!
            }
            "openDocument" -> {
                val pick = Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType("*/*")
                if (startPicker(pick, OPEN_CODE, result)) pendingOpen = result
            }
            "hearSpeech" -> {
                val listen = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
                    .putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                    .putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 5)
                    .putExtra(RecognizerIntent.EXTRA_PROMPT, call.argument<String>("prompt")!!)
                call.argument<String>("language")?.let { listen.putExtra(RecognizerIntent.EXTRA_LANGUAGE, it) }
                if (startPicker(listen, SPEECH_CODE, result)) pendingSpeech = result
            }
            "shareText" -> {
                val send = Intent(Intent.ACTION_SEND).setType("text/plain")
                    .putExtra(Intent.EXTRA_TEXT, call.argument<String>("text")!!)
                val title = call.argument<String>("chooserTitle")!!
                val image = call.argument<String>("imagePath")
                if (image != null) {
                    work(result, "NATIVE_ERROR") {
                        attach(send, image)
                        openChooser(send, title)
                    }
                } else {
                    // On the main thread: an activity start does no disk work.
                    try {
                        openChooser(send, title)
                        result.success(null)
                    } catch (e: RuntimeException) {
                        result.error("NATIVE_ERROR", e.message, null)
                    }
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun notice(call: MethodCall) = Notice(
        channel = NoticeChannel.valueOf(call.argument<String>("channel")!!),
        tag = call.argument<String>("tag")!!,
        title = call.argument<String>("title")!!,
        lines = call.argument<List<String>>("lines")!!,
        target = call.argument<String>("target")!!,
        lockTitle = call.argument<String>("lockTitle")!!,
        buttons = call.argument<List<Map<String, String?>>>("buttons")!!.map { NoticeButton(it["label"]!!, it["target"], it["task"]) },
        silent = call.argument<Boolean>("silent")!!,
        goneAfterMs = call.argument<Number>("goneAfterMs")!!.toLong(),
    )

    /** Takes the answer of a permission dialog. Returns true when the request code is ours. */
    fun onPermissionResult(requestCode: Int, grantResults: IntArray): Boolean {
        val granted = grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
        val result = when (requestCode) {
            ALERTS_CODE -> pendingAlerts.also { pendingAlerts = null }
            STORAGE_CODE -> pendingStorage.also { pendingStorage = null }
            else -> return false
        }
        result?.success(granted)
        return true
    }

    /** Opens a file picker or the speech box. False when it cannot open: [result] then has its answer. */
    private fun startPicker(pick: Intent, code: Int, result: MethodChannel.Result): Boolean {
        val host = activity()
        if (host == null || pendingSave != null || pendingOpen != null || pendingSpeech != null) {
            result.error("NATIVE_ERROR", "No picker", null)
            return false
        }
        return try {
            host.startActivityForResult(pick, code)
            true
        } catch (e: ActivityNotFoundException) {
            result.error("NATIVE_ERROR", e.message, null)
            false
        }
    }

    /** Takes the answer of [startPicker]. [data] is null after a cancel. Returns true when the request code is ours. */
    fun onActivityResult(requestCode: Int, data: Intent?): Boolean {
        val uri = data?.data
        when (requestCode) {
            SAVE_CODE -> {
                val (result, path) = pendingSave ?: return true
                pendingSave = null
                if (uri == null) result.success(false) else work(result, "NATIVE_ERROR") {
                    // "wt" also shortens a longer file that was there before.
                    (app.contentResolver.openOutputStream(uri, "wt") ?: throw IOException("No output")).use { out ->
                        File(path).inputStream().use { it.copyTo(out) }
                    }
                    true
                }
            }
            OPEN_CODE -> {
                val result = pendingOpen ?: return true
                pendingOpen = null
                if (uri == null) result.success(null) else work(result, "NATIVE_ERROR") {
                    val copy = File(File(app.cacheDir, "backup").apply { mkdirs() }, "picked.koban")
                    (app.contentResolver.openInputStream(uri) ?: throw IOException("No input")).use { input ->
                        copy.outputStream().use { input.copyTo(it) }
                    }
                    copy.absolutePath
                }
            }
            SPEECH_CODE -> {
                pendingSpeech?.success(data?.getStringArrayListExtra(RecognizerIntent.EXTRA_RESULTS))
                pendingSpeech = null
            }
            else -> return false
        }
        return true
    }

    /** Answers each open permission call once with the current state. The activity or the engine is gone. */
    fun cancelPending() {
        val alerts = pendingAlerts
        val storage = pendingStorage
        pendingAlerts = null
        pendingStorage = null
        val save = pendingSave
        val open = pendingOpen
        pendingSave = null
        pendingOpen = null
        val speech = pendingSpeech
        pendingSpeech = null
        speech?.success(null)
        save?.first?.success(false)
        open?.success(null)
        alerts?.success(runCatching { notificationsAllowed() }.getOrDefault(false))
        storage?.success(runCatching { storageAllowed() }.getOrDefault(false))
    }

    private fun notificationsAllowed() = Build.VERSION.SDK_INT < 33 ||
        app.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED

    private fun storageAllowed() = Build.VERSION.SDK_INT >= 29 ||
        app.checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE) == PackageManager.PERMISSION_GRANTED

    private fun open(intent: Intent) {
        try {
            app.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        } catch (_: ActivityNotFoundException) {
            // No such settings page on this phone.
        }
    }

    private fun openChooser(send: Intent, title: String) =
        app.startActivity(Intent.createChooser(send, title).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))

    /**
     * Adds the picture at [path] to [send] as a JPEG that the picked app can read. The app that gets it shows
     * the text as the caption. A picture that does not decode is left out: the text still goes.
     */
    private fun attach(send: Intent, path: String) {
        val bitmap = BitmapFactory.decodeFile(path) ?: return
        val file = File(File(app.cacheDir, "share").apply { mkdirs() }, "payment-qr.jpg")
        try {
            file.outputStream().use { writeJpeg(bitmap, it) }
        } finally {
            bitmap.recycle()
        }
        val uri = FileProvider.getUriForFile(app, "${app.packageName}.share", file)
        send.setType("image/jpeg").putExtra(Intent.EXTRA_STREAM, uri).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        // The read permission goes with the clip data.
        send.clipData = ClipData.newRawUri(null, uri)
    }

    private fun labels(packages: List<String>): Map<String, String> {
        val pm = app.packageManager
        return packages.associateWith { pkg ->
            runCatching { pm.getApplicationLabel(pm.getApplicationInfo(pkg, 0)).toString() }.getOrDefault(pkg)
        }
    }

    /** Port of 0.1.1 `PaymentAppsViewModel.loadApps` without the sort. */
    private fun loadApps(): List<Map<String, Any?>> {
        val pm = app.packageManager
        val iconPx = (40 * app.resources.displayMetrics.density).toInt()
        val intent = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
        return pm.queryIntentActivities(intent, 0)
            .map { it.activityInfo.packageName }
            .filter { it != app.packageName }
            .distinct()
            .mapNotNull { pkg ->
                runCatching {
                    val info = pm.getApplicationInfo(pkg, 0)
                    val icon = runCatching {
                        val bitmap = pm.getApplicationIcon(info).toBitmap(iconPx, iconPx)
                        ByteArrayOutputStream().also { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }.toByteArray()
                    }.getOrNull()
                    mapOf("packageName" to pkg, "label" to pm.getApplicationLabel(info).toString(), "icon" to icon)
                }.getOrNull()
            }
    }

    /** Port of 0.1.1 `QrStore.saveToGallery`: writes the picture to Pictures/Koban as a JPEG. */
    private fun saveToGallery(path: String, displayName: String): Uri {
        val bitmap = BitmapFactory.decodeFile(path) ?: throw IllegalArgumentException("That file isn't an image.")
        try {
            val resolver = app.contentResolver
            val collection = MediaStore.Images.Media.EXTERNAL_CONTENT_URI
            val values = ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, displayName)
                put(MediaStore.MediaColumns.MIME_TYPE, "image/jpeg")
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                values.put(MediaStore.MediaColumns.RELATIVE_PATH, "Pictures/Koban")
                values.put(MediaStore.MediaColumns.IS_PENDING, 1)
                val uri = resolver.insert(collection, values) ?: throw IOException("Couldn't save to gallery.")
                try {
                    resolver.openOutputStream(uri)?.use { writeJpeg(bitmap, it) }
                        ?: throw IOException("Couldn't save to gallery.")
                    resolver.update(uri, ContentValues().apply { put(MediaStore.MediaColumns.IS_PENDING, 0) }, null, null)
                } catch (e: Exception) {
                    resolver.delete(uri, null, null)
                    throw e
                }
                return uri
            }

            @Suppress("DEPRECATION")
            val dir = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_PICTURES), "Koban")
            dir.mkdirs()
            val file = File(dir, displayName)
            @Suppress("DEPRECATION")
            val dataColumn = MediaStore.MediaColumns.DATA
            // Before Q, deleting a row also deletes its file: drop the old row before the new write.
            resolver.delete(collection, "$dataColumn = ?", arrayOf(file.absolutePath))
            file.outputStream().use { writeJpeg(bitmap, it) }
            values.put(dataColumn, file.absolutePath)
            return resolver.insert(collection, values) ?: throw IOException("Couldn't save to gallery.")
        } finally {
            bitmap.recycle()
        }
    }

    /**
     * Port of 0.1.1 `ReceiptCloudClient.shrink`: longest side 1600 px, JPEG quality 85, upright.
     * Keeps the upload well under the 2 MB limit. Null when the file is not an image.
     */
    private fun shrinkReceipt(path: String): ByteArray? {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(path, bounds) // returns null: it fills only bounds
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null
        var sample = 1
        while (maxOf(bounds.outWidth, bounds.outHeight) / (sample * 2) >= MAX_SIDE) sample *= 2
        var bitmap = BitmapFactory.decodeFile(path, BitmapFactory.Options().apply { inSampleSize = sample }) ?: return null
        val scale = MAX_SIDE.toFloat() / maxOf(bitmap.width, bitmap.height)
        try {
            val degrees = when (ExifInterface(path).getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)) {
                ExifInterface.ORIENTATION_ROTATE_90 -> 90f
                ExifInterface.ORIENTATION_ROTATE_180 -> 180f
                ExifInterface.ORIENTATION_ROTATE_270 -> 270f
                else -> 0f
            }
            if (scale < 1f || degrees != 0f) {
                val m = Matrix().apply { if (scale < 1f) postScale(scale, scale); postRotate(degrees) }
                val moved = Bitmap.createBitmap(bitmap, 0, 0, bitmap.width, bitmap.height, m, true)
                if (moved !== bitmap) bitmap.recycle()
                bitmap = moved
            }
            return ByteArrayOutputStream().use { out ->
                bitmap.compress(Bitmap.CompressFormat.JPEG, 85, out)
                out.toByteArray()
            }
        } finally {
            bitmap.recycle()
        }
    }

    private fun writeJpeg(bitmap: Bitmap, out: OutputStream) {
        // JPEG has no alpha: put a transparent QR on white, or its background turns black.
        val opaque = if (bitmap.hasAlpha()) {
            Bitmap.createBitmap(bitmap.width, bitmap.height, Bitmap.Config.ARGB_8888).also {
                Canvas(it).apply { drawColor(Color.WHITE); drawBitmap(bitmap, 0f, 0f, null) }
            }
        } else {
            bitmap
        }
        try {
            if (!opaque.compress(Bitmap.CompressFormat.JPEG, 95, out)) throw IOException("Couldn't save to gallery.")
        } finally {
            if (opaque !== bitmap) opaque.recycle()
        }
    }

    companion object {
        const val ALERTS_CODE = 4201
        const val STORAGE_CODE = 4202
        const val SAVE_CODE = 4203
        const val OPEN_CODE = 4204
        const val SPEECH_CODE = 4205
        private const val MAX_SIDE = 1600
    }
}
