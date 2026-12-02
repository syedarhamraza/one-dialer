package com.syedarhamraza.dialer

import android.app.Application
import io.flutter.FlutterInjector

class DialerApplication : Application() {
    override fun onCreate() {
        super.onCreate()
        // Loads Flutter's native library and snapshot in the background while Android creates the
        // first activity or service, so the engine they start waits less (as DialerInCallService
        // does for calls). A failure here (a sideload missing libflutter.so) surfaces later, where
        // the engine starts; it must never take down the process, or calls would go with it.
        runCatching { FlutterInjector.instance().flutterLoader().startInitialization(this) }
    }
}
