package com.syedarhamraza.dialer.telecom

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class RingWatchTest {
    /** A vivo without the island, unlocked in another app: a banner can show and its card is still in the shade. */
    private val banner = RingState(
        unlocked = true, screenInFront = false, screenSeen = false, appInFront = false,
        island = false, popsUp = true, losesBanner = true, quiet = false, cardPosted = true,
    )

    /** realme, OPPO, OnePlus, Xiaomi, Samsung, Pixel...: Android keeps the banner up. */
    private val otherPhone = banner.copy(losesBanner = false)

    /** Notifications off, or their pop-up turned down. */
    private val noBanner = banner.copy(popsUp = false)

    @Test
    fun aHiddenBannerComesBack() {
        assertEquals(RingStep.BANNER, ringStep(banner))
        assertEquals(RingStep.BANNER, ringStep(banner.copy(cardPosted = false)))
    }

    /** Posting again would open ColorOS's capsule or HyperOS's island again, every few seconds. */
    @Test
    fun otherPhonesBannersAreLeftAlone() {
        for (seen in listOf(false, true)) for (quiet in listOf(false, true)) {
            assertEquals(RingStep.NOTHING, ringStep(otherPhone.copy(screenSeen = seen, quiet = quiet)))
        }
        assertEquals(RingStep.CARD, ringStep(otherPhone.copy(cardPosted = false)))
        assertEquals(RingStep.SCREEN, ringStep(otherPhone.copy(popsUp = false)))
    }

    /** Banner, call screen, Home: also a second call that rang while the call screen was open. */
    @Test
    fun leavingTheCallScreenBringsTheBannerBack() =
        assertEquals(RingStep.BANNER, ringStep(banner.copy(screenSeen = true)))

    @Test
    fun nothingWhileTheCallIsAlreadyInFrontOfTheUser() {
        assertEquals(RingStep.NOTHING, ringStep(banner.copy(screenInFront = true, screenSeen = true)))
        assertEquals(RingStep.NOTHING, ringStep(noBanner.copy(screenInFront = true, screenSeen = true)))
        assertEquals(RingStep.NOTHING, ringStep(banner.copy(island = true)))
    }

    /** Reposting while locked would turn the screen back on; the lock screen has its own fallback. */
    @Test
    fun nothingWhileLocked() {
        assertEquals(RingStep.NOTHING, ringStep(banner.copy(unlocked = false)))
        assertEquals(RingStep.NOTHING, ringStep(noBanner.copy(unlocked = false, cardPosted = false)))
    }

    @Test
    fun withNoBannerTheCallScreenOpensUntilItHasBeenSeen() {
        assertEquals(RingStep.SCREEN, ringStep(noBanner))
        assertEquals(RingStep.SCREEN, ringStep(noBanner.copy(cardPosted = false)))
        // The island can't show either once notifications are off.
        assertEquals(RingStep.SCREEN, ringStep(noBanner.copy(island = true)))
        assertEquals(RingStep.NOTHING, ringStep(noBanner.copy(screenSeen = true)))
        assertEquals(RingStep.CARD, ringStep(noBanner.copy(screenSeen = true, cardPosted = false)))
    }

    @Test
    fun aSilencedCallOnlyGetsItsCardBack() {
        for (state in listOf(banner, noBanner)) {
            assertEquals(RingStep.NOTHING, ringStep(state.copy(quiet = true)))
            assertEquals(RingStep.CARD, ringStep(state.copy(quiet = true, cardPosted = false)))
        }
    }

    @Test
    fun nothingToTapIsNoCardNoCallScreenAndNoAppInFront() {
        val gone = banner.copy(cardPosted = false)
        assertTrue(gone.nothingToTap)
        assertFalse(banner.nothingToTap)
        assertFalse(gone.copy(screenInFront = true).nothingToTap)
        assertFalse(gone.copy(appInFront = true).nothingToTap) // the green button is there
        assertFalse(gone.copy(unlocked = false).nothingToTap)
    }

    @Test
    fun openingTheAppGoesToTheCallUnlessItWasJustLeft() {
        assertTrue(opensCallScreen(now = 60_000, lastInFront = 0)) // never opened
        assertTrue(opensCallScreen(now = 60_000, lastInFront = 58_000))
        assertFalse(opensCallScreen(now = 60_000, lastInFront = 58_001))
        assertFalse(opensCallScreen(now = 60_000, lastInFront = 60_000)) // in front, beside the app
    }

    /** Times, counts, switches, the channel's level and the style: adding to this list needs a privacy look. */
    @Test
    fun reportsCarryNoNumberNameOrCallId() = assertEquals(
        listOf(
            "rang_ms", "reposts", "calls", "style", "screen_seen", "app_in_front", "island", "pops_up", "card_posted",
            "silenced", "dnd", "notifications_on", "full_screen_allowed", "channel_importance", "process_age_ms",
        ),
        RING_REPORT_KEYS,
    )

    @Test
    fun answerStaysInTheBannerOnlyWithSomewhereToKeepTheCall() {
        fun keeps(unlocked: Boolean = true, wanted: Boolean = true, islandOn: Boolean = false, liveAlert: Boolean = false) =
            keepsAnswered(unlocked, wanted, islandOn, liveAlert)
        // A vivo on Android 15, or with its island off: the call screen opens.
        assertFalse(keeps())
        assertTrue(keeps(islandOn = true))
        assertTrue(keeps(liveAlert = true))
        assertFalse(keeps(islandOn = true, wanted = false))
        assertFalse(keeps(islandOn = true, unlocked = false))
    }
}
