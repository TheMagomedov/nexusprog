# Backend capability matrix

| Product capability | Backend | Swift integration | Итоговый статус |
|---|---|---|---|
| Email login/registration/refresh | confirmed | live | EXISTS_AND_VERIFIED |
| QR login and 2FA | confirmed | incomplete | EXISTS_BUT_INCOMPLETE |
| Multi-session/device revocation | confirmed | live | EXISTS_AND_VERIFIED |
| Push + VoIP registration | confirmed | live | EXISTS_AND_VERIFIED |
| Chat list, personal chats, archive/pin/mute/read | confirmed | live | EXISTS_AND_VERIFIED |
| Text/media messaging, edits, deletes, reactions, forward, pin | confirmed | live | EXISTS_AND_VERIFIED |
| Structured contact/location/poll/checklist sending | not confirmed as typed client/server contract | receive/UI only | UNKNOWN |
| Contacts/groups/channels/invites/members | confirmed | live core subset | EXISTS_AND_VERIFIED |
| Business tools, broadcasts, analytics, message requests | confirmed | incomplete | EXISTS_BUT_INCOMPLETE |
| Stories basic lifecycle | confirmed | live | EXISTS_AND_VERIFIED |
| Story archive/viewer lists/news channel | confirmed | incomplete | EXISTS_BUT_INCOMPLETE |
| Profile/privacy/blocked/devices/app lock | confirmed | live | EXISTS_AND_VERIFIED |
| Notification settings/account deletion | confirmed | live | EXISTS_AND_VERIFIED |
| Billing catalog/entitlements | confirmed | live | EXISTS_AND_VERIFIED |
| Store verification/restore and checkout policy | confirmed | gated/incomplete | EXISTS_BUT_INCOMPLETE |
| 1:1 audio/video calls | confirmed | REST+two WS+CallKit/WebRTC | EXISTS_AND_VERIFIED |
| Group calls | token endpoint confirmed | native room flow absent | EXISTS_BUT_INCOMPLETE |
| Generic upload/signed media | confirmed | foreground live | EXISTS_AND_VERIFIED |
| Durable resumable transfer | absent/undefined | absent | MISSING |
| E2EE transport | confirmed | live adapter | EXISTS_AND_VERIFIED |
| E2EE production release | confirmed server/core contract | client gate intentionally false | EXISTS_BUT_INCOMPLETE |
| Main WS persistent replay cursor | backend explicitly does not provide it | REST reconciliation used | MISSING |
| Local drafts/cache/optimistic rows | server not required | implemented locally | CLIENT_ONLY |
| Browser, QuickLook, local playback | server not required beyond signed media | client-owned | CLIENT_ONLY |
