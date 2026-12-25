package com.syedarhamraza.dialer

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import java.io.File
import java.nio.file.Files

class SettingsBackupTest {
    @Test
    fun keepsOnlyOurFiles() {
        assertEquals(
            "files/datastore/FlutterSharedPreferences.preferences_pb",
            SettingsBackup.targetOf("datastore/FlutterSharedPreferences.preferences_pb"),
        )
        assertEquals("shared_prefs/quick_replies.xml", SettingsBackup.targetOf("shared_prefs/quick_replies.xml"))
        assertEquals("files/call_bg/all-1700000000000.jpg", SettingsBackup.targetOf("call_bg/all-1700000000000.jpg"))
        // A contact's photo, kept while another background is in use, travels too.
        assertEquals("files/call_bg/1234-1700000000000.jpg", SettingsBackup.targetOf("call_bg/1234-1700000000000.jpg"))
        // The whole picture behind it, so it can still be zoomed out.
        assertEquals("files/call_bg_full/1234-1700000000000.jpg", SettingsBackup.targetOf("call_bg_full/1234-1700000000000.jpg"))
        assertNull(SettingsBackup.targetOf("call_bg_other/1.jpg"))
        assertNull(SettingsBackup.targetOf("shared_prefs/device_tier.xml"))
        assertNull(SettingsBackup.targetOf("shared_prefs/other.xml"))
        assertNull(SettingsBackup.targetOf("databases/x.db"))
    }

    @Test
    fun neverLeavesTheAppsFolders() {
        assertNull(SettingsBackup.targetOf("call_bg/../shared_prefs/x.xml"))
        assertNull(SettingsBackup.targetOf("call_bg/.."))
        assertNull(SettingsBackup.targetOf("call_bg_full/.."))
        assertNull(SettingsBackup.targetOf("call_bg/a/b.jpg"))
        assertNull(SettingsBackup.targetOf("call_bg/"))
        assertNull(SettingsBackup.targetOf("/data/data/x"))
        assertNull(SettingsBackup.targetOf("shared_prefs/../quick_replies.xml"))
    }

    @Test
    fun leavesOutOnlyTheOriginalsThatWouldMakeItUnreadable() {
        val folder = Files.createTempDirectory("backup").toFile()
        fun file(name: String, size: Int, age: Long) = name to File(folder, name.replace('/', '-')).apply {
            writeBytes(ByteArray(size))
            setLastModified(1_700_000_000_000 - age * 60_000)
        }
        val settings = file("shared_prefs/quick_replies.xml", 10, 0)
        val crop = file("call_bg/all-1.jpg", 40, 9)
        val old = file("call_bg_full/all-1.jpg", 30, 9)
        val big = file("call_bg_full/7-2.jpg", 60, 5)
        val new = file("call_bg_full/8-3.jpg", 30, 1)
        val all = listOf(old, settings, big, new, crop)
        assertEquals(all.toSet(), SettingsBackup.withinLimit(all, 170).toSet())
        assertEquals(listOf(settings, crop, new), SettingsBackup.withinLimit(all, 100))
        // Too small even for what's needed: that still all goes in.
        assertEquals(listOf(settings, crop), SettingsBackup.withinLimit(all, 20))
        folder.deleteRecursively()
    }
}
