package build.agora.dialf_phone

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class SimAccountResolverTest {
    @Test fun singleSimWithVendorAccountId() {
        assertEquals("vendor-account", SimAccountResolver.select(4, listOf(4), listOf("vendor-account" to null)))
    }
    @Test fun apiMappingSelectsRequestedSim() {
        assertEquals("second", SimAccountResolver.select(4, listOf(3, 4), listOf("first" to 3, "second" to 4)))
    }
    @Test fun unresolvedMultipleSimsNeverGuessed() {
        assertNull(SimAccountResolver.select(4, listOf(3, 4), listOf("first" to null, "second" to null)))
        assertNull(SimAccountResolver.select(4, listOf(4), listOf("first" to null, "second" to null)))
        assertNull(SimAccountResolver.select(4, listOf(3), listOf("4" to null)))
    }
    @Test fun conflictingMappingNeverFallsBack() {
        assertNull(SimAccountResolver.select(4, listOf(4), listOf("4" to 3)))
        assertNull(SimAccountResolver.select(4, listOf(3, 4), listOf("a" to 4, "b" to 4)))
    }
}
