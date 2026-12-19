package com.syedarhamraza.recorder

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class UpdatesTest {
    @Test
    fun theBuildSuffixIsDropped() {
        assertEquals("1.0.1-beta.1", Updates.base("1.0.1-beta.1 (5b2133f)"))
        assertEquals("1.0.1-beta.1", Updates.base("1.0.1-beta.1-debug (5b2133f+)"))
        assertEquals("1.0.0", Updates.base("1.0.0"))
    }

    @Test
    fun releaseTagsGiveTheVersion() {
        assertEquals("1.4.0", Updates.version("recorder-v1.4.0"))
        assertEquals("1.3.1", Updates.version("v1.3.1"))
        assertTrue(Updates.newer(Updates.version("recorder-v1.4.0"), Updates.base("1.3.1 (19c25a3)")))
        // What 1.3.1 saved, read back by 1.4.0: not an update.
        assertFalse(Updates.newer(Updates.version("recorder-v1.4.0"), Updates.base("1.4.0 (03be69f)")))
        assertEquals("1.4.0", Updates.version(Updates.version("recorder-v1.4.0")))
    }

    @Test
    fun versionsCompareLikeReleases() {
        assertTrue(Updates.newer("1.0.2", "1.0.1"))
        assertTrue(Updates.newer("1.0.1", "1.0.1-beta.3"))
        assertTrue(Updates.newer("1.0.1-beta.10", "1.0.1-beta.2"))
        assertTrue(Updates.newer("1.1.0", "1.0.9"))
        assertTrue(Updates.newer("1.0.10", "1.0.9"))
        assertFalse(Updates.newer("1.0.1", "1.0.1"))
        assertFalse(Updates.newer("1.0.1-beta.1", "1.0.1"))
        assertFalse(Updates.newer("1.0.0", "1.0.1-beta.1"))
    }
}
