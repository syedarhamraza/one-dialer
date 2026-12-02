package com.syedarhamraza.dialer

import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.os.Bundle
import android.view.MotionEvent
import androidx.core.view.WindowCompat
import androidx.lifecycle.Lifecycle
import android.telecom.VideoProfile
import com.syedarhamraza.dialer.telecom.CallActionReceiver
import com.syedarhamraza.dialer.telecom.CallManager
import com.syedarhamraza.dialer.telecom.CallNotifications
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

/**
 * Hosts the in-call Flutter UI on the cached [InCallEngine]; shows over the lock screen. The window
 * is opaque black; Flutter paints the call screen's own gradient backdrop over it.
 */
class InCallActivity : FlutterActivity() {

    override fun onResume() {
        super.onResume()
        ContactExtras.front = java.lang.ref.WeakReference(this)
        LagDiagnostics.foreground("in_call", true)
        // Again on each resume: OPPO resets it, and the user may have changed it in Settings.
        HighRefresh.apply(this)
    }

    override fun onPause() {
        LagDiagnostics.foreground("in_call", false)
        super.onPause()
    }

    override fun dispatchTouchEvent(event: MotionEvent): Boolean {
        LagDiagnostics.touch("in_call", event)
        return super.dispatchTouchEvent(event)
    }

    private val closeWhenIdle = { if (!CallManager.isShowingCalls) finish() }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        current = java.lang.ref.WeakReference(this)
        WindowCompat.enableEdgeToEdge(window)
        CallManager.addListener(closeWhenIdle)
        answerFrom(intent)
        if (!CallManager.isShowingCalls) {
            // Opened from a call card left by a killed process: no call to show, so don't sit black.
            CallNotifications.cancelIncoming(this)
            CallNotifications.cancelOngoing(this)
            finish()
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        answerFrom(intent)
    }

    /** The incoming notification's Answer opens this screen (see [CallActionReceiver.answerIntent]). */
    private fun answerFrom(intent: Intent) {
        if (intent.action != CallActionReceiver.ACTION_ANSWER) return
        // Once only: a recreated activity gets the same intent again.
        intent.action = null
        intent.getStringExtra(CallActionReceiver.EXTRA_CALL_ID)?.let(CallManager::get)
            ?.answer(VideoProfile.STATE_AUDIO_ONLY)
        CallNotifications.cancelIncoming(this)
    }

    override fun onStart() {
        super.onStart()
        CallManager.service?.updateProximity()
    }

    override fun onStop() {
        // First, so isFullScreen already reads false below.
        super.onStop()
        CallNotifications.restoreAfterScreen(this)
        CallManager.service?.updateProximity()
    }

    // vivo's small floating window and picture-in-picture are multi-window: no ear sensor there.
    override fun onMultiWindowModeChanged(isInMultiWindowMode: Boolean, newConfig: Configuration) {
        super.onMultiWindowModeChanged(isInMultiWindowMode, newConfig)
        CallManager.service?.updateProximity()
    }

    override fun onDestroy() {
        CallManager.removeListener(closeWhenIdle)
        super.onDestroy()
    }

    override fun provideFlutterEngine(context: Context): FlutterEngine = InCallEngine.ensure(context)

    // The engine outlives the screen so the next call opens instantly.
    override fun shouldDestroyEngineWithHost(): Boolean = false

    companion object {
        private var current = java.lang.ref.WeakReference<InCallActivity>(null)

        /**
         * Whether the call screen is up and full-screen; the ear sensor only runs then. Read from the
         * screen itself: a screen already closing (a call ended, the next one ringing) isn't up, or
         * the next call would ring without opening it.
         */
        val isFullScreen: Boolean
            get() = current.get()?.let {
                !it.isFinishing && !it.isDestroyed && !it.isInMultiWindowMode &&
                    it.lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED)
            } == true

        /** Created and on its way up, not shown yet (a slow phone still attaching the call screen). */
        val isOpening: Boolean
            get() = current.get()?.let {
                !it.isFinishing && !it.isDestroyed && !it.lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED)
            } == true

        fun intent(context: Context): Intent =
            Intent(context, InCallActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_NO_USER_ACTION)

        fun start(context: Context) = context.startActivity(intent(context))
    }
}
