package com.Nexus.nexus_chat.calls

import android.app.Notification
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.telecom.PhoneAccount
import android.telecom.PhoneAccountHandle
import android.telecom.TelecomManager
import com.Nexus.nexus_chat.MainActivity

object NexusCallManager {
    const val ACTION_CALL = "com.Nexus.nexus_chat.CALL_ACTION"
    private const val ACCOUNT_ID = "nexus_calls"

    fun registerPhoneAccount(context: Context): PhoneAccountHandle? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return null
        val telecom = context.getSystemService(TelecomManager::class.java) ?: return null
        val handle = PhoneAccountHandle(
            ComponentName(context, NexusConnectionService::class.java),
            ACCOUNT_ID
        )
        val account = PhoneAccount.builder(handle, "Nexus Chat")
            .setCapabilities(PhoneAccount.CAPABILITY_SELF_MANAGED)
            .build()
        return try {
            telecom.registerPhoneAccount(account)
            handle
        } catch (_: Exception) {
            null
        }
    }

    fun showIncomingCall(context: Context, data: Map<String, String>): Boolean {
        val callId = data["call_id"]?.takeIf { it.isNotBlank() } ?: return false
        val handle = registerPhoneAccount(context)
        if (handle != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val telecom = context.getSystemService(TelecomManager::class.java)
            val extras = toBundle(data).apply {
                putParcelable(TelecomManager.EXTRA_PHONE_ACCOUNT_HANDLE, handle)
                putParcelable(
                    TelecomManager.EXTRA_INCOMING_CALL_ADDRESS,
                    Uri.fromParts("nexus", displayName(data), null)
                )
            }
            try {
                telecom?.addNewIncomingCall(handle, extras)
                return true
            } catch (_: Exception) {
                showFallbackNotification(context, data, callId)
                return false
            }
        }
        showFallbackNotification(context, data, callId)
        return false
    }

    fun openApp(context: Context, extras: Bundle, action: String) {
        val intent = Intent(context, MainActivity::class.java).apply {
            this.action = ACTION_CALL
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                Intent.FLAG_ACTIVITY_CLEAR_TOP or
                Intent.FLAG_ACTIVITY_SINGLE_TOP
            putExtras(extras)
            putExtra("call_action", action)
        }
        context.startActivity(intent)
    }

    fun pendingIntent(
        context: Context,
        data: Map<String, String>,
        action: String,
    ): PendingIntent {
        val intent = Intent(context, MainActivity::class.java).apply {
            this.action = ACTION_CALL
            flags = Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
            data.forEach { (key, value) -> putExtra(key, value) }
            putExtra("call_action", action)
        }
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                PendingIntent.FLAG_IMMUTABLE
            } else {
                0
            }
        return PendingIntent.getActivity(context, action.hashCode(), intent, flags)
    }

    fun toBundle(data: Map<String, String>): Bundle {
        return Bundle().apply {
            data.forEach { (key, value) -> putString(key, value) }
        }
    }

    fun payloadFromIntent(intent: Intent?): HashMap<String, String>? {
        if (intent?.action != ACTION_CALL) return null
        val keys = listOf(
            "call_action",
            "event",
            "type",
            "call_id",
            "from",
            "from_display_name",
            "from_avatar_url",
            "call_type",
            "started_at",
            "expires_at",
        )
        val payload = HashMap<String, String>()
        keys.forEach { key ->
            intent.getStringExtra(key)?.let { payload[key] = it }
        }
        payload["event"] = "incoming_call"
        payload["type"] = "incoming_call"
        return payload
    }

    private fun showFallbackNotification(
        context: Context,
        data: Map<String, String>,
        callId: String,
    ) {
        val manager = context.getSystemService(NotificationManager::class.java)
        val title = displayName(data)
        val body = if (data["call_type"] == "video") "Видеозвонок" else "Аудиозвонок"
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(context, "nexus_calls")
        } else {
            Notification.Builder(context)
        }
        val notification = builder
            .setSmallIcon(context.applicationInfo.icon)
            .setContentTitle(title)
            .setContentText(body)
            .setCategory(Notification.CATEGORY_CALL)
            .setPriority(Notification.PRIORITY_MAX)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setOngoing(true)
            .setFullScreenIntent(pendingIntent(context, data, "open"), true)
            .setContentIntent(pendingIntent(context, data, "open"))
            .build()
        manager?.notify(callId.hashCode(), notification)
    }

    private fun displayName(data: Map<String, String>): String {
        return data["from_display_name"]?.takeIf { it.isNotBlank() } ?: "Nexus"
    }
}
