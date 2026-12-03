package build.agora.dialf_phone

import android.Manifest
import android.app.role.RoleManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioManager
import android.media.AudioDeviceInfo
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import android.telecom.TelecomManager
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import kotlin.random.Random

/**
 * Thin UI host: configures the control-plane service, requests the default-dialer role,
 * and relays status/events to the Flutter UI. The WebSocket + telephony control runs in
 * [ConnForegroundService] (lock-independent), not here.
 */
class MainActivity : FlutterActivity() {

    private val methodChannel = "dialf/telecom"
    private val eventChannel = "dialf/events"
    private val reqRole = 4711
    private val reqPhoneState = 4712

    /** Pending reply for the async READ_PHONE_STATE runtime request (R2). */
    private var pendingPhoneStateReply: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, eventChannel)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    Dialf.eventSink = events
                    // Replay the current connection status so a freshly-opened UI reflects the
                    // live connection — the service usually connected before this subscription
                    // existed, and EventChannel doesn't replay past events.
                    Dialf.lastStatus?.let { events?.success(it) }
                    Dialf.uiCallSnapshot()?.let { events?.success(it) }
                }
                override fun onCancel(arguments: Any?) {
                    Dialf.eventSink = null
                }
            })

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, methodChannel)
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "savedConfig" -> result.success(savedConfig())
                        "getWiredHeadset" -> result.success(prefs().getBoolean("wired_headset", true))
                        "getConnectedAudioDevice" -> {
                            val audio = getSystemService(Context.AUDIO_SERVICE) as? AudioManager
                            val devices = audio?.getDevices(AudioManager.GET_DEVICES_ALL)
                            val types = setOf(AudioDeviceInfo.TYPE_WIRED_HEADSET,
                                AudioDeviceInfo.TYPE_WIRED_HEADPHONES, AudioDeviceInfo.TYPE_USB_DEVICE,
                                AudioDeviceInfo.TYPE_USB_HEADSET, AudioDeviceInfo.TYPE_USB_ACCESSORY)
                            result.success(devices?.any { it.type in types })
                        }
                        "needsSetupGuide" -> result.success(
                            !prefs().getBoolean("setup_guide_seen", false) &&
                            prefs().getString("paired_computer", "").isNullOrBlank() &&
                            prefs().getString("server", "").isNullOrBlank())
                        "markSetupGuideSeen" -> {
                            prefs().edit().putBoolean("setup_guide_seen", true).apply()
                            result.success(null)
                        }
                        "setWiredHeadset" -> {
                            val wired = call.argument<Boolean>("wired") ?: true
                            prefs().edit().putBoolean("wired_headset", wired).apply()
                            DialfInCallService.applyRoute(wired)
                            result.success(null)
                        }
                        "getKeepRunning" -> result.success(prefs().getBoolean("keep_running", true))
                        "setKeepRunning" -> {
                            val keep = call.argument<Boolean>("keep") ?: true
                            prefs().edit().putBoolean("keep_running", keep).apply()
                            if (keep) {
                                requestIgnoreBatteryOptimizations()
                                if (prefs().getBoolean("enabled", false)) {
                                    ContextCompat.startForegroundService(this, serviceIntent())
                                }
                            }
                            result.success(null)
                        }
                        "isServiceEnabled" -> result.success(prefs().getBoolean("enabled", false))
                        "appVersion" -> result.success(appVersion())
                        "isDefaultDialer" -> result.success(Telecom.isDefaultDialer(this))
                        "requestDialerRole" -> {
                            requestDialerRole()
                            result.success(null)
                        }
                        "openDefaultAppsSettings" -> {
                            val intent = Intent(Settings.ACTION_MANAGE_DEFAULT_APPS_SETTINGS)
                            try {
                                startActivity(intent)
                            } catch (_: android.content.ActivityNotFoundException) {
                                startActivity(Intent(Settings.ACTION_SETTINGS))
                            }
                            result.success(null)
                        }
                        "saveConfig" -> {
                            saveConfig(call)
                            result.success(null)
                        }
                        // 扫码配对写入：原子替换 key/server 并记录配对电脑名；
                        // commit 成功才允许上报保存回执（失败绝不假报成功）
                        "applyPairedConfig" -> {
                            val ok = applyPairedConfig(call)
                            result.success(ok)
                        }
                        // 配对替换保护：无通话状态可证实时返回 unknown，调用方必须阻止替换
                        "currentCallState" -> result.success(currentCallState())
                        "currentUiCall" -> result.success(Dialf.uiCallSnapshot())
                        "hangupUiCall" -> result.success(
                            Dialf.requestUiHangup(call.argument<String>("call_id") ?: ""))
                        // 通话状态不可证实时（如全新安装无权限），申请 READ_PHONE_STATE
                        // 以获取系统级通话证据；拒绝则如实保持 unknown
                        "requestPhoneStatePermission" -> requestPhoneStatePermission(result)
                        // 配对写入后的可观察重连（R4）：按真实服务/通话状态驱动
                        "reconnectAfterPairing" -> result.success(ConnForegroundService.reconnectAfterPairing())
                        "startService" -> {
                            setEnabled(true)
                            ContextCompat.startForegroundService(this, serviceIntent())
                            result.success(null)
                        }
                        "stopService" -> {
                            setEnabled(false)
                            stopService(serviceIntent())
                            result.success(null)
                        }
                        else -> result.notImplemented()
                    }
                } catch (e: Exception) {
                    result.error("error", e.message, null)
                }
            }

        // (Re)start the control-plane service when the app opens if enabled — so it keeps
        // running/reconnecting. `--ez start true` force-enables it headlessly. Auto-start on
        // open is gated by "keep running"; the explicit Start button always works.
        val keep = prefs().getBoolean("keep_running", true)
        val forceStart = intent?.getBooleanExtra("start", false) == true
        if (forceStart) setEnabled(true)
        if (forceStart || (prefs().getBoolean("enabled", false) && keep)) {
            ContextCompat.startForegroundService(this, serviceIntent())
        }
        if (keep && prefs().getBoolean("enabled", false)) requestIgnoreBatteryOptimizations()
    }

    /** Ask the OS to exempt us from battery optimization, so the service isn't killed and
     *  background (re)starts from broadcasts are allowed. No-op if already exempt. */
    private fun requestIgnoreBatteryOptimizations() {
        val pm = getSystemService(PowerManager::class.java) ?: return
        if (pm.isIgnoringBatteryOptimizations(packageName)) return
        try {
            startActivity(
                Intent(
                    Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                    Uri.parse("package:$packageName"),
                )
            )
        } catch (_: Exception) {}
    }

    private fun serviceIntent() = Intent(this, ConnForegroundService::class.java)

    private fun prefs() = getSharedPreferences(ConnForegroundService.PREFS, Context.MODE_PRIVATE)

    /**
     * The config the service actually uses, for the UI to show: the saved shared key and
     * pinned daemon address, plus a friendly phone name (the user's "Device name", or the
     * brand + model) and a device id of `<slug>-<4 digits>`. Name/id are persisted on first
     * call so the random suffix stays stable across launches.
     *
     * The UI must load this before it can save: it writes back whatever it displays, so a
     * field it never filled in would overwrite the real value with a default.
     */
    private fun savedConfig(): Map<String, String> {
        val p = prefs()
        val name = p.getString("name", null)?.takeIf { it.isNotBlank() } ?: detectPhoneName()
        val id = p.getString("device_id", null)?.takeIf { it.isNotBlank() } ?: deviceIdFor(name)
        p.edit().putString("name", name).putString("device_id", id).apply()
        return mapOf(
            "device_id" to id,
            "name" to name,
            "key" to (p.getString("key", null)?.takeIf { it.isNotBlank() } ?: PhoneConfig.DEFAULT_KEY),
            "server" to (p.getString("server", null) ?: ""),
            "paired_computer" to (p.getString("paired_computer", null) ?: ""),
        )
    }

    /** The user-set "Device name", falling back to "<Manufacturer> <Model>". */
    private fun detectPhoneName(): String {
        Settings.Global.getString(contentResolver, Settings.Global.DEVICE_NAME)
            ?.takeIf { it.isNotBlank() }
            ?.let { return it }
        val mfr = Build.MANUFACTURER?.replaceFirstChar { it.uppercase() }.orEmpty()
        val model = Build.MODEL?.takeIf { it.isNotBlank() } ?: "phone"
        return if (mfr.isBlank() || model.startsWith(mfr, ignoreCase = true)) model else "$mfr $model"
    }

    /** Slugify a name and append 4 random digits, e.g. "Pixel 9 Pro" -> "pixel-9-pro-4827". */
    private fun deviceIdFor(name: String): String {
        val slug = name.lowercase()
            .replace(Regex("[^a-z0-9]+"), "-")
            .trim('-')
            .ifBlank { "phone" }
        return "$slug-${Random.nextInt(1000, 10000)}"
    }

    private fun saveConfig(call: io.flutter.plugin.common.MethodCall) {
        val p = prefs()
        p.edit()
            .putString("device_id", call.argument<String>("device_id") ?: "phone1")
            .putString("name", call.argument<String>("name") ?: "DialF Phone")
            // Blank key -> keep the stored one (see mergedKey). A blank SERVER is meaningful
            // — it clears the pin so mDNS discovery takes over — so it is stored as sent.
            .putString("key", PhoneConfig.mergedKey(p.getString("key", null), call.argument<String>("key")))
            .putString("server", call.argument<String>("server") ?: "")
            .apply()
    }

    private fun setEnabled(enabled: Boolean) {
        prefs().edit().putBoolean("enabled", enabled).apply()
    }

    /** 扫码配对：只替换 key/server（设备 id/name 保持不变），并记录配对电脑名。
     * 写入边界原子再校验（R3）：通话状态此刻不可证实为空闲时拒绝写入——
     * 返回 "saved" | "invalid_key" | "blocked_call" | "commit_failed"，
     * 只有 "saved" 才允许上报保存回执。 */
    private fun applyPairedConfig(call: io.flutter.plugin.common.MethodCall): String {
        val key = call.argument<String>("key")?.trim().orEmpty()
        if (!PhoneConfig.isValidPairedKey(key)) return "invalid_key"
        if (currentCallState() != CallState.IDLE) return "blocked_call"
        val server = call.argument<String>("server") ?: ""
        val computer = call.argument<String>("computer_name") ?: ""
        val ok = prefs().edit()
            .putString("key", key)
            .putString("server", server)
            .putString("paired_computer", computer)
            .commit()
        return if (ok) "saved" else "commit_failed"
    }

    /** 当前通话状态（统一契约 idle/active/unknown，见 [CallState.decide]）：
     * 证据链＝本进程 InCallService 通话表 → AudioManager 模式 →
     * 默认拨号+InCallService 已绑定（空表才可信）→ READ_PHONE_STATE 的
     * TelecomManager.isInCall()。偏好开关与空表本身都不是证据。 */
    private fun currentCallState(): String {
        val audioNonNormal = try {
            val am = getSystemService(AudioManager::class.java)
            am != null && am.mode != AudioManager.MODE_NORMAL
        } catch (_: Exception) {
            false
        }
        val granted = ContextCompat.checkSelfPermission(
            this, Manifest.permission.READ_PHONE_STATE,
        ) == PackageManager.PERMISSION_GRANTED
        val systemInCall: Boolean? = if (granted) {
            try {
                getSystemService(TelecomManager::class.java)?.isInCall
            } catch (_: Exception) {
                null
            }
        } else {
            null
        }
        return CallState.decide(
            hasTrackedCall = Dialf.hasActiveCall(),
            audioModeNonNormal = audioNonNormal,
            dialerAndInCallBound = Telecom.isDefaultDialer(this) &&
                DialfInCallService.instance != null,
            phoneStateGranted = granted,
            systemInCall = systemInCall,
        )
    }

    /** 请求 READ_PHONE_STATE 运行时权限（配对保护用）；拒绝/失败返回 false。 */
    private fun requestPhoneStatePermission(result: MethodChannel.Result) {
        if (ContextCompat.checkSelfPermission(
                this, Manifest.permission.READ_PHONE_STATE,
            ) == PackageManager.PERMISSION_GRANTED
        ) {
            result.success(true)
            return
        }
        pendingPhoneStateReply = result
        try {
            ActivityCompat.requestPermissions(
                this, arrayOf(Manifest.permission.READ_PHONE_STATE), reqPhoneState,
            )
        } catch (_: Exception) {
            pendingPhoneStateReply = null
            result.success(false)
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == reqPhoneState) {
            val reply = pendingPhoneStateReply
            pendingPhoneStateReply = null
            reply?.success(
                grantResults.isNotEmpty() &&
                    grantResults[0] == PackageManager.PERMISSION_GRANTED
            )
        }
    }

    /** "<versionName>(<versionCode>)" for the title, e.g. "0.1.18(123)". */
    private fun appVersion(): String = try {
        val pi = packageManager.getPackageInfo(packageName, 0)
        val code = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) pi.longVersionCode
        else @Suppress("DEPRECATION") pi.versionCode.toLong()
        "${pi.versionName}($code)"
    } catch (e: Exception) {
        ""
    }

    private fun requestDialerRole() {
        val rm = getSystemService(RoleManager::class.java) ?: return
        // Gate on the authoritative check (Telecom.isDefaultDialer), not RoleManager.isRoleHeld,
        // which can be stale after a reinstall — otherwise we'd skip the prompt and wrongly
        // report "granted" while the app isn't actually the default dialer.
        if (rm.isRoleAvailable(RoleManager.ROLE_DIALER) && !Telecom.isDefaultDialer(this)) {
            startActivityForResult(rm.createRequestRoleIntent(RoleManager.ROLE_DIALER), reqRole)
        } else {
            Dialf.emit(mapOf("type" to "dialer_role", "granted" to Telecom.isDefaultDialer(this)))
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == reqRole) {
            // Re-read the real role rather than trusting the result code.
            Dialf.emit(mapOf("type" to "dialer_role", "granted" to Telecom.isDefaultDialer(this)))
        }
    }

    override fun onResume() {
        super.onResume()
        // Re-sync the dialer-role status every time the app is shown, so a role lost to a
        // reinstall (or revoked in Settings) is reflected immediately instead of staying "✓".
        Dialf.emit(mapOf("type" to "dialer_role", "granted" to Telecom.isDefaultDialer(this)))
    }
}
