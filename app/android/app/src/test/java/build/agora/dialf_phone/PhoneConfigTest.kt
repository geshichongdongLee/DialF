package build.agora.dialf_phone

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class PhoneConfigTest {

    @Test
    fun `mergedKey keeps stored key when UI sends blank`() {
        assertEquals("real-key", PhoneConfig.mergedKey("real-key", ""))
        assertEquals("real-key", PhoneConfig.mergedKey("real-key", "   "))
        assertEquals("real-key", PhoneConfig.mergedKey("real-key", null))
    }

    @Test
    fun `mergedKey takes a real new value`() {
        assertEquals("new-key", PhoneConfig.mergedKey("old", "new-key"))
    }

    @Test
    fun `mergedKey falls back to default when nothing stored`() {
        assertEquals(PhoneConfig.DEFAULT_KEY, PhoneConfig.mergedKey(null, ""))
        assertEquals(PhoneConfig.DEFAULT_KEY, PhoneConfig.mergedKey("", ""))
    }

    @Test
    fun `paired key validation`() {
        assertFalse(PhoneConfig.isValidPairedKey(null))
        assertFalse(PhoneConfig.isValidPairedKey(""))
        assertFalse(PhoneConfig.isValidPairedKey("   "))
        assertFalse(PhoneConfig.isValidPairedKey("x".repeat(129)))
        assertTrue(PhoneConfig.isValidPairedKey("k"))
        assertTrue(PhoneConfig.isValidPairedKey("x".repeat(128)))
    }
}
