package com.syedarhamraza.dialer.telecom

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class LockScreenRefusedTest {
    private fun verdict(
        ringing: Boolean = true, locked: Boolean = true, dndLetsItRing: Boolean = true, screenOpened: Boolean = false,
    ) = lockScreenRefused(ringing, locked, dndLetsItRing, screenOpened)

    @Test
    fun stillRingingLockedWithNoCallScreenIsRefused() = assertEquals(true, verdict())

    /** The Xiaomi 17T Pro: opened by the start two seconds in, so its owner is never asked. */
    @Test
    fun aCallScreenThatOpenedLateIsNotRefused() = assertEquals(false, verdict(screenOpened = true))

    @Test
    fun aCallThatCannotTellLeavesTheLastAnswerAlone() {
        assertNull(verdict(ringing = false))
        assertNull(verdict(locked = false))
        assertNull(verdict(dndLetsItRing = false))
        assertNull(verdict(ringing = false, screenOpened = true))
    }
}
