package com.syedarhamraza.dialer.telecom

import android.annotation.SuppressLint
import android.app.KeyguardManager
import android.app.NotificationManager
import android.app.role.RoleManager
import android.content.Context
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import android.telecom.Call
import android.telephony.TelephonyManager
import com.google.firebase.crashlytics.FirebaseCrashlytics
import com.syedarhamraza.dialer.DialerApplication
import com.syedarhamraza.dialer.InCallActivity
import kotlin.random.Random

/** Sent when a ringing call was left with nothing to tap, or only found by opening the app; one Crashlytics issue. */
class RingingCallUnreachable(message: String) : Exception(message)

/**
 * Keeps a ringing call reachable for the whole ring. Looks at it every [EVERY_MS] while the phone is
 * unlocked: a vivo without its island was reported hiding the banner, and no app is told, so there
 * it's posted again; on other phones only a call left with nothing gets something. Opening One Dialer
 * goes to the call on every phone. Main thread only.
 */
object RingWatch {
    /** Just past Android's own banner time, so a banner that went is back within a second or so. */
    private const val EVERY_MS = 6_000L

    /** How long Telecom gets to hand over a call the phone already rings for. */
    private const val HANDOVER_MS = 3_000L

    private val handler = Handler(Looper.getMainLooper())
    private val look = Runnable { look() }
    private var app: Context? = null
    private var since = 0L
    private var silenced = false
    private var reposts = 0
    private var cardRestored = false
    private var reported = false
    private var goneReported = false

    /** From DialerInCallService.onCallAdded, for a call that rings. */
    fun start(context: Context) {
        app = context.applicationContext
        since = SystemClock.uptimeMillis()
        silenced = false
        reposts = 0
        cardRestored = false
        reported = false
        lookAgain()
    }

    /** The call screen has been in front since the last call started ringing. */
    val screenSeen: Boolean get() = InCallActivity.lastInFront >= since

    fun stop() = handler.removeCallbacks(look)

    /** The user silenced the ringer (a volume or power key): the banner no longer comes back. */
    fun silence() {
        silenced = true
    }

    private fun lookAgain() {
        handler.removeCallbacks(look)
        handler.postDelayed(look, EVERY_MS)
    }

    private fun look() {
        val context = app ?: return
        val (id, call) = CallManager.ringing ?: return
        lookAgain()
        val state = state(context, call)
        if (state.nothingToTap && !reported) {
            reported = true
            report("no_card", keys(context, state))
        }
        when (ringStep(state)) {
            RingStep.NOTHING -> Unit
            RingStep.SCREEN -> InCallActivity.start(context)
            RingStep.BANNER -> {
                reposts++
                CallNotifications.showIncoming(context, id, call)
            }
            // Once: a card the user dismissed again stays gone, and a phone that never lists it isn't sent it all ring.
            RingStep.CARD -> if (!cardRestored) {
                cardRestored = true
                reposts++
                CallNotifications.showIncoming(context, id, call)
            }
        }
    }

    /** One Dialer came to the front: a ringing call opens over it, from any page. */
    fun appOpened(context: Context) {
        val (_, call) = CallManager.ringing ?: return lookForLostCall(context.applicationContext)
        if (!opensCallScreen(SystemClock.uptimeMillis(), InCallActivity.lastInFront)) return
        // 1 in 20, as the other timing reports: usually only someone who prefers the app to the banner.
        if (Random.nextInt(20) == 0) report("app_opened", keys(context, state(context, call)))
        CallManager.service?.openRinging()
    }

    /**
     * The phone rings but Telecom never gave this process the call: the skin killed the app
     * mid-ring, and Android doesn't bind a phone app again for the same call. Once per process.
     */
    @SuppressLint("MissingPermission") // the dialer role grants it; runCatching covers a phone that took it back
    private fun lookForLostCall(app: Context) {
        if (goneReported) return
        handler.postDelayed({
            if (CallManager.hasCalls || goneReported) return@postDelayed
            Thread {
                val lost = runCatching {
                    @Suppress("DEPRECATION") // its replacement is per SIM; any ringing call counts here
                    app.getSystemService(TelephonyManager::class.java).callState == TelephonyManager.CALL_STATE_RINGING &&
                        app.getSystemService(RoleManager::class.java).isRoleHeld(RoleManager.ROLE_DIALER)
                }.getOrDefault(false)
                if (lost) handler.post {
                    if (CallManager.hasCalls || goneReported) return@post
                    goneReported = true
                    report("service_gone", mapOf("process_age_ms" to SystemClock.uptimeMillis() - android.os.Process.getStartUptimeMillis()))
                }
            }.start()
        }, HANDOVER_MS)
    }

    private fun state(context: Context, call: Call): RingState {
        val unlocked = context.getSystemService(PowerManager::class.java).isInteractive &&
            !context.getSystemService(KeyguardManager::class.java).isKeyguardLocked
        return RingState(
            unlocked = unlocked,
            screenInFront = InCallActivity.isInFront,
            screenSeen = screenSeen,
            appInFront = appInFront(),
            island = CallNotifications.islandOn(context),
            popsUp = CallNotifications.popsUp(context, unlocked),
            losesBanner = CallNotifications.vivo,
            quiet = silenced || !CallAnnouncer.dndLetsItRing(context, call),
            cardPosted = CallNotifications.incomingPosted(context),
        )
    }

    private fun keys(context: Context, state: RingState): Map<String, Any?> {
        val manager = context.getSystemService(NotificationManager::class.java)
        return mapOf(
            "rang_ms" to SystemClock.uptimeMillis() - since,
            "reposts" to reposts,
            "calls" to CallManager.all().size,
            "style" to CallPrefs.read(context)["incomingStyle"],
            "screen_seen" to state.screenSeen,
            "app_in_front" to state.appInFront,
            "island" to state.island,
            "pops_up" to state.popsUp,
            "card_posted" to state.cardPosted,
            "silenced" to silenced,
            "dnd" to (manager.currentInterruptionFilter > NotificationManager.INTERRUPTION_FILTER_ALL),
            "notifications_on" to manager.areNotificationsEnabled(),
            "full_screen_allowed" to CallNotifications.fullScreenAllowed(context),
            "channel_importance" to (manager.getNotificationChannel(CallNotifications.CHANNEL_INCOMING)?.importance ?: -1),
            "process_age_ms" to SystemClock.uptimeMillis() - android.os.Process.getStartUptimeMillis(),
        )
    }

    /** Off the main thread: waiting for Firebase to start must never hold up a ringing call. */
    private fun report(reason: String, keys: Map<String, Any?>) {
        Thread {
            runCatching {
                DialerApplication.awaitFirebase()
                val crashlytics = FirebaseCrashlytics.getInstance()
                // Every key each time, so a report never carries one from an earlier call.
                RING_REPORT_KEYS.forEach { crashlytics.setCustomKey("ring_$it", keys[it]?.toString() ?: "-") }
                crashlytics.recordException(RingingCallUnreachable(reason))
            } // No Firebase (no google-services.json): nothing to send to.
        }.start()
    }
}

/** All a [RingingCallUnreachable] report may carry: never a number, a name or a call's id. */
internal val RING_REPORT_KEYS = listOf(
    "rang_ms", "reposts", "calls", "style", "screen_seen", "app_in_front", "island", "pops_up", "card_posted",
    "silenced", "dnd", "notifications_on", "full_screen_allowed", "channel_importance", "process_age_ms",
)

/** What decides how a ringing call is reached right now. */
internal data class RingState(
    val unlocked: Boolean,
    /** The call screen is the one in front. */
    val screenInFront: Boolean,
    /** It was in front at some point since the call started ringing. */
    val screenSeen: Boolean,
    val appInFront: Boolean,
    /** vivo's island is on; it holds the call until it ends. */
    val island: Boolean,
    /** The notification can show as a banner (or in the island). */
    val popsUp: Boolean,
    /** This phone was reported hiding that banner before the call ends (a vivo). */
    val losesBanner: Boolean,
    /** The user silenced the ringer, or Do Not Disturb keeps this call quiet. */
    val quiet: Boolean,
    /** The ringing notification is still posted, in the shade at least. */
    val cardPosted: Boolean,
) {
    val nothingToTap get() = unlocked && !screenInFront && !appInFront && !cardPosted
}

internal enum class RingStep { NOTHING, BANNER, CARD, SCREEN }

/**
 * What a call still ringing needs now. Locked, the call screen has its own fallbacks
 * (DialerInCallService.openIfLockScreenWont). Where the banner stays up, or shouldn't come back,
 * only a notification that's gone is put back.
 */
internal fun ringStep(state: RingState): RingStep = with(state) {
    when {
        !unlocked || screenInFront || (island && popsUp) -> RingStep.NOTHING
        popsUp && losesBanner && !quiet -> RingStep.BANNER
        !popsUp && !quiet && !screenSeen -> RingStep.SCREEN
        cardPosted -> RingStep.NOTHING
        else -> RingStep.CARD
    }
}

/**
 * Whether opening One Dialer goes to the ringing call. Not right after its screen was in front: the
 * user just left it for the app (it's often the page underneath), and would be sent straight back.
 */
internal fun opensCallScreen(now: Long, lastInFront: Long): Boolean = now - lastInFront >= 2_000
