# Constraints

- Preserve the current Flutter implementation and user data until native
  parity and rollback are proven.
- Keep bundle/deep-link compatibility with `com.nexuscorp.chat`, `nexus`,
  `nexuschat`, and existing associated domains unless product approves change.
- Backend entitlements are the only authority for Nexus Plus and
  Business/Creator features; no local entitlement inference.
- Payments currently open the approved website; StoreKit is not introduced by
  this rewrite without a separate business/legal decision.
- Native code compiles in Swift 6 strict concurrency. UI state is MainActor;
  networking, persistence, transfers and media pipelines are actor-owned.
- No secret material is committed, logged, placed in app resources, or copied
  from the legacy handoff directory.
- Screen capture mitigation is best-effort and honestly described; it is not a
  promise that external capture is impossible.
- Twitch uses official embed/API paths and Quick View does not bypass access
  controls or paywalls.
- System PiP only; protected and one-time media never enter PiP or sharing.
- Touch targets are at least 44×44 pt and critical flows support VoiceOver,
  Dynamic Type, Reduce Motion, Reduce Transparency, and high contrast.

