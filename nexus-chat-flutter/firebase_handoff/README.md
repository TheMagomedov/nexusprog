# Nexus Chat Firebase handoff

Current Firebase project detected from iOS plist:

- Firebase Project ID: `nexus-chat-fc954`
- Project Number / Sender ID: `15326458534`
- iOS Bundle ID: `com.nexuscorp.chat`
- iOS Google App ID: `1:15326458534:ios:e65def5df07155a417fa67`
- Storage bucket: `nexus-chat-fc954.firebasestorage.app`

Files already placed here:

- `GoogleService-Info.plist` for iOS

Files still needed from Firebase Console:

1. Android `google-services.json`
   - Firebase Console -> Project settings -> General -> Your apps
   - Add Android app if missing.
   - Package name: `com.Nexus.nexus_chat`
   - Download `google-services.json`

2. Firebase service account JSON for backend
   - Firebase Console -> Project settings -> Service accounts
   - Generate new private key
   - Save as `firebase-service-account.json`
   - Do not commit this file.

3. Web Firebase config
   - Firebase Console -> Project settings -> General -> Your apps
   - Add Web app if missing.
   - Copy config values:
     - apiKey
     - appId
     - messagingSenderId
     - projectId
     - authDomain
     - storageBucket
     - measurementId, if present
   - Save as `web-firebase-config.json` or send as secure text to backend owner.

4. Web VAPID key
   - Firebase Console -> Project settings -> Cloud Messaging
   - Web Push certificates
   - Generate key pair if missing
   - Save the public VAPID key securely.

5. APNs key data
   - Firebase Console -> Project settings -> Cloud Messaging
   - Apple app configuration -> `Nexus chat` / `com.nexuscorp.chat`
   - Upload production APNs auth key if not already uploaded.
   - Required values:
     - APNs `.p8` file
     - Key ID
     - Team ID

Important:

- Do not put service account JSON or APNs `.p8` in GitHub.
- After changing Firebase project/config, old push tokens can stop working until users open the app again and the app re-registers push tokens.
- Android signing files (`key.properties`, `.jks`) are not needed for Firebase setup.
