# Ordinary capabilities (B00/B19, 2026-10-23)

The existing entitlement IDs below now return true for free, plus and business
plans, in both the top-level and nested `features` response:

- `canUseAnimatedAvatar`
- `canUseHiddenChats`
- `canLockIndividualChats`
- `canCreateClosedChats`

Existing Android adapters already consume these IDs (`SubscriptionModels.kt`,
`NexusClosedChatsApi.kt`, `ClosedChatsController.kt`); no ID rename is needed.
The chat guard no longer consults subscription state for these four ordinary
capabilities. This does not enable disabled server E2EE modes, bypass membership,
block lists, sanctions, scan checks or resource limits, or change local key storage.

No subscription row, purchase receipt, billing provider, plus badge, commercial
channel, wallet or monetary balance is created or changed. Business/purchase
capabilities retain their existing contract and are not silently represented as
free purchases. Existing free safety features (anti-spam, admin logs, media expiry,
new-device alerts and login history) stay free.

Tests: `test_free_personal_capabilities.py`, `test_closed_chats.py`,
`test_entitlements_antivirus.py`. Actual iOS UI integration remains a client gate.
