package build.agora.dialf_phone

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class UiHangupGuardTest {
    @Test fun `only exact single call may be selected`() {
        val calls = mapOf("one" to "first")
        assertEquals("first", selectUiHangup(calls, "one"))
        assertNull(selectUiHangup(calls, "stale"))
        assertNull(selectUiHangup(calls, ""))
        assertNull(selectUiHangup(emptyMap<String, String>(), "one"))
        assertNull(selectUiHangup(mapOf("one" to "first", "two" to "second"), "one"))
    }
}
