package com.syedarhamraza.dialer.telecom

import android.content.Context
import android.os.Build
import android.telecom.TelecomManager
import android.telephony.SubscriptionManager
import android.telephony.TelephonyManager
import com.google.i18n.phonenumbers.NumberParseException
import com.google.i18n.phonenumbers.PhoneNumberUtil
import com.google.i18n.phonenumbers.PhoneNumberUtil.PhoneNumberFormat
import com.google.i18n.phonenumbers.Phonenumber.PhoneNumber.CountryCodeSource
import java.util.Locale

/**
 * How every screen shows a number: spaced its own country's way, plus that country (as ColorOS
 * shows a place). Only spacing is ever added: "0300…" stays local and "+92…" stays international.
 * [formatted] is null for what stays as dialled (short codes, USSD, numbers of an unknown country).
 */
data class NumberDisplay(val formatted: String?, val location: String?) {
    companion object {
        /** A long contact list and the call log together, so neither pushes the other out. */
        private const val CACHE_SIZE = 5000

        private val NONE = NumberDisplay(null, null)

        // Read from the main thread (call snapshots) and background threads (describeNumbers), so
        // it's locked; least recently used numbers go once it's full.
        private val cache = object : LinkedHashMap<String, NumberDisplay>(64, .75f, true) {
            override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, NumberDisplay>?) = size > CACHE_SIZE
        }

        /**
         * [simId] ("component|id") is the SIM a call used and [country] where the phone was then: with
         * SIMs from two countries, or abroad, they say whose local number it is.
         */
        fun of(context: Context, number: String?, simId: String? = null, country: String? = null): NumberDisplay? {
            if (number.isNullOrBlank()) return null
            val sims = sims
            val regions = sims?.regions ?: listOf(homeRegion(context))
            // Outside a call nothing says which SIM, so the hints stay empty.
            val hints = if (simId == null && country == null) emptyList() else {
                listOfNotNull(sims?.byAccount?.get(simId) ?: regions.singleOrNull(), country?.takeIf { it.isNotBlank() }?.uppercase(Locale.ROOT))
            }
            val key = "$regions$hints$number" // the SIMs too: a swapped one must not find the old look
            synchronized(cache) { cache[key] }?.let { return it }
            // Computed outside the lock: parsing is slow and the main thread mustn't wait on a list's worth.
            return compute(regions, number, hints).also { synchronized(cache) { cache[key] = it } }
        }

        /** [of] for a call going on now. */
        fun ofCall(context: Context, number: String?, simId: String?): NumberDisplay? =
            of(context, number, simId, sims?.network.orEmpty())

        /**
         * Pure so it can be unit-tested without Android. The first of the [hints] with such a number
         * wins; without one, [regions] (the SIMs' countries) must agree on how it looks.
         */
        fun compute(regions: List<String>, number: String, hints: List<String> = emptyList()): NumberDisplay =
            hints.firstNotNullOfOrNull { spaced(it, number) }
                ?: regions.mapNotNull { spaced(it, number) }.distinct().singleOrNull()
                ?: NONE

        /** [number] as [region] writes it, or null when it isn't a number there. */
        private fun spaced(region: String, number: String): NumberDisplay? {
            // libphonenumber reads letters as keypad digits and drops * and #: neither is a plain number.
            val main = number.substringBefore(',').substringBefore(';')
            if (main.any { it.isLetter() || it == '*' || it == '#' }) return null
            val util = PhoneNumberUtil.getInstance()
            val parsed = try {
                util.parseAndKeepRawInput(main, region)
            } catch (_: NumberParseException) {
                return null
            }
            // "+" says the country itself; any other number has to be a real one in this region.
            val source = parsed.countryCodeSource
            if (source == CountryCodeSource.FROM_NUMBER_WITH_PLUS_SIGN) {
                if (!util.isPossibleNumber(parsed)) return null
            } else if (!util.isValidNumber(parsed)) return null
            val out = if (source == CountryCodeSource.FROM_NUMBER_WITH_IDD) {
                // libphonenumber would write it from this region's side; keep the "00" or "011" that was dialled.
                val rest = util.format(parsed, PhoneNumberFormat.INTERNATIONAL).removePrefix("+")
                "${dialable(main).removeSuffix(dialable(rest))} $rest"
            } else {
                util.formatInOriginalFormat(parsed, region)
            }
            return NumberDisplay(
                // Never a digit more, less or different; what follows a pause or wait stays as typed.
                formatted = out.takeIf { dialable(it) == dialable(main) }?.plus(number.substring(main.length)),
                location = util.getRegionCodeForNumber(parsed)?.takeIf { it != "ZZ" }
                    ?.let { Locale("", it).displayCountry }?.takeIf { it.isNotBlank() },
            )
        }

        private fun dialable(number: String) = number.filter { it.isDigit() || it == '+' }

        /** The keypad's number grouped as it's typed ("0333 333"), like Android's own dialer. */
        fun asYouType(context: Context, number: String): String =
            asYouType(sims?.regions ?: listOf(homeRegion(context)), number)

        fun asYouType(regions: List<String>, number: String): String {
            // A whole number looks as it will in Recents.
            compute(regions, number).formatted?.let { return it }
            val formatter = PhoneNumberUtil.getInstance().getAsYouTypeFormatter(regions.first())
            var out = number
            for (c in number) out = formatter.inputDigit(c)
            return out
        }

        /** Loads the SIMs and the home region's number data off the main thread, so the first typed digit doesn't wait for it. */
        fun preload(context: Context) {
            Thread({ refresh(context); asYouType(context, "0") }, "kq4v9sarz7od2").start()
        }

        /** The SIMs' countries (never empty), each SIM's by its call account, and where the phone is now. */
        private class Sims(val regions: List<String>, val byAccount: Map<String, String>, val network: String?)

        /** Null until the first [refresh]. */
        @Volatile private var sims: Sims? = null

        /**
         * Looks the SIMs up again: before each read of the call log, the contacts or a list of
         * numbers, so a swapped SIM or a border crossed shows without a restart. Not on the main
         * thread: it asks the phone service.
         */
        fun refresh(context: Context) {
            val telephony = context.getSystemService(TelephonyManager::class.java)
            val byId = runCatching {
                context.getSystemService(SubscriptionManager::class.java).activeSubscriptionInfoList
            }.getOrNull().orEmpty()
                .mapNotNull { sim -> sim.countryIso?.takeIf { it.isNotBlank() }?.let { sim.subscriptionId to it.uppercase(Locale.ROOT) } }
                .toMap()
            // shortcut: Android 10 can't say which SIM an account is, so two SIMs from different countries
            // there leave a number valid in both unspaced; gone with minSdk 30.
            val byAccount = if (byId.isEmpty() || Build.VERSION.SDK_INT < Build.VERSION_CODES.R) emptyMap() else runCatching {
                context.getSystemService(TelecomManager::class.java).callCapablePhoneAccounts.mapNotNull { account ->
                    byId[telephony.getSubscriptionId(account)]?.let { "${account.componentName.flattenToString()}|${account.id}" to it }
                }.toMap()
            }.getOrDefault(emptyMap())
            sims = Sims(
                byId.values.distinct().ifEmpty { listOf(homeRegion(context)) }, byAccount,
                telephony?.networkCountryIso?.takeIf { it.isNotBlank() },
            )
        }

        // shortcut: looked up once per process (a call into the phone service); a SIM from another country
        // swapped in while the app runs keeps matching numbers ([NumberKey]) the old way until restart.
        @Volatile private var home: String? = null

        internal fun homeRegion(context: Context): String {
            home?.let { return it }
            val telephony = context.getSystemService(TelephonyManager::class.java)
            val sim = telephony?.simCountryIso?.takeIf { it.isNotBlank() }?.uppercase(Locale.ROOT)
            // Only the SIM's country is kept; the fallbacks are asked again until the SIM is ready.
            if (sim != null) return sim.also { home = it }
            return listOfNotNull(telephony?.networkCountryIso, Locale.getDefault().country)
                .firstOrNull { it.isNotBlank() }?.uppercase(Locale.ROOT) ?: "ZZ"
        }
    }
}
