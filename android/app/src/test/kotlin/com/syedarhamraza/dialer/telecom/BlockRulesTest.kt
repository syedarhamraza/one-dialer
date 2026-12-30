package com.syedarhamraza.dialer.telecom

import org.junit.Assert.assertEquals
import org.junit.Test

class BlockRulesTest {
    private fun block(hidden: Boolean, contact: Boolean, settings: BlockingSettings, number: String = "03001234567") =
        BlockRules.shouldBlock(hidden, if (hidden) "" else number, { contact }, settings)

    @Test
    fun nothingBlockedByDefault() {
        val off = BlockingSettings()
        assertEquals(false, block(hidden = true, contact = false, off))
        assertEquals(false, block(hidden = false, contact = false, off))
    }

    @Test
    fun hiddenRuleBlocksOnlyHiddenNumbers() {
        val s = BlockingSettings(blockHidden = true)
        assertEquals(true, block(hidden = true, contact = false, s))
        assertEquals(false, block(hidden = false, contact = false, s))
    }

    @Test
    fun nonContactsRuleBlocksStrangersAndHiddenButNotContacts() {
        val s = BlockingSettings(blockNonContacts = true)
        assertEquals(true, block(hidden = false, contact = false, s))
        assertEquals(true, block(hidden = true, contact = false, s))
        assertEquals(false, block(hidden = false, contact = true, s))
    }

    @Test
    fun contactsAreNotLookedUpUnlessNeeded() {
        var lookedUp = false
        BlockRules.shouldBlock(false, "03001234567", { lookedUp = true; true }, BlockingSettings(blockHidden = true))
        assertEquals(false, lookedUp)
    }

    @Test
    fun prefixBlocksMatchingNumbersOnly() {
        val s = BlockingSettings(prefixes = setOf("0300"))
        assertEquals(true, block(hidden = false, contact = true, s, "0300 1234567"))
        assertEquals(false, block(hidden = false, contact = false, s, "0311 1234567"))
        val plus = BlockingSettings(prefixes = setOf("+92300"))
        assertEquals(true, block(hidden = false, contact = true, plus, "+92 300 1234567"))
        assertEquals(false, block(hidden = false, contact = true, plus, "92300 1234567"))
    }

    private fun blocks(home: NumberKey.Home, prefix: String, number: String) =
        BlockRules.shouldBlock(false, number, { true }, BlockingSettings(prefixes = setOf(prefix)), home)

    @Test
    fun prefixMatchesAHomeNumberInEitherForm() {
        val pakistan = NumberKey.Home("92", "0")
        assertEquals(true, blocks(pakistan, "0300", "+92 300 1234567"))
        assertEquals(true, blocks(pakistan, "+92300", "0300 1234567"))
        assertEquals(true, blocks(pakistan, "0300", "0092 300 1234567"))
        assertEquals(true, blocks(pakistan, "0300", "+92 0300 1234567"))
        assertEquals(false, blocks(pakistan, "0300", "+92 301 1234567"))
        // Another country's number is never read as a home one, and a short code is only itself.
        assertEquals(false, blocks(pakistan, "0300", "+44 300 1234567"))
        assertEquals(false, blocks(pakistan, "+9211", "0112"))
        assertEquals(true, blocks(pakistan, "112", "112"))
    }

    @Test
    fun prefixFormsFollowTheHomeTrunk() {
        // China's mobile numbers are written without the 0.
        val china = NumberKey.Home("86", "0")
        assertEquals(true, blocks(china, "131", "+86 131 2345 6789"))
        assertEquals(true, blocks(china, "+86131", "131 2345 6789"))
        assertEquals(false, blocks(china, "131", "+44 131 234 5678"))
        // Russia writes 8, Spain nothing, the US an optional 1.
        assertEquals(true, blocks(NumberKey.Home("7", "8"), "8900", "+7 900 123-45-67"))
        val spain = NumberKey.Home("34", "")
        assertEquals(true, blocks(spain, "612", "+34 612 345 678"))
        assertEquals(true, blocks(spain, "+34612", "612 345 678"))
        val us = NumberKey.Home("1", "1")
        assertEquals(true, blocks(us, "555", "+1 555 010 0000"))
        assertEquals(true, blocks(us, "+1555", "555 010 0000"))
        assertEquals(true, blocks(us, "1555", "555 010 0000"))
        assertEquals(false, blocks(us, "555", "+44 555 010 0000"))
    }

    @Test
    fun allowlistBeatsPrefixAndNonContactsRules() {
        val s = BlockingSettings(blockNonContacts = true, prefixes = setOf("0300"), allowed = setOf("+92 300 1234567"))
        assertEquals(false, block(hidden = false, contact = false, s, "0300 1234567"))
        assertEquals(true, block(hidden = false, contact = false, s, "0300 7654321"))
    }

    @Test
    fun allowlistDoesNotLetHiddenNumbersThrough() {
        val s = BlockingSettings(blockHidden = true, allowed = setOf("03001234567"))
        assertEquals(true, block(hidden = true, contact = false, s))
    }
}
