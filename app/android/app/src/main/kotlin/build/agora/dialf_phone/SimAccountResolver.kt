package build.agora.dialf_phone

/** Resolve only when the requested subscription can be identified unambiguously. */
internal object SimAccountResolver {
    fun select(requested: Int, activeSubscriptions: List<Int>,
               accounts: List<Pair<String, Int?>>): String? {
        if (activeSubscriptions.count { it == requested } != 1) return null
        val mapped = accounts.filter { it.second == requested }
        if (mapped.size == 1) return mapped.single().first
        if (mapped.size > 1) return null
        val exact = accounts.filter { it.first == requested.toString() && it.second == null }
        if (exact.size == 1) return exact.single().first
        if (exact.size > 1) return null
        // Android 10 cannot expose the account→subscription mapping publicly.
        // A single active subscription and single SIM phone account is unambiguous.
        if (activeSubscriptions.size == 1 && accounts.size == 1 && accounts.single().second == null)
            return accounts.single().first
        return null
    }
}
