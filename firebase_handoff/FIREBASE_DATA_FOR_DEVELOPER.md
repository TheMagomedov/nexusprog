# Nexus Chat Firebase handoff for developer

Firebase project:
- Project ID: `nexus-chat-61a40`
- Project Number / Sender ID: `133002284422`

iOS app:
- Bundle ID: `com.nexuscorp.chat`
- Firebase iOS App ID: `1:133002284422:ios:fb8fc8a62e462e75527007`
- GoogleService-Info.plist: `firebase_handoff/GoogleService-Info.plist`

APNs / Apple:
- APNs Bundle ID: `com.nexuscorp.chat`
- APNs Key ID: `J78H76HKZV`
- Apple Team ID: `5X26MR9G79`
- APNs Auth Key file: `firebase_handoff/AuthKey_J78H76HKZV.p8`
- APNs environment: `production` for TestFlight/App Store; Firebase can use the APNs auth key for Apple push delivery.
- Firebase Cloud Messaging iOS APNs key: production key was uploaded in Firebase Console for `com.nexuscorp.chat`.

Capabilities to confirm in Xcode:
- Push Notifications: enabled.
- Background Modes / Remote notifications: enabled.
- Voice over IP: enable only if PushKit/CallKit VoIP calls are implemented.

Still needed for full Firebase migration:

1. Android `google-services.json`
- Firebase project: `nexus-chat-61a40`
- Android package name: `com.Nexus.nexus_chat`
- Download from Firebase Console -> Project settings -> General -> Android app.

2. Backend Firebase Admin SDK key
- File name to send: `service-account.json`
- Download from Firebase Console -> Project settings -> Service accounts -> Generate new private key.
- Do not commit this file to GitHub.

3. Optional Web push data, if web push is needed later
- Firebase Web config: apiKey, authDomain, projectId, messagingSenderId, appId, storageBucket, measurementId if present.
- Web VAPID key from Firebase Console -> Project settings -> Cloud Messaging -> Web Push certificates.

Important:
- `GoogleService-Info.plist` is only for the iOS app.
- Android needs separate `google-services.json`.
- Backend needs separate `service-account.json`.
- APNs `.p8` and service account JSON are secrets; send them as files through a secure channel.
