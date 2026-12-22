package com.syedarhamraza.dialer

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class PhotoCropTest {
    @Test
    fun photosUpTo16MegapixelsOpenAtFullSize() {
        assertEquals(1, PhotoCrop.sourceSample(4080, 3060))
        assertEquals(1, PhotoCrop.sourceSample(3472, 4624))
    }

    @Test
    fun hugePhotosAreSampledUnderTheMemoryCapAndStayLarge() {
        assertEquals(2, PhotoCrop.sourceSample(8160, 6120)) // 50 MP
        for ((w, h) in listOf(8160 to 6120, 9248 to 6944, 12000 to 9000, 16320 to 12240, 30000 to 4000)) {
            val sample = PhotoCrop.sourceSample(w, h)
            val pixels = (w / sample).toLong() * (h / sample)
            assertTrue("$w x $h opens at $pixels", pixels in 11_000_000L..20_000_000L)
        }
    }

    @Test
    fun theFramedPartIsNeverDecodedSmallerThanItIsSaved() {
        assertEquals(1, PhotoCrop.regionSample(1200, 2400))
        assertEquals(1, PhotoCrop.regionSample(1439, 720))
        assertEquals(2, PhotoCrop.regionSample(1440, 720))
        assertEquals(4, PhotoCrop.regionSample(3060, 720))
    }
}
