package com.syedarhamraza.dialer.telecom

import com.google.i18n.phonenumbers.PhoneNumberUtil
import com.google.i18n.phonenumbers.PhoneNumberUtil.PhoneNumberFormat
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.Locale

class NumberDisplayTest {
    private fun shown(home: String, number: String) = NumberDisplay.compute(listOf(home), number).formatted ?: number

    private fun country(region: String) = Locale("", region).displayCountry

    @Test
    fun localNumbersAreSpacedTheirCountrysWay() {
        val expected = mapOf(
            ("PK" to "03001234567") to "0300 1234567",
            ("GB" to "02079460000") to "020 7946 0000",
            ("US" to "2025550123") to "(202) 555-0123",
            ("DE" to "015112345678") to "01511 2345678",
            ("FR" to "0612345678") to "06 12 34 56 78",
            ("IT" to "3123456789") to "312 345 6789",
            ("ES" to "612345678") to "612 34 56 78",
            ("TR" to "05321234567") to "0532 123 45 67",
            ("IN" to "9876543210") to "98765 43210",
            ("AE" to "0501234567") to "050 123 4567",
        )
        assertEquals(expected, expected.mapValues { (call, _) -> shown(call.first, call.second) })
    }

    @Test
    fun internationalNumbersStayInternationalEvenAtHome() {
        val expected = mapOf(
            "+923001234567" to "+92 300 1234567",
            "+442079460000" to "+44 20 7946 0000",
            "+12025550123" to "+1 202-555-0123",
            "+4915112345678" to "+49 1511 2345678",
            "+33612345678" to "+33 6 12 34 56 78",
            "+393123456789" to "+39 312 345 6789",
            "+34612345678" to "+34 612 34 56 78",
            "+905321234567" to "+90 532 123 45 67",
            "+919876543210" to "+91 98765 43210",
            "+971501234567" to "+971 50 123 4567",
        )
        for (home in listOf("PK", "GB", "US", "DE", "FR", "IT", "ES", "TR", "IN", "AE")) {
            assertEquals(home, expected, expected.mapValues { (number, _) -> shown(home, number) })
        }
    }

    /** Every country libphonenumber knows, both forms: spacing is all that may change. */
    @Test
    fun noCountryChangesADigitOrTheForm() {
        val util = PhoneNumberUtil.getInstance()
        val dialable = { s: String -> s.filter { it.isDigit() || it == '+' } }
        val wrong = mutableListOf<String>()
        for (region in util.supportedRegions) {
            val example = util.getExampleNumber(region) ?: continue
            val international = dialable(util.format(example, PhoneNumberFormat.E164))
            val local = dialable(util.format(example, PhoneNumberFormat.NATIONAL))
            for (number in listOf(international, local)) {
                val out = NumberDisplay.compute(listOf(region), number).formatted
                if (out == null || dialable(out) != number) wrong += "$region $number -> $out"
            }
        }
        assertEquals(emptyList<String>(), wrong)
    }

    @Test
    fun alreadySpacedNumbersTakeTheSameLook() {
        assertEquals("0300 1234567", shown("PK", "0300-123 4567"))
        assertEquals("+92 300 1234567", shown("PK", "+92 (300) 1234567"))
    }

    @Test
    fun writtenOutCountryPrefixesAreKept() {
        assertEquals("00 92 300 1234567", shown("PK", "00923001234567"))
        assertEquals("00 44 20 7946 0000", shown("PK", "00442079460000"))
        assertEquals("011 44 20 7946 0000", shown("US", "011442079460000"))
    }

    @Test
    fun pausesAndWaitsStayAfterTheNumber() {
        assertEquals("0300 1234567,123", shown("PK", "03001234567,123"))
        assertEquals("+92 300 1234567;45#", shown("PK", "+923001234567;45#"))
    }

    @Test
    fun codesAndUnknownNumbersStayAsDialled() {
        for (number in listOf("1122", "15", "*123#", "*#06#", "-1", "wa:923001234567", "INFO", "0501234567", "111222333")) {
            assertNull(number, NumberDisplay.compute(listOf("PK"), number).formatted)
        }
        assertNull(NumberDisplay.compute(listOf("DE"), "116117").formatted)
        assertNull(NumberDisplay.compute(listOf("ZZ"), "03001234567").formatted)
        assertEquals("+92 300 1234567", shown("ZZ", "+923001234567"))
    }

    @Test
    fun everyCallerGetsTheirCountry() {
        assertEquals(country("PK"), NumberDisplay.compute(listOf("PK"), "03001234567").location)
        assertEquals(country("PK"), NumberDisplay.compute(listOf("PK"), "+923001234567").location)
        assertEquals(country("GB"), NumberDisplay.compute(listOf("PK"), "+442079460000").location)
        assertNull(NumberDisplay.compute(listOf("PK"), "1122").location)
    }

    @Test
    fun twoSimsFromDifferentCountries() {
        val sims = listOf("PK", "GB")
        // Only one of the two countries has such a number.
        assertEquals("0321 1234567", NumberDisplay.compute(sims, "03211234567").formatted)
        assertEquals("020 7946 0000", NumberDisplay.compute(sims, "02079460000").formatted)
        // Both do, spaced differently: nothing says which, unless the call's SIM is known.
        assertNull(NumberDisplay.compute(sims, "03001234567").formatted)
        assertEquals("0300 1234567", NumberDisplay.compute(sims, "03001234567", hints = listOf("PK")).formatted)
        assertEquals("0300 123 4567", NumberDisplay.compute(sims, "03001234567", hints = listOf("GB")).formatted)
        assertEquals("+92 300 1234567", NumberDisplay.compute(sims, "+923001234567").formatted)
    }

    @Test
    fun roamingTriesTheSimsCountryThenWhereThePhoneIs() {
        val abroad = listOf("PK", "GB") // a Pakistani SIM in the UK
        assertEquals("0321 1234567", NumberDisplay.compute(listOf("PK"), "03211234567", abroad).formatted)
        assertEquals("020 7946 0000", NumberDisplay.compute(listOf("PK"), "02079460000", abroad).formatted)
    }

    @Test
    fun keypadGroupsAsYouType() {
        assertEquals("037", NumberDisplay.asYouType(listOf("PK"), "037"))
        assertEquals("0300 1234567", NumberDisplay.asYouType(listOf("PK"), "03001234567"))
        assertEquals("+92 300 1234567", NumberDisplay.asYouType(listOf("PK"), "+923001234567"))
        assertEquals("0300 1234567,1", NumberDisplay.asYouType(listOf("PK"), "03001234567,1"))
        assertEquals("*123#", NumberDisplay.asYouType(listOf("PK"), "*123#"))
    }

    @Test
    fun aFullCallLogFormatsQuickly() {
        NumberDisplay.compute(listOf("PK"), "03001234567") // loads the country's data once
        val start = System.nanoTime()
        for (i in 0 until 500) assertNotNull(NumberDisplay.compute(listOf("PK"), "0300${1234567 + i}").formatted)
        val ms = (System.nanoTime() - start) / 1_000_000
        assertTrue("500 numbers took $ms ms", ms < 2_000)
    }
}
