package io.github.skooyo.koban

import android.app.NotificationManager
import android.content.Intent
import android.os.Bundle
import com.expensetracker.app.listener.CaptureSignal
import com.expensetracker.app.listener.ListenerDisconnectNotifier
import com.expensetracker.app.listener.NotificationAccessHelper
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var openChannel: MethodChannel? = null

    // The page that a tapped notification asks for. Dart takes it, so it opens one page.
    private var openTarget: String? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        flutterEngine.plugins.add(KobanNativePlugin())
        openChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, OPEN_CHANNEL).also { channel ->
            channel.setMethodCallHandler { call, result ->
                if (call.method == "takeTarget") {
                    result.success(openTarget)
                    openTarget = null
                } else {
                    result.notImplemented()
                }
            }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        openTarget = intent?.getStringExtra(EXTRA_OPEN_TARGET)
        cancelNotice(intent)
        // A restart of the activity gives the same intent again: it must not open the page again.
        intent?.removeExtra(EXTRA_OPEN_TARGET)
        super.onCreate(savedInstanceState)
        reconnectIfAsked(intent)
    }

    // The launch mode is singleTop: a tap on the disconnect alert arrives here.
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        reconnectIfAsked(intent)
        cancelNotice(intent)
        // The app already runs: keep the target and tell Dart to take it.
        intent.getStringExtra(EXTRA_OPEN_TARGET)?.let {
            openTarget = it
            openChannel?.invokeMethod("target", null)
        }
    }

    override fun onResume() {
        super.onResume()
        NotificationAccessHelper.ensureListenerActive(this)
        if (NotificationAccessHelper.isListenerConnected()) ListenerDisconnectNotifier.hide(this)
        CaptureSignal.wakeIfQueued(this)
    }

    /** A notification button opened the app: the notification goes, as after a tap on its text. */
    private fun cancelNotice(intent: Intent?) {
        val tag = intent?.getStringExtra(EXTRA_CANCEL_TAG) ?: return
        getSystemService(NotificationManager::class.java)?.cancel(tag, NOTICE_ID)
    }

    private fun reconnectIfAsked(intent: Intent?) {
        if (intent?.getBooleanExtra(EXTRA_RECONNECT_LISTENER, false) == true) {
            NotificationAccessHelper.reconnectListener(this)
        }
    }

    companion object {
        const val EXTRA_RECONNECT_LISTENER = "reconnect_listener"
        const val EXTRA_OPEN_TARGET = "open_target"
        const val EXTRA_CANCEL_TAG = "cancel_tag"
        const val OPEN_CHANNEL = "io.github.skooyo.koban/open"
    }
}
