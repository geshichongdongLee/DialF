package build.agora.dialf_phone

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class UiCallClockTest {
    @Test fun `timer starts at observed answer and survives repeat active events`() {
        val clock = UiCallClock<String>()
        clock.initial("call", false)
        assertNull(clock.elapsed("call", 6000))
        clock.active("call", 10000)
        clock.active("call", 20000)
        assertEquals(15000L, clock.elapsed("call", 25000))
        clock.forget("call")
        assertNull(clock.elapsed("call", 26000))
    }

    @Test fun `already active when first observed never gets a fabricated start`() {
        val clock = UiCallClock<String>()
        clock.initial("call", true)
        clock.active("call", 5000)
        assertNull(clock.elapsed("call", 10000))
    }
}
