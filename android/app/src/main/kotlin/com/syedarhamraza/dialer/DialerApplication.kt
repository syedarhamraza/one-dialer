package com.syedarhamraza.dialer

import android.app.Application
import android.os.Process
import android.os.SystemClock
import com.google.firebase.FirebaseApp
import io.flutter.FlutterInjector

class DialerApplication : Application() {
    override fun onCreate() {
        createdAt = SystemClock.uptimeMillis()
        super.onCreate()
        app = this
        // Loads Flutter's native library and snapshot in the background while Android creates the
        // first activity or service, so the engine they start waits less (as DialerInCallService
        // does for calls). A failure here (a sideload missing libflutter.so) surfaces later, where
        // the engine starts; it must never take down the process, or calls would go with it.
        runCatching { FlutterInjector.instance().flutterLoader().startInitialization(this) }
    }

    companion object {
        /** When this process's [onCreate] ran (uptime ms), for [com.syedarhamraza.dialer.telecom.CallOpenTrace]. */
        var createdAt = 0L
            private set
        private lateinit var app: DialerApplication

        private val firebase by lazy {
            Thread {
                Process.setThreadPriority(Process.THREAD_PRIORITY_BACKGROUND)
                // Whoever asks: a call's own report can come while the call that started the app still rings.
                SystemClock.sleep((createdAt + 5_000 - SystemClock.uptimeMillis()).coerceAtLeast(0))
                runCatching { FirebaseApp.initializeApp(app) }
            }.apply { start() }
        }

        /**
         * Starts Firebase the first time something reports, and waits for it; never on the main thread.
         * Nothing starts it while the app opens or a call comes in (its own provider is removed in the
         * manifest): on slow phones it took the processor from both. Dart asks a few seconds after its
         * first frame (`startReporting`).
         */
        fun awaitFirebase() = firebase.join()
    }
}
