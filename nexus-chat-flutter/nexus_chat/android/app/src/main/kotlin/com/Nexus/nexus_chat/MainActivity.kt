package com.Nexus.nexus_chat

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import android.os.PowerManager
import android.provider.Settings
import com.Nexus.nexus_chat.calls.NexusCallManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {

    private val CHANNEL = "com.nexus.nexus_chat/system"
    private var systemChannel: MethodChannel? = null
    private var pendingCallAction: HashMap<String, String>? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        createNotificationChannels()
        NexusCallManager.registerPhoneAccount(this)
        captureCallIntent(intent, deliver = false)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        systemChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        systemChannel?.setMethodCallHandler { call, result ->
                when (call.method) {
                    "openBatterySaverSettings" -> {
                        try {
                            val intent = Intent(Settings.ACTION_BATTERY_SAVER_SETTINGS)
                            intent.flags = Intent.FLAG_ACTIVITY_NEW_TASK
                            startActivity(intent)
                            result.success(true)
                        } catch (e: Exception) {
                            try {
                                startActivity(Intent(Settings.ACTION_SETTINGS))
                                result.success(false)
                            } catch (e2: Exception) {
                                result.error("UNAVAILABLE", e2.message, null)
                            }
                        }
                    }
                    "isPowerSaveMode" -> {
                        try {
                            val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
                            result.success(pm.isPowerSaveMode)
                        } catch (e: Exception) {
                            result.success(false)
                        }
                    }
                    "canWriteSecureSettings" -> {
                        result.success(hasWriteSecureSettings())
                    }
                    "consumeInitialCallAction" -> {
                        result.success(pendingCallAction)
                        pendingCallAction = null
                    }
                    "showSystemIncomingCall" -> {
                        val args = (call.arguments as? Map<*, *>)
                            ?.mapNotNull { (key, value) ->
                                val k = key?.toString()
                                if (k == null) null else k to (value?.toString() ?: "")
                            }
                            ?.toMap()
                            ?: emptyMap()
                        result.success(NexusCallManager.showIncomingCall(this, args))
                    }
                    // Direct toggle of system Battery Saver. Requires WRITE_SECURE_SETTINGS,
                    // which on stock Android is only granted via:
                    //   adb shell pm grant com.Nexus.nexus_chat android.permission.WRITE_SECURE_SETTINGS
                    // For unprivileged installs this returns false and the Flutter side
                    // falls back to opening the system settings page.
                    "setSystemPowerSaver" -> {
                        val enabled = call.argument<Boolean>("enabled") ?: false
                        if (!hasWriteSecureSettings()) {
                            result.success(false)
                            return@setMethodCallHandler
                        }
                        try {
                            val ok = Settings.Global.putInt(
                                contentResolver,
                                "low_power",
                                if (enabled) 1 else 0
                            )
                            result.success(ok)
                        } catch (e: SecurityException) {
                            result.success(false)
                        } catch (e: Exception) {
                            result.success(false)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        captureCallIntent(intent, deliver = true)
    }

    private fun hasWriteSecureSettings(): Boolean {
        return try {
            checkSelfPermission(Manifest.permission.WRITE_SECURE_SETTINGS) ==
                PackageManager.PERMISSION_GRANTED
        } catch (e: Exception) {
            false
        }
    }

    private fun createNotificationChannels() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = getSystemService(NotificationManager::class.java)
        val calls = NotificationChannel(
            "nexus_calls",
            "Nexus calls",
            NotificationManager.IMPORTANCE_HIGH
        ).apply {
            description = "Incoming audio and video calls"
            lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            enableVibration(true)
        }
        val messages = NotificationChannel(
            "nexus_messages",
            "Nexus messages",
            NotificationManager.IMPORTANCE_DEFAULT
        ).apply {
            description = "Chat messages"
            lockscreenVisibility = Notification.VISIBILITY_PRIVATE
        }
        manager.createNotificationChannel(calls)
        manager.createNotificationChannel(messages)
    }

    private fun captureCallIntent(intent: Intent?, deliver: Boolean) {
        val payload = NexusCallManager.payloadFromIntent(intent) ?: return
        pendingCallAction = payload
        if (deliver) {
            systemChannel?.invokeMethod("callAction", payload)
        }
    }
}
