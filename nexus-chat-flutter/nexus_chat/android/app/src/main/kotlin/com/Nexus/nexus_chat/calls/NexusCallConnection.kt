package com.Nexus.nexus_chat.calls

import android.content.Context
import android.net.Uri
import android.os.Bundle
import android.telecom.Connection
import android.telecom.DisconnectCause
import android.telecom.TelecomManager
import android.telecom.VideoProfile

class NexusCallConnection(
    private val context: Context,
    private val extras: Bundle,
) : Connection() {

    init {
        setConnectionProperties(PROPERTY_SELF_MANAGED)
        setAudioModeIsVoip(true)
        val name = extras.getString("from_display_name")?.takeIf { it.isNotBlank() }
            ?: "Nexus"
        setCallerDisplayName(name, TelecomManager.PRESENTATION_ALLOWED)
        setAddress(Uri.fromParts("nexus", name, null), TelecomManager.PRESENTATION_ALLOWED)
        if (extras.getString("call_type") == "video") {
            setVideoState(VideoProfile.STATE_BIDIRECTIONAL)
        }
        setRinging()
    }

    override fun onAnswer(videoState: Int) {
        setActive()
        NexusCallManager.openApp(context, extras, "answer")
    }

    override fun onReject() {
        NexusCallManager.openApp(context, extras, "reject")
        setDisconnected(DisconnectCause(DisconnectCause.REJECTED))
        destroy()
    }

    override fun onDisconnect() {
        NexusCallManager.openApp(context, extras, "hangup")
        setDisconnected(DisconnectCause(DisconnectCause.LOCAL))
        destroy()
    }
}
