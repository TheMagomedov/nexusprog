# Nexus: unified replies, threads and ephemeral media architecture

Status: production architecture and verification contract

Date: 2026-07-14

Applies to: Nexus Flutter client with the iOS Runner host and the Nexus backend

## 1. Purpose and truth boundaries

This document unifies:

- media captions above or below media;
- ordinary replies and exact quotes;
- swipe-to-reply;
- message threads;
- disappearing photos and videos;
- the attachment hub;
- message send transitions;
- Replies 2.0;
- Dust Snap;
- MediaSessionCoordinator;
- NexusChatVisualCoordinator.

It is an architecture contract, not a claim that every feature is already
implemented or secured in the current repository.

The following labels are used throughout the document:

| Label | Meaning |
|---|---|
| CLIENT | The Flutter/iOS client can enforce this locally once implemented and tested. |
| BACKEND | A server-side guarantee is required. A local flag is not sufficient. |
| OS | The behavior is ultimately controlled or limited by iOS. |
| PRODUCT | A product policy must be chosen and represented explicitly. |

Production readiness requires all relevant CLIENT and BACKEND rows to be
complete. A polished client over a legacy endpoint is not production-ready
ephemeral media, reliable threads, or notification delivery.

## 2. Repository reality and migration rule

The actual application is a Flutter application, not a native SwiftUI
application:

- Flutter 3.44.0;
- Dart 3.12.0;
- iOS Runner written in Swift;
- minimum iOS version 13.0;
- Swift language version 5;
- Runner bundle identifier com.nexuscorp.chat.

The iOS host is the correct location for File Protection, capture observation,
AVFoundation resource loading, lifecycle hardening, native key handling, and
other platform services. Message rendering, chat navigation, gesture
coordination, drafts, overlays, and most state machines remain shared Dart
code.

The current code already has:

- Message.replyToId and Message.replyTo;
- MessageReply with a compact reply snapshot;
- an existing swipe reply gesture in chat_screen_message_ui.dart;
- the existing reply banner and source navigation;
- MessageAttachment.viewOnce and viewOnceTtlSeconds;
- a local view-once viewer and local consumed-key persistence;
- MediaSessionCoordinator;
- attachment and message-send-transition foundations.

These existing paths must be migrated and extended. They must not remain active
beside a second reply, media, or send-transition system.

The migration invariant is:

    MessageReply compatibility decoding
        -> one MessageReference
        -> one ReplyMetadata
        -> one ReplyDraftStore
        -> one RichReplyComposer
        -> one send pipeline

ThreadComposer is a scoped presentation of the same composer and draft
infrastructure. It is not a second message composer. ThreadDraftStore may be a
typed facade over the same underlying draft repository, keyed by chat and
thread root.

### 2.1 Target component ownership in the real stack

These names describe target responsibilities. They do not imply that every
class already exists in the repository.

| Component | Runtime | Responsibility |
|---|---|---|
| MessageSwipeReplyGesture | Dart/Flutter | One active directional-lock recognizer and gesture state machine. |
| ReplySwipeArrow / ReplySwipeProgressRing | Dart/Flutter | Paint-only gesture feedback driven by the active state. |
| ReplySourceTransitionOverlay | Dart/Flutter | Short source-to-composer transfer under a visual snapshot lease. |
| NexusReplyPanel / RichReplyComposer | Dart/Flutter | One reply/quote/thread composer surface and action menu. |
| MessageReplyPreview | Dart/Flutter | Immediate-source preview, source navigation, highlight, and accessibility. |
| MessageThreadSummaryView | Dart/Flutter | Diff-updated root summary. |
| ThreadParticipantAvatars / ThreadUnreadBadge | Dart/Flutter | Compact presentation only; no independent data store. |
| NexusThreadScreen / ThreadRootHeader / ThreadMessageList | Dart/Flutter | Route using the shared message renderer and paging stores. |
| ThreadComposer | Dart/Flutter | Scoped facade over RichReplyComposer. |
| ReplyDraftStore / ThreadDraftStore | Dart | One underlying keyed draft repository. |
| ReplyThreadService | Dart | Typed REST/WebSocket adapter; contains no UI state. |
| ThreadNotificationService | Dart + backend | Foreground routing/settings client; backend remains push authority. |
| EphemeralMediaPolicyButton / EphemeralMediaSendMenu / EphemeralTimerPicker | Dart/Flutter | Eligible policy selection over UnifiedMediaDraft. |
| EphemeralMediaBubble / EphemeralMediaPlaceholder | Dart/Flutter | Generic protected chat representation. |
| EphemeralMediaProgressRing | Dart/Flutter | Isolated lightweight countdown repaint. |
| EphemeralMediaViewer / EphemeralMediaCoordinator | Dart/Flutter | Viewer state, lifecycle, cover, close, and backend coordination. |
| ProtectedPhotoRenderer / ProtectedVideoPlayer | Swift-hosted platform view where required | Clear frame rendering without the shared Flutter image cache. |
| ScreenCaptureMonitor | Swift | UIScreen capture and screenshot notifications exposed over a narrow channel. |
| EphemeralMediaCryptoStore | Swift | Key unwrap/ownership and best-effort buffer clearing. |
| EphemeralMediaTemporaryFileStore | Swift | File Protection, backup exclusion, random paths, and crash cleanup. |
| EphemeralMediaLeaseService / EphemeralMediaSecurityEventService | Dart | Typed authenticated backend calls; no key logging. |
| NexusAttachmentHub | Dart/Flutter | Produces UnifiedMediaDraft instead of its own send model. |
| MessageSendTransitionCoordinator | Dart/Flutter | Optimistic destination reservation and one visual send transition. |
| NexusDustSnap | Dart/Flutter + shader/native support as needed | Confidential dissolve followed by compensated removal. |
| MediaSessionCoordinator | Dart plus native media plugins | Exclusive audio/video/recording ownership. |
| NexusChatVisualCoordinator | Dart/Flutter | Overlay z-order, geometry, and unique snapshot leases. |

Platform-channel payloads are allowlisted value objects. Clear media bytes,
keys, wrapped keys, captions, and signed URLs are not sent through generic
MethodChannel logging or debug serialization.

## 3. Reference-video observations

Both source videos are 1080 by 1080, H.264 video with AAC audio at 60 frames per
second. Timings below are visual observations with approximately one-to-two
frame uncertainty.

### 3.1 165.mp4 — reply causality

Metadata:

| Property | Value |
|---|---|
| Duration | 5.000 s |
| Frames | 300 |
| Frame rate | 60 fps |
| File size | 2,209,438 bytes |
| Approximate video bitrate | 3,123 kbit/s |
| Approximate audio bitrate | 189 kbit/s |

Observed timeline:

| Time | Observation |
|---|---|
| 0.00–0.88 s | Stable chat scene. |
| about 0.90 s | Touch visualization appears over the source message. |
| 0.90–1.80 s | The source follows a leftward drag. |
| about 1.90 s | Release and gesture commitment. |
| 1.95–2.15 s | Reply panel/composer enters while the list is compensated upward. |
| about 3.02 s | Send tap. |
| 3.10–3.30 s | Composer reply content becomes the sent reply bubble. |
| about 4.85–5.00 s | Marketing-loop crossfade back to the opening frame. |

The blue concentric circle is a video touch indicator, not the reply-arrow UI.
The clip demonstrates an incoming-message reply only. It does not define
outgoing behavior, threads, exact quotes, unread semantics, or notifications.
The desired threshold, resistance, haptic, icon, and source-to-panel
choreography therefore come from this architecture and the product
requirements, not by copying raw pixel movement from the clip.

### 3.2 109.mp4 — disappearing-photo rhythm

Metadata:

| Property | Value |
|---|---|
| Duration | 10.3667 s |
| Frames | 622 |
| Frame rate | 60 fps |
| File size | 3,092,948 bytes |
| Approximate video bitrate | 2,114 kbit/s |
| Approximate audio bitrate | 189 kbit/s |

Observed timeline:

| Time | Observation |
|---|---|
| 0.50–0.90 s | Tap pulse on a protected photo bubble. |
| 0.98–1.22 s | Chat-to-fullscreen crossfade/scale, about 240 ms. |
| 1.22–2.31 s | Clear fullscreen photo. |
| 2.31–2.52 s | Fullscreen-to-chat exit, about 210 ms. |
| 2.52 s onward | The reference shows a Photo has expired audit stub. |
| 3.25–3.55 s | Chat-to-media-editor transition, about 300 ms. |
| 3.95–4.15 s | Long-press backdrop blur/dim and context menu, about 200 ms. |
| 4.65–5.05 s | Send With Timer action selection. |
| 5.05–5.25 s | Timer selector slides in, about 200 ms. |
| 5.65–5.95 s | Timed-send button press. |
| 6.15–6.25 s | Return to chat and protected placeholder. |
| about 10.19 s | Marketing-loop crossfade. |

The protected tile in the clip uses a dark rounded rectangle, a colored blurred
image, a central flame, a top-left 3s label, and a bottom-right timestamp.

Nexus must not copy the external product's appearance or assets. More
importantly, the clip's colored thumbnail and persistent Photo has expired stub
are weaker than the required Nexus privacy defaults. Nexus uses the timing
rhythm only:

- no detailed thumbnail;
- no caption in the chat tile or notification;
- full removal after the optional short local audit animation;
- no replay;
- no clear transition snapshot retained in chat.

The clip shows a photo only. Video first-frame timing, recording detection,
multi-device leases, crash recovery, and key revocation are specified by this
document and require independent verification.

## 4. Unified domain model

### 4.1 Message envelope

The existing Message remains the aggregate root. It gains typed optional
domains rather than being replaced:

    class Message {
      final String id;
      final String chatId;
      final String clientMessageId;
      final int schemaRevision;
      final int entityVersion;
      final int? serverSequence;

      final MessageContent content;
      final CaptionDocument? mediaCaption;
      final MediaCaptionPlacement captionPlacement;

      final ReplyMetadata? replyMetadata;
      final MessageThreadSummary? threadSummary;
      final EphemeralMediaDescriptor? ephemeral;
    }

Legacy text and attachment fields may remain during migration, but encoding and
rendering must use one normalized MessageContent projection. The normalizer is
the only location allowed to interpret legacy aliases such as reply_to,
reply_to_message_id, view_once, or ttl_seconds.

### 4.2 Caption model

    enum MediaCaptionPlacement { above, below }

    class CaptionDocument {
      final int version;
      final String plainText;
      final List<CaptionEntity> entities;
    }

Rules:

- missing placement decodes as below;
- normal and ephemeral media use the same caption document;
- an ephemeral caption is encrypted and consumed with the media;
- the chat bubble never renders an ephemeral caption in clear text;
- an album cannot use ephemeral mode unless the backend advertises atomic
  album consumption and deletion;
- editing caption placement uses the same message revision and scroll
  compensation path as any other message-layout update.

### 4.3 Unified media draft

    class UnifiedMediaDraft {
      final String id;
      final String chatId;
      final List<MediaDraftItem> items;
      final CaptionDocument caption;
      final MediaCaptionPlacement captionPlacement;
      final EphemeralMediaPolicy? ephemeralPolicy;
      final MessageReference? replyReference;
      final MediaEditingState editingState;
    }

Invariants:

- ephemeralPolicy is allowed only for an eligible one-to-one private session;
- ephemeralPolicy requires exactly one photo or video until atomic ephemeral
  albums receive a separate security review;
- an ephemeral reply reference is generic and has no thumbnail, caption, URL,
  filename, duration, or export token;
- an ephemeral draft cannot carry a cross-chat reference or a thread root;
- caption placement is preserved through editing, optimistic send, retry,
  acknowledgement, cache serialization, and server round-trip;
- retry reuses the client message identifier and does not replay the send
  transition.

### 4.4 Unified message reference

    enum MessageReferenceKind {
      reply,
      exactQuote,
      threadReply,
      crossChatReply,
      ephemeralGeneric
    }

    enum ReferenceSourceState {
      available,
      edited,
      deleted,
      unavailable
    }

    class MessageReference {
      final MessageReferenceKind kind;
      final String sourceChatId;
      final String sourceMessageId;
      final String sourceAuthorId;
      final String sourceAuthorDisplayName;
      final String? sourceChatTitle;
      final ReferenceSnapshot snapshot;
      final QuoteFragment? quote;
      final ReferenceSourceState sourceState;
      final int sourceRevision;
      final bool allowsCrossChat;
    }

    class ReferenceSnapshot {
      final String previewText;
      final String? protectedThumbnailReference;
      final String? attachmentKind;
      final bool isEphemeralGeneric;
    }

For ephemeralGeneric:

- previewText is exactly the localized equivalent of Disappearing photo or
  Disappearing video;
- protectedThumbnailReference is null;
- quote is null;
- allowsCrossChat is false;
- source URLs and captions are never serialized.

MessageReply becomes the compatibility wire adapter or view projection backed
by MessageReference. It must not continue to accumulate separate behavior.

### 4.5 Exact quote

    class QuoteFragment {
      final String plainTextSnapshot;
      final List<TextRange> ranges;
      final int sourceRevision;
      final String normalizedContentHash;
    }

The snapshot preserves what was quoted at reply time. Navigation opens the
current source revision. If mapping still succeeds, the current range is
highlighted. If the source was edited and mapping fails, the snapshot remains
visible with an Edited indicator, but no false current-range highlight is
shown.

The content hash detects mapping mismatch; it is not a cryptographic proof of
authorship.

### 4.6 Reply metadata and thread root

    class ReplyMetadata {
      final String? replyToMessageId;
      final String? threadRootMessageId;
      final MessageReference? sourceReference;
      final int? threadPosition;
    }

For A as root, B replying to A, and C replying to B:

| Message | replyToMessageId | threadRootMessageId |
|---|---|---|
| B | A | A |
| C | B | A |

The bubble shows the immediate source. The thread groups by the root. Nested
reply previews do not recursively render inside one another.

### 4.7 Thread summary

    class MessageThreadSummary {
      final String rootMessageId;
      final int replyCount;
      final int unreadReplyCount;
      final int mentionUnreadCount;
      final List<String> participantIds;
      final String? latestReplyId;
      final DateTime? latestReplyDate;
      final int? latestReplySequence;
      final bool isFollowing;
      final bool isMuted;
      final int entityVersion;
    }

The compact summary is hidden at zero replies. It shows two or three
participants, localized reply count, unread badge, chevron, and latest
activity. The summary is a server-authoritative projection with an optimistic
local delta while a reply is pending.

### 4.8 Ephemeral policy and message descriptor

    sealed class EphemeralMediaPolicy {
      const EphemeralMediaPolicy();
    }

    final class ViewOncePolicy extends EphemeralMediaPolicy {}

    final class TimedPolicy extends EphemeralMediaPolicy {
      final int seconds;
    }

    enum EphemeralMediaType { photo, video }

    enum EphemeralMessageState {
      preparing,
      encrypting,
      uploading,
      available,
      unopened,
      requestingLease,
      downloading,
      decrypting,
      preparingFirstFrame,
      viewing,
      consuming,
      consumed,
      expired,
      revoked,
      removed,
      failed
    }

    class EphemeralMediaDescriptor {
      final EphemeralMediaType mediaType;
      final EphemeralMediaPolicy policy;
      final EphemeralMessageState state;
      final DateTime createdAt;
      final DateTime? serverExpiresAt;
      final int version;
    }

The ordinary message payload never contains a decrypt URL, wrapped content
key, clear thumbnail, or clear caption. Those values can appear only in an
authorized, short-lived lease response.

Legacy decoding:

1. Prefer ephemeral_policy when present.
2. view_once true without a TTL maps to ViewOncePolicy.
3. view_once true with a TTL maps to TimedPolicy for compatibility.
4. Legacy values are never treated as proof that a secure server lease exists.
5. A client that lacks ephemeral_media_v2 capability receives only a safe
   placeholder and never receives a decrypt token.

Timer options are backend-configurable. The initial supported set is 1, 3, 5,
10, 15, 30, and 60 seconds.

## 5. Core invariants

1. One message ID has at most one active visual snapshot.
2. One client message ID maps to at most one server message.
3. replyToMessageId always names the immediate source.
4. threadRootMessageId always names the thread root.
5. Ephemeral media cannot enter group threads in the current product.
6. An ephemeral reference is generic and non-exportable.
7. Loading data never marks a thread read.
8. A timer starts only after the first photo or video frame is actually visible.
9. Once viewing starts, closing, backgrounding, interruption, capture policy,
   logout, lease revocation, or timer completion ends access.
10. Client cache deletion is not the server security boundary.
11. Clear ephemeral frames never enter the shared image cache, search index,
    notification payload, general transition cache, or backup.
12. OS Do Not Disturb and Focus cannot be bypassed by Nexus.

## 6. Gesture architecture

### 6.1 One active recognizer state

MessageSwipeReplyGesture is a lightweight custom Flutter gesture recognizer
coordinated at the chat-list level. Visible bubbles expose hit-test metadata,
but expensive progress and animation state exists only for the active message.

The current per-message horizontal GestureDetector is migrated into this
coordinator. It must not remain active underneath the new recognizer.

    idle
      -> tracking(messageId, offset, progress)
      -> armed(messageId)
      -> returning(messageId)
      -> transferringToComposer(messageId)
      -> completed(reference)

Any rejected sequence ends in cancelled and then idle. Haptic commitment fires
once per pointer sequence.

### 6.2 Eligibility

Reply is enabled for incoming and outgoing:

- text;
- photo;
- video;
- voice;
- file;
- sticker;
- album when its pager yields;
- product-approved system messages.

Reply is disabled for:

- deleted placeholders;
- protected system events;
- messages without reply permission;
- Dust Snap in progress;
- a destination currently participating in a send transition;
- an ephemeral message when policy forbids even a generic reply.

An eligible ephemeral bubble produces only ephemeralGeneric.

### 6.3 Gesture priority graph

Highest to lowest:

    Active text selection
      -> media zoom/fullscreen manipulation
      -> waveform scrubbing
      -> album paging
      -> swipe reply
      -> vertical chat scroll

This ordering does not mean vertical scroll waits indefinitely. Directional
lock resolves the arena early:

- 0–12 logical points: undecided;
- if absolute vertical movement is greater than absolute horizontal movement
  multiplied by 1.15, reply rejects and scroll wins;
- if horizontal movement clearly dominates, reply accepts;
- if the touch begins in a registered waveform, pager, zoom, video-control, or
  selection region, that internal control gets the first opportunity to claim
  the sequence;
- a tap on a protected ephemeral bubble opens the viewer; swipe reply activates
  only after horizontal lock.

All direction signs and placement use Directionality. In LTR the reply drag is
physically leftward. RTL behavior is mirrored through logical alignment and
must be verified by tests rather than by hard-coded x-coordinate assumptions.

### 6.4 Swipe choreography

Recommended tuned defaults:

| Phase | Behavior |
|---|---|
| 0–12 pt | Direction undecided; no reply commitment. |
| 12–16 pt | Bubble follows the finger; arrow almost invisible. |
| 16–38 pt | Arrow opacity 0 to 1, scale 0.72 to 1, rotation -12 degrees to 0. |
| 38–54 pt | Resistance increases and the progress ring fills. |
| 54 pt | Default distance threshold. |
| 68 pt | Default maximum rendered bubble displacement. |

The threshold can also arm on a configurable high logical velocity, initially
900 pt/s, after at least 24 pt of valid horizontal travel. Remote
configuration may tune the threshold within the required 52–58 pt range and
the maximum within 64–72 pt.

On arm:

- one medium haptic;
- arrow scales 1.0 to 1.12 to 1.0;
- ring completes;
- state becomes armed.

On release below threshold:

- no draft is created;
- bubble springs home;
- arrow and ring fade;
- active state is released.

On committed release:

- bubble springs home;
- the current text draft remains intact;
- reference snapshot transfers to the composer;
- panel expands;
- focus is requested after panel layout, avoiding keyboard teardown/recreate.

Reduce Motion uses a short fade/scale and no flying snapshot. VoiceOver exposes
Reply as a custom action and does not require the gesture.

## 7. Reply panel and source navigation

NexusReplyPanel is part of the existing composer layout. It contains:

- accent line;
- source author;
- one-to-three-line source preview;
- permitted thumbnail;
- thread indicator;
- close action;
- one accessible tap target.

States:

- ordinary reply;
- exact quote;
- reply within a thread;
- cross-chat reply;
- unavailable or deleted source;
- generic ephemeral source.

Available menu actions are filtered by capability:

- Go to message;
- Select exact quote;
- Reply in another chat;
- Open thread;
- Cancel reply.

Cross-chat and exact quote are never offered for ephemeral references.

Navigation always targets replyToMessageId, not just the thread root:

1. Ask MessageNavigationCoordinator for local geometry.
2. If absent, call fetch-message-context.
3. Insert the context page without marking it read.
4. Scroll to the immediate source.
5. Highlight the bubble.
6. Highlight the quote range only when revision mapping is valid.
7. Move VoiceOver focus and announce Source message.

Deleted source behavior:

- preview becomes Source message deleted;
- reply remains;
- a deleted thread root becomes a neutral root placeholder;
- replies are retained unless an explicit product/backend retention policy says
  otherwise.

## 8. Reply source and send transitions

### 8.1 Source to composer

For a nearby visible source:

1. Read the visible bubble frame from the geometry registry.
2. Acquire a snapshot lease for the message ID.
3. Capture only author, first line, and permitted thumbnail.
4. Scale slightly and move toward the top of the composer.
5. Expand NexusReplyPanel.
6. Crossfade snapshot into the real panel.
7. Release the snapshot lease.

Target duration is 280–320 ms, matching the approximately 200 ms panel
causality seen in 165.mp4 while allowing a more legible production transition.

For a distant source, do not animate a long flight across the screen. Use a
quick 160–200 ms source fade/scale and a separate 260–300 ms panel expansion.

### 8.2 Composer to sent message

MessageSendTransitionCoordinator owns the send:

1. Generate a stable client message ID.
2. Insert and reserve the optimistic destination row.
3. Wait briefly for destination geometry.
4. Capture panel plus composer as one source.
5. Invoke onSourceCaptured; only now may the real panel clear.
6. Move the reference preview into the top of the destination bubble and text
   below it.
7. Keep keyboard focus.
8. Complete visual animation independently of server acknowledgement.
9. Reconcile optimistic ID, entity version, sequence, and thread summary on ack.

The 165.mp4 send transform is approximately 200 ms. Nexus may use 260–340 ms
for readable shared-element motion. Retry does not replay the transition.

For ephemeral media:

- the clear editor frame is allowed only inside the protected editor surface;
- blur/abstraction begins before the transition leaves the editor bounds;
- destination is always the protected placeholder;
- the confidential snapshot is not inserted into the general transition cache;
- snapshot memory and texture references are released immediately on
  completion, cancellation, background, or capture state change.

## 9. Thread screen and unread model

NexusThreadScreen is a normal route on iPhone and reuses:

- the same message bubble renderer;
- the same attachment renderers;
- the same composer controller;
- the same swipe recognizer;
- reactions;
- quote handling;
- voice/video recording;
- MessageNavigationCoordinator.

It is not a simplified second chat implementation.

The pinned ThreadRootHeader contains the root renderer, author, timestamp,
media, and Go to chat. If the root is deleted, the header renders the neutral
server placeholder.

Opening from a visible root:

- root gets a subtle highlight;
- summary expands;
- route moves from the trailing edge;
- a root snapshot moves to the pinned header;
- target duration is 340–380 ms;
- the chat scroll anchor is saved.

If the root is not visible, use standard route navigation and do not force chat
scroll.

Closing restores the saved anchor. If source geometry is still visible, the
header may reverse into the root; otherwise it uses a standard pop.

Replies are ordered by server thread sequence. Optimistic replies use a client
sequence and a stable sort token:

    acknowledged: server sequence plus stable local insertion token
    optimistic: previous server sequence plus monotonic client insertion token

Acknowledgement replaces the provisional sequence without re-keying the row.
The backend should assign a sequence compatible with the optimistic tail. If
concurrent replies make that impossible, the client defers physical reordering
until the row is outside the visible anchor region.

Unread state:

- lastReadThreadSequence is monotonic;
- unreadReplyCount and mentionUnreadCount are server-authoritative;
- loading a page does not mark it read;
- a reply becomes read only when the thread is actually open and the row is
  visible, or under an explicit documented server policy;
- mark-read sends the highest actually visible sequence;
- a failed read acknowledgement leaves the local pending watermark retryable.

## 10. Message lifecycle state machines

### 10.1 Normal media

    draft
      -> preparing
      -> optimisticSending
      -> uploading
      -> sent
      -> delivered
      -> read
      -> editable/deletable

### 10.2 Thread reply

    replyDraft
      -> destinationReserved
      -> transitionAnimating
      -> optimisticThreadTail
      -> acknowledged
      -> threadSummaryReconciled
      -> notificationDispatched

Visual completion is not delivery acknowledgement. A failed network send keeps
the optimistic row in failed/retry state and keeps its reference metadata.

### 10.3 Ephemeral media

    draft
      -> preparing
      -> encrypting
      -> uploadingCiphertext
      -> available
      -> unopened
      -> leaseIssued
      -> downloadingCiphertext
      -> decrypting
      -> preparingFirstFrame
      -> viewing
      -> consuming
      -> dissolving
      -> consumed
      -> removed

Terminal alternatives are expired, revoked, and failed. Once viewStarted is
accepted, no transition returns to unopened.

### 10.4 Server ephemeral state

    uploading
      -> available
      -> leaseIssued
      -> viewing
      -> consumed
      -> deleted

From available or leaseIssued, the server may move to expired or revoked. From
any terminal state, repeated consume/delete calls return the same terminal
projection.

## 11. Overlay ownership

NexusChatVisualCoordinator is the sole overlay arbiter.

Required z-order:

| Z | Layer | Owner and cleanup |
|---:|---|---|
| 1 | Chat background | Chat route; persistent. |
| 2 | Message list | Chat route; virtualized. |
| 3 | Thread summary | Root bubble renderer; diff-updated. |
| 4 | Reply source transition | Reply transition lease; released after panel substitution. |
| 5 | Message send transition | Send coordinator; released after animation/fallback. |
| 6 | Dust Snap deletion | Dust coordinator; released after dissolve or Reduce Motion fallback. |
| 7 | Composer | Chat/thread composer host. |
| 8 | Media editor | Media draft route. |
| 9 | Ephemeral timer selector | NexusGlassBottomSheet owner. |
| 10 | Protected viewer | EphemeralMediaCoordinator; always above app content. |
| 11 | Alerts/security blockers | Route-level alert owner. |

Snapshot lease key:

    messageId + visualGeneration

An acquire request fails or uses a non-snapshot fallback when another owner
already holds the key. Send transition, reply transfer, and Dust Snap must
never capture the same message concurrently.

Confidential leases additionally:

- cannot be copied to a reusable image cache;
- are invalidated on app inactive/background;
- are invalidated when capture becomes active;
- expose identifiers and state only to telemetry, never bytes or URLs.

Debug overlay fields are identifiers/status only:

- active send transition;
- active reply gesture;
- selected thread root;
- caption placement;
- ephemeral state;
- active lease ID suffix, never token;
- capture active boolean;
- overlay count;
- frame timing;
- cleanup status.

Never log caption text, media bytes, keys, private thumbnails, wrapped keys, or
decrypted URLs.

## 12. Scroll compensation

All message rows use stable message IDs and a visible geometry registry.

Before a layout-changing diff:

1. Record the topmost stable visible message ID.
2. Record its viewport y-coordinate.
3. Record whether the user is pinned near the newest-message edge.
4. Apply the minimal message/summary diff.
5. On the next frame, read the same anchor's new y-coordinate.
6. Correct ScrollController pixels by newY minus oldY.
7. Keep correction non-animated; animate only the changed component.

Special cases:

| Change | Compensation |
|---|---|
| Caption placement/edit | Preserve the nearest stable visible message, not necessarily the edited row. |
| Thread summary appears | Animate summary height while maintaining the pre-change anchor. |
| Thread summary count changes without height change | Repaint summary only. |
| Ephemeral consumption | Keep an equal-height placeholder through Dust Snap, then collapse with anchor correction. |
| Keyboard/panel expansion | Keep composer in the same Scaffold and compensate list inset once. |
| Thread route open/close | Save and restore message ID plus local y offset. |

When the user is actively dragging, do not fight the pointer. Queue a bounded
correction for layout changes above the anchor and apply it at gesture end.
When already pinned to the newest edge, preserve that edge instead of an older
anchor.

No nested ScrollView is introduced inside the chat or thread list.

## 13. Notification semantics

Notification reasons:

    normalMessage
    directMention
    replyMention
    threadFollowed
    ephemeralMedia

The backend calculates all applicable reasons, then emits at most one push per
recipient and message. The push contains a primary reason plus a reason set for
analytics and foreground routing.

| Event | Recipient | Group mute | Thread mute | Preview | Deduplication |
|---|---|---|---|---|---|
| Normal message | Normal chat audience | Respected | N/A | Privacy setting permits content | message + recipient |
| Direct mention | Mentioned user | May bypass group mute when mention alerts enabled | Explicit thread mute may suppress thread-only alert per product policy | Sanitized message preview | Merge with reply reason |
| Reply mention | Immediate replyTo author | May bypass group mute when Reply notifications is enabled | Explicit thread mute policy applies; direct-reply preference is evaluated separately | Ivan replied to your message plus safe reply preview | Merge with direct mention |
| Followed thread | Followers not otherwise alerted | Group mute remains independent; thread preference decides | Suppressed when thread muted | Safe latest-reply preview | Merge with mention/reply |
| Ephemeral media | Recipient | One-to-one chat policy | N/A | You received a disappearing photo/video; never caption or thumbnail | message + recipient |
| Reply to ephemeral placeholder | Immediate source author | Reply preference | N/A | Generic disappearing photo/video reference only | Merge with direct mention |

Always suppress or alter delivery for:

- blocked relationship;
- user left or was removed from the chat;
- moderation restriction;
- invalid membership;
- self-notification;
- disabled per-user notification reason.

The server may decide that replyMention is eligible despite a muted group.
Nexus cannot bypass iOS Focus, Do Not Disturb, notification authorization,
Scheduled Summary, or system delivery decisions.

Automatic thread followers:

- root author;
- a user who replies;
- explicitly mentioned participants.

Following or muting a thread never changes the whole-chat mute setting.

Push deep-link fields contain opaque identifiers only:

    {
      "type": "message",
      "chat_id": "chat-id",
      "message_id": "reply-id",
      "thread_root_message_id": "root-id-or-null",
      "notification_reason": "replyMention",
      "schema_revision": 7
    }

Tap routing:

1. Validate account and membership.
2. Open the chat.
3. Open the thread when thread_root_message_id is present.
4. Fetch context if needed.
5. Scroll to message_id.
6. Highlight.
7. Move accessibility focus.

## 14. Threat model

### 14.1 Protected assets

- clear media bytes;
- decoded photo/video frames;
- content keys and wrapped keys;
- caption and thumbnail;
- lease tokens;
- private URLs;
- recipient viewing state;
- sender security-event state.

### 14.2 Threats and mitigations

| Threat | Boundary | Required mitigation |
|---|---|---|
| Network observer | CLIENT + BACKEND | TLS plus per-message authenticated encryption before upload. |
| CDN/object-store disclosure | CLIENT + BACKEND | Store ciphertext only; short-lived signed URL; no key in URL. |
| Replay from another device | BACKEND | Atomic single active lease bound to account/session/device. |
| Local plaintext after viewing | CLIENT/iOS | Protected temp directory, no backup, immediate lifecycle cleanup, crash-recovery scan. |
| General image cache leakage | CLIENT | Separate encrypted cache; no shared ImageProvider/cache key. |
| Search/notification leakage | CLIENT + BACKEND | Generic placeholder and push; no caption/thumbnail indexing. |
| Log/telemetry leakage | CLIENT + BACKEND | Identifier-only allowlist and redaction tests. |
| App-switcher snapshot | CLIENT/iOS | Opaque cover before inactive/background snapshot. |
| Active screen recording/mirroring | CLIENT/iOS | Observe capture state, cover immediately, pause, report event, consume/continue countdown per policy. |
| Screenshot | OS limitation | Detect notification after capture; report/consume per policy; honest UI. |
| External camera or compromised recipient | Cannot prevent | Explicitly outside guarantee; no misleading claim. |
| Storage forensic recovery | CLIENT + BACKEND | Crypto-erasure by key revocation; best-effort file deletion is not secure erasure on flash. |
| Backend compromise | Architecture-dependent | True E2EE protection exists only if keys are wrapped to an established end-to-end session and the server cannot unwrap them. |

If Nexus's current private-session design is not end-to-end encrypted, media
encryption still protects CDN/storage and limits accidental disclosure, but it
does not make the backend unable to access content. Product and security
language must reflect the actual key architecture.

### 14.3 Honest iOS capture limitations

CLIENT/iOS can:

- observe UIScreen.isCaptured and capturedDidChangeNotification for many screen
  recording and mirroring cases;
- place an opaque cover immediately when active capture is observed;
- pause and detach AVPlayer output;
- hide content before ordinary background/app-switcher snapshots;
- receive UIApplication.userDidTakeScreenshotNotification;
- record a privacy-minimized security event;
- close and consume the viewer according to product policy.

CLIENT/iOS cannot guarantee:

- preventing an ordinary screenshot before it is created;
- deleting a screenshot from Photos;
- detecting every capture path without latency;
- preventing capture by another camera;
- defeating a compromised recipient device;
- overriding iOS Focus or Do Not Disturb.

The screenshot notification arrives after the screenshot. Private API and
unsupported secure-text-field tricks are not a production guarantee and must
not be marketed as one.

Required Russian disclosure:

    Nexus может обнаружить некоторые виды захвата экрана, но не может
    полностью предотвратить копирование содержимого другим устройством.

Recording blocker:

    Просмотр недоступен во время записи экрана.

### 14.4 Cryptography and storage

Required design:

- random unique content key per message;
- authenticated encryption, such as AES-GCM or ChaCha20-Poly1305;
- unique nonce according to the selected construction;
- separate encrypted thumbnail key or independently derived sub-key;
- ciphertext upload only;
- key wrapped to the authorized recipient/session under the established key
  architecture;
- signed URL with short expiration;
- server key access disabled after consumption;
- encrypted-object deletion scheduled after consumption;
- ciphertext may be cached; clear bytes may not;
- ephemeral content excluded from ordinary backup and media backup.

iOS storage requirements:

- separate randomly named directory;
- NSFileProtectionComplete;
- NSURLIsExcludedFromBackupKey;
- no Photos write;
- no Quick Look;
- no global thumbnail/image cache;
- cleanup on consumed, logout, account deletion, crash recovery, and periodic
  orphan scan.

Managed Dart memory cannot promise deterministic key zeroization. Sensitive key
unwrap and long-lived key ownership should stay in a small audited native Swift
component where mutable buffers can be overwritten best-effort. Even native
zeroization is a defense-in-depth measure; authoritative crypto-erasure is key
revocation and loss of unwrap capability.

For large video, avoid a clear exported file where possible. A native
AVAssetResourceLoader path may decrypt bounded ranges into memory. If a clear
temporary media file is unavoidable, protect it, exclude it from backup, keep
its lifetime minimal, and remove it on every terminal lifecycle path.

## 15. Secure ephemeral flow

### 15.1 Send

1. CLIENT checks one-to-one eligibility and backend capability.
2. CLIENT prepares media without writing to Photos.
3. CLIENT strips metadata according to privacy policy.
4. CLIENT creates content and thumbnail keys.
5. CLIENT encrypts before upload.
6. CLIENT creates the optimistic protected bubble.
7. BACKEND creates an idempotent upload session.
8. CLIENT uploads ciphertext using streaming I/O.
9. BACKEND atomically marks upload available after integrity metadata is
   accepted.
10. CLIENT removes clear temporary files and releases preparation keys.

Photo preparation respects orientation and bounded downsampling. Video
preparation streams export, supports trim/mute/cover, uses a supported
H.264/HEVC plus AAC container, and avoids loading a 4K source fully into RAM.

### 15.2 Open and first-frame timer

1. CLIENT checks local nonterminal state.
2. CLIENT requests an atomic open lease.
3. BACKEND validates recipient, chat, membership, state, session, expiry, and
   device binding.
4. BACKEND returns one lease to one device.
5. CLIENT downloads or reuses prefetched ciphertext.
6. CLIENT unwraps the key only after authorization.
7. CLIENT decodes and prepares the first frame behind an opaque cover.
8. CLIENT presents the first frame.
9. CLIENT immediately calls view-started.
10. BACKEND atomically records viewing and returns the authoritative deadline.
11. CLIENT starts visible countdown using monotonic local time reconciled with
    the server deadline.

The open lease has a lease_expires_at authorization timeout. It must not start
the user's viewing countdown. A non-null timed server_deadline created at lease
issuance would make slow downloads consume visible time and violate the
first-frame requirement. In contract revision 2, view-started creates the
viewing deadline.

### 15.3 Completion

Any of these after viewing begins consumes access:

- timer ends;
- photo viewer closes;
- video finishes;
- app becomes inactive/backgrounded;
- call/session interruption;
- configured capture policy;
- lease revocation;
- logout/account switch;
- recipient session termination.

Order:

1. Cover clear output.
2. Stop and detach player.
3. Clear decoded image/pixel buffers best-effort.
4. Remove clear temporary files.
5. Release/overwrite local key buffers best-effort.
6. Send idempotent consumed event.
7. Run confidential Dust Snap or Reduce Motion fade/scale.
8. Close viewer.
9. Replace bubble with equal-height deletion placeholder.
10. Collapse with scroll compensation.
11. Release ciphertext cache according to policy.

Dust Snap lasts 380–600 ms. It processes media and caption together. Reduce
Motion uses fade plus scale without changing security semantics.

## 16. REST contracts

All mutating requests carry:

- Authorization;
- Idempotency-Key;
- X-Nexus-Schema-Revision: 7;
- client_message_id where a message is created;
- a stable device/session identifier for lease operations.

The same idempotency key with a different canonical request hash returns 409
idempotency_conflict.

### 16.1 Unified send

    POST /v2/chats/{chat_id}/messages

    {
      "client_message_id": "uuid",
      "content": {
        "type": "media",
        "items": [
          {
            "media_id": "opaque-upload-id",
            "media_type": "photo"
          }
        ]
      },
      "media_caption": {
        "version": 1,
        "plain_text": "caption",
        "entities": []
      },
      "caption_placement": "above",
      "reply_to_message_id": "immediate-source-id",
      "thread_root_message_id": "root-id-or-null",
      "source_reference": {
        "kind": "reply",
        "source_chat_id": "chat-id",
        "source_message_id": "immediate-source-id",
        "source_revision": 6,
        "snapshot": {
          "preview_text": "snapshot",
          "attachment_kind": "text",
          "is_ephemeral_generic": false
        }
      },
      "quote": null,
      "ephemeral_policy": null,
      "revision": 7
    }

BACKEND validates:

- immediate source exists or a permitted deleted placeholder exists;
- root consistency;
- quote/source revision;
- cross-chat permission;
- ephemeral restrictions;
- membership and moderation.

### 16.2 Thread endpoints

    GET /v2/chats/{chat_id}/threads/{root_message_id}?cursor=...&limit=50

Response:

    {
      "root": { "message": "or-neutral-placeholder" },
      "replies": [],
      "summary": {},
      "next_cursor": "opaque-or-null",
      "snapshot_sequence": 481,
      "revision": 7
    }

    POST /v2/chats/{chat_id}/threads/{root_message_id}/read

    {
      "up_to_sequence": 481
    }

    PUT /v2/chats/{chat_id}/threads/{root_message_id}/following

    {
      "following": true,
      "expected_version": 8
    }

    GET /v2/chats/{chat_id}/messages/{message_id}/context?before=25&after=25

Thread read uses monotonic max semantics. Repeating an older sequence cannot
decrease the watermark. Following returns the resulting value and version.

### 16.3 Ephemeral configuration

    GET /v2/chats/{chat_id}/ephemeral-media/config

    {
      "allowed": true,
      "reason": null,
      "policies": [
        { "type": "view_once" },
        { "type": "timed", "seconds": 1 },
        { "type": "timed", "seconds": 3 },
        { "type": "timed", "seconds": 5 },
        { "type": "timed", "seconds": 10 },
        { "type": "timed", "seconds": 15 },
        { "type": "timed", "seconds": 30 },
        { "type": "timed", "seconds": 60 }
      ],
      "atomic_album_supported": false,
      "capture_policy": "consume",
      "contract_revision": 2
    }

### 16.4 Ephemeral upload

    POST /v2/ephemeral-media

    {
      "client_message_id": "uuid",
      "chat_id": "chat-id",
      "recipient_id": "recipient-id",
      "media_type": "photo",
      "policy": {
        "type": "timed",
        "seconds": 10
      },
      "encrypted_media": {
        "byte_count": 123456,
        "cipher": "AES-256-GCM",
        "content_hash": "ciphertext-hash"
      },
      "encrypted_thumbnail": {
        "byte_count": 1234,
        "cipher": "AES-256-GCM",
        "content_hash": "ciphertext-hash"
      },
      "wrapped_key_envelope": "opaque",
      "caption_envelope": "opaque-or-null",
      "caption_placement": "below",
      "revision": 7
    }

    POST /v2/ephemeral-media/{id}/complete-upload

    {
      "upload_id": "upload-id",
      "ciphertext_etag": "etag",
      "thumbnail_etag": "etag-or-null",
      "expected_version": 1
    }

### 16.5 Atomic lease

    POST /v2/ephemeral-media/{id}/open-lease

    {
      "device_session_id": "opaque-session",
      "expected_message_version": 4
    }

Successful response:

    {
      "lease_id": "opaque-lease",
      "encrypted_url": "short-lived-signed-url",
      "encrypted_thumbnail_url": "short-lived-or-null",
      "wrapped_key": "device/session-bound-envelope",
      "policy": {
        "type": "timed",
        "seconds": 10
      },
      "lease_expires_at": "2026-07-14T10:01:00Z",
      "server_deadline": null,
      "version": 5,
      "contract_revision": 2
    }

Only the authenticated recipient receives this response. URLs and keys are
never broadcast over WebSocket.

Concurrent second-device response:

    HTTP 409

    {
      "code": "lease_conflict",
      "state": "leaseIssued",
      "version": 5
    }

The same device/session and idempotency key receives the same active lease
projection. A lease that never reaches view-started has a short expiry and an
explicit backend recovery policy. Once view-started succeeds, no new lease can
restore access.

### 16.6 View start, consumed, and security event

    POST /v2/ephemeral-media/{id}/view-started

    {
      "lease_id": "opaque-lease",
      "first_frame_client_monotonic_ms": 8421834
    }

Response:

    {
      "state": "viewing",
      "server_started_at": "2026-07-14T10:00:10Z",
      "server_deadline": "2026-07-14T10:00:20Z",
      "version": 6
    }

    POST /v2/ephemeral-media/{id}/consumed

    {
      "lease_id": "opaque-lease",
      "reason": "closed",
      "last_known_version": 6
    }

    POST /v2/ephemeral-media/{id}/security-event

    {
      "lease_id": "opaque-lease",
      "event": "screenshot_detected",
      "occurred_at": "2026-07-14T10:00:12Z",
      "policy_action": "consume"
    }

    DELETE /v2/ephemeral-media/{id}

Security events do not include device model, IP address, media identifiers
beyond the message, or other unnecessary recipient fingerprinting.

## 17. WebSocket contracts

Delivery is at least once. Every event uses a stable event_id and entity
version:

    {
      "event_id": "uuid",
      "type": "thread_reply_added",
      "chat_id": "chat-id",
      "message_id": "reply-id",
      "thread_root_message_id": "root-id",
      "chat_sequence": 9201,
      "thread_sequence": 481,
      "entity_version": 7,
      "occurred_at": "2026-07-14T10:00:00Z",
      "data": {}
    }

Required thread events:

- thread_reply_added;
- thread_reply_edited;
- thread_reply_deleted;
- thread_summary_updated;
- thread_read_updated;
- thread_following_updated.

Required message and ephemeral events:

- message_created;
- message_updated;
- message_deleted;
- ephemeral_media_available;
- ephemeral_media_lease_conflict;
- ephemeral_media_view_started;
- ephemeral_media_consumed;
- ephemeral_media_expired;
- ephemeral_media_revoked;
- ephemeral_media_security_event.

Client reconciliation:

1. Deduplicate event_id.
2. Ignore an entity version older than the applied version.
3. Detect chat/thread sequence gaps.
4. Fetch a context/thread delta on a gap.
5. Apply summary by version, not arrival order.
6. Never derive unread solely from event arrival while the row is offscreen.
7. Never accept a decrypt token, URL, caption, or thumbnail from WebSocket.

## 18. Idempotency and ordering

| Operation | Idempotency rule |
|---|---|
| Send message/reply | Unique by chat_id plus client_message_id. Same key and hash returns same message. |
| Complete upload | Same upload ID/ETag returns current projection. Conflicting ETag is 409. |
| Open lease | Atomic compare-and-set from available to leaseIssued. Only one device/session wins. |
| View started | Same lease returns the original start/deadline. A different lease is rejected. |
| Consumed | Monotonic terminal transition; repeats return consumed. |
| Thread read | Stored watermark is max(current, requested). |
| Thread following | Expected-version compare-and-set or idempotent last requested value. |
| Delete/revoke | Repeating returns current terminal state. |
| WebSocket | event_id dedup plus entity version monotonicity. |

Server sequence is Int64. Wire JSON may encode it as a decimal string for
clients that cannot safely represent arbitrary integers. The Dart normalizer
accepts integer or decimal string and exposes one typed value.

Optimistic row keys use client_message_id and do not change when server id
arrives. Server id is attached as an alias. This prevents list teardown and
send-transition jumps.

## 19. Schema versioning and old-client fallback

Message schema revision is 7:

    {
      "content": {},
      "media_caption": {},
      "caption_placement": "above",
      "reply_to_message_id": "id-or-null",
      "thread_root_message_id": "id-or-null",
      "source_reference": {},
      "quote": {},
      "thread_summary": {},
      "ephemeral_policy": null,
      "revision": 7
    }

Client capabilities are registered with the authenticated session:

- caption_placement_v1;
- message_reference_v2;
- threads_v1;
- ephemeral_media_v2;
- ephemeral_first_frame_deadline_v2.

Fallback rules:

| Missing client capability | Backend response |
|---|---|
| caption_placement_v1 | Preserve field server-side; old client renders below. |
| message_reference_v2 | Return legacy safe reply_to projection where possible. |
| threads_v1 | Message remains visible in chat; thread fields may be ignored without data loss. |
| ephemeral_media_v2 | Return a generic unsupported protected placeholder; omit URLs and keys. |
| ephemeral_first_frame_deadline_v2 | Do not grant a timed decrypt lease whose semantics the client cannot honor. |

Unknown fields are ignored. Unknown enum cases decode to safe unavailable
states, never to ordinary clear media.

The backend remains authoritative for deleted-root retention, membership,
notification reasons, unread counts, sequence, lease state, and decrypt-key
availability.

## 20. Client-ready versus backend guarantees

| Capability | CLIENT can deliver | BACKEND required for production |
|---|---|---|
| Swipe reply | Directional lock, haptic, icon/ring, gesture conflicts, accessibility. | Reply permission and source validation. |
| Reply panel/reference | Unified model, drafts, preview, navigation, source highlighting. | Durable source snapshot/revision and context fetch. |
| Threads | Screen, renderer reuse, paging UI, optimistic tail, anchor restore. | Root/reply sequence, pages, summary, unread, retention. |
| Reply notifications | Foreground routing and settings UI. | Recipient selection, muted-group exception, dedup, push delivery request. |
| Caption placement | Draft/editor/render/layout compensation. | Persist and echo placement/revision. |
| Ephemeral editor/bubble | Eligibility UI, policy selector, protected placeholder, no forward/save. | Capability/config and rejection of invalid sends. |
| Media encryption | Encrypt before upload and isolate local storage. | Opaque upload, wrapped-key authorization, key revocation, object deletion. |
| Single-view semantics | Viewer state and local no-reopen guard. | Atomic multi-device lease and terminal server state. |
| Capture response | Cover, pause, consume request, honest disclosure. | Security-event persistence and sender notification policy. |
| Screenshot prevention | Impossible to guarantee. | Backend cannot change the OS limitation. |
| Dust Snap | Confidential dissolve and collapse. | Authoritative consumed/revoked event. |
| Old-client safety | Safe decoding and placeholder rendering. | Never issue decrypt token to unsupported clients. |

No production claim may be made for single-view, cross-device exclusion,
server deletion, reply push override, or thread unread correctness until the
corresponding backend contract is deployed and contract-tested.

## 21. Verification matrix

### 21.1 Unit and model tests

| Area | Cases |
|---|---|
| Reference | Ordinary, exact quote, thread, cross-chat, deleted source, generic ephemeral serialization. |
| Reference privacy | Ephemeral reference contains no caption, thumbnail, URL, filename, duration, or cross-chat permission. |
| Reply metadata | A to B to C immediate/root mapping. |
| Quote mapping | Same revision, edited mapping success, edited mismatch, deleted source. |
| Thread summary | Count, participant dedup, unread/mention counts, version reconciliation. |
| Ordering | Optimistic sequence, ack without key change, concurrent server sequence, gap recovery. |
| Read state | Loading does not mark read; only highest visible sequence is sent. |
| Unified draft | Placement preserved, ephemeral single-item restriction, no thread/cross-chat ephemeral. |
| Legacy decode | reply_to aliases, missing placement below, view_once with/without TTL, safe unknown enum. |
| Idempotency | Duplicate ack/event/consume/read/follow does not regress state. |

### 21.2 Widget and gesture tests

| Scenario | Expected evidence |
|---|---|
| Incoming/outgoing text | Both drag in correct logical direction and arm once. |
| Photo/video/file/sticker | Bubble follows and renderer remains stable. |
| Waveform | Scrubbing wins when touch begins in waveform region. |
| Album | Horizontal paging wins in pager region; reply works outside or after pager yields. |
| Zoom/video controls | Inner media interaction wins. |
| Text selection | Reply disabled while selection active. |
| Fast vertical scroll | Vertical criterion rejects reply; no haptic. |
| Short horizontal drag | Returns with no draft. |
| Threshold/velocity | One medium haptic and one reply draft. |
| RTL | Mirrored physical movement and logical trailing placement. |
| Ineligible messages | Deleted, protected system, Dust Snap, send transition do not reply. |
| Reply panel | Existing draft retained; keyboard/focus does not jump. |
| Source unavailable | Safe text and filtered menu. |
| VoiceOver | Custom Reply/Open thread/Go to source actions. |
| Reduce Motion | Fade/scale path with identical state semantics. |

### 21.3 Thread tests

| Scenario | Expected evidence |
|---|---|
| One reply | Summary appears with correct localized count. |
| 1,000 replies | Cursor pagination; no eager full load; stable frame/memory behavior. |
| Deleted root | Neutral header and retained replies. |
| Edited source | Snapshot plus Edited state; navigation opens current source. |
| Open/close visible root | Shared transition and exact scroll anchor restore. |
| Root offscreen | Standard route transition; no forced scroll. |
| Unread visibility | Only visible sequences marked; loading alone changes nothing. |
| Offline reply/retry | Stable optimistic row; same client ID; no second transition. |
| WebSocket gap | Delta/context fetch and version-safe reconciliation. |

### 21.4 Ephemeral UI/security tests

| Scenario | Expected evidence |
|---|---|
| Photo view once | One successful lease/view, close consumes, no reopen. |
| Timed photo 1/3/5/10/15/30/60 | Countdown begins after first visible frame. |
| Timed video | First decoded/displayed frame starts timer; no rewind/replay/scrubber. |
| Caption above/below | Caption is inside protected viewer and consumed with media. |
| Eligibility | Hidden for group/channel/bot unless explicitly allowed. |
| Long-press Send | Menu appears; same timer selector used by quick button. |
| Protected bubble | No detailed frame or caption; no save/share/forward/copy. |
| Sender bubble | Status only; no clear original in strict mode. |
| Background/call/interruption | Cover immediately and consume/continue according to policy; no second view. |
| Active recording/AirPlay | Opaque cover, player pause, event, configured terminal action. |
| Screenshot | Post-event detection is recorded; honest text; viewer consumes/closes per policy. |
| Two devices | Exactly one lease; loser receives conflict. |
| Offline open | Refused without server authorization even with prefetched ciphertext. |
| Slow/corrupt download | Timer not started; integrity error; no clear residue. |
| Wrong key | Authentication failure; no frame; security-safe error. |
| Expired/revoked/deleted | No key or viewer; terminal placeholder/removal. |
| Logout/account switch | Viewer covered, key released, temp files cleaned. |
| Crash recovery | Orphan scan removes clear temp files; server state prevents replay after view-started. |
| Reinstall | Server lease/state still prevents replay. |
| Memory warning | Decoded frames released; security state unchanged. |
| Dynamic Type/VoiceOver | Clear protected labels and bounded countdown announcements. |
| Reduce Motion/Low Power | Simpler visuals, identical security transitions. |

### 21.5 Notification and deep-link tests

| Scenario | Expected evidence |
|---|---|
| Muted group reply | Immediate author receives one replyMention only when reply alerts enabled. |
| Direct mention plus reply | One push, combined reason set. |
| Blocked user | No push. |
| Left group/moderation restriction | No push. |
| Thread followed/muted | Thread preference changes only that thread. |
| Ephemeral push | Generic photo/video text; no caption/thumbnail. |
| Push tap | Account/chat/thread/context routing, scroll, highlight, accessibility focus. |
| OS Focus/DND | Nexus makes no bypass claim; system behavior accepted. |

### 21.6 Integration combinations

- photo with caption above in an ordinary reply;
- video with caption below in a thread;
- placement edit while viewport is anchored;
- swipe reply over album and waveform;
- deleted thread root;
- ephemeral photo with caption;
- ephemeral video during screen recording;
- reply to unopened and consumed ephemeral media using generic reference;
- send transition followed by immediate deletion;
- offline upload and retry;
- two-device open race;
- background immediately after first frame;
- VoiceOver, Reduce Motion, Low Power Mode, and memory warning;
- no duplicate overlays or snapshots under rapid interactions.

### 21.7 Performance gates

Measure in profile mode on a representative physical iPhone, not only in a
simulator:

- target 60 fps, 16.67 ms frame budget;
- no sustained UI/raster frame above budget during swipe, thread open, viewer,
  or Dust Snap;
- no full-list rebuild for active swipe or optimistic reply;
- thread page size bounded and cursor-based;
- only visible geometry registered;
- one AVPlayer per protected viewer;
- no retained decoded image, pixel buffer, player item, confidential snapshot,
  or key owner after close;
- overlay count returns to baseline after completion/cancel/background;
- 1,000-reply thread remains bounded by page/window size;
- ephemeral removal changes only the affected row and anchor correction.

Backend load/race gates:

- 100 concurrent lease requests yield one success;
- duplicate send/view-start/consume requests are stable;
- out-of-order WebSocket events cannot regress entity version;
- thread read watermark never decreases;
- notification dedup emits one push per message/recipient.

## 22. Verification commands

Run from:

    cd /Users/amirmagomedov/Desktop/nexus-prog/nexus-chat-flutter

Flutter commands share a startup lock. Do not run analyze, test, and build
simultaneously from the parallel terminals.

### 22.1 Static analysis and tests

    HOME=/private/tmp/nexus-home \
    PUB_CACHE=/Users/amirmagomedov/.pub-cache \
    /private/tmp/flutter-sdk/bin/flutter analyze --no-pub

    HOME=/private/tmp/nexus-home \
    PUB_CACHE=/Users/amirmagomedov/.pub-cache \
    /private/tmp/flutter-sdk/bin/flutter test --no-pub --concurrency=1

After the target test files exist:

    HOME=/private/tmp/nexus-home \
    PUB_CACHE=/Users/amirmagomedov/.pub-cache \
    /private/tmp/flutter-sdk/bin/flutter test --no-pub \
      test/replies test/threads test/ephemeral test/integration

Formatting verification must be scoped to touched Dart files, never the entire
dirty worktree:

    /private/tmp/flutter-sdk/bin/dart format \
      --output=none \
      --set-exit-if-changed \
      path/to/touched_file.dart

### 22.2 iOS build and native tests

    HOME=/private/tmp/nexus-home \
    PUB_CACHE=/Users/amirmagomedov/.pub-cache \
    /private/tmp/flutter-sdk/bin/flutter build ios \
      --simulator \
      --debug \
      --no-pub

    xcodebuild \
      -workspace ios/Runner.xcworkspace \
      -scheme Runner \
      -sdk iphonesimulator \
      -destination 'platform=iOS Simulator,id=295D3CD8-9D56-4AF2-B71A-F32BD9BC7A48' \
      CODE_SIGNING_ALLOWED=NO \
      test

At the time of this document, RunnerTests contains only a placeholder and
there is no RunnerUITests target. Native capture/file-protection/key-store
tests must be added before this xcodebuild command is meaningful for the new
security paths.

### 22.3 Flutter UI/integration tests

At the time of this document, integration_test is not configured in pubspec and
the integration_test directory is absent. After it is added:

    HOME=/private/tmp/nexus-home \
    PUB_CACHE=/Users/amirmagomedov/.pub-cache \
    /private/tmp/flutter-sdk/bin/flutter test \
      integration_test/replies_threads_ephemeral_test.dart \
      --no-pub \
      -d 295D3CD8-9D56-4AF2-B71A-F32BD9BC7A48

Deep-link smoke test:

    xcrun simctl openurl \
      295D3CD8-9D56-4AF2-B71A-F32BD9BC7A48 \
      'nexus://chat/test-chat?message=test-reply&thread=test-root'

Simulator notification payload smoke tests do not prove APNs delivery,
background execution, capture behavior, or device-key security. Push,
screenshot, screen recording, AirPlay, incoming call, background, and
multi-device tests require staging backend support and physical devices.

### 22.4 Profile/performance

    HOME=/private/tmp/nexus-home \
    PUB_CACHE=/Users/amirmagomedov/.pub-cache \
    /private/tmp/flutter-sdk/bin/flutter run \
      --profile \
      -d PHYSICAL_DEVICE_ID

For automated profile traces after a performance integration driver exists:

    HOME=/private/tmp/nexus-home \
    PUB_CACHE=/Users/amirmagomedov/.pub-cache \
    /private/tmp/flutter-sdk/bin/flutter drive \
      --profile \
      --driver test_driver/integration_test.dart \
      --target integration_test/message_performance_test.dart \
      -d PHYSICAL_DEVICE_ID

Use Instruments/Core Animation, Time Profiler, Allocations, and Network with
synthetic non-sensitive test media. Do not include real private media,
captions, keys, or URLs in trace attachments.

### 22.5 Security residue check with synthetic data

Use a unique non-secret sentinel in a staging ephemeral caption, consume it,
terminate the app, and inspect the simulator container:

    APP_DATA=$(xcrun simctl get_app_container \
      295D3CD8-9D56-4AF2-B71A-F32BD9BC7A48 \
      com.nexuscorp.chat \
      data)

    rg --binary -l \
      'EPHEMERAL_SENTINEL_TEST_ONLY' \
      "$APP_DATA"

Expected result after consumption and cleanup: no matches. This test detects
some accidental persistence; it does not prove secure deletion on flash or
absence from all OS-managed artifacts.

### 22.6 Document-only checks

    test -s docs/unified_replies_threads_ephemeral_architecture.md

    git diff --check -- \
      docs/unified_replies_threads_ephemeral_architecture.md

    git status --short -- \
      docs/unified_replies_threads_ephemeral_architecture.md

## 23. Release gate

The unified feature may be called production-ready only when:

- the old swipe and view-once execution paths have been migrated or removed;
- one normalized reference/draft/send path is active;
- all client unit/widget/integration/native tests pass;
- simulator and physical-device profile runs meet the frame/memory gates;
- backend contract tests prove idempotency, sequence, unread, notification
  deduplication, atomic leases, and key revocation;
- old-client capability tests return safe placeholders;
- capture wording remains honest;
- no clear ephemeral residue is found by the defined synthetic tests;
- security review signs off the key architecture and AVFoundation data path;
- product signs off deleted-root retention, capture action, audit-stub policy,
  thread mute/reply notification precedence, and lease-before-first-frame
  recovery.

Until the backend guarantees are deployed, the client may ship UI behind a
disabled capability or internal experiment, but must not advertise secure
single-view, cross-device exclusion, or guaranteed deletion.
