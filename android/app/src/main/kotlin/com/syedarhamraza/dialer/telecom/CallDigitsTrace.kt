package com.syedarhamraza.dialer.telecom

import android.app.ActivityManager
import android.app.KeyguardManager
import android.app.usage.UsageStatsManager
import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import android.provider.Settings
import android.telecom.Call
import android.util.Log
import com.google.firebase.crashlytics.FirebaseCrashlytics
import com.syedarhamraza.dialer.DialerApplication
import com.syedarhamraza.dialer.InCallActivity
import com.syedarhamraza.dialer.MainEngine
import java.util.concurrent.Executors

/** Sent when digits typed during a call never reached the app's keypad; one Crashlytics issue. */
class KeypadDigitsNotShown(message: String) : Exception(message)

/**
 * Follows the digits typed on the call screen's keypad to the app's keypad after the call: each step
 * goes to Crashlytics' log, and a non-fatal when they never arrive, with what decides it on that phone
 * (whether Android let the app come to the front as the call screen closed). Never the digits
 * themselves: they're often PINs. Main thread only.
 */
object CallDigitsTrace {
    /** On the launch intent, so [MainActivity] can say it arrived. */
    const val EXTRA = "from_call_digits"

    private const val DELIVERY_TIMEOUT_MS = 5_000L
    private val handler = Handler(Looper.getMainLooper())
    private val firebase = Executors.newSingleThreadExecutor()
    private val keys = linkedMapOf<String, Any>()
    private var endedAt = 0L
    private var launchedAt = 0L
    private val notShown = Runnable { send("not delivered", failure = "app never received them") }

    /** The last call ended with digits typed; [context] is null when the call service was already gone. */
    fun ended(context: Context?, call: Call, digits: String, cause: String?) {
        handler.removeCallbacks(notShown)
        keys.clear()
        endedAt = SystemClock.elapsedRealtime()
        launchedAt = 0L
        val details = call.details
        keys["count"] = digits.length
        keys["has_symbols"] = digits.any { it == '*' || it == '#' }
        keys["cause"] = cause ?: "code_${details.disconnectCause?.code}"
        keys["incoming"] = details.callDirection == Call.Details.DIRECTION_INCOMING
        keys["talk_s"] = details.connectTimeMillis.takeIf { it > 0 }?.let { (System.currentTimeMillis() - it) / 1000 } ?: -1
        keys["main_engine_running"] = MainEngine.running
        keys["main_attached"] = MainEngine.attached
        keys["sdk"] = Build.VERSION.SDK_INT
        context?.let { state(it, "end") }
        if (context == null) send("ended, no context", failure = "no context at call end")
        else send("ended $keys")
    }

    /** A new call came while the call screen still showed the old one: its digits are dropped on purpose. */
    fun cancelled() {
        handler.removeCallbacks(notShown)
        send("cancelled by a new call")
    }

    /** The app's keypad was asked to open as the call screen closed; [error] if Android refused outright. */
    fun launched(context: Context, error: Throwable?) {
        launchedAt = SystemClock.elapsedRealtime()
        keys["linger_ms"] = launchedAt - endedAt
        state(context, "launch")
        if (error != null) {
            keys["launch_error"] = error.javaClass.simpleName
            send("launch threw ${error.javaClass.simpleName}", failure = "launch threw")
        } else {
            send("launched")
            handler.postDelayed(notShown, DELIVERY_TIMEOUT_MS)
        }
    }

    /** [MainActivity] got the digits' intent: [path] says how (a cold start, or a running app). */
    fun delivered(path: String) {
        val late = launchedAt > 0 && !handler.hasCallbacks(notShown)
        handler.removeCallbacks(notShown)
        keys["delivered_path"] = path
        keys["delivered_ms"] = if (launchedAt > 0) SystemClock.elapsedRealtime() - launchedAt else -1
        send(if (late) "delivered late $keys" else "delivered $keys")
    }

    /** What lets an app open itself from the background, which phones change in their own ways. */
    private fun state(context: Context, at: String) = runCatching {
        keys["${at}_call_screen_front"] = InCallActivity.isFullScreen
        keys["${at}_locked"] = context.getSystemService(KeyguardManager::class.java).isKeyguardLocked
        keys["${at}_screen_on"] = context.getSystemService(PowerManager::class.java).isInteractive
        keys["${at}_overlay_allowed"] = Settings.canDrawOverlays(context)
        keys["${at}_background_restricted"] = context.getSystemService(ActivityManager::class.java).isBackgroundRestricted
        keys["${at}_standby_bucket"] = context.getSystemService(UsageStatsManager::class.java).appStandbyBucket
    }

    private fun send(line: String, failure: String? = null) {
        if (Log.isLoggable(TAG, Log.DEBUG)) Log.d(TAG, "$line ${failure ?: ""}")
        val snapshot = keys.toMap()
        // Off the main thread: waiting for Firebase to start must never hold up the call screen.
        firebase.execute {
            runCatching {
                DialerApplication.awaitFirebase()
                val crashlytics = FirebaseCrashlytics.getInstance()
                crashlytics.log("call_digits $line")
                if (failure != null) {
                    snapshot.forEach { (k, v) -> crashlytics.setCustomKey("call_digits_$k", v.toString()) }
                    crashlytics.log("call_digits $snapshot")
                    crashlytics.recordException(KeypadDigitsNotShown(failure))
                }
            } // No Firebase (no google-services.json): nothing to send to.
        }
    }

    // To watch it on a test phone: adb shell setprop log.tag.OneDialerCallDigits DEBUG
    private const val TAG = "OneDialerCallDigits"
}
