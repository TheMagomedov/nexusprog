# Nexus Chat iOS push status

Firebase project:
- Project ID: `nexus-chat-61a40`
- Sender ID / Project Number: `133002284422`

iOS app:
- Bundle ID: `com.nexuscorp.chat`
- Firebase iOS App ID: `1:133002284422:ios:fb8fc8a62e462e75527007`
- GoogleService-Info.plist: `firebase_handoff/GoogleService-Info.plist`

Current iOS push checklist:

1. GoogleService-Info.plist is inserted into the iOS project.
- Status: done.
- File in target: `ios/Runner/GoogleService-Info.plist`.
- The same handoff file is here: `firebase_handoff/GoogleService-Info.plist`.

2. Xcode capabilities are enabled.
- Status: done in project files.
- `ios/Runner/Runner.entitlements` contains `aps-environment`.
- `ios/Runner/Info.plist` contains `UIBackgroundModes`:
  - `remote-notification`
  - `voip`
  - `audio`
  - `fetch`
- Associated Domains are also configured for invite links.

3. APNs key/certificate in Firebase Cloud Messaging.
- Status: production APNs auth key was uploaded in Firebase Console for iOS app `com.nexuscorp.chat`.
- APNs Key ID: `J78H76HKZV`
- Apple Team ID: `5X26MR9G79`
- APNs Auth Key file for handoff: `firebase_handoff/AuthKey_J78H76HKZV.p8`
- APNs environment for TestFlight/App Store: `production`.

4. iOS app receives token and sends it to backend.
- Status: implemented.
- Firebase is initialized in `lib/main.dart`.
- Background handler is registered through `FirebaseMessaging.onBackgroundMessage`.
- Push handlers are configured through `PushService.instance.configureHandlers(...)`.
- After login/account switch/resume, iOS calls `PushService.instance.registerForCurrentUser()`.
- FCM token is sent to backend:
  - `POST /users/me/push-token`
  - body includes `token`, `device_name`, `device_type`.
  - for iOS `device_type` is `ios`.
- Token refresh is handled through `FirebaseMessaging.onTokenRefresh` and the new token is sent again.

VoIP calls:
- PushKit token registration is implemented.
- Endpoint: `POST /users/me/voip-token`.
- Body includes `token`, `device_name`, `device_type: ios`.
- On logout token is removed through `DELETE /users/me/voip-token`.

Questions to confirm before notification testing:
- Backend accepts `POST /users/me/push-token` and stores iOS FCM tokens from Firebase project `nexus-chat-61a40`.
- Backend sends regular message/group/channel/mention push through Firebase Cloud Messaging using the same Firebase project.
- For real incoming calls in killed state, backend either uses the VoIP token endpoint and direct APNs VoIP push, or confirms another agreed call-push path.
