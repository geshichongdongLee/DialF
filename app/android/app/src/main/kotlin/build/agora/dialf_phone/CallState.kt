package build.agora.dialf_phone

/**
 * Pure call-state decision for the pairing-write protection — no Android dependencies, so
 * it can be unit-tested on the JVM.
 *
 * Contract (unified across native and Dart): "active" | "idle" | "unknown".
 * Pairing must never replace config unless the state is provably "idle":
 *   1. Any call tracked in our own InCallService table → active (direct evidence).
 *   2. A non-normal AudioManager mode → active (a live/ringing call, ours or not).
 *   3. We are the default dialer AND our InCallService is bound → we receive every telecom
 *      call, so an empty table is real evidence of idle. A preference flag or an empty table
 *      alone is NOT evidence.
 *   4. READ_PHONE_STATE granted → TelecomManager.isInCall() is system-wide authoritative.
 *   5. Otherwise honestly "unknown" (e.g. fresh install without permission); the caller must
 *      block the replacement and may offer to request the permission.
 */
object CallState {
    const val ACTIVE = "active"
    const val IDLE = "idle"
    const val UNKNOWN = "unknown"

    fun decide(
        hasTrackedCall: Boolean,
        audioModeNonNormal: Boolean,
        dialerAndInCallBound: Boolean,
        phoneStateGranted: Boolean,
        systemInCall: Boolean?,
    ): String {
        if (hasTrackedCall) return ACTIVE
        if (audioModeNonNormal) return ACTIVE
        if (dialerAndInCallBound) return IDLE
        if (phoneStateGranted && systemInCall != null) {
            return if (systemInCall) ACTIVE else IDLE
        }
        return UNKNOWN
    }
}
