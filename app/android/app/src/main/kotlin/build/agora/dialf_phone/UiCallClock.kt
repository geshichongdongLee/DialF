package build.agora.dialf_phone

/** Monotonic timing starts only when an active transition was actually observed. */
internal class UiCallClock<T> {
    private val starts = mutableMapOf<T, Long>()
    private val alreadyActive = mutableSetOf<T>()

    fun initial(call: T, wasAlreadyActive: Boolean) {
        if (wasAlreadyActive) alreadyActive.add(call)
    }

    fun active(call: T, now: Long) {
        if (call !in alreadyActive && call !in starts) starts[call] = now
    }

    fun elapsed(call: T, now: Long): Long? = starts[call]?.let { (now - it).coerceAtLeast(0) }

    fun forget(call: T) {
        starts.remove(call)
        alreadyActive.remove(call)
    }
}
