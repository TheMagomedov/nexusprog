package com.Nexus.nexus_chat

import com.Nexus.nexus_chat.calls.NexusCallManager
import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage

class NexusFirebaseMessagingService : FirebaseMessagingService() {
    override fun onMessageReceived(message: RemoteMessage) {
        val event = message.data["event"] ?: message.data["type"]
        if (event == "incoming_call") {
            NexusCallManager.showIncomingCall(applicationContext, message.data)
        }
    }
}
