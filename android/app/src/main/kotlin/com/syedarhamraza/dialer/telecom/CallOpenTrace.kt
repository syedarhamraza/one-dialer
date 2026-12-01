package com.syedarhamraza.dialer.telecom

import android.os.Process
import android.os.SystemClock
import android.util.Log
import com.google.firebase.crashlytics.FirebaseCrashlytics
import org.json.JSONObject

/** Sent when a ringing call shows late; Crashlytics groups every report under one issue. */
class SlowIncomingCall(message: String) : Exception(message)

/**
 * How long a ringing call takes to reach the screen, step by step, in ms after Telecom handed it to
 * us (`onCallAdded`). A slow one goes to Crashlytics as a [SlowIncomingCall] non-fatal, with each
 * step as a custom key. Main thread only. Timings and device state only, never the number.
 * Beta diagnostics: see docs/beta-only.md.
 */
object CallOpenTrace {
    /** Every step, so a report never carries a stale key from an earlier call (-1 = didn't happen). */
    private val steps = listOf(
        "notified", "start_requested", "engine_ready", "activity_created", "activity_started",
        "first_frame", "fallback_banner", "ringing_ended",
    )

    /** A total past this is slow: users notice from about 1 s. */
    private const val SLOW_SCREEN_MS = 1_200L
    private const val SLOW_NOTIFICATION_MS = 700L
    /** The screen from the moment Android creates it (after a banner tap) to its first frame. */
    private const val SLOW_DRAW_MS = 1_000L

    private var callId: String? = null
    private var origin = 0L
    private var trace = JSONObject()

    /** A call started ringing; [screenExpected] when the call screen should open by itself. */
    fun begin(id: String, style: String, screenExpected: Boolean, locked: Boolean, engineCold: Boolean, mainEngine: Boolean) {
        if (callId != null) return // call waiting: keep timing the first one
        callId = id
        origin = SystemClock.uptimeMillis()
        trace = JSONObject()
            .put("style", style)
            .put("screen_expected", screenExpected)
            .put("locked", locked)
            .put("engine_cold", engineCold)
            .put("main_engine_running", mainEngine)
            // Under ~10 s: Android started the process for this call (OEM killers make most calls this).
            .put("process_age_ms", origin - Process.getStartUptimeMillis())
    }

    fun mark(step: String) {
        if (callId == null || trace.has(step)) return
        trace.put(step, SystemClock.uptimeMillis() - origin)
        if (Log.isLoggable(TAG, Log.DEBUG)) Log.d(TAG, trace.toString())
    }

    /** The call screen drew its first frame: the trace is complete. */
    fun shown() {
        mark("first_frame")
        finish("shown")
    }

    /** [id] stopped ringing (answered from the notification, declined, missed) before the screen drew. */
    fun ringingEnded(id: String?) {
        if (id == null || id != callId) return
        mark("ringing_ended")
        finish("ringing_ended")
    }

    private fun finish(outcome: String) {
        if (callId == null) return
        callId = null
        val t = trace.put("outcome", outcome)
        val frame = t.optLong("first_frame", -1)
        val created = t.optLong("activity_created", -1)
        val notified = t.optLong("notified", -1)
        val reason = when {
            t.optBoolean("screen_expected") && frame < 0 -> "screen never drew"
            t.optBoolean("screen_expected") && frame > SLOW_SCREEN_MS -> "screen after ${frame} ms"
            frame >= 0 && created >= 0 && frame - created > SLOW_DRAW_MS -> "screen drew ${frame - created} ms after opening"
            notified > SLOW_NOTIFICATION_MS -> "notification after $notified ms"
            else -> null
        }
        if (Log.isLoggable(TAG, Log.DEBUG)) Log.d(TAG, "${reason ?: "fast"}: $t")
        reason ?: return
        runCatching {
            val crashlytics = FirebaseCrashlytics.getInstance()
            steps.forEach { crashlytics.setCustomKey("call_open_$it", t.optLong(it, -1)) }
            listOf("style", "outcome").forEach { crashlytics.setCustomKey("call_open_$it", t.optString(it)) }
            listOf("screen_expected", "locked", "engine_cold", "main_engine_running").forEach {
                crashlytics.setCustomKey("call_open_$it", t.optBoolean(it))
            }
            crashlytics.setCustomKey("call_open_process_age_ms", t.optLong("process_age_ms"))
            crashlytics.log("call_open $t")
            crashlytics.recordException(SlowIncomingCall("${t.optString("style")}: $reason"))
        } // No Firebase (no google-services.json): nothing to send to.
    }

    // To watch it on a test phone: adb shell setprop log.tag.OneDialerCallOpen DEBUG
    private const val TAG = "OneDialerCallOpen"
}
