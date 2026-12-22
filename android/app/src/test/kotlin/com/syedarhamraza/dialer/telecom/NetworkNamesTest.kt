package com.syedarhamraza.dialer.telecom

import android.telecom.TelecomManager
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** Caller names the network sent (CNAP): saved per number, shown on all of its calls. */
class NetworkNamesTest {
    private val pakistan = NumberKey.homeFor("PK")
    private val key = { number: String -> NumberKey.of(number, pakistan) }

    /** The name each of [calls] (time to number) shows, given what the names file holds. */
    private fun rows(stored: Map<String, String>, calls: List<Pair<Long, String>>): List<String?> {
        val names = NetworkNames.index(stored + NetworkNames.migrated(stored, calls), key)
        return calls.map { (_, number) -> names[key(number)] }
    }

    @Test
    fun everyCallFromTheNumberShowsTheName() {
        val calls = listOf(9_000_000L to "03001234567", 5_000_000L to "03001234567", 1_000_000L to "03001234567", 2_000_000L to "03217654321")
        assertEquals(listOf("Ali Traders", "Ali Traders", "Ali Traders", null), rows(mapOf("n:03001234567" to "5000000|Ali Traders"), calls))
    }

    @Test
    fun localAndInternationalFormsShareIt() {
        val calls = listOf(9_000_000L to "+923001234567", 1_000_000L to "0300 1234567", 2_000_000L to "00923001234567")
        assertEquals(List(3) { "Ali Traders" }, rows(mapOf("n:03001234567" to "5000000|Ali Traders"), calls))
    }

    @Test
    fun theNewestNameWinsWhicheverFormItCameWith() {
        val stored = mapOf("n:03001234567" to "9000000|New Name", "n:+923001234567" to "5000000|Old Name")
        assertEquals("New Name", NetworkNames.index(stored, key)["3001234567"])
    }

    @Test
    fun namesWithABarSurvive() {
        assertEquals("A|B Traders", NetworkNames.index(mapOf("n:03001234567" to "5|A|B Traders"), key)["3001234567"])
    }

    /** Versions up to 1.x kept a name under the time of its one call. */
    @Test
    fun namesAlreadyOnThePhoneMoveToTheirNumbers() {
        val calls = listOf(9_000_000L to "03001234567", 5_000_400L to "03001234567", 7_000_000L to "03217654321")
        assertEquals(listOf("Ali Traders", "Ali Traders", null), rows(mapOf("5000000" to "Ali Traders"), calls))
    }

    @Test
    fun twoCallsSecondsApartKeepTheirOwnNames() {
        val stored = mapOf("5000000" to "Ali Traders", "5003000" to "Sara Textiles")
        val calls = listOf(5_003_100L to "03217654321", 5_000_100L to "03001234567")
        assertEquals(listOf("Sara Textiles", "Ali Traders"), rows(stored, calls))
    }

    @Test
    fun anOldNameNeverReplacesANewerOne() {
        val stored = mapOf("5000000" to "Old Name", "n:+923001234567" to "9000000|New Name")
        assertEquals(listOf("New Name"), rows(stored, listOf(5_000_000L to "03001234567")))
    }

    @Test
    fun aHiddenCallsNameGoesToNobody() {
        // The hidden call (no number) is the nearest one, so its name isn't the other caller's.
        val calls = listOf(5_000_000L to "", 5_002_000L to "03001234567")
        assertEquals(listOf(null, null), rows(mapOf("5000000" to "Ali Traders"), calls))
        assertEquals(listOf(null), rows(mapOf("5000000" to "Ali Traders"), listOf(8_000_000L to "03001234567")))
    }

    @Test
    fun onlyRealNamesCount() {
        assertEquals("Ali Traders", NetworkNames.clean("  Ali Traders ", TelecomManager.PRESENTATION_ALLOWED))
        // Some networks don't say how the name may be shown; the call screen always showed those.
        assertEquals("Ali Traders", NetworkNames.clean("Ali Traders", TelecomManager.PRESENTATION_UNKNOWN))
        assertEquals("علی ٹریڈرز", NetworkNames.clean("علی ٹریڈرز", TelecomManager.PRESENTATION_ALLOWED))
        assertNull(NetworkNames.clean("Ali Traders", TelecomManager.PRESENTATION_RESTRICTED))
        assertNull(NetworkNames.clean("+923001234567", TelecomManager.PRESENTATION_ALLOWED))
        assertNull(NetworkNames.clean("  ", TelecomManager.PRESENTATION_ALLOWED))
        assertNull(NetworkNames.clean(null, TelecomManager.PRESENTATION_ALLOWED))
    }
}
