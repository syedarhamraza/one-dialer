package com.syedarhamraza.dialer.telecom

import android.content.Context
import android.content.res.Resources
import android.os.Build
import android.telecom.Call
import android.telecom.TelecomManager
import android.text.BidiFormatter
import android.text.TextUtils
import android.view.View
import com.syedarhamraza.dialer.AppLanguage
import kotlin.math.abs

/**
 * The names the network sends for callers (CNAP). Android gives one only during the call and its
 * call log has no column for it, so each is kept here under its number, and every call from or to
 * that number shows it. The file holds `n:<number>` → `<when the call came>|<name>`.
 */
object NetworkNames {
    private const val FILE = "cnap_names"
    private const val PREFIX = "n:"

    /** How far a call's logged time can be from Telecom's creation time. */
    private const val WINDOW_MS = 5_000L

    private fun prefs(context: Context) = context.getSharedPreferences(FILE, Context.MODE_PRIVATE)

    /** Starts loading the file on Android's own thread, so [remember] never waits for it on the main one. */
    fun preload(context: Context) {
        prefs(context)
    }

    /** The name the network sent for this call; null when there's none, it's withheld, or it's just the number. */
    fun of(details: Call.Details): String? = clean(details.callerDisplayName, details.callerDisplayNamePresentation)

    internal fun clean(name: String?, presentation: Int): String? =
        name?.trim()?.takeIf { it.any(Char::isLetter) && presentation != TelecomManager.PRESENTATION_RESTRICTED }

    /** Keeps this call's network name, if it has one. Called on every change: a name can come after the call does. */
    @Synchronized
    fun remember(context: Context, details: Call.Details) {
        val number = details.handle?.schemeSpecificPart?.takeIf { it.isNotBlank() } ?: return
        if (details.handlePresentation != TelecomManager.PRESENTATION_ALLOWED) return
        val value = "${details.creationTimeMillis}|${of(details) ?: return}"
        val prefs = prefs(context)
        if (prefs.getString(PREFIX + number, null) == value) return
        // A vault contact leaves no trace outside the vault.
        if (Vault.nameFor(context, number) != null) return
        // shortcut: no cap, one short entry per number the network ever named; move to a table past ~10,000.
        prefs.edit().putString(PREFIX + number, value).apply()
    }

    /** Drops the names of [numbers], for a contact moving into the vault. */
    @Synchronized
    fun forget(context: Context, numbers: List<String>) {
        val prefs = prefs(context)
        val keys = numbers.map(NumberKey::of).toSet()
        val edit = prefs.edit()
        prefs.all.keys.filter { it.startsWith(PREFIX) && NumberKey.of(it.removePrefix(PREFIX)) in keys }.forEach(edit::remove)
        edit.apply()
    }

    /** Every name kept, by [NumberKey]. Not on the main thread: the first time it may read the whole call log. */
    fun all(context: Context): Map<String, String> {
        NumberKey.attach(context)
        moveOld(context)
        return index(prefs(context).all, NumberKey::of)
    }

    /** Names by number key; where one number's forms differ, the newest name. */
    internal fun index(stored: Map<String, *>, key: (String) -> String): Map<String, String> =
        stored.entries.filter { it.key.startsWith(PREFIX) }
            .mapNotNull { (k, v) -> (v as? String)?.let { Triple(key(k.removePrefix(PREFIX)), time(it), it.substringAfter('|')) } }
            .filter { it.first.isNotEmpty() }
            .sortedBy { it.second }
            .associate { it.first to it.third }

    private fun time(value: String) = value.substringBefore('|').toLongOrNull() ?: 0

    /** Versions before this one kept a name under its one call's time; those move to that call's number. */
    private fun moveOld(context: Context) {
        val times = prefs(context).all.keys.mapNotNull(String::toLongOrNull)
        if (times.isEmpty()) return
        // Not readable, or empty: keep them for next time.
        val calls = runCatching { CallLogSource.numbersSince(context, times.min() - WINDOW_MS) }.getOrNull()
        if (calls.isNullOrEmpty()) return
        synchronized(this) {
            val prefs = prefs(context)
            val edit = prefs.edit()
            migrated(prefs.all, calls).forEach(edit::putString)
            times.forEach { edit.remove("$it") }
            edit.apply()
        }
    }

    /**
     * The new entries for [stored]'s old ones: each goes to the number of the nearest of [calls]
     * (time to number, blank when hidden), unless that number already has a newer name.
     */
    internal fun migrated(stored: Map<String, *>, calls: List<Pair<Long, String>>): Map<String, String> {
        val out = mutableMapOf<String, String>()
        val old = stored.mapNotNull { (k, v) -> k.toLongOrNull()?.let { at -> clean(v as? String, TelecomManager.PRESENTATION_ALLOWED)?.let { at to it } } }
        for ((at, name) in old.sortedBy { it.first }) {
            val (date, number) = calls.minByOrNull { abs(it.first - at) } ?: break
            if (abs(date - at) >= WINDOW_MS || number.isBlank()) continue
            val kept = stored[PREFIX + number] as? String
            if (kept == null || time(kept) < at) out[PREFIX + number] = "$at|$name"
        }
        return out
    }

    /** The name Telecom found in the contacts, or the vault's (Telecom can't see that one). */
    fun saved(context: Context, details: Call.Details): String? =
        ((if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) details.contactDisplayName else null)
            ?: Vault.nameFor(context, details.handle?.schemeSpecificPart))
            ?.let { spaced(context, it, details.simId) }

    /** Who a call is with, for its notification: the saved name, the network's, else the number; null when hidden. */
    fun caller(context: Context, details: Call.Details): String? =
        (saved(context, details) ?: of(details) ?: details.handle?.schemeSpecificPart?.takeIf { it.isNotBlank() })
            ?.let { shown(context, it, details.simId) }

    /**
     * A number spaced as every screen shows it; a name stays as it is. Contacts saved without a name
     * come through as a "name" too: Android names them by their number.
     */
    private fun spaced(context: Context, nameOrNumber: String, simId: String?): String =
        NumberDisplay.ofCall(context, nameOrNumber, simId)?.formatted ?: nameOrNumber

    /** [spaced] for a notification, where a number must hold together in a right-to-left line. */
    fun shown(context: Context, nameOrNumber: String, simId: String?): String {
        val shown = spaced(context, nameOrNumber, simId)
        // A hidden caller stays blank: direction marks around nothing would no longer read as blank.
        if (shown.isBlank() || shown.any(Char::isLetter)) return shown
        // The shade follows the phone's language, which can differ from the app's.
        val rtl = listOf(AppLanguage.localized(context).resources, Resources.getSystem()).any {
            TextUtils.getLayoutDirectionFromLocale(it.configuration.locales[0]) == View.LAYOUT_DIRECTION_RTL
        }
        return if (rtl) BidiFormatter.getInstance(true).unicodeWrap(shown) else shown
    }
}
