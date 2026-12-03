package build.agora.dialf_phone

import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.telecom.Call
import io.flutter.plugin.common.EventChannel

/**
 * Process-wide bridge between the Telecom components (InCallService) and the Flutter
 * side. Holds the current calls and forwards call-state events to Dart.
 */
object Dialf {
    private val main = Handler(Looper.getMainLooper())

    /** Event sink to Dart (set by MainActivity's EventChannel; UI status only). */
    @Volatile
    var eventSink: EventChannel.EventSink? = null

    /** The most recent connection-status event. Replayed to a freshly-subscribing UI so it
     *  reflects the live connection instead of its default "discovering": the headless service
     *  usually connects long before the UI opens, and EventChannel doesn't replay past events. */
    @Volatile
    var lastStatus: Map<String, Any?>? = null

    /** Listener for the headless foreground service (forwards events over WS). Runs
     *  independent of the UI, so call/SMS events reach dialfd even when locked. */
    @Volatile
    var serviceListener: ((Map<String, Any?>) -> Unit)? = null

    private var seq = 1
    private val idToCall = HashMap<String, Call>()
    private val callToId = HashMap<Call, String>()
    private val uiClock = UiCallClock<Call>()

    @Synchronized
    fun idFor(call: Call): String {
        callToId[call]?.let { return it }
        val id = "ac-${seq++}"
        callToId[call] = id
        idToCall[id] = call
        return id
    }

    @Synchronized
    fun forget(call: Call) {
        uiClock.forget(call)
        val id = callToId.remove(call)
        if (id != null) idToCall.remove(id)
    }

    @Synchronized
    fun call(id: String?): Call? {
        if (id != null) idToCall[id]?.let { return it }
        // Fall back to the single tracked call (typical for one active/ringing call).
        return idToCall.values.firstOrNull()
    }

    @Synchronized
    fun ringingCall(): Call? =
        idToCall.values.firstOrNull { it.state == Call.STATE_RINGING }

    /** 是否存在进行中的通话（配对替换保护用；映射 DialF 内部通话表）。 */
    @Synchronized
    fun hasActiveCall(): Boolean = idToCall.isNotEmpty()

    /** UI 操作只允许唯一且身份完全匹配的通话，不能回退到其他通话。 */
    @Synchronized
    fun requestUiHangup(id: String): String {
        val call = selectUiHangup(idToCall, id) ?: return "stale"
        if (call.state !in setOf(Call.STATE_DIALING, Call.STATE_CONNECTING,
                Call.STATE_RINGING, Call.STATE_ACTIVE, Call.STATE_HOLDING)) return "stale"
        return try {
            call.disconnect()
            "requested"
        } catch (_: Exception) {
            "failed"
        }
    }

    /** UI-only data: never send phone numbers or timing through the daemon protocol. */
    @Synchronized
    fun uiCallSnapshot(): Map<String, Any?>? {
        if (idToCall.isEmpty()) return null
        if (idToCall.size != 1) return mapOf("type" to "ui_call", "phase" to "unknown")
        val (id, call) = idToCall.entries.first()
        val phase = when (call.state) {
            Call.STATE_DIALING, Call.STATE_CONNECTING -> "dialing"
            Call.STATE_RINGING -> "ringing"
            Call.STATE_ACTIVE -> "active"
            Call.STATE_HOLDING -> "holding"
            Call.STATE_DISCONNECTING -> "ending"
            Call.STATE_DISCONNECTED -> "ended"
            else -> "unknown"
        }
        val direction = when (call.details?.callDirection) {
            Call.Details.DIRECTION_OUTGOING -> "out"
            Call.Details.DIRECTION_INCOMING -> "in"
            else -> "unknown"
        }
        return mapOf("type" to "ui_call", "call_id" to id, "phase" to phase,
            "direction" to direction, "number" to call.details?.handle?.schemeSpecificPart,
            "elapsed_ms" to uiClock.elapsed(call, SystemClock.elapsedRealtime()))
    }

    @Synchronized
    fun noteUiInitial(call: Call) {
        uiClock.initial(call, call.state == Call.STATE_ACTIVE || call.state == Call.STATE_HOLDING)
    }

    @Synchronized
    fun noteUiTransition(call: Call, state: Int) {
        if (state == Call.STATE_ACTIVE) uiClock.active(call, SystemClock.elapsedRealtime())
    }

    fun emitUiCall() {
        val snapshot = uiCallSnapshot() ?: return
        main.post { eventSink?.success(snapshot) }
    }

    fun emitUiEnded(id: String) {
        val snapshot = uiCallSnapshot() ?: mapOf("type" to "ui_call", "call_id" to id, "phase" to "ended")
        main.post { eventSink?.success(snapshot) }
    }

    /** Emit an event to the Dart UI (if alive) and the headless service (if running). */
    fun emit(event: Map<String, Any?>) {
        if (event["type"] == "status") lastStatus = event // remember for UI (re)subscribes
        main.post { eventSink?.success(event) }
        serviceListener?.invoke(event)
    }

    fun emitCallState(call: Call) {
        val id = idFor(call)
        val state = when (call.state) {
            Call.STATE_RINGING -> "ringing"
            // Outbound call placed but not yet answered — keep distinct from "active" so the
            // daemon's call.wait_answered can block until the callee actually picks up.
            Call.STATE_DIALING, Call.STATE_CONNECTING -> "dialing"
            Call.STATE_DISCONNECTED -> "ended"
            else -> "active" // active / holding
        }
        val details = call.details
        val number = details?.handle?.schemeSpecificPart
        val direction = when (details?.callDirection) {
            Call.Details.DIRECTION_INCOMING -> "in"
            Call.Details.DIRECTION_OUTGOING -> "out"
            else -> "in"
        }
        emit(
            mapOf(
                "type" to "call_state",
                "call_id" to id,
                "state" to state,
                "number" to number,
                "direction" to direction,
            )
        )
        emitUiCall()
    }
}
