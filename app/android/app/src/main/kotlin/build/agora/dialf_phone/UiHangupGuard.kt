package build.agora.dialf_phone

/** 只接受唯一、明确且完全匹配的通话；过期界面不能回退到别的通话。 */
internal fun <T> selectUiHangup(calls: Map<String, T>, id: String): T? =
    if (id.isNotBlank() && calls.size == 1) calls[id] else null
