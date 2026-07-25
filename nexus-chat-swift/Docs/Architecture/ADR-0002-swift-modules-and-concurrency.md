# ADR-0002: Swift package boundaries and actor ownership

Status: Accepted for foundation  
Date: 2026-07-15

## Decision

Use small Swift Package targets for domain, infrastructure, design, and product
vertical slices. Compile with Swift 6 language mode and complete concurrency
checking. Domain/DTO values crossing tasks are `Sendable`. Mutable shared state
belongs to an actor; presentation stores and navigation coordinators that mutate
UI state belong to `MainActor`.

Views receive protocols/state and never perform network, database, Keychain,
file, AVFoundation, WebKit, or crypto work. Composition occurs once in the app
root without a Service Locator. Cancellation flows from screen/task ownership to
repositories and transports.

## Initial targets

`NexusCore`, `NexusDomain`, `NexusNetworking`, `NexusSecurity`,
`NexusPersistence`, `NexusDesignSystem`, `NexusAuth`, `NexusChatList`,
`NexusMessaging`, and `NexusAppFeature`.

Later targets split only when a bounded context has a stable public API. This
avoids creating dozens of empty packages while preserving the final module map.

