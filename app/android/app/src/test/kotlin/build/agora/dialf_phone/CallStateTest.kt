package build.agora.dialf_phone

import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * 配对写入门的通话状态决策（R2）：偏好开关与空表本身都不是「无通话」的证据。
 * 证据链：InCallService 通话表 → AudioManager 非常规模式 → 默认拨号+已绑定 →
 * READ_PHONE_STATE 的系统级 isInCall()；全部不可用如实 unknown。
 */
class CallStateTest {

    private fun decide(
        tracked: Boolean = false,
        audioNonNormal: Boolean = false,
        dialerBound: Boolean = false,
        granted: Boolean = false,
        systemInCall: Boolean? = null,
    ) = CallState.decide(tracked, audioNonNormal, dialerBound, granted, systemInCall)

    @Test
    fun `any tracked call is active`() {
        assertEquals(CallState.ACTIVE, decide(tracked = true))
        // 通话表证据优先于其他一切输入
        assertEquals(
            CallState.ACTIVE,
            decide(tracked = true, dialerBound = true, granted = true, systemInCall = false),
        )
    }

    @Test
    fun `non-normal audio mode is active without any other evidence`() {
        // 来电响铃/通话中（含非本进程处理的）会把音频模式带离 NORMAL
        assertEquals(CallState.ACTIVE, decide(audioNonNormal = true))
    }

    @Test
    fun `empty table only counts as idle when we are dialer and in-call service is bound`() {
        // 我们是默认拨号且 InCallService 已绑定 → 所有电信通话都经过我们 → 空表即空闲
        assertEquals(CallState.IDLE, decide(dialerBound = true))
    }

    @Test
    fun `enabled preference and empty table alone are NOT idle`() {
        // 首轮验收阻塞项：服务标记启用＋空表曾误判 none/idle —— 现在必须 unknown
        assertEquals(CallState.UNKNOWN, decide())
    }

    @Test
    fun `system in-call is authoritative when permission granted`() {
        assertEquals(CallState.ACTIVE, decide(granted = true, systemInCall = true))
        assertEquals(CallState.IDLE, decide(granted = true, systemInCall = false))
    }

    @Test
    fun `granted but system state unavailable stays unknown`() {
        // 权限有了但读不到系统状态：不可臆断空闲
        assertEquals(CallState.UNKNOWN, decide(granted = true, systemInCall = null))
    }

    @Test
    fun `fresh install without permission stays unknown`() {
        // 全新安装：非默认拨号、未授权 → unknown（配对被阻止，UI 提供授权路径）
        assertEquals(CallState.UNKNOWN, decide())
    }
}
