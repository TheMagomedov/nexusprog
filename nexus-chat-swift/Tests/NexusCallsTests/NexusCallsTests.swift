import Foundation
import Testing
@testable import NexusCalls
import NexusDomain
import NexusNetworking

@Suite("Nexus Calls authoritative 15.07.2026 contract")
struct NexusCallsTests {
    @Test("presentation timer starts only from an RTC connected timestamp")
    func presentationTimerStartsOnlyWhenRTCConnects() throws {
        let uuid = UUID(uuidString: "00000000-0000-0000-0000-000000000101")!
        let peerID = try CallUserID("peer-101")
        var state: NexusActiveCallState?

        NexusCallPresentationReducer.reduce(
            &state,
            event: .began(
                NexusActiveCallState(
                    uuid: uuid,
                    callID: try CallID("call-101"),
                    peerID: peerID,
                    peerLabel: "Peer 101",
                    direction: .incoming,
                    mediaType: .video,
                    phase: .ringing
                )
            )
        )
        #expect(state?.elapsed(at: Date(timeIntervalSince1970: 5_000)) == 0)

        NexusCallPresentationReducer.reduce(
            &state,
            event: .phase(uuid: uuid, phase: .connecting, connectedAt: nil)
        )
        #expect(state?.phase == .connecting)
        #expect(state?.connectedAt == nil)

        // A UI/network callback cannot fabricate the timer origin.
        NexusCallPresentationReducer.reduce(
            &state,
            event: .phase(uuid: uuid, phase: .connected, connectedAt: nil)
        )
        #expect(state?.phase == .connecting)

        let rtcConnectedAt = Date(timeIntervalSince1970: 4_988)
        NexusCallPresentationReducer.reduce(
            &state,
            event: .phase(
                uuid: uuid,
                phase: .connected,
                connectedAt: rtcConnectedAt
            )
        )
        #expect(state?.phase == .connected)
        #expect(state?.connectedAt == rtcConnectedAt)
        #expect(state?.elapsed(at: Date(timeIntervalSince1970: 5_000)) == 12)

        // A delayed connecting callback cannot roll back an established RTC call.
        NexusCallPresentationReducer.reduce(
            &state,
            event: .phase(uuid: uuid, phase: .connecting, connectedAt: nil)
        )
        #expect(state?.phase == .connected)
        #expect(state?.connectedAt == rtcConnectedAt)
    }

    @Test("terminal presentation rejects stale callbacks and permits a new UUID")
    func terminalPresentationIsRaceSafe() throws {
        let oldUUID = UUID(
            uuidString: "00000000-0000-0000-0000-000000000102"
        )!
        let newUUID = UUID(
            uuidString: "00000000-0000-0000-0000-000000000103"
        )!
        let oldPeer = try CallUserID("peer-102")
        let newPeer = try CallUserID("peer-103")
        var state: NexusActiveCallState?

        NexusCallPresentationReducer.reduce(
            &state,
            event: .began(
                NexusActiveCallState(
                    uuid: oldUUID,
                    callID: nil,
                    peerID: oldPeer,
                    peerLabel: "Old peer",
                    direction: .outgoing,
                    mediaType: .video,
                    phase: .connecting
                )
            )
        )
        NexusCallPresentationReducer.reduce(
            &state,
            event: .ended(uuid: oldUUID, disposition: .failed)
        )

        NexusCallPresentationReducer.reduce(
            &state,
            event: .allocated(
                uuid: oldUUID,
                callID: try CallID("late-allocation")
            )
        )
        NexusCallPresentationReducer.reduce(
            &state,
            event: .phase(
                uuid: oldUUID,
                phase: .connected,
                connectedAt: Date(timeIntervalSince1970: 6_000)
            )
        )
        NexusCallPresentationReducer.reduce(
            &state,
            event: .ended(uuid: oldUUID, disposition: .remoteEnded)
        )
        #expect(state?.phase == .ended)
        #expect(state?.callID == nil)
        #expect(state?.connectedAt == nil)
        #expect(state?.endDisposition == .failed)

        // A duplicate begin never revives the terminal UUID.
        NexusCallPresentationReducer.reduce(
            &state,
            event: .began(
                NexusActiveCallState(
                    uuid: oldUUID,
                    callID: nil,
                    peerID: oldPeer,
                    peerLabel: "Old peer",
                    direction: .outgoing,
                    mediaType: .video,
                    phase: .connecting
                )
            )
        )
        #expect(state?.phase == .ended)

        NexusCallPresentationReducer.reduce(
            &state,
            event: .began(
                NexusActiveCallState(
                    uuid: newUUID,
                    callID: try CallID("call-103"),
                    peerID: newPeer,
                    peerLabel: "New peer",
                    direction: .incoming,
                    mediaType: .audio,
                    phase: .ringing
                )
            )
        )
        #expect(state?.id == newUUID)
        #expect(state?.phase == .ringing)
    }

    @Test("presentation controls and video availability are UUID scoped")
    func presentationControlsAreUUIDScoped() throws {
        let uuid = UUID(uuidString: "00000000-0000-0000-0000-000000000104")!
        let staleUUID = UUID(
            uuidString: "00000000-0000-0000-0000-000000000105"
        )!
        var state: NexusActiveCallState? = NexusActiveCallState(
            uuid: uuid,
            callID: try CallID("call-104"),
            peerID: try CallUserID("peer-104"),
            peerLabel: "Peer 104",
            direction: .outgoing,
            mediaType: .video,
            phase: .connecting
        )

        NexusCallPresentationReducer.reduce(
            &state,
            event: .controls(
                uuid: staleUUID,
                muted: true,
                cameraEnabled: false,
                speakerEnabled: true
            )
        )
        #expect(state?.isMuted == false)
        #expect(state?.isCameraEnabled == true)
        #expect(state?.isSpeakerEnabled == false)

        NexusCallPresentationReducer.reduce(
            &state,
            event: .controls(
                uuid: uuid,
                muted: true,
                cameraEnabled: false,
                speakerEnabled: true
            )
        )
        NexusCallPresentationReducer.reduce(
            &state,
            event: .remoteVideo(uuid: uuid, available: true)
        )
        #expect(state?.isMuted == true)
        #expect(state?.isCameraEnabled == false)
        #expect(state?.isSpeakerEnabled == true)
        #expect(state?.hasRemoteVideo == true)

        var audioState: NexusActiveCallState? = NexusActiveCallState(
            uuid: staleUUID,
            callID: try CallID("call-105"),
            peerID: try CallUserID("peer-105"),
            peerLabel: "Peer 105",
            direction: .incoming,
            mediaType: .audio,
            phase: .connecting
        )
        NexusCallPresentationReducer.reduce(
            &audioState,
            event: .remoteVideo(uuid: staleUUID, available: true)
        )
        #expect(audioState?.hasRemoteVideo == false)
    }

    @Test("main realtime content aliases normalize to REST invalidation hints")
    func mainRealtimeContentAliases() throws {
        let fixtures: [(String, MainRealtimeContentEvent)] = [
            ("message", .message),
            ("new-message", .message),
            ("message_sent", .messageSent),
            ("message_read", .read),
            ("message_edit", .messageEdited),
            ("message_removed", .messageDeleted),
            ("delivered", .messageDelivered),
            ("message_reaction_added", .reaction),
            ("new_chat", .chatMutation),
            ("user_updated", .userMutation),
            ("online_status", .userMutation),
            ("story_replied", .storyMutation),
            ("session_revoked", .sessionRevoked),
            ("kicked", .sessionRevoked),
            ("gif_library_changed", .syncRequired),
            ("sticker_library_changed", .syncRequired),
        ]

        for (rawEvent, expected) in fixtures {
            let data = try JSONSerialization.data(withJSONObject: [
                "event": rawEvent,
                "chat_id": "chat-1",
                "message": ["body": "UNTRUSTED_MESSAGE_BODY"],
                "event_id": "UNVERIFIED_RECEIPT",
            ])
            let hint = try #require(
                MainRealtimeContentHintParser.parse(
                    frame: data,
                    sessionID: "account-1"
                ).first
            )
            #expect(hint.sessionID == "account-1")
            #expect(hint.event == expected)
            #expect(hint.chatID == "chat-1")
            if rawEvent == "gif_library_changed" {
                #expect(hint.syncScopes == [.gifs])
                #expect(hint.sourceEvent == "gif_library_changed")
            }
            if rawEvent == "sticker_library_changed" {
                #expect(hint.syncScopes == [.stickers])
                #expect(hint.sourceEvent == "sticker_library_changed")
            }
            #expect(String(reflecting: hint).contains("UNTRUSTED_MESSAGE_BODY") == false)
            #expect(String(reflecting: hint).contains("UNVERIFIED_RECEIPT") == false)
        }
    }

    @Test("main realtime chat identifier lookup is shallow and deterministic")
    func mainRealtimeChatIdentifierLookup() throws {
        let fixtures: [([String: Any], String?)] = [
            ([
                "event": "message",
                "chat_id": "root-chat",
                "data": ["chat_id": "data-chat"],
            ], "root-chat"),
            ([
                "event": "read",
                "data": ["chatId": "data-chat"],
            ], "data-chat"),
            ([
                "event": "reaction",
                "message": ["chat_id": "message-chat"],
            ], "message-chat"),
            ([
                "event": "message_edited",
                "data": ["message": ["chatId": "nested-message-chat"]],
            ], "nested-message-chat"),
            ([
                "event": "message_deleted",
                "payload": ["chat_id": "too-deep-and-not-allowlisted"],
            ], nil),
        ]

        for (object, expectedChatID) in fixtures {
            let data = try JSONSerialization.data(withJSONObject: object)
            let hint = try #require(
                MainRealtimeContentHintParser.parse(
                    frame: data,
                    sessionID: "account-1"
                ).first
            )
            #expect(hint.chatID == expectedChatID)
        }
    }

    @Test("main realtime parser enforces identifier, frame, batch, and event bounds")
    func mainRealtimeContentBounds() throws {
        let maximumID = String(
            repeating: "c",
            count: MainRealtimeContentHintParser.maximumIdentifierBytes
        )
        let accepted = try JSONSerialization.data(withJSONObject: [
            "event": "message_sent",
            "chat_id": maximumID,
        ])
        #expect(
            MainRealtimeContentHintParser.parse(
                frame: accepted,
                sessionID: "account-1"
            ).first?.chatID == maximumID
        )

        for rejectedID in [
            String(repeating: "c", count: maximumID.utf8.count + 1),
            "chat\u{0000}control",
        ] {
            let data = try JSONSerialization.data(withJSONObject: [
                "event": "message_sent",
                "chat_id": rejectedID,
            ])
            let hint = try #require(
                MainRealtimeContentHintParser.parse(
                    frame: data,
                    sessionID: "account-1"
                ).first
            )
            #expect(hint.chatID == nil)
        }

        let oversizedFrame = Data(
            repeating: 0x20,
            count: MainRealtimeContentHintParser.maximumFrameBytes + 1
        )
        #expect(
            MainRealtimeContentHintParser.parse(
                frame: oversizedFrame,
                sessionID: "account-1"
            ).isEmpty
        )

        let oversizedBatch = Array(
            repeating: ["event": "message"],
            count: MainRealtimeContentHintParser.maximumBatchItems + 1
        )
        let batchData = try JSONSerialization.data(withJSONObject: oversizedBatch)
        #expect(
            MainRealtimeContentHintParser.parse(
                frame: batchData,
                sessionID: "account-1"
            ).isEmpty
        )

        #expect(
            MainRealtimeContentHintParser.parse(
                frame: accepted,
                sessionID: "account\ncontrol"
            ).isEmpty
        )
    }

    @Test("unknown events and client acknowledgements fail closed")
    func mainRealtimeUnknownAndAcknowledgementEvents() throws {
        for event in ["client_ack", "typing", "presence", ""] {
            let data = try JSONSerialization.data(withJSONObject: [
                "event": event,
                "event_id": "must-not-be-acknowledged",
                "chat_id": "chat-1",
            ])
            #expect(
                MainRealtimeContentHintParser.parse(
                    frame: data,
                    sessionID: "account-1"
                ).isEmpty
            )
        }
    }

    @Test("sync_required accepts only bounded verified REST scopes")
    func mainRealtimeSyncScopes() throws {
        let frame = try JSONSerialization.data(withJSONObject: [
            "event": "sync_required",
            "scope": [
                "profile", "chats", "messages", "unread", "sessions",
                "settings", "stickers", "gifs",
            ],
        ])
        let hint = try #require(
            MainRealtimeContentHintParser.parse(
                frame: frame,
                sessionID: "account-1"
            ).first
        )
        #expect(hint.event == .syncRequired)
        #expect(hint.chatID == nil)
        #expect(hint.syncScopes == Set(MainRealtimeSyncScope.allCases))

        let unknownScoped = try JSONSerialization.data(withJSONObject: [
            "event": "future_server_event",
            "scope": "profile",
        ])
        let scopedHint = try #require(
            MainRealtimeContentHintParser.parse(
                frame: unknownScoped,
                sessionID: "account-1"
            ).first
        )
        #expect(scopedHint.event == .syncRequired)
        #expect(scopedHint.syncScopes == [.profile])

        let futureScoped = try JSONSerialization.data(withJSONObject: [
            "event": "sync_required",
            "scope": ["messages", "future_projection"],
        ])
        let futureHint = try #require(
            MainRealtimeContentHintParser.parse(
                frame: futureScoped,
                sessionID: "account-1"
            ).first
        )
        #expect(futureHint.syncScopes == [.messages])
        #expect(futureHint.rawSyncScopes == ["messages", "future_projection"])

        let rejectedScopes: [Any] = [
            NSNull(),
            ["profile", 7],
            [" profile"],
            Array(
                repeating: "profile",
                count: MainRealtimeContentHintParser.maximumScopeItems + 1
            ),
        ]
        for scope in rejectedScopes {
            let invalid = try JSONSerialization.data(withJSONObject: [
                "event": "sync_required",
                "scope": scope,
            ])
            #expect(
                MainRealtimeContentHintParser.parse(
                    frame: invalid,
                    sessionID: "account-1"
                ).isEmpty
            )
        }

        let missing = try JSONSerialization.data(withJSONObject: [
            "event": "sync_required",
        ])
        #expect(
            MainRealtimeContentHintParser.parse(
                frame: missing,
                sessionID: "account-1"
            ).isEmpty
        )
    }

    @Test("main realtime acknowledges durable event ids and canonical aliases invalidate REST")
    func mainRealtimeAcknowledgementContract() throws {
        let acknowledgement = try #require(
            MainRealtimeAcknowledgement.parse(object: [
                "event": "message",
                "event_id": "delivery-1",
                "cursor": 71,
                "sequence": 71,
            ])
        )
        #expect(acknowledgement.eventID == "delivery-1")
        #expect(acknowledgement.cursor == 71)
        #expect(acknowledgement.object["event"] as? String == "event_ack")
        #expect(acknowledgement.object["cursor"] as? Int64 == 71)
        #expect(
            MainRealtimeAcknowledgement.parse(object: [
                "event": "client_ack",
                "event_id": "delivery-2",
                "cursor": 72,
            ]) == nil
        )
        #expect(
            MainRealtimeAcknowledgement.parse(object: [
                "event": "pong",
                "event_id": "delivery-3",
                "cursor": 73,
            ]) == nil
        )
        #expect(
            MainRealtimeAcknowledgement.parse(object: [
                "event": "message",
                "event_id": String(repeating: "x", count: 257),
                "cursor": 74,
            ]) == nil
        )
        #expect(
            MainRealtimeAcknowledgement.parse(object: [
                "event": "message",
                "event_id": "delivery-without-cursor",
            ]) == nil
        )

        for event in ["reaction_update", "chat_pinned", "chat_hidden",
                      "chat_locked", "chat_settings_updated", "member_added",
                      "member_updated", "member_removed"]
        {
            let frame = try JSONSerialization.data(withJSONObject: [
                "event": event,
                "chat_id": "chat-1",
            ])
            #expect(
                MainRealtimeContentHintParser.parse(
                    frame: frame,
                    sessionID: "account-1"
                ).count == 1
            )
        }
    }

    @Test("call signaling JSON heartbeat and reconnect schedule match backend contract")
    func signalingHeartbeatAndReconnectContract() throws {
        let ping = Data(#"{"event":"ping","ts":"server-1"}"#.utf8)
        guard case let .respond(response) = CallSignalingControlFrame.action(
            for: ping
        ) else {
            Issue.record("Expected application pong")
            return
        }
        let decodedPong = try jsonObject(response)
        let pong = try #require(decodedPong)
        #expect(pong["event"] as? String == "pong")
        #expect(pong["ts"] as? String == "server-1")
        #expect(
            CallSignalingControlFrame.action(
                for: Data(#"{"event":"pong"}"#.utf8)
            ) == .ignore
        )
        #expect(
            CallSignalingControlFrame.action(
                for: Data(#"{"event":"answer","call_id":"call-1"}"#.utf8)
            ) == .forward
        )

        let expected = [3.0, 6.0, 12.0, 24.0, 48.0, 60.0, 60.0]
        for (attempt, seconds) in expected.enumerated() {
            #expect(
                CallReconnectBackoff.seconds(
                    attempt: attempt,
                    jitterUnit: 0.5
                ) == seconds
            )
        }
        #expect(!CallWebSocketClosePolicy.shouldReconnect(closeCode: 4_001))
        #expect(!CallWebSocketClosePolicy.shouldReconnect(closeCode: 4_002))
        #expect(!CallWebSocketClosePolicy.shouldReconnect(closeCode: 4_006))
        #expect(CallWebSocketClosePolicy.shouldReconnect(closeCode: 1_006))
    }

    @Test("main realtime close 4006 latches the shared mandatory-update gate")
    func realtimeUpdateCloseLatchesApplicationGate() async throws {
        let relay = MandatoryUpdateRelay()

        await CallWebSocketClosePolicy.latchMandatoryUpdateIfNeeded(
            closeCode: 1_006,
            relay: relay
        )
        #expect(relay.requirement == nil)

        await CallWebSocketClosePolicy.latchMandatoryUpdateIfNeeded(
            closeCode: 4_006,
            relay: relay
        )
        let requirement = try #require(relay.requirement)
        #expect(requirement.source == .webSocketClose4006)
        #expect(requirement.minimumBuild == nil)
        #expect(requirement.diagnosticTraceID == nil)
        #expect(!CallWebSocketClosePolicy.shouldReconnect(closeCode: 4_006))

        let immediateRelay = MandatoryUpdateRelay()
        CallWebSocketClosePolicy.latchMandatoryUpdateImmediatelyIfNeeded(
            closeCode: 4_006,
            relay: immediateRelay
        )
        #expect(immediateRelay.requirement?.source == .webSocketClose4006)
    }

    @Test("main realtime requires an exact protocol-v2 capability handshake")
    func mainRealtimeHandshakeRequiresV2Capabilities() throws {
        #expect(MainRealtimeHandshakeGate.timeout == .seconds(10))

        func control(
            version: Int,
            capabilities: [String],
            eventCatalogVersion: String? = NexusBackendContract
                .webSocketEventCatalogVersion,
            contractIDs: [String] = [NexusBackendContract.identifier]
        ) throws -> RealtimeServerControl {
            var object: [String: Any] = [
                "event": "connected",
                "protocol_version": version,
                "capabilities": capabilities,
                "contract_ids": contractIDs,
                "cursor": 1_200,
                "resume_from": 1_180,
            ]
            if let eventCatalogVersion {
                object["event_catalog_version"] = eventCatalogVersion
            }
            let frame = try JSONSerialization.data(withJSONObject: object)
            return try #require(RealtimeServerControl.parse(frame: frame))
        }

        let valid = try control(
            version: 2,
            capabilities: [
                "operation_ack",
                "event_cursor",
                "replay",
                "future_capability",
            ]
        )
        var accepted = MainRealtimeHandshakeGate()
        #expect(
            accepted.evaluate(
                control: valid,
                claimsConnectedEvent: true
            ) == .acceptConnected
        )
        #expect(accepted.isEstablished)
        #expect(!accepted.isTerminal)
        #expect(accepted.evaluate(control: nil) == .forward)

        for rejected in [
            try control(
                version: 1,
                capabilities: ["operation_ack", "event_cursor", "replay"]
            ),
            try control(
                version: 2,
                capabilities: ["operation_ack", "event_cursor"]
            ),
            try control(
                version: 2,
                capabilities: ["operation_ack", "replay"]
            ),
            try control(
                version: 2,
                capabilities: ["event_cursor", "replay"]
            ),
            try control(
                version: 2,
                capabilities: ["operation_ack", "event_cursor", "replay"],
                eventCatalogVersion: "catalog-v0"
            ),
            try control(
                version: 2,
                capabilities: ["operation_ack", "event_cursor", "replay"],
                eventCatalogVersion: nil
            ),
            try control(
                version: 2,
                capabilities: ["operation_ack", "event_cursor", "replay"],
                contractIDs: ["another-contract/1"]
            ),
            try control(
                version: 2,
                capabilities: ["operation_ack", "event_cursor", "replay"],
                contractIDs: []
            ),
        ] {
            var gate = MainRealtimeHandshakeGate()
            #expect(
                gate.evaluate(
                    control: rejected,
                    claimsConnectedEvent: true
                ) == .terminate
            )
            #expect(!gate.isEstablished)
            #expect(gate.isTerminal)
        }
    }

    @Test("main realtime rejects pre-handshake frames and duplicate connected")
    func mainRealtimeHandshakeOrderingIsTerminal() throws {
        let connectedData = try JSONSerialization.data(withJSONObject: [
            "event": "connected",
            "protocol_version": 2,
            "capabilities": ["operation_ack", "event_cursor", "replay"],
            "event_catalog_version": NexusBackendContract
                .webSocketEventCatalogVersion,
            "contract_ids": [NexusBackendContract.identifier],
        ])
        let connected = try #require(
            RealtimeServerControl.parse(frame: connectedData)
        )
        let replayData = try JSONSerialization.data(withJSONObject: [
            "event": "replay_complete",
            "from_cursor": 10,
            "next_cursor": 10,
            "latest_cursor": 10,
            "has_more": false,
            "reset_required": false,
        ])
        let replay = try #require(
            RealtimeServerControl.parse(frame: replayData)
        )

        var preHandshakeControl = MainRealtimeHandshakeGate()
        #expect(
            preHandshakeControl.evaluate(control: replay) == .terminate
        )

        var preHandshakeDurableOrCall = MainRealtimeHandshakeGate()
        #expect(
            preHandshakeDurableOrCall.evaluate(control: nil) == .terminate
        )

        var malformedConnected = MainRealtimeHandshakeGate()
        #expect(
            malformedConnected.evaluate(
                control: nil,
                claimsConnectedEvent: true
            ) == .terminate
        )

        var duplicate = MainRealtimeHandshakeGate()
        #expect(
            duplicate.evaluate(
                control: connected,
                claimsConnectedEvent: true
            ) == .acceptConnected
        )
        #expect(
            duplicate.evaluate(
                control: connected,
                claimsConnectedEvent: true
            ) == .terminate
        )
        #expect(duplicate.isTerminal)

        var established = MainRealtimeHandshakeGate()
        #expect(
            established.evaluate(
                control: connected,
                claimsConnectedEvent: true
            ) == .acceptConnected
        )
        #expect(established.evaluate(control: replay) == .forward)
    }

    @Test("durable operations remain gated across open, handshake and replay")
    func durableOperationTransmissionRequiresEveryReadinessBarrier() {
        #expect(MainRealtimeReplayCompletionGate.timeout == .seconds(15))
        #expect(MainRealtimeReplayCompletionGate.shouldTerminate(
            socketMatches: true,
            handshakeEstablished: true,
            awaitingReplayCompletion: true
        ))
        #expect(!MainRealtimeReplayCompletionGate.shouldTerminate(
            socketMatches: true,
            handshakeEstablished: true,
            awaitingReplayCompletion: false
        ))
        #expect(!MainRealtimeReplayCompletionGate.shouldTerminate(
            socketMatches: true,
            handshakeEstablished: true,
            awaitingReplayCompletion: true,
            timerIsCurrent: false
        ))
        for state in [
            (false, false, true),  // no socket
            (true, false, true),   // socket resumed; open/handshake suspended
            (true, true, true),    // connected v2; replay still applying
            (true, false, false),  // impossible/stale state still fails closed
        ] {
            #expect(!MainRealtimeOperationTransmissionPolicy.mayTransmit(
                socketAvailable: state.0,
                handshakeEstablished: state.1,
                awaitingReplayCompletion: state.2
            ))
        }
        #expect(MainRealtimeOperationTransmissionPolicy.mayTransmit(
            socketAvailable: true,
            handshakeEstablished: true,
            awaitingReplayCompletion: false
        ))
    }

    @Test("reconciled cursor resumes only on the reset-blocked ready socket")
    func reconciledCursorHandoffIsPhaseBound() {
        #expect(
            MainRealtimeReconciledCursorHandoffPolicy.action(
                transportConfigured: true,
                sessionMatches: true,
                socketAvailable: true,
                handshakeEstablished: true,
                awaitingReplayCompletion: true,
                resetObserved: true
            ) == .resumeCurrentSocket
        )

        let reconnectPhases = [
            (false, true, true, true),
            (true, false, true, true),
            (true, true, false, true),
            (true, true, true, false),
        ]
        for phase in reconnectPhases {
            #expect(
                MainRealtimeReconciledCursorHandoffPolicy.action(
                    transportConfigured: true,
                    sessionMatches: true,
                    socketAvailable: phase.0,
                    handshakeEstablished: phase.1,
                    awaitingReplayCompletion: phase.2,
                    resetObserved: phase.3
                ) == .reconnectTransport
            )
        }

        #expect(
            MainRealtimeReconciledCursorHandoffPolicy.action(
                transportConfigured: false,
                sessionMatches: false,
                socketAvailable: false,
                handshakeEstablished: false,
                awaitingReplayCompletion: false,
                resetObserved: false
            ) == .transportUnavailable
        )
        #expect(
            MainRealtimeReconciledCursorHandoffPolicy.action(
                transportConfigured: true,
                sessionMatches: false,
                socketAvailable: true,
                handshakeEstablished: true,
                awaitingReplayCompletion: true,
                resetObserved: true
            ) == .sessionMismatch
        )
    }

    @Test("main realtime URL carries only build metadata and the applied cursor")
    func mainRealtimeURLUsesAppliedCursorWithoutQueryToken() throws {
        let tokenURL = try #require(
            URL(
                string: "wss://api.nexus-corp.ru/ws/?token=must-not-survive"
            )
        )
        let initial = try #require(
            MainRealtimeURLBuilder.startURL(
                baseURL: tokenURL,
                build: "730",
                version: "2.1.0",
                cursor: 1_201
            )
        )
        let initialItems = try #require(
            URLComponents(url: initial, resolvingAgainstBaseURL: false)?
                .queryItems
        )
        #expect(initialItems.first { $0.name == "build" }?.value == "730")
        #expect(initialItems.first { $0.name == "version" }?.value == "2.1.0")
        #expect(initialItems.first { $0.name == "platform" }?.value == "ios")
        #expect(initialItems.first { $0.name == "cursor" }?.value == "1201")
        #expect(initialItems.contains { $0.name == "token" } == false)

        let reconnected = MainRealtimeURLBuilder.replacingCursor(
            in: initial,
            with: 1_302
        )
        let reconnectItems = try #require(
            URLComponents(url: reconnected, resolvingAgainstBaseURL: false)?
                .queryItems
        )
        #expect(reconnectItems.filter { $0.name == "cursor" }.count == 1)
        #expect(
            reconnectItems.first { $0.name == "cursor" }?.value == "1302"
        )

        let validWebSocketURL = try #require(
            URL(string: "wss://example.test/ws")
        )
        let invalidHTTPSURL = try #require(
            URL(string: "https://example.test/ws")
        )
        #expect(
            MainRealtimeURLBuilder.startURL(
                baseURL: validWebSocketURL,
                build: "730",
                version: "2.1.0",
                cursor: -1
            ) == nil
        )
        #expect(
            MainRealtimeURLBuilder.startURL(
                baseURL: invalidHTTPSURL,
                build: "730",
                version: "2.1.0",
                cursor: nil
            ) == nil
        )

        for rawURL in [
            "wss://user:password@example.test/ws",
            "wss://example.test/ws#fragment",
            "wss:///missing-host",
        ] {
            let unsafeURL = try #require(URL(string: rawURL))
            #expect(
                MainRealtimeURLBuilder.startURL(
                    baseURL: unsafeURL,
                    build: "730",
                    version: "2.1.0",
                    cursor: nil
                ) == nil
            )
        }
    }

    @Test("direct chat target resolves the other participant without guessing IDs")
    func outgoingTargetResolution() async throws {
        let client = FixtureHTTPClient(
            response: HTTPResponse(
                statusCode: 200,
                headers: [:],
                body: Data(
                    #"{"data":{"id":"chat/unsafe","type":"personal","title":"Анна","participant_ids":["ios-user","android-user"],"participants":[{"id":"android-user","display_name":"Анна Смирнова"},{"id":"ios-user","display_name":"Я"}]}}"#.utf8
                )
            )
        )
        let target = try await LiveOutgoingCallTargetResolver(client: client)
            .resolve(
                chatID: "chat/unsafe",
                currentUserID: "ios-user",
                accountID: AccountID("ios-user")
            )

        #expect(target.peerID == (try CallUserID("android-user")))
        #expect(target.displayName == "Анна Смирнова")
        #expect(target.chatID == "chat/unsafe")
        #expect(await client.lastRequest?.path == "/chats/chat%2Funsafe")
        #expect(await client.lastRequest?.requiresCurrentCredentialOnResponse == true)
        #expect(
            await client.lastRequest?.expectedAccountID
                == AccountID("ios-user")
        )
    }

    @Test("Only the requested personal chat with its exact owner and counterpart can supply a peer")
    func personalChatTargetEvidence() async throws {
        let chat = UUID().uuidString.lowercased()
        let owner = UUID().uuidString.lowercased()
        let peer = UUID().uuidString.lowercased()
        let other = UUID().uuidString.lowercased()
        let base: [String: Any] = ["id": chat, "type": "personal", "participant_ids": [owner, peer]]
        func resolve(_ row: [String: Any], requested: String) async throws -> OutgoingCallTarget {
            let client = FixtureHTTPClient(response: HTTPResponse(statusCode: 200, headers: [:],
                body: try JSONSerialization.data(withJSONObject: ["data": ["chat": row]])))
            return try await LiveOutgoingCallTargetResolver(client: client).resolve(
                chatID: chat, currentUserID: owner, accountID: AccountID(owner), matchingPeer: requested)
        }
        let accepted = try await resolve(base.merging(["type": "direct", "participants": [["user": ["id": peer]]]]) { _, rhs in rhs }, requested: peer)
        #expect(accepted.peerID == (try CallUserID(peer)))
        let badRows: [[String: Any]] = [
            ["id": other], ["chat_id": other], ["id": 123], ["type": "group"], ["kind": "channel"],
            ["participant_ids": [peer, other]], ["participant_ids": [owner, peer, other]],
            ["participant_ids": [owner, peer, peer]], ["participant_ids": [owner, peer, 12]],
            ["participantIds": [owner, other]], ["participants": [["id": other]]],
            ["participants": [["id": peer, "user": ["id": other]]]],
        ]
        for change in badRows {
            await #expect(throws: (any Error).self) { _ = try await resolve(base.merging(change) { _, rhs in rhs }, requested: peer) }
        }
        await #expect(throws: OutgoingCallTargetError.peerNotFound) { _ = try await resolve(base, requested: other) }
    }

    @Test("direct chat target rejects a mismatched account before transport")
    func outgoingTargetRejectsMismatchedAccountOwner() async throws {
        let client = FixtureHTTPClient(
            response: HTTPResponse(statusCode: 200, headers: [:], body: Data())
        )
        let resolver = LiveOutgoingCallTargetResolver(client: client)

        await #expect(
            throws: OutgoingCallTargetError.accountOwnershipMismatch
        ) {
            _ = try await resolver.resolve(
                chatID: "chat-1",
                currentUserID: "ios-user",
                accountID: AccountID("another-account")
            )
        }
        #expect(await client.lastRequest == nil)
    }

    @Test("outgoing REST start includes the offer and ICE endpoint accepts aliases")
    func outgoingRESTContracts() async throws {
        let peer = try CallUserID("android-user")
        let offer = CallSessionDescription(
            type: .offer,
            sdp: try CallSensitiveString("v=0\r\no=ios-offer")
        )
        let operationID = try #require(CallOperationID(
            rawValue: "call-start-operation-1"
        ))
        let request = try CallRESTContract.start(
            build: "42",
            body: CallStartBody(
                peerID: peer,
                mediaType: .video,
                chatID: "chat-1",
                offer: offer,
                clientOperationID: operationID
            )
        )
        let decodedBody = try jsonObject(request.body)
        let body = try #require(decodedBody)
        #expect(request.path == "/api/calls/start")
        #expect(body["to_user_id"] as? String == "android-user")
        #expect(body["call_type"] as? String == "video")
        #expect(body["chat_id"] as? String == "chat-1")
        #expect(body["offer_sdp"] as? String == "v=0\r\no=ios-offer")
        #expect(body["offer_type"] as? String == "offer")
        #expect(body["idempotency_key"] as? String == operationID.rawValue)
        #expect(request.headers["Idempotency-Key"] == operationID.rawValue)
        #expect(request.headers["X-Nexus-App-Build"] == "42")
        let lookup = CallRESTContract.startOperation(
            build: "42",
            clientOperationID: operationID
        )
        #expect(lookup.method == .get)
        #expect(
            lookup.path
                == "/api/calls/operations/call-start-operation-1"
        )
        #expect(lookup.headers == ["X-Nexus-App-Build": "42"])
        #expect(lookup.body == nil)

        let client = FixtureHTTPClient(
            response: HTTPResponse(
                statusCode: 200,
                headers: [:],
                body: Data(
                    #"{"iceServers":[{"url":"turn:turn.nexus.test:3478","user":"ios","password":"TURN_SECRET"}],"ttl":3600}"#.utf8
                )
            )
        )
        let servers = try await LiveCallRESTService(
            client: client,
            accountID: AccountID("ios-user")
        ).iceServers()
        #expect(servers.first?.urls == ["turn:turn.nexus.test:3478"])
        #expect(servers.first?.username == "ios")
        #expect(
            servers.first?.credential?.withUnsafeValue { $0 } == "TURN_SECRET"
        )
    }

    @Test("ICE endpoint requires at least one authenticated TURN relay")
    func iceEndpointRejectsSTUNOnlyAndAcceptsAuthenticatedTURN() async throws {
        let stunOnly = FixtureHTTPClient(response: HTTPResponse(
            statusCode: 200,
            headers: [:],
            body: Data(
                #"{"ice_servers":[{"urls":["stun:stun.nexus.test:3478"]}]}"#.utf8
            )
        ))
        await #expect(throws: CallServerError.invalidResponse) {
            _ = try await LiveCallRESTService(
                client: stunOnly,
                accountID: AccountID("turn-owner")
            ).iceServers()
        }

        let authenticatedTURN = FixtureHTTPClient(response: HTTPResponse(
            statusCode: 200,
            headers: [:],
            body: Data(
                #"{"ice_servers":[{"urls":["stun:stun.nexus.test:3478","turns:turn.nexus.test:5349"],"username":"turn-owner","credential":"TURN_SECRET"}]}"#.utf8
            )
        ))
        let servers = try await LiveCallRESTService(
            client: authenticatedTURN,
            accountID: AccountID("turn-owner")
        ).iceServers()
        #expect(servers.count == 1)
        #expect(servers[0].urls.contains("turns:turn.nexus.test:5349"))
        #expect(servers[0].username == "turn-owner")
        #expect(
            servers[0].credential?.withUnsafeValue { $0 } == "TURN_SECRET"
        )
    }

    @Test("lost call-start response is recovered by the same operation ID")
    func callStartLostResponseRecovery() async throws {
        let operationID = try #require(CallOperationID(
            rawValue: "call-start-recovery-1"
        ))
        let peerID = try CallUserID("peer-recovery")
        let startBody = CallStartBody(
            peerID: peerID,
            mediaType: .audio,
            chatID: "chat-recovery",
            offer: CallSessionDescription(
                type: .offer,
                sdp: try CallSensitiveString("v=0\r\no=recovery-offer")
            ),
            clientOperationID: operationID
        )
        let client = LostCallStartResponseHTTPClient(
            lookupResponse: HTTPResponse(
                statusCode: 200,
                headers: [
                    NexusBackendContract.headerName:
                        NexusBackendContract.identifier,
                ],
                body: Data(
                    #"{"call_id":"recovered-call","to_user_id":"peer-recovery","call_type":"audio","status":"initiated","started_at":"2026-08-15T12:00:00Z","expires_at":"2026-08-15T12:01:00Z","revision":1,"idempotent":true,"trace_id":"call.trace_123456"}"#.utf8
                )
            )
        )
        let service = LiveCallRESTService(
            client: client,
            accountID: AccountID("recovery-owner"),
            build: "recovery-build"
        )

        let response = try await service.start(body: startBody)

        #expect(response.callID == (try CallID("recovered-call")))
        #expect(response.peerID == peerID)
        #expect(response.mediaType == .audio)
        #expect(response.idempotent == true)
        let requests = await client.requests
        #expect(requests.count == 2)
        #expect(requests[0].method == .post)
        #expect(requests[0].path == "/calls/start")
        #expect(
            requests[0].headers["Idempotency-Key"]
                == operationID.rawValue
        )
        let originalBody = try #require(requests[0].body)
        let originalJSON = try #require(
            JSONSerialization.jsonObject(with: originalBody) as? [String: Any]
        )
        #expect(
            originalJSON["idempotency_key"] as? String
                == operationID.rawValue
        )
        #expect(requests[1].method == .get)
        #expect(
            requests[1].path
                == "/calls/operations/call-start-recovery-1"
        )
        #expect(requests.allSatisfy {
            $0.expectedAccountID == AccountID("recovery-owner")
        })
    }

    @Test("live REST setup decodes explicit snake_case SDP, ICE, and TURN fields")
    func liveRESTSetupFixture() async throws {
        let response = HTTPResponse(
            statusCode: 200,
            headers: [:],
            body: Data(
                #"""
                {
                  "status": "ringing",
                  "terminal": false,
                  "offer_sdp": "v=0\r\no=android-offer",
                  "offer_type": "offer",
                  "answer_sdp": "v=0\r\no=ios-answer",
                  "remote_ice_candidates": [
                    {
                      "candidate": "candidate:1 1 UDP 2122260223 192.0.2.1 54321 typ host",
                      "sdpMid": "audio",
                      "sdpMLineIndex": 0
                    }
                  ],
                  "ice_servers": [
                    {
                      "urls": ["turn:turn.nexus.test:3478"],
                      "username": "ios-user",
                      "credential": "TURN_SECRET"
                    }
                  ]
                }
                """#.utf8
            )
        )
        let client = FixtureHTTPClient(response: response)
        let service = LiveCallRESTService(
            client: client,
            accountID: AccountID("ios-user"),
            build: "fixture-build"
        )

        let snapshot = try await service.setup(callID: try CallID("call-fixture"))

        #expect(snapshot.status == .ringing)
        #expect(snapshot.terminal == false)
        #expect(snapshot.offer?.sdp.withUnsafeValue { $0 } == "v=0\r\no=android-offer")
        #expect(snapshot.answer?.sdp.withUnsafeValue { $0 } == "v=0\r\no=ios-answer")
        #expect(snapshot.remoteICECandidates.count == 1)
        #expect(snapshot.remoteICECandidates.first?.sdpMid == "audio")
        #expect(snapshot.remoteICECandidates.first?.sdpMLineIndex == 0)
        #expect(snapshot.iceServers.first?.urls == ["turn:turn.nexus.test:3478"])
        #expect(snapshot.iceServers.first?.username == "ios-user")
        #expect(
            snapshot.iceServers.first?.credential?.withUnsafeValue { $0 }
                == "TURN_SECRET"
        )

        let request = await client.lastRequest
        #expect(request?.method == .get)
        #expect(request?.path == "/calls/call-fixture/setup")
        #expect(request?.headers["X-Nexus-App-Build"] == "fixture-build")
    }

    @Test("live REST setup decodes canonical nested SDP and ICE envelopes")
    func liveRESTCanonicalNestedSetupFixture() async throws {
        let response = HTTPResponse(
            statusCode: 200,
            headers: [:],
            body: Data(
                #"{"status":"ringing","terminal":false,"offer":{"sdp":"NESTED_OFFER","type":"offer"},"answer":{"sdp":"NESTED_ANSWER","type":"answer"},"ice":[{"from":"android-user","candidate":{"candidate":"candidate:nested","sdpMid":"0","sdpMLineIndex":0}}]}"#.utf8
            )
        )
        let service = LiveCallRESTService(
            client: FixtureHTTPClient(response: response),
            accountID: AccountID("ios-user")
        )

        let snapshot = try await service.setup(callID: try CallID("call-nested"))

        #expect(snapshot.offer?.sdp.withUnsafeValue { $0 } == "NESTED_OFFER")
        #expect(snapshot.answer?.sdp.withUnsafeValue { $0 } == "NESTED_ANSWER")
        #expect(snapshot.remoteICECandidates.count == 1)
        #expect(
            snapshot.remoteICECandidates.first?.candidate.withUnsafeValue { $0 }
                == "candidate:nested"
        )
    }

    @Test("live REST answer decodes snake_case metadata and epoch milliseconds")
    func liveRESTAnswerFixture() async throws {
        let response = HTTPResponse(
            statusCode: 200,
            headers: [:],
            body: Data(
                #"""
                {
                  "status": "active",
                  "accepted_at": 1700000000123,
                  "answer_from_user_id": "ios-user",
                  "answer_sdp": "v=0\r\no=ios-answer"
                }
                """#.utf8
            )
        )
        let client = FixtureHTTPClient(response: response)
        let service = LiveCallRESTService(
            client: client,
            accountID: AccountID("ios-user"),
            build: "fixture-build"
        )

        let answer = try await service.answer(
            callID: try CallID("call-fixture"),
            body: CallAnswerBody(
                sdp: try CallSensitiveString("v=0\r\no=local-answer"),
                video: false
            )
        )

        #expect(answer.status == .active)
        #expect(answer.answerFromUserID == (try CallUserID("ios-user")))
        #expect(answer.answerSDPPresent == true)
        #expect(
            abs((answer.acceptedAt?.timeIntervalSince1970 ?? 0) - 1_700_000_000.123)
                < 0.001
        )

        let request = await client.lastRequest
        #expect(request?.method == .post)
        #expect(request?.path == "/calls/call-fixture/answer")
        #expect(request?.allowsAuthenticationRetry == true)
    }

    @Test("live REST preserves every call request while binding authenticated routes to one account")
    func liveRESTBindsAuthenticatedRoutesToImmutableAccount() async throws {
        let owner = AccountID("owner-a")
        let client = AccountGateCallHTTPClient(activeAccountID: owner)
        let service = LiveCallRESTService(
            client: client,
            accountID: owner,
            build: "security-build"
        )
        let callID = try CallID("call-owner")
        let startBody = CallStartBody(
            peerID: try CallUserID("peer-owner"),
            mediaType: .video,
            chatID: "chat-owner",
            offer: CallSessionDescription(
                type: .offer,
                sdp: try CallSensitiveString("v=0\r\no=owner-offer")
            )
        )
        let answerBody = CallAnswerBody(
            sdp: try CallSensitiveString("v=0\r\no=owner-answer"),
            video: true
        )
        let iceBody = CallICEBody(candidate: try iceCandidate("owner"))
        let nativeDeliveredBody = CallNativeDeliveredBody(
            deliverySecret: try CallSensitiveString("DELIVERY_OWNER")
        )
        let nativeRejectBody = CallNativeRejectBody(
            deliverySecret: try CallSensitiveString("REJECT_OWNER")
        )

        _ = try await service.start(body: startBody)
        _ = try await service.iceServers()
        try await service.delivered(callID: callID, body: CallDeliveredBody())
        try await service.nativeDelivered(
            callID: callID,
            body: nativeDeliveredBody
        )
        _ = try await service.answer(callID: callID, body: answerBody)
        try await service.sendICE(callID: callID, body: iceBody)
        try await service.hangup(callID: callID)
        try await service.reject(callID: callID)
        try await service.nativeReject(callID: callID, body: nativeRejectBody)
        _ = try await service.setup(callID: callID)

        let expected = [
            try CallRESTContract.start(build: "security-build", body: startBody),
            CallRESTContract.iceServers(build: "security-build"),
            try CallRESTContract.delivered(
                callID: callID,
                build: "security-build"
            ),
            try CallRESTContract.nativeDelivered(
                callID: callID,
                build: "security-build",
                deliverySecret: nativeDeliveredBody.deliverySecret
            ),
            try CallRESTContract.answer(
                callID: callID,
                build: "security-build",
                body: answerBody
            ),
            try CallRESTContract.ice(
                callID: callID,
                build: "security-build",
                candidate: iceBody.candidate
            ),
            CallRESTContract.hangup(callID: callID, build: "security-build"),
            CallRESTContract.reject(callID: callID, build: "security-build"),
            try CallRESTContract.nativeReject(
                callID: callID,
                build: "security-build",
                deliverySecret: nativeRejectBody.deliverySecret
            ),
            CallRESTContract.setup(callID: callID, build: "security-build"),
        ]
        let transported = await client.transportedRequests
        #expect(transported.count == expected.count)

        for (request, contract) in zip(transported, expected) {
            #expect(request.method.rawValue == contract.method.rawValue)
            #expect(request.path == String(contract.path.dropFirst(4)))
            #expect(request.query.isEmpty)
            #expect(request.headers == contract.headers)
            #expect(request.body == contract.body)
            #expect(request.fileBody == nil)
            #expect(
                request.requiresAuthentication == contract.requiresAccessToken
            )
            #expect(
                request.allowsAuthenticationRetry
                    == contract.requiresAccessToken
            )
            #expect(
                request.expectedAccountID
                    == (contract.requiresAccessToken ? owner : nil)
            )
            #expect(request.timeout == .seconds(30))
        }
    }

    @Test("stale live REST owner is rejected by the account gate before transport")
    func staleLiveRESTOwnerFailsClosedBeforeTransport() async throws {
        let originalOwner = AccountID("owner-a")
        let client = AccountGateCallHTTPClient(activeAccountID: originalOwner)
        let service = LiveCallRESTService(
            client: client,
            accountID: originalOwner,
            build: "security-build"
        )
        await client.switchActiveAccount(to: AccountID("owner-b"))

        await #expect(throws: CallServerError.transport) {
            try await service.hangup(callID: try CallID("stale-call"))
        }

        let inspected = await client.inspectedRequests
        #expect(inspected.count == 1)
        #expect(inspected.first?.expectedAccountID == originalOwner)
        #expect(await client.transportedRequests.isEmpty)
    }

    @Test("call REST router replaces owners rapidly and fails closed while inactive")
    func callRESTRouterHandlesRapidAccountSwitches() async throws {
        let firstOwner = AccountID("owner-a")
        let secondOwner = AccountID("owner-b")
        let client = AccountGateCallHTTPClient(activeAccountID: firstOwner)
        let router = AccountBoundCallRESTRouter(
            client: client,
            build: "security-build"
        )

        for index in 0..<20 {
            let owner = index.isMultiple(of: 2) ? firstOwner : secondOwner
            await client.switchActiveAccount(to: owner)
            await router.activate(accountID: owner)
            try await router.hangup(callID: try CallID("switch-\(index)"))
        }

        let switchedRequests = await client.transportedRequests
        #expect(switchedRequests.count == 20)
        for (index, request) in switchedRequests.enumerated() {
            let owner = index.isMultiple(of: 2) ? firstOwner : secondOwner
            #expect(request.expectedAccountID == owner)
            #expect(request.requiresAuthentication)
        }

        await router.deactivate()
        let inspectedBeforeInactiveCall = await client.inspectedRequests.count
        await #expect(throws: CallServerError.unauthenticated) {
            try await router.reject(callID: try CallID("inactive-call"))
        }
        #expect(
            await client.inspectedRequests.count == inspectedBeforeInactiveCall
        )

        try await router.nativeDelivered(
            callID: try CallID("cold-push-call"),
            body: CallNativeDeliveredBody(
                deliverySecret: try CallSensitiveString("COLD_PUSH_SECRET")
            )
        )
        let nativeRequest = await client.transportedRequests.last
        #expect(nativeRequest?.path == "/calls/cold-push-call/native-delivered")
        #expect(nativeRequest?.requiresAuthentication == false)
        #expect(nativeRequest?.allowsAuthenticationRetry == false)
        #expect(nativeRequest?.expectedAccountID == nil)
    }

    @Test("incoming aliases decode, expiry is strict, and sensitive values redact")
    func incomingPayloadAndRedaction() throws {
        let data = Data(
            #"{"call_id":"call-1","caller_id":"user-2","offer_sdp":"SECRET_OFFER","offer_type":"offer","video":"true","call_delivery_secret":"DELIVERY_SECRET","expires_at":"2030-01-01T00:00:00.123Z"}"#.utf8
        )
        let payload = try JSONDecoder().decode(IncomingCallPayload.self, from: data)

        #expect(payload.callID.rawValue == "call-1")
        #expect(payload.callerID.rawValue == "user-2")
        #expect(payload.mediaType == .video)
        #expect(payload.offer != nil)
        #expect(String(reflecting: payload).contains("SECRET_OFFER") == false)
        #expect(String(reflecting: payload).contains("DELIVERY_SECRET") == false)
        #expect(String(reflecting: payload.offer).contains("SECRET_OFFER") == false)
    }

    @Test("PushKit payload without SDP remains valid for setup recovery")
    func pushKitPayloadWithoutOffer() throws {
        let data = Data(
            #"{"call_id":"call-push","caller_id":"user-2","call_type":"audio","offer_available":true,"delivery_secret":"SECRET","expires_at":"2030-01-01T00:00:00Z"}"#.utf8
        )
        let payload = try JSONDecoder().decode(IncomingCallPayload.self, from: data)

        #expect(payload.offer == nil)
        #expect(payload.callID == (try CallID("call-push")))
        #expect(payload.mediaType == .audio)
    }

    @Test("REST builders preserve exact endpoint and JSON field names")
    func exactRESTContracts() throws {
        let callID = try CallID("call/unsafe")
        let sdp = try CallSensitiveString("v=0\r\nSECRET")
        let candidate = CallICECandidate(
            candidate: try CallSensitiveString("candidate:SECRET"),
            sdpMid: "audio",
            sdpMLineIndex: 0
        )

        let delivered = try CallRESTContract.delivered(callID: callID, build: "42")
        #expect(delivered.path == "/api/calls/call%2Funsafe/delivered")
        #expect(delivered.headers["X-Nexus-App-Build"] == "42")
        #expect(delivered.requiresAccessToken)
        let decodedDelivered = try jsonObject(delivered.body)
        let deliveredJSON = try #require(decodedDelivered)
        #expect(deliveredJSON["source"] as? String == "ios_callkit")
        #expect(deliveredJSON["displayed"] as? Bool == true)
        #expect(deliveredJSON["surface"] as? String == "callkit")

        let nativeDelivered = try CallRESTContract.nativeDelivered(
            callID: callID,
            build: "42",
            deliverySecret: try CallSensitiveString("DELIVERY_SECRET")
        )
        let decodedNativeDelivered = try jsonObject(nativeDelivered.body)
        let nativeDeliveredJSON = try #require(decodedNativeDelivered)
        #expect(nativeDelivered.requiresAccessToken == false)
        #expect(nativeDeliveredJSON["source"] as? String == "ios_pushkit")
        #expect(nativeDeliveredJSON["delivery_secret"] as? String == "DELIVERY_SECRET")

        let answer = try CallRESTContract.answer(
            callID: callID,
            build: "42",
            body: CallAnswerBody(sdp: sdp, video: false)
        )
        #expect(answer.path == "/api/calls/call%2Funsafe/answer")
        let decodedAnswer = try jsonObject(answer.body)
        let answerJSON = try #require(decodedAnswer)
        #expect(Set(answerJSON.keys) == Set(["sdp", "type", "video"]))
        #expect(answerJSON["sdp"] as? String == "v=0\r\nSECRET")
        #expect(answerJSON["type"] as? String == "answer")
        #expect(answerJSON["answerSdp"] == nil)

        let ice = try CallRESTContract.ice(
            callID: callID,
            build: "42",
            candidate: candidate
        )
        let decodedICE = try jsonObject(ice.body)
        let iceJSON = try #require(decodedICE)
        let nested = try #require(iceJSON["candidate"] as? [String: Any])
        #expect(Set(nested.keys) == Set(["candidate", "sdpMid", "sdpMLineIndex"]))
        #expect(nested["sdpMid"] as? String == "audio")
        #expect(nested["sdp_mid"] == nil)

        let setup = CallRESTContract.setup(callID: callID, build: "42")
        #expect(setup.method == .get)
        #expect(setup.path == "/api/calls/call%2Funsafe/setup")
        #expect(setup.body == nil)
    }

    @Test("signaling answer and ICE use the only allowed event shapes")
    func exactSignalingContracts() throws {
        let callID = try CallID("call-1")
        let peer = try CallUserID("user-1")
        let answer = CallSignalingOutboundEvent.answer(
            to: peer,
            callID: callID,
            sdp: try CallSensitiveString("ANSWER_SECRET"),
            video: false
        )
        let answerJSON = try jsonObject(JSONEncoder().encode(answer))
        #expect(answerJSON?["event"] as? String == "answer")
        #expect(answerJSON?["sdp"] as? String == "ANSWER_SECRET")
        #expect(answerJSON?["type"] as? String == "answer")
        #expect(answerJSON?["answerSdp"] == nil)
        #expect(answerJSON?["accepted"] == nil)

        let ice = CallSignalingOutboundEvent.ice(
            to: peer,
            callID: callID,
            candidate: CallICECandidate(
                candidate: try CallSensitiveString("ICE_SECRET"),
                sdpMid: "0",
                sdpMLineIndex: 0
            )
        )
        let encodedICE = try JSONEncoder().encode(ice)
        let decodedICE = try jsonObject(encodedICE)
        let iceJSON = try #require(decodedICE)
        let nested = try #require(iceJSON["candidate"] as? [String: Any])
        #expect(iceJSON["event"] as? String == "ice")
        #expect(nested["candidate"] as? String == "ICE_SECRET")
        #expect(nested["sdpMid"] as? String == "0")
        #expect(nested["sdpMLineIndex"] as? Int == 0)
        #expect(String(reflecting: ice).contains("ICE_SECRET") == false)
    }

    @Test("canonical WebSocket incoming_call can surface CallKit with or without inline SDP")
    func canonicalIncomingCallEvent() throws {
        for inlineOffer in [false, true] {
            var object: [String: Any] = [
                "event": "incoming_call",
                "call_id": "call-ws",
                "from": "android-user",
                "call_type": "video",
                "expires_at": "2030-01-01T00:00:00.123Z",
            ]
            if inlineOffer { object["offer_sdp"] = "WS_OFFER" }
            let data = try JSONSerialization.data(withJSONObject: object)
            let event = try JSONDecoder().decode(
                CallSignalingInboundEvent.self,
                from: data
            )
            let payload = try #require(event.incomingPayload)

            #expect(payload.callID == (try CallID("call-ws")))
            #expect(payload.callerID == (try CallUserID("android-user")))
            #expect(payload.mediaType == .video)
            #expect((payload.offer != nil) == inlineOffer)
        }
    }

    @Test("wire status is a string and SDP/ICE limits fail closed")
    func wireLimits() throws {
        let active = try JSONDecoder().decode(
            CallServerStatus.self,
            from: Data(#""active""#.utf8)
        )
        #expect(active == .active)
        let callID = try CallID("call")
        let oversizedSDP = try CallSensitiveString(
            String(repeating: "s", count: CallPayloadLimits.maximumSDPBytes + 1)
        )
        #expect(throws: CallWireError.sdpTooLarge) {
            try CallRESTContract.answer(
                callID: callID,
                build: "1",
                body: CallAnswerBody(sdp: oversizedSDP, video: false)
            )
        }
        let oversizedICE = CallICECandidate(
            candidate: try CallSensitiveString(
                String(repeating: "i", count: CallPayloadLimits.maximumICECandidateBytes + 1)
            ),
            sdpMid: "0",
            sdpMLineIndex: 0
        )
        #expect(throws: CallWireError.iceCandidateTooLarge) {
            try CallRESTContract.ice(
                callID: callID,
                build: "1",
                candidate: oversizedICE
            )
        }
        #expect(
            CallServerError.conflict(code: "call_not_ringing")
                .isTerminalStateRace
        )
        #expect(
            CallServerError.conflict(code: "call_state_changed")
                .isTerminalStateRace
        )
        #expect(
            VoIPPushTokenContract.accepts(
                String(repeating: "a", count: VoIPPushTokenContract.minimumBytes)
            )
        )
        #expect(
            VoIPPushTokenContract.accepts(
                String(repeating: "b", count: VoIPPushTokenContract.maximumBytes)
            )
        )
        #expect(!VoIPPushTokenContract.accepts("too-short"))
        #expect(
            !VoIPPushTokenContract.accepts(
                String(
                    repeating: "c",
                    count: VoIPPushTokenContract.maximumBytes + 1
                )
            )
        )
    }

    @Test("one socket is retained per user session, pings pong, queue stays bounded")
    func signalingSessionOwnershipAndQueue() async throws {
        let transport = FakeTransport()
        let session = CallSignalingSession(transport: transport)
        let token = try CallSensitiveString("ACCESS_TOKEN_SECRET")
        let endpoint = try #require(
            URL(string: "wss://api.nexus-corp.ru/api/calls/signal")
        )
        let configuration = try CallSignalingConfiguration(
            endpointURL: endpoint,
            build: "42",
            version: "1.2.3",
            sessionID: "account-1",
            accessToken: token
        )

        try await session.start(configuration: configuration)
        try await session.start(configuration: configuration)
        #expect(await transport.connectCount == 1)
        #expect(await transport.disconnectCount == 0)
        #expect(configuration.subprotocols == ["nexus.auth", "ACCESS_TOKEN_SECRET"])
        #expect(configuration.url.absoluteString.contains("platform=ios"))
        #expect(String(reflecting: configuration).contains("ACCESS_TOKEN_SECRET") == false)

        try await session.receivedPing(Data([1, 2, 3]))
        #expect(await transport.pongCount == 1)

        let other = try CallSignalingConfiguration(
            endpointURL: endpoint,
            build: "42",
            version: "1.2.3",
            sessionID: "account-2",
            accessToken: token
        )
        await #expect(throws: CallSignalingSessionError.differentSessionAlreadyActive) {
            try await session.start(configuration: other)
        }

        await session.markDisconnected()
        let peer = try CallUserID("peer")
        let callID = try CallID("call")
        for index in 0..<CallSignalingSession.maximumQueuedEvents {
            try await session.send(
                .ice(
                    to: peer,
                    callID: callID,
                    candidate: CallICECandidate(
                        candidate: try CallSensitiveString("candidate-\(index)"),
                        sdpMid: "0",
                        sdpMLineIndex: Int32(index)
                    )
                )
            )
        }
        let (_, fullCount) = await session.snapshot()
        #expect(fullCount == 256)
        try await session.send(.hangup(to: peer, callID: callID))
        let (_, prioritizedCount) = await session.snapshot()
        #expect(prioritizedCount == 256)
    }

    @Test("signaling generation rejects an access token returned after logout")
    func signalingGenerationRejectsTokenAfterDisconnect() async throws {
        let provider = SuspendedCallAccessTokenProvider()
        let factory = CallWebSocketFactoryRecorder(sockets: [])
        let transport = URLSessionCallSignalingTransport(
            webSocketFactory: { url, protocols in
                factory.make(url: url, protocols: protocols)
            },
            accessTokenProvider: { sessionID in
                await provider.provide(for: sessionID)
            },
            inboundHandler: { _ in }
        )
        let configuration = try CallSignalingConfiguration(
            endpointURL: #require(
                URL(string: "wss://signal.example.test/calls")
            ),
            build: "42",
            version: "1.2.3",
            sessionID: "account-old",
            accessToken: try CallSensitiveString("STALE_TOKEN")
        )

        let connect = Task {
            do {
                try await transport.connect(configuration: configuration)
                return true
            } catch {
                return false
            }
        }
        await provider.waitUntilRequested()
        await transport.disconnect()
        await provider.release(
            try CallSensitiveString("TOKEN_RETURNED_AFTER_LOGOUT")
        )

        #expect(await connect.value == false)
        #expect(factory.creationCount == 0)
    }

    @Test("signaling generation drops an old socket receive after replacement")
    func signalingGenerationDropsOldSocketReceive() async throws {
        let oldSocket = ManualCallSignalingWebSocket()
        let newSocket = ManualCallSignalingWebSocket()
        let factory = CallWebSocketFactoryRecorder(
            sockets: [oldSocket, newSocket]
        )
        let inbound = CallInboundEventRecorder()
        let transport = URLSessionCallSignalingTransport(
            webSocketFactory: { url, protocols in
                factory.make(url: url, protocols: protocols)
            },
            inboundHandler: { event in
                await inbound.append(event)
            }
        )
        let endpoint = try #require(
            URL(string: "wss://signal.example.test/calls")
        )
        let token = try CallSensitiveString("ACCESS_TOKEN")
        let oldConfiguration = try CallSignalingConfiguration(
            endpointURL: endpoint,
            build: "42",
            version: "1.2.3",
            sessionID: "account-old",
            accessToken: token
        )
        let newConfiguration = try CallSignalingConfiguration(
            endpointURL: endpoint,
            build: "42",
            version: "1.2.3",
            sessionID: "account-new",
            accessToken: token
        )

        try await transport.connect(configuration: oldConfiguration)
        await oldSocket.waitUntilReceiving()
        await transport.disconnect()
        try await transport.connect(configuration: newConfiguration)
        await newSocket.waitUntilReceiving()

        await oldSocket.deliver(
            .string(#"{"event":"hangup","call_id":"old-call"}"#)
        )
        await newSocket.deliver(
            .string(#"{"event":"hangup","call_id":"new-call"}"#)
        )
        #expect(
            await eventually {
                await inbound.callIDs == ["new-call"]
            }
        )

        await transport.disconnect()
        await newSocket.failPendingReceive()
        #expect(await inbound.callIDs == ["new-call"])
    }

    @Test("call socket close 4006 latches update before disconnect callback")
    func callSocketClose4006LatchesBeforeCallback() async throws {
        let socket = ManualCallSignalingWebSocket()
        let factory = CallWebSocketFactoryRecorder(sockets: [socket])
        let relay = MandatoryUpdateRelay()
        let disconnects = CallDisconnectRecorder()
        let transport = URLSessionCallSignalingTransport(
            webSocketFactory: { url, protocols in
                factory.make(url: url, protocols: protocols)
            },
            mandatoryUpdateRelay: relay,
            inboundHandler: { _ in },
            disconnectHandler: { reason in
                await disconnects.append(
                    reason: reason,
                    updateWasLatched: relay.isLatched
                )
            }
        )
        let configuration = try CallSignalingConfiguration(
            endpointURL: #require(
                URL(string: "wss://signal.example.test/calls")
            ),
            build: "42",
            version: "1.2.3",
            sessionID: "account",
            accessToken: try CallSensitiveString("ACCESS_TOKEN")
        )

        try await transport.connect(configuration: configuration)
        await socket.waitUntilReceiving()
        let updateRequired = try #require(
            URLSessionWebSocketTask.CloseCode(rawValue: 4_006)
        )
        await socket.failPendingReceive(
            closeCode: updateRequired
        )

        #expect(
            await eventually {
                await disconnects.count == 1
            }
        )
        #expect(relay.requirement?.source == .webSocketClose4006)
        #expect(await disconnects.shouldReconnectValues == [false])
        #expect(await disconnects.reasons == [.updateRequired])
        #expect(await disconnects.updateLatchValues == [true])
    }

    @Test("signaling session ignores an old start completion after replacement")
    func signalingSessionGenerationRejectsStaleStart() async throws {
        let transport = SuspendedFirstConnectTransport()
        let session = CallSignalingSession(transport: transport)
        let endpoint = try #require(
            URL(string: "wss://signal.example.test/calls")
        )
        let token = try CallSensitiveString("ACCESS_TOKEN")
        let oldConfiguration = try CallSignalingConfiguration(
            endpointURL: endpoint,
            build: "42",
            version: "1.2.3",
            sessionID: "account-old",
            accessToken: token
        )
        let newConfiguration = try CallSignalingConfiguration(
            endpointURL: endpoint,
            build: "42",
            version: "1.2.3",
            sessionID: "account-new",
            accessToken: token
        )

        let staleStart = Task {
            do {
                try await session.start(configuration: oldConfiguration)
                return true
            } catch {
                return false
            }
        }
        await transport.waitUntilFirstConnectIsSuspended()
        await session.stop()
        try await session.start(configuration: newConfiguration)
        await transport.releaseFirstConnect()

        #expect(await staleStart.value == false)
        let (state, queued) = await session.snapshot()
        #expect(state == .connected)
        #expect(queued == 0)
        #expect(await transport.connectCount == 2)
    }

    @Test("signaling session never requeues a stale send into a new account")
    func signalingSessionGenerationRejectsStaleSendFailure() async throws {
        let transport = SuspendedFirstSendTransport()
        let session = CallSignalingSession(transport: transport)
        let endpoint = try #require(
            URL(string: "wss://signal.example.test/calls")
        )
        let token = try CallSensitiveString("ACCESS_TOKEN")
        let oldConfiguration = try CallSignalingConfiguration(
            endpointURL: endpoint,
            build: "42",
            version: "1.2.3",
            sessionID: "account-old",
            accessToken: token
        )
        let newConfiguration = try CallSignalingConfiguration(
            endpointURL: endpoint,
            build: "42",
            version: "1.2.3",
            sessionID: "account-new",
            accessToken: token
        )
        let peer = try CallUserID("peer")
        let oldEvent = CallSignalingOutboundEvent.hangup(
            to: peer,
            callID: try CallID("old-call")
        )
        let newEvent = CallSignalingOutboundEvent.hangup(
            to: peer,
            callID: try CallID("new-call")
        )

        try await session.start(configuration: oldConfiguration)
        let staleSend = Task {
            do {
                try await session.send(oldEvent)
                return true
            } catch {
                return false
            }
        }
        await transport.waitUntilFirstSendIsSuspended()
        await session.stop()
        try await session.start(configuration: newConfiguration)
        await transport.failFirstSend()

        #expect(await staleSend.value == false)
        var (state, queued) = await session.snapshot()
        #expect(state == .connected)
        #expect(queued == 0)

        try await session.send(newEvent)
        (state, queued) = await session.snapshot()
        #expect(state == .connected)
        #expect(queued == 0)
        #expect(await transport.successfulEvents == [newEvent])
    }

    @Test("signaling session stale flush cannot restore an old account event")
    func signalingSessionGenerationRejectsStaleFlushFailure() async throws {
        let transport = SuspendedFirstSendTransport()
        let session = CallSignalingSession(transport: transport)
        let endpoint = try #require(
            URL(string: "wss://signal.example.test/calls")
        )
        let token = try CallSensitiveString("ACCESS_TOKEN")
        let oldConfiguration = try CallSignalingConfiguration(
            endpointURL: endpoint,
            build: "42",
            version: "1.2.3",
            sessionID: "account-old",
            accessToken: token
        )
        let newConfiguration = try CallSignalingConfiguration(
            endpointURL: endpoint,
            build: "42",
            version: "1.2.3",
            sessionID: "account-new",
            accessToken: token
        )
        let oldEvent = CallSignalingOutboundEvent.reject(
            to: try CallUserID("peer"),
            callID: try CallID("old-call")
        )

        try await session.start(configuration: oldConfiguration)
        await session.markDisconnected()
        try await session.send(oldEvent)
        let staleReconnect = Task {
            do {
                try await session.reconnect()
                return true
            } catch {
                return false
            }
        }
        await transport.waitUntilFirstSendIsSuspended()
        await session.stop()
        try await session.start(configuration: newConfiguration)
        await transport.failFirstSend()

        #expect(await staleReconnect.value == false)
        let (state, queued) = await session.snapshot()
        #expect(state == .connected)
        #expect(queued == 0)
    }

    @Test("signaling treats the authoritative endpoint as a complete URL")
    func signalingUsesCompleteEndpointWithoutAppendingAPath() throws {
        let endpoint = try #require(
            URL(string: "wss://signal.example.test/custom/call-socket")
        )
        let configuration = try CallSignalingConfiguration(
            endpointURL: endpoint,
            build: "42",
            version: "1.2.3",
            sessionID: "account-1",
            accessToken: try CallSensitiveString("ACCESS_TOKEN_SECRET")
        )
        let components = try #require(
            URLComponents(
                url: configuration.url,
                resolvingAgainstBaseURL: false
            )
        )

        #expect(components.scheme == "wss")
        #expect(components.host == "signal.example.test")
        #expect(components.path == "/custom/call-socket")
        #expect(components.queryItems == [
            URLQueryItem(name: "build", value: "42"),
            URLQueryItem(name: "version", value: "1.2.3"),
            URLQueryItem(name: "platform", value: "ios"),
        ])
    }

    @Test("WebSocket endpoints reject credentials and every HTTP redirect")
    func webSocketEndpointAndRedirectPolicyIsFailClosed() throws {
        let token = try CallSensitiveString("ACCESS_TOKEN_SECRET")
        for rawURL in [
            "https://signal.example.test/calls",
            "wss://user:password@signal.example.test/calls",
            "wss://signal.example.test/calls#fragment",
            "wss:///missing-host",
        ] {
            let unsafeURL = try #require(URL(string: rawURL))
            #expect(throws: CallWireError.invalidURL) {
                _ = try CallSignalingConfiguration(
                    endpointURL: unsafeURL,
                    build: "42",
                    version: "1.2.3",
                    sessionID: "account-1",
                    accessToken: token
                )
            }
        }

        let originalURL = try #require(
            URL(string: "wss://signal.example.test/calls")
        )
        let redirectURL = try #require(
            URL(string: "wss://attacker.example/collect")
        )
        let response = try #require(HTTPURLResponse(
            url: originalURL,
            statusCode: 302,
            httpVersion: "HTTP/1.1",
            headerFields: ["Location": redirectURL.absoluteString]
        ))
        var redirectedRequest: URLRequest??
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let task = session.dataTask(with: originalURL)
        WebSocketOpenObserver().urlSession(
            session,
            task: task,
            willPerformHTTPRedirection: response,
            newRequest: URLRequest(url: redirectURL)
        ) { request in
            redirectedRequest = .some(request)
        }

        #expect(redirectedRequest != nil)
        #expect(redirectedRequest! == nil)
    }

    @Test("ICE dedupe memory evicts oldest candidates and remains bounded")
    func boundedICEDedupeMemory() throws {
        var deduplicator = BoundedICEDeduplicator(capacity: 3)
        let candidates = try (0...3).map {
            try iceCandidate("bounded-\($0)")
        }

        var insertedEveryUniqueCandidate = true
        for candidate in candidates {
            insertedEveryUniqueCandidate = deduplicator.insert(candidate)
                && insertedEveryUniqueCandidate
        }
        #expect(insertedEveryUniqueCandidate)
        #expect(deduplicator.count == 3)
        let duplicateInserted = deduplicator.insert(candidates[3])
        #expect(!duplicateInserted)

        // The first candidate was evicted by capacity + 1, so accepting it
        // again is valid current-call work and evicts the next oldest value.
        let oldestInserted = deduplicator.insert(candidates[0])
        #expect(oldestInserted)
        #expect(deduplicator.count == 3)
        let nextOldestInserted = deduplicator.insert(candidates[1])
        #expect(nextOldestInserted)
        #expect(deduplicator.count == 3)
    }

    @Test("CallKit answer fulfills only after local SDP and REST active; timer waits for RTC connected")
    func twoPhaseAnswerOrdering() async throws {
        let fixture = try await CoordinatorFixture.make()
        _ = try await fixture.coordinator.receiveIncoming(
            fixture.payload,
            deliveryAuthorization: .accessTokenAvailable
        )
        let earlyICE = try iceCandidate("early")
        try await fixture.coordinator.receiveRemoteICE(
            callID: fixture.callID,
            candidate: earlyICE
        )
        let action = FakeAnswerAction(recorder: fixture.recorder)

        let result = await fixture.coordinator.answer(
            callID: fixture.callID,
            action: action
        )
        #expect(result == .acceptedAwaitingPeerConnection)
        #expect(await action.fulfillCount == 1)
        #expect(await action.failCount == 0)
        #expect(await fixture.factory.makeCount == 1)
        let outbound = await fixture.signaling.events
        #expect(outbound.count == 1)
        #expect(outbound.first.map {
            if case .answer = $0 { return true }
            return false
        } == true)
        let localICEBodies = await fixture.rest.iceBodies
        #expect(localICEBodies.count == 1)
        #expect(localICEBodies.first?.callID == fixture.callID)
        #expect(
            localICEBodies.first?.body.candidate.candidate
                .withUnsafeValue { $0 }
                == "LOCAL_ICE_DURING_SET_LOCAL"
        )

        let events = await fixture.recorder.events
        let remoteIndex = try #require(events.firstIndex(of: "peer.remote"))
        let createIndex = try #require(events.firstIndex(of: "peer.createAnswer"))
        let localIndex = try #require(events.firstIndex(of: "peer.local"))
        let restIndex = try #require(events.firstIndex(of: "rest.answer"))
        let fulfillIndex = try #require(events.firstIndex(of: "action.fulfill"))
        let iceIndex = try #require(events.firstIndex(of: "peer.remoteICE"))
        #expect(remoteIndex < iceIndex)
        #expect(iceIndex < createIndex)
        #expect(createIndex < localIndex)
        #expect(localIndex < restIndex)
        #expect(restIndex < fulfillIndex)

        let connecting = try #require(await fixture.coordinator.snapshot(callID: fixture.callID))
        #expect(connecting.phase == .connecting)
        #expect(connecting.connectedAt == nil)
        await fixture.coordinator.peerConnectionStateChanged(
            callID: fixture.callID,
            state: .connected
        )
        let connected = try #require(await fixture.coordinator.snapshot(callID: fixture.callID))
        #expect(connected.phase == .connected)
        #expect(connected.connectedAt == fixture.now)
    }

    @Test("CallKit push without SDP answers from authoritative setup offer")
    func setupSuppliesOfferMissingFromPush() async throws {
        let fixture = try await CoordinatorFixture.make()
        let payload = IncomingCallPayload(
            callID: fixture.callID,
            callerID: fixture.payload.callerID,
            offer: nil,
            mediaType: fixture.payload.mediaType,
            deliverySecret: fixture.payload.deliverySecret,
            expiresAt: fixture.payload.expiresAt
        )
        let shown = try await fixture.coordinator.receiveIncoming(
            payload,
            deliveryAuthorization: .nativeSecret
        )
        guard case .shown = shown else {
            Issue.record("Expected CallKit publication")
            return
        }

        let result = await fixture.coordinator.answer(
            callID: fixture.callID,
            action: FakeAnswerAction(recorder: fixture.recorder)
        )

        #expect(result == .acceptedAwaitingPeerConnection)
        let descriptions = await fixture.peer.remoteDescriptions
        #expect(descriptions.count == 1)
        #expect(
            descriptions.first?.sdp.withUnsafeValue { $0 }
                == "AUTHORITATIVE_OFFER"
        )
    }

    @Test("incoming answer fetches dedicated ICE servers when setup omits TURN")
    func incomingAnswerFallsBackToICEServerRoute() async throws {
        let fixture = try await CoordinatorFixture.make()
        let authoritativeOffer = CallSessionDescription(
            type: .offer,
            sdp: try CallSensitiveString("SETUP_OFFER_WITHOUT_TURN")
        )
        await fixture.rest.setSetupResponses([
            CallSetupSnapshot(
                status: .ringing,
                offer: authoritativeOffer
            ),
        ])
        let turn = RTCICEServerConfiguration(
            urls: ["turn:turn.nexus.test:3478"],
            username: "ios-user",
            credential: try CallSensitiveString("TURN_SECRET")
        )
        await fixture.rest.configureOutgoing(
            response: CallStartResponse(callID: fixture.callID),
            iceServers: [turn]
        )
        _ = try await fixture.coordinator.receiveIncoming(
            IncomingCallPayload(
                callID: fixture.callID,
                callerID: fixture.payload.callerID,
                offer: nil,
                mediaType: .audio,
                deliverySecret: fixture.payload.deliverySecret,
                expiresAt: fixture.payload.expiresAt
            ),
            deliveryAuthorization: .nativeSecret
        )

        let result = await fixture.coordinator.answer(
            callID: fixture.callID,
            action: FakeAnswerAction(recorder: fixture.recorder)
        )

        #expect(result == .acceptedAwaitingPeerConnection)
        #expect(await fixture.factory.iceServerBatches == [[turn]])
        #expect((await fixture.recorder.events).contains("rest.iceServers"))
    }

    @Test("HTTP 409 call_not_ringing fails action, closes peer, and ends CallKit")
    func answerRaceFailsClosed() async throws {
        let fixture = try await CoordinatorFixture.make()
        await fixture.rest.setAnswerError(CallServerError.conflict(code: "call_not_ringing"))
        _ = try await fixture.coordinator.receiveIncoming(
            fixture.payload,
            deliveryAuthorization: .accessTokenAvailable
        )
        let action = FakeAnswerAction(recorder: fixture.recorder)

        let result = await fixture.coordinator.answer(
            callID: fixture.callID,
            action: action
        )

        #expect(result == .rejected(.callNotFound))
        #expect(await action.fulfillCount == 0)
        #expect(await action.failCount == 1)
        #expect(await fixture.peer.closeCount == 1)
        #expect(await fixture.callKit.ended.count == 1)
        #expect(await fixture.coordinator.activeCallCount() == 0)
    }

    @Test("terminal event racing setup prevents peer creation and cannot double-complete answer")
    func terminalRaceDuringAnswer() async throws {
        let now = Date(timeIntervalSince1970: 1_000)
        let callID = try CallID("race-call")
        let recorder = EventRecorder()
        let rest = SuspendedSetupREST(recorder: recorder)
        let signaling = FakeSignaling(recorder: recorder)
        let peer = FakePeer(recorder: recorder)
        let factory = FakePeerFactory(peer: peer, recorder: recorder)
        let callKit = FakeCallKit(recorder: recorder)
        let coordinator = CallCoordinator(
            rest: rest,
            signaling: signaling,
            peerFactory: factory,
            callKit: callKit,
            answerPreflight: FakeAnswerPreflight(granted: true),
            now: { now }
        )
        let payload = IncomingCallPayload(
            callID: callID,
            callerID: try CallUserID("android-user"),
            offer: CallSessionDescription(
                type: .offer,
                sdp: try CallSensitiveString("OFFER")
            ),
            mediaType: .audio,
            deliverySecret: nil,
            expiresAt: now.addingTimeInterval(300)
        )
        _ = try await coordinator.receiveIncoming(
            payload,
            deliveryAuthorization: .accessTokenAvailable
        )
        let action = FakeAnswerAction(recorder: recorder)
        let answerTask = Task { await coordinator.answer(callID: callID, action: action) }
        await rest.waitUntilSetupEntered()
        await coordinator.receiveRealtime(
            CallSignalingInboundEvent(event: "hangup", callID: callID)
        )
        await rest.resumeSetup(
            with: CallSetupSnapshot(status: .ringing)
        )
        let result = await answerTask.value

        #expect(result == .rejected(.callNotFound))
        #expect(await action.failCount == 1)
        #expect(await action.fulfillCount == 0)
        #expect(await factory.makeCount == 0)
        #expect(await callKit.ended.count == 1)
    }

    @Test("duplicate incoming and answer cannot create a second CallKit call or peer")
    func deduplicatesCallID() async throws {
        let fixture = try await CoordinatorFixture.make()
        let first = try await fixture.coordinator.receiveIncoming(
            fixture.payload,
            deliveryAuthorization: .nativeSecret
        )
        let second = try await fixture.coordinator.receiveIncoming(
            fixture.payload,
            deliveryAuthorization: .nativeSecret
        )
        guard case let .shown(firstUUID, _) = first,
              case let .duplicate(secondUUID) = second
        else {
            Issue.record("Expected shown then duplicate")
            return
        }
        #expect(firstUUID == secondUUID)
        #expect(await fixture.callKit.incoming.count == 1)

        let action1 = FakeAnswerAction(recorder: fixture.recorder)
        _ = await fixture.coordinator.answer(callID: fixture.callID, action: action1)
        let action2 = FakeAnswerAction(recorder: fixture.recorder)
        let duplicate = await fixture.coordinator.answer(
            callID: fixture.callID,
            action: action2
        )
        #expect(duplicate == .rejected(.duplicateAnswer))
        #expect(await action2.failCount == 1)
        #expect(await fixture.factory.makeCount == 1)
    }

    @Test("CallKit publication completes before delivery acknowledgement")
    func deliveryAcknowledgementIsPostIndexWork() async throws {
        let fixture = try await CoordinatorFixture.make()
        let result = try await fixture.coordinator.receiveIncoming(
            fixture.payload,
            deliveryAuthorization: .accessTokenAvailable
        )

        guard case let .shown(uuid, acknowledged) = result else {
            Issue.record("Expected CallKit call")
            return
        }
        #expect(acknowledged == false)
        #expect(await fixture.callKit.incoming.first?.uuid == uuid)
        #expect(await fixture.rest.deliveredCount == 0)

        let accepted = await fixture.coordinator.acknowledgeDelivery(
            callID: fixture.callID,
            authorization: .accessTokenAvailable
        )
        #expect(accepted)
        #expect(await fixture.rest.deliveredCount == 1)
    }

    @Test("delivery acknowledgement retries once, succeeds, and remains deduplicated")
    func deliveryAcknowledgementRetriesThenSucceeds() async throws {
        let sleeper = ManualExpirySleeper()
        let fixture = try await CoordinatorFixture.make(
            deliveryAcknowledgementSleep: { duration in
                try await sleeper.sleep(for: duration)
            }
        )
        await fixture.rest.failNextDeliveredAttempts(1)
        _ = try await fixture.coordinator.receiveIncoming(
            fixture.payload,
            deliveryAuthorization: .accessTokenAvailable
        )

        let acknowledgement = Task {
            await fixture.coordinator.acknowledgeDelivery(
                callID: fixture.callID,
                authorization: .accessTokenAvailable
            )
        }
        await sleeper.waitUntilDurationCount(1)
        #expect(await fixture.rest.deliveredCount == 1)
        #expect(await sleeper.durations == [.milliseconds(250)])
        let duplicateWhileRetrying = Task {
            await fixture.coordinator.acknowledgeDelivery(
                callID: fixture.callID,
                authorization: .accessTokenAvailable
            )
        }
        duplicateWhileRetrying.cancel()
        await sleeper.releaseNext()

        #expect(await acknowledgement.value)
        // A duplicate waiter's cancellation cannot abort the call-owned train.
        #expect(await duplicateWhileRetrying.value)
        #expect(await fixture.rest.deliveredCount == 2)
        #expect(
            await fixture.coordinator.acknowledgeDelivery(
                callID: fixture.callID,
                authorization: .accessTokenAvailable
            )
        )
        #expect(await fixture.rest.deliveredCount == 2)
    }

    @Test("delivery acknowledgement exhausts its bounded exponential schedule")
    func deliveryAcknowledgementExhaustsBoundedRetry() async throws {
        let sleeper = ManualExpirySleeper()
        let fixture = try await CoordinatorFixture.make(
            deliveryAcknowledgementSleep: { duration in
                try await sleeper.sleep(for: duration)
            }
        )
        await fixture.rest.failNextDeliveredAttempts(3)
        _ = try await fixture.coordinator.receiveIncoming(
            fixture.payload,
            deliveryAuthorization: .accessTokenAvailable
        )

        let acknowledgement = Task {
            await fixture.coordinator.acknowledgeDelivery(
                callID: fixture.callID,
                authorization: .accessTokenAvailable
            )
        }
        await sleeper.waitUntilDurationCount(1)
        await sleeper.releaseNext()
        await sleeper.waitUntilDurationCount(2)
        #expect(
            await sleeper.durations == [
                .milliseconds(250),
                .milliseconds(500),
            ]
        )
        await sleeper.releaseNext()

        #expect(await acknowledgement.value == false)
        #expect(await fixture.rest.deliveredCount == 3)
        #expect(
            await fixture.coordinator.acknowledgeDelivery(
                callID: fixture.callID,
                authorization: .accessTokenAvailable
            ) == false
        )
        #expect(await fixture.rest.deliveredCount == 3)

        // Exhaustion belongs to this immutable call generation only.
        await fixture.coordinator.endForSessionTeardown(callID: fixture.callID)
        _ = try await fixture.coordinator.receiveIncoming(
            fixture.payload,
            deliveryAuthorization: .accessTokenAvailable
        )
        #expect(
            await fixture.coordinator.acknowledgeDelivery(
                callID: fixture.callID,
                authorization: .accessTokenAvailable
            )
        )
        #expect(await fixture.rest.deliveredCount == 4)
    }

    @Test("permanent delivery acknowledgement failure is never retried")
    func deliveryAcknowledgementDoesNotRetryPermanentFailure() async throws {
        let sleeper = ManualExpirySleeper()
        let fixture = try await CoordinatorFixture.make(
            deliveryAcknowledgementSleep: { duration in
                try await sleeper.sleep(for: duration)
            }
        )
        await fixture.rest.setDeliveredError(.forbidden)
        _ = try await fixture.coordinator.receiveIncoming(
            fixture.payload,
            deliveryAuthorization: .accessTokenAvailable
        )

        #expect(
            await fixture.coordinator.acknowledgeDelivery(
                callID: fixture.callID,
                authorization: .accessTokenAvailable
            ) == false
        )
        #expect(await fixture.rest.deliveredCount == 1)
        #expect(await sleeper.durations.isEmpty)
        #expect(
            await fixture.coordinator.acknowledgeDelivery(
                callID: fixture.callID,
                authorization: .accessTokenAvailable
            ) == false
        )
        #expect(await fixture.rest.deliveredCount == 1)
    }

    @Test("account switch invalidates delivery acknowledgement before retry")
    func accountSwitchStopsDeliveryAcknowledgementRetry() async throws {
        let sleeper = ManualExpirySleeper()
        let session = CallDeliverySessionValidity()
        let fixture = try await CoordinatorFixture.make(
            deliveryAcknowledgementSleep: { duration in
                try await sleeper.sleep(for: duration)
            }
        )
        await fixture.rest.failNextDeliveredAttempts(3)
        _ = try await fixture.coordinator.receiveIncoming(
            fixture.payload,
            deliveryAuthorization: .accessTokenAvailable
        )

        let acknowledgement = Task {
            await fixture.coordinator.acknowledgeDelivery(
                callID: fixture.callID,
                authorization: .accessTokenAvailable,
                sessionIsValid: { await session.isValid() }
            )
        }
        await sleeper.waitUntilDurationCount(1)
        await session.invalidate()
        await sleeper.releaseNext()

        #expect(await acknowledgement.value == false)
        #expect(await fixture.rest.deliveredCount == 1)
        #expect(
            await fixture.coordinator.acknowledgeDelivery(
                callID: fixture.callID,
                authorization: .accessTokenAvailable,
                sessionIsValid: { await session.isValid() }
            ) == false
        )
        #expect(await fixture.rest.deliveredCount == 1)
    }

    @Test("terminal call cancellation prevents every later delivery retry")
    func terminalCallCancelsDeliveryAcknowledgementRetry() async throws {
        let sleeper = ManualExpirySleeper()
        let fixture = try await CoordinatorFixture.make(
            deliveryAcknowledgementSleep: { duration in
                try await sleeper.sleep(for: duration)
            }
        )
        await fixture.rest.failNextDeliveredAttempts(3)
        _ = try await fixture.coordinator.receiveIncoming(
            fixture.payload,
            deliveryAuthorization: .accessTokenAvailable
        )

        let acknowledgement = Task {
            await fixture.coordinator.acknowledgeDelivery(
                callID: fixture.callID,
                authorization: .accessTokenAvailable
            )
        }
        await sleeper.waitUntilDurationCount(1)
        await fixture.coordinator.receiveRealtime(
            CallSignalingInboundEvent(
                event: "hangup",
                callID: fixture.callID
            )
        )
        await sleeper.releaseNext()

        #expect(await acknowledgement.value == false)
        #expect(await fixture.rest.deliveredCount == 1)
        #expect(await fixture.coordinator.snapshot(callID: fixture.callID) == nil)
        #expect(await fixture.callKit.ended.count == 1)
    }

    @Test("coordinator owns UUID lookup and teardown authorization during runtime races")
    func coordinatorOwnsPublicationIndex() async throws {
        let fixture = try await CoordinatorFixture.make()
        let result = try await fixture.coordinator.receiveIncoming(
            fixture.payload,
            deliveryAuthorization: .nativeSecret
        )
        guard case let .shown(uuid, _) = result else {
            Issue.record("Expected a published incoming call")
            return
        }

        #expect(await fixture.coordinator.callID(for: uuid) == fixture.callID)
        #expect(
            await fixture.coordinator.deliveryAuthorization(
                for: fixture.callID
            ) == .nativeSecret
        )

        await fixture.coordinator.endForSessionTeardown(callID: fixture.callID)
        #expect(await fixture.coordinator.activeCallCount() == 0)
        #expect(await fixture.callKit.ended.count == 1)
    }

    @Test("remote timeout from either realtime path immediately tears down timer, RTC, and CallKit")
    func terminalReducerEndsEverything() async throws {
        let fixture = try await CoordinatorFixture.make()
        _ = try await fixture.coordinator.receiveIncoming(
            fixture.payload,
            deliveryAuthorization: .accessTokenAvailable
        )
        _ = await fixture.coordinator.answer(
            callID: fixture.callID,
            action: FakeAnswerAction(recorder: fixture.recorder)
        )
        await fixture.coordinator.peerConnectionStateChanged(
            callID: fixture.callID,
            state: .connected
        )
        #expect(await fixture.coordinator.snapshot(callID: fixture.callID)?.connectedAt != nil)

        await fixture.coordinator.receiveRealtime(
            CallSignalingInboundEvent(event: "call_timeout", callID: fixture.callID)
        )

        #expect(await fixture.coordinator.snapshot(callID: fixture.callID) == nil)
        #expect(await fixture.peer.closeCount == 1)
        let ended = await fixture.callKit.ended
        #expect(ended.count == 1)
        #expect(ended.first?.2 == .unanswered)
    }

    @Test("peer disconnect ends the call only after authoritative terminal setup")
    func peerDisconnectFinalizesAuthoritativeTerminalCall() async throws {
        let sleeper = ManualExpirySleeper()
        let fixture = try await CoordinatorFixture.make(
            peerDisconnectSleep: { duration in
                try await sleeper.sleep(for: duration)
            }
        )
        _ = try await fixture.coordinator.receiveIncoming(
            fixture.payload,
            deliveryAuthorization: .accessTokenAvailable
        )
        #expect(
            await fixture.coordinator.answer(
                callID: fixture.callID,
                action: FakeAnswerAction(recorder: fixture.recorder)
            ) == .acceptedAwaitingPeerConnection
        )
        await fixture.coordinator.peerConnectionStateChanged(
            callID: fixture.callID,
            state: .connected
        )
        let setupCountBeforeDisconnect = await fixture.rest.setupCount
        await fixture.rest.setSetupResponses([
            CallSetupSnapshot(status: .completed, terminal: true),
        ])

        await fixture.coordinator.peerConnectionStateChanged(
            callID: fixture.callID,
            state: .disconnected
        )
        await sleeper.waitUntilDurationCount(1)
        #expect(
            await sleeper.durations
                == [CallPeerDisconnectRecoveryPolicy.gracePeriod]
        )
        await sleeper.releaseNext()

        #expect(await eventually {
            await fixture.coordinator.snapshot(callID: fixture.callID) == nil
        })
        #expect(
            await fixture.rest.setupCount == setupCountBeforeDisconnect + 1
        )
        #expect(await fixture.peer.closeCount == 1)
        #expect(await fixture.callKit.ended.last?.2 == .remoteEnded)
    }

    @Test("peer reconnect, nonterminal setup, and setup failure preserve the live call")
    func peerDisconnectRecoveryPreservesTransientCall() async throws {
        let sleeper = ManualExpirySleeper()
        let fixture = try await CoordinatorFixture.make(
            peerDisconnectSleep: { duration in
                try await sleeper.sleep(for: duration)
            }
        )
        _ = try await fixture.coordinator.receiveIncoming(
            fixture.payload,
            deliveryAuthorization: .accessTokenAvailable
        )
        #expect(
            await fixture.coordinator.answer(
                callID: fixture.callID,
                action: FakeAnswerAction(recorder: fixture.recorder)
            ) == .acceptedAwaitingPeerConnection
        )
        await fixture.coordinator.peerConnectionStateChanged(
            callID: fixture.callID,
            state: .connected
        )
        let setupCountBeforeDisconnect = await fixture.rest.setupCount

        // A transport-only blip that reconnects inside the grace window never
        // performs an authoritative query and cannot end the call.
        await fixture.coordinator.peerConnectionStateChanged(
            callID: fixture.callID,
            state: .disconnected
        )
        await sleeper.waitUntilDurationCount(1)
        await fixture.coordinator.peerConnectionStateChanged(
            callID: fixture.callID,
            state: .connected
        )
        await sleeper.releaseNext()
        for _ in 0..<20 { await Task.yield() }
        #expect(await fixture.rest.setupCount == setupCountBeforeDisconnect)
        #expect(
            await fixture.coordinator.snapshot(callID: fixture.callID)?.phase
                == .connected
        )

        // If the grace expires, nonterminal backend state preserves exactly
        // the same connected call rather than guessing from WebRTC transport.
        await fixture.rest.setSetupResponses([
            CallSetupSnapshot(status: .active),
        ])
        await fixture.coordinator.peerConnectionStateChanged(
            callID: fixture.callID,
            state: .disconnected
        )
        await sleeper.waitUntilDurationCount(2)
        await sleeper.releaseNext()
        #expect(await eventually {
            await fixture.rest.setupCount == setupCountBeforeDisconnect + 1
        })
        #expect(
            await fixture.coordinator.snapshot(callID: fixture.callID)?.phase
                == .connected
        )
        #expect(await fixture.callKit.ended.isEmpty)

        // A setup transport failure is non-authoritative and also preserves it.
        await fixture.rest.setSetupError(CallServerError.transport)
        await fixture.coordinator.peerConnectionStateChanged(
            callID: fixture.callID,
            state: .disconnected
        )
        await sleeper.waitUntilDurationCount(3)
        await sleeper.releaseNext()
        #expect(await eventually {
            await fixture.rest.setupCount == setupCountBeforeDisconnect + 2
        })
        #expect(
            await fixture.coordinator.snapshot(callID: fixture.callID)?.phase
                == .connected
        )
        #expect(await fixture.callKit.ended.isEmpty)
        await fixture.coordinator.endForSessionTeardown(callID: fixture.callID)
    }

    @Test("stale peer disconnect recovery cannot terminate a reused call ID")
    func stalePeerDisconnectRecoveryCannotTouchNewGeneration() async throws {
        let sleeper = ManualExpirySleeper()
        let fixture = try await CoordinatorFixture.make(
            peerDisconnectSleep: { duration in
                try await sleeper.sleep(for: duration)
            }
        )
        _ = try await fixture.coordinator.receiveIncoming(
            fixture.payload,
            deliveryAuthorization: .accessTokenAvailable
        )
        _ = await fixture.coordinator.answer(
            callID: fixture.callID,
            action: FakeAnswerAction(recorder: fixture.recorder)
        )
        await fixture.coordinator.peerConnectionStateChanged(
            callID: fixture.callID,
            state: .disconnected
        )
        await sleeper.waitUntilDurationCount(1)
        let setupCountBeforeRemoval = await fixture.rest.setupCount

        await fixture.coordinator.endForSessionTeardown(callID: fixture.callID)
        _ = try await fixture.coordinator.receiveIncoming(
            fixture.payload,
            deliveryAuthorization: .accessTokenAvailable
        )
        await sleeper.releaseNext()
        for _ in 0..<20 { await Task.yield() }

        #expect(await fixture.rest.setupCount == setupCountBeforeRemoval)
        #expect(
            await fixture.coordinator.snapshot(callID: fixture.callID)?.phase
                == .ringing
        )
        await fixture.coordinator.endForSessionTeardown(callID: fixture.callID)
    }

    @Test("reconnect setup restores ICE and authoritative terminal status closes CallKit")
    func reconnectSetupRecovery() async throws {
        let fixture = try await CoordinatorFixture.make()
        _ = try await fixture.coordinator.receiveIncoming(
            fixture.payload,
            deliveryAuthorization: .accessTokenAvailable
        )
        await fixture.rest.setSetupResponses([
            CallSetupSnapshot(
                status: .ringing,
                remoteICECandidates: [try iceCandidate("recovered")]
            ),
            CallSetupSnapshot(status: .missed, terminal: true),
        ])

        let first = await fixture.coordinator.recoverAfterSignalingReconnect()
        #expect(first[fixture.callID] == .recovered)
        #expect(await fixture.coordinator.snapshot(callID: fixture.callID)?.bufferedRemoteICECount == 1)
        let second = await fixture.coordinator.recoverAfterSignalingReconnect()
        #expect(second[fixture.callID] == .terminal)
        #expect(await fixture.coordinator.activeCallCount() == 0)
        #expect(await fixture.callKit.ended.count == 1)
    }

    @Test("expired payload cannot show or start a local conversation")
    func expiredPayloadFailsClosed() async throws {
        let fixture = try await CoordinatorFixture.make(expiresAt: Date(timeIntervalSince1970: 1))
        let result = try await fixture.coordinator.receiveIncoming(
            fixture.payload,
            deliveryAuthorization: .accessTokenAvailable
        )
        #expect(result == .expired)
        #expect(await fixture.callKit.incoming.isEmpty)
        #expect(await fixture.coordinator.activeCallCount() == 0)

        let action = FakeAnswerAction(recorder: fixture.recorder)
        let answer = await fixture.coordinator.answer(callID: fixture.callID, action: action)
        #expect(answer == .rejected(.callNotFound))
        #expect(await action.failCount == 1)
    }

    @Test("local expires_at watchdog ends an unanswered CallKit call without network")
    func localExpiryWatchdog() async throws {
        let sleeper = ManualExpirySleeper()
        let fixture = try await CoordinatorFixture.make(
            expirySleep: { duration in
                try await sleeper.sleep(for: duration)
            }
        )
        let result = try await fixture.coordinator.receiveIncoming(
            fixture.payload,
            deliveryAuthorization: .accessTokenAvailable
        )
        guard case let .shown(uuid, _) = result else {
            Issue.record("Expected CallKit publication")
            return
        }
        await sleeper.waitUntilCount(1)

        await sleeper.releaseNext()
        #expect(await eventually {
            let hangupCount = await fixture.rest.hangupCount
            let endedCount = await fixture.callKit.ended.count
            return hangupCount == 1 && endedCount == 1
        })
        #expect(await fixture.coordinator.activeCallCount() == 0)

        let ended = await fixture.callKit.ended
        #expect(ended.count == 1)
        #expect(ended.first?.0 == fixture.callID)
        #expect(ended.first?.1 == uuid)
        #expect(ended.first?.2 == .unanswered)
        #expect(await fixture.rest.setupCount == 0)
        #expect(await fixture.rest.answerBodies.isEmpty)
    }

    @Test("answer cancels expiry generation and a stale wakeup cannot end the call")
    func answerCancelsExpiryWatchdog() async throws {
        let sleeper = ManualExpirySleeper()
        let fixture = try await CoordinatorFixture.make(
            expirySleep: { duration in
                try await sleeper.sleep(for: duration)
            }
        )
        _ = try await fixture.coordinator.receiveIncoming(
            fixture.payload,
            deliveryAuthorization: .accessTokenAvailable
        )
        await sleeper.waitUntilCount(1)

        let answer = await fixture.coordinator.answer(
            callID: fixture.callID,
            action: FakeAnswerAction(recorder: fixture.recorder)
        )
        #expect(answer == .acceptedAwaitingPeerConnection)
        await sleeper.releaseNext()
        for _ in 0..<20 { await Task.yield() }

        #expect(await fixture.coordinator.activeCallCount() == 1)
        #expect(await fixture.callKit.ended.isEmpty)
        await fixture.coordinator.endForSessionTeardown(callID: fixture.callID)
    }

    @Test("stale non-cooperative watchdog generation cannot end a reused call ID")
    func staleExpiryGenerationCannotEndReusedCall() async throws {
        let sleeper = NonCooperativeExpirySleeper()
        let fixture = try await CoordinatorFixture.make(
            expirySleep: { duration in
                await sleeper.sleep(for: duration)
            }
        )
        _ = try await fixture.coordinator.receiveIncoming(
            fixture.payload,
            deliveryAuthorization: .accessTokenAvailable
        )
        await sleeper.waitUntilCount(1)
        await fixture.coordinator.endForSessionTeardown(callID: fixture.callID)

        _ = try await fixture.coordinator.receiveIncoming(
            fixture.payload,
            deliveryAuthorization: .accessTokenAvailable
        )
        await sleeper.waitUntilCount(2)

        await sleeper.releaseNext()
        for _ in 0..<20 { await Task.yield() }
        #expect(await fixture.coordinator.activeCallCount() == 1)
        #expect(await fixture.callKit.ended.count == 1)

        await sleeper.releaseNext()
        #expect(await eventually {
            await fixture.coordinator.activeCallCount() == 0
        })
        #expect(await fixture.callKit.ended.count == 2)
        #expect(await fixture.callKit.ended.last?.2 == .unanswered)
    }

    @Test("denied microphone preflight fails before setup, peer, and REST answer")
    func microphoneDeniedBeforeAnswerMutation() async throws {
        let preflight = FakeAnswerPreflight(granted: false)
        let fixture = try await CoordinatorFixture.make(
            answerPreflight: preflight
        )
        _ = try await fixture.coordinator.receiveIncoming(
            fixture.payload,
            deliveryAuthorization: .accessTokenAvailable
        )
        let action = FakeAnswerAction(recorder: fixture.recorder)

        let result = await fixture.coordinator.answer(
            callID: fixture.callID,
            action: action
        )

        #expect(result == .rejected(.microphonePermissionDenied))
        #expect(await preflight.prepareCount == 1)
        #expect(await action.failCount == 1)
        #expect(await action.fulfillCount == 0)
        #expect(await fixture.rest.setupCount == 0)
        #expect(await fixture.rest.answerBodies.isEmpty)
        #expect(await fixture.factory.makeCount == 0)
        #expect(await fixture.coordinator.activeCallCount() == 0)
        #expect(await fixture.callKit.ended.first?.2 == .failed)
    }

    @Test("microphone gate requests only an undetermined permission")
    func microphonePermissionGate() async {
        let undetermined = FakeMicrophonePermissionProvider(
            authorization: .undetermined,
            requestResult: true
        )
        let promptGate = CallMicrophonePermissionGate(provider: undetermined)
        #expect(await promptGate.prepareForAnswer())
        #expect(await undetermined.requestCount == 1)

        let denied = FakeMicrophonePermissionProvider(
            authorization: .denied,
            requestResult: true
        )
        let deniedGate = CallMicrophonePermissionGate(provider: denied)
        #expect(await deniedGate.prepareForAnswer() == false)
        #expect(await denied.requestCount == 0)

        let granted = FakeMicrophonePermissionProvider(
            authorization: .granted,
            requestResult: false
        )
        let grantedGate = CallMicrophonePermissionGate(provider: granted)
        #expect(await grantedGate.prepareForAnswer())
        #expect(await granted.requestCount == 0)
    }

    @Test("outgoing start preserves TURN, SDP, REST, and buffered ICE order")
    func outgoingStartOrdering() async throws {
        let fixture = try await OutgoingCoordinatorFixture.make()
        let route = try await fixture.coordinator.reserveOutgoing(
            callUUID: fixture.uuid,
            peerID: fixture.peerID,
            chatID: "  chat-1  ",
            video: true
        )
        let earlyICE = try iceCandidate("outgoing-early")
        try await fixture.coordinator.localICEGenerated(
            callID: route,
            candidate: earlyICE
        )

        let callID = try await fixture.coordinator.startReservedOutgoing(
            callUUID: fixture.uuid
        )

        #expect(callID == fixture.callID)
        #expect(await fixture.factory.makeCount == 1)
        #expect(await fixture.factory.callIDs == [route])
        #expect(await fixture.factory.iceServerBatches.first == fixture.iceServers)
        let startBody = try #require(await fixture.rest.startBodies.first)
        #expect(startBody.peerID == fixture.peerID)
        #expect(startBody.mediaType == .video)
        #expect(startBody.chatID == "chat-1")
        #expect(startBody.offer.type == .offer)
        #expect(
            startBody.offer.sdp.withUnsafeValue { $0 }
                == "LOCAL_OFFER_SECRET"
        )

        let signals = await fixture.signaling.events
        #expect(signals.count == 1)
        guard let signal = signals.first,
              case let .offer(to, signaledCallID, sdp, video) = signal
        else {
            Issue.record("Expected outgoing offer")
            return
        }
        #expect(to == fixture.peerID)
        #expect(signaledCallID == fixture.callID)
        #expect(sdp.withUnsafeValue { $0 } == "LOCAL_OFFER_SECRET")
        #expect(video)
        let iceBodies = await fixture.rest.iceBodies
        #expect(iceBodies.count == 1)
        #expect(iceBodies.first?.callID == fixture.callID)
        #expect(iceBodies.first?.body.candidate == earlyICE)
        #expect(
            await fixture.recorder.events == [
                "callkit.outgoing.started",
                "preflight",
                "rest.iceServers",
                "peer.factory",
                "peer.tracks",
                "peer.createOffer",
                "peer.local",
                "rest.start",
                "signaling.send",
                "rest.ice",
            ]
        )
        _ = await fixture.coordinator.endOutgoing(
            callUUID: fixture.uuid,
            notifyPeer: false
        )
    }

    @Test("outgoing answer is applied once, ICE drains, and only RTC connects CallKit")
    func outgoingAnswerAndRTCConnection() async throws {
        let fixture = try await OutgoingCoordinatorFixture.make()
        let route = try await fixture.coordinator.reserveOutgoing(
            callUUID: fixture.uuid,
            peerID: fixture.peerID,
            video: false
        )
        _ = try await fixture.coordinator.startReservedOutgoing(
            callUUID: fixture.uuid
        )
        let remoteICE = try iceCandidate("outgoing-remote")
        await fixture.coordinator.receiveRealtime(
            CallSignalingInboundEvent(
                event: "ice",
                callID: fixture.callID,
                fromUserID: fixture.peerID,
                candidate: remoteICE
            )
        )
        #expect(await fixture.peer.remoteCandidates.isEmpty)

        let answer = CallSessionDescription(
            type: .answer,
            sdp: try CallSensitiveString("REMOTE_ANSWER_SECRET")
        )
        let event = CallSignalingInboundEvent(
            event: "answer",
            callID: fixture.callID,
            fromUserID: fixture.peerID,
            answer: answer
        )
        await fixture.coordinator.receiveRealtime(event)
        await fixture.coordinator.receiveRealtime(event)

        #expect(await fixture.peer.remoteDescriptions == [answer])
        #expect(await fixture.peer.remoteCandidates == [remoteICE])
        #expect(
            await fixture.coordinator.snapshot(callID: fixture.callID)?.phase
                == .connecting
        )
        #expect(await fixture.callKit.outgoingConnected.isEmpty)

        await fixture.coordinator.peerConnectionStateChanged(
            callID: route,
            state: .connected
        )
        #expect(
            await fixture.coordinator.snapshot(callID: fixture.callID)?.phase
                == .connected
        )
        #expect(await fixture.callKit.outgoingConnected.count == 1)
        await fixture.coordinator.peerConnectionStateChanged(
            callID: route,
            state: .connected
        )
        #expect(await fixture.callKit.outgoingConnected.count == 1)
        _ = await fixture.coordinator.endOutgoing(
            callUUID: fixture.uuid,
            notifyPeer: false
        )
    }

    @Test("outgoing setup recovery applies authoritative answer without a second peer")
    func outgoingSetupRecovery() async throws {
        let fixture = try await OutgoingCoordinatorFixture.make()
        _ = try await fixture.coordinator.reserveOutgoing(
            callUUID: fixture.uuid,
            peerID: fixture.peerID,
            video: false
        )
        _ = try await fixture.coordinator.startReservedOutgoing(
            callUUID: fixture.uuid
        )
        let answer = CallSessionDescription(
            type: .answer,
            sdp: try CallSensitiveString("RECOVERED_ANSWER")
        )
        let remoteICE = try iceCandidate("recovered")
        await fixture.rest.setSetupResponses([
            CallSetupSnapshot(
                status: .active,
                answer: answer,
                remoteICECandidates: [remoteICE]
            ),
            CallSetupSnapshot(
                status: .active,
                answer: answer,
                remoteICECandidates: [remoteICE]
            ),
        ])

        let first = await fixture.coordinator.recoverAfterSignalingReconnect()
        let second = await fixture.coordinator.recoverAfterSignalingReconnect()

        #expect(first[fixture.callID] == .recovered)
        #expect(second[fixture.callID] == .recovered)
        #expect(await fixture.factory.makeCount == 1)
        #expect(await fixture.peer.remoteDescriptions == [answer])
        #expect(await fixture.peer.remoteCandidates == [remoteICE])
        _ = await fixture.coordinator.endOutgoing(
            callUUID: fixture.uuid,
            notifyPeer: false
        )
    }

    @Test("outgoing 45 second timeout closes peer, server call, and CallKit")
    func outgoingTimeout() async throws {
        let sleeper = ManualExpirySleeper()
        let fixture = try await OutgoingCoordinatorFixture.make(
            outgoingSleep: { duration in
                try await sleeper.sleep(for: duration)
            }
        )
        _ = try await fixture.coordinator.reserveOutgoing(
            callUUID: fixture.uuid,
            peerID: fixture.peerID,
            video: false
        )
        await sleeper.waitUntilCount(1)
        _ = try await fixture.coordinator.startReservedOutgoing(
            callUUID: fixture.uuid
        )
        #expect(await sleeper.durations == [.seconds(45)])

        await sleeper.releaseNext()
        #expect(await eventually {
            await fixture.coordinator.activeCallCount() == 0
        })
        #expect(await fixture.rest.hangupCount == 1)
        #expect(await fixture.peer.closeCount == 1)
        #expect(await fixture.callKit.ended.count == 1)
        #expect(await fixture.callKit.ended.first?.2 == .unanswered)
    }

    @Test("outgoing terminal signaling wins once and cancels the timeout")
    func outgoingTerminalEvent() async throws {
        let fixture = try await OutgoingCoordinatorFixture.make()
        _ = try await fixture.coordinator.reserveOutgoing(
            callUUID: fixture.uuid,
            peerID: fixture.peerID,
            video: false
        )
        _ = try await fixture.coordinator.startReservedOutgoing(
            callUUID: fixture.uuid
        )
        let terminal = CallSignalingInboundEvent(
            event: "reject",
            callID: fixture.callID,
            fromUserID: fixture.peerID
        )
        await fixture.coordinator.receiveRealtime(terminal)
        await fixture.coordinator.receiveRealtime(terminal)

        #expect(await fixture.coordinator.activeCallCount() == 0)
        #expect(await fixture.peer.closeCount == 1)
        #expect(await fixture.callKit.ended.count == 1)
        #expect(await fixture.callKit.ended.first?.2 == .declinedElsewhere)
        #expect(await fixture.rest.hangupCount == 0)
    }

    @Test("outgoing UUID end race cancels before peer or server allocation")
    func outgoingPendingEndRace() async throws {
        let fixture = try await OutgoingCoordinatorFixture.make()
        _ = try await fixture.coordinator.reserveOutgoing(
            callUUID: fixture.uuid,
            peerID: fixture.peerID,
            video: true
        )

        #expect(await fixture.coordinator.endOutgoing(callUUID: fixture.uuid))
        do {
            _ = try await fixture.coordinator.startReservedOutgoing(
                callUUID: fixture.uuid
            )
            Issue.record("A canceled UUID must not allocate an outgoing call")
        } catch let error as CallCoordinatorError {
            #expect(error == .outgoingCancelled)
        }
        #expect(await fixture.factory.makeCount == 0)
        #expect(await fixture.rest.startBodies.isEmpty)
        #expect(await fixture.coordinator.activeCallCount() == 0)
        #expect(await fixture.callKit.ended.count == 1)
    }

    @Test("call history decoder preserves peer identity and rejects unusable rows")
    func callHistoryDecoding() throws {
        let data = Data(
            #"{"data":{"calls":[{"call_id":"call-42","peer_id":"user-7","peer_display_name":"Анна","peer_avatar_url":"/uploads/anna.jpg","direction":"incoming","call_type":"video","status":"missed","started_at":"2026-07-15T09:41:00Z","duration_seconds":"12"},{"call_id":"missing-peer","status":"completed"}]}}"#.utf8
        )
        let values = try CallHistoryWireDecoder(
            mediaBaseURL: URL(string: "https://api.nexus-corp.ru")
        ).decode(data)

        #expect(values.count == 1)
        let value = try #require(values.first)
        #expect(value.callID.rawValue == "call-42")
        #expect(value.peerID.rawValue == "user-7")
        #expect(value.peerName == "Анна")
        #expect(value.peerAvatarURL?.absoluteString == "https://api.nexus-corp.ru/uploads/anna.jpg")
        #expect(value.direction == .incoming)
        #expect(value.media == .video)
        #expect(value.isMissed)
        #expect(value.durationSeconds == 12)
    }

    @Test("call history preserves encoded avatar paths and signed queries")
    func callHistoryRelativeAvatarPreservesEncodingAndQuery() throws {
        let data = Data(
            #"{"calls":[{"call_id":"encoded","peer_id":"user-encoded","peer_avatar_url":"/uploads/anna%20ivanova.jpg?token=abc%2Fdef&expires=123","direction":"outgoing","call_type":"audio","status":"completed"}]}"#.utf8
        )
        let values = try CallHistoryWireDecoder(
            mediaBaseURL: URL(string: "https://api.nexus-corp.ru/api")
        ).decode(data)

        let value = try #require(values.first)
        #expect(
            value.peerAvatarURL?.absoluteString
                == "https://api.nexus-corp.ru/uploads/anna%20ivanova.jpg?token=abc%2Fdef&expires=123"
        )
    }

    @Test("call motion is active only in live phases and stays bounded")
    func callMotionPolicy() {
        #expect(
            NexusCallMotionPolicy.showsHalo(for: .ringing)
        )
        #expect(
            NexusCallMotionPolicy.showsHalo(for: .connecting)
        )
        #expect(
            !NexusCallMotionPolicy.showsHalo(for: .connected)
        )
        #expect(
            !NexusCallMotionPolicy.showsHalo(for: .ended)
        )

        for phase in -8...8 {
            for index in -2...6 {
                let scale = NexusCallMotionPolicy.activityBarScale(
                    index: index,
                    phase: phase
                )
                #expect(scale >= 0.46)
                #expect(scale <= 1)
            }
        }

        #expect(
            NexusCallMotionPolicy.endDismissDelayMilliseconds(
                reduceMotion: true
            ) == 0
        )
        #expect(
            NexusCallMotionPolicy.endDismissDelayMilliseconds(
                reduceMotion: false
            ) == 220
        )
    }
}

private actor FixtureHTTPClient: NexusHTTPClient {
    private let response: HTTPResponse
    private(set) var lastRequest: APIRequest?

    init(response: HTTPResponse) {
        self.response = response
    }

    func send(_ request: APIRequest) async throws -> HTTPResponse {
        lastRequest = request
        return response
    }
}

private actor LostCallStartResponseHTTPClient: NexusHTTPClient {
    private let lookupResponse: HTTPResponse
    private(set) var requests: [APIRequest] = []

    init(lookupResponse: HTTPResponse) {
        self.lookupResponse = lookupResponse
    }

    func send(_ request: APIRequest) async throws -> HTTPResponse {
        requests.append(request)
        if requests.count == 1 {
            throw URLError(.networkConnectionLost)
        }
        return lookupResponse
    }
}

private enum AccountGateCallHTTPClientError: Error {
    case accountMismatch
}

/// Models the account-ownership check performed by `LiveAPIClient` immediately
/// before its lower transport is invoked. `inspectedRequests` reached the gate;
/// `transportedRequests` passed it and would be serialized onto the wire.
private actor AccountGateCallHTTPClient: NexusHTTPClient {
    private var activeAccountID: AccountID
    private(set) var inspectedRequests: [APIRequest] = []
    private(set) var transportedRequests: [APIRequest] = []

    init(activeAccountID: AccountID) {
        self.activeAccountID = activeAccountID
    }

    func switchActiveAccount(to accountID: AccountID) {
        activeAccountID = accountID
    }

    func send(_ request: APIRequest) async throws -> HTTPResponse {
        inspectedRequests.append(request)
        if request.requiresAuthentication {
            guard request.expectedAccountID == activeAccountID else {
                throw AccountGateCallHTTPClientError.accountMismatch
            }
        }
        transportedRequests.append(request)

        let body: Data
        switch request.path {
        case "/calls/start":
            body = Data(#"{"call_id":"server-call","status":"ringing"}"#.utf8)
        case "/calls/ice-servers":
            body = Data(
                #"{"ice_servers":[{"urls":["turns:turn.nexus.test:5349"],"username":"owner","credential":"TURN_SECRET"}]}"#.utf8
            )
        case let path where path.hasSuffix("/answer"):
            body = Data(#"{"status":"active"}"#.utf8)
        case let path where path.hasSuffix("/setup"):
            body = Data(#"{"status":"ringing","terminal":false}"#.utf8)
        default:
            body = Data()
        }
        return HTTPResponse(statusCode: 200, headers: [:], body: body)
    }
}

private func jsonObject(_ data: Data?) throws -> [String: Any]? {
    guard let data else { return nil }
    return try JSONSerialization.jsonObject(with: data) as? [String: Any]
}

private func iceCandidate(_ suffix: String) throws -> CallICECandidate {
    CallICECandidate(
        candidate: try CallSensitiveString("candidate-\(suffix)"),
        sdpMid: "0",
        sdpMLineIndex: 0
    )
}

private actor EventRecorder {
    private(set) var events: [String] = []
    func append(_ event: String) { events.append(event) }
}

private actor FakeREST: CallRESTServing {
    private let recorder: EventRecorder
    private var answerError: (any Error & Sendable)?
    private var setupError: (any Error & Sendable)?
    private var deliveredError: CallServerError?
    private var deliveredFailuresRemaining = 0
    private var setupResponses: [CallSetupSnapshot]
    private var outgoingStartResponse: CallStartResponse?
    private var outgoingICEServers: [RTCICEServerConfiguration] = []
    private(set) var answerBodies: [CallAnswerBody] = []
    private(set) var startBodies: [CallStartBody] = []
    private(set) var iceBodies: [(callID: CallID, body: CallICEBody)] = []
    private(set) var deliveredCount = 0
    private(set) var nativeDeliveredCount = 0
    private(set) var setupCount = 0
    private(set) var hangupCount = 0

    init(recorder: EventRecorder, setup: CallSetupSnapshot) {
        self.recorder = recorder
        setupResponses = [setup]
    }

    func setAnswerError(_ error: any Error & Sendable) { answerError = error }
    func setSetupError(_ error: (any Error & Sendable)?) { setupError = error }
    func setDeliveredError(_ error: CallServerError?) { deliveredError = error }
    func failNextDeliveredAttempts(_ count: Int) {
        deliveredFailuresRemaining = max(0, count)
    }
    func setSetupResponses(_ values: [CallSetupSnapshot]) { setupResponses = values }
    func configureOutgoing(
        response: CallStartResponse,
        iceServers: [RTCICEServerConfiguration]
    ) {
        outgoingStartResponse = response
        outgoingICEServers = iceServers
    }

    func start(body: CallStartBody) async throws -> CallStartResponse {
        startBodies.append(body)
        await recorder.append("rest.start")
        guard let outgoingStartResponse else {
            throw CallServerError.invalidResponse
        }
        return outgoingStartResponse
    }

    func iceServers() async throws -> [RTCICEServerConfiguration] {
        await recorder.append("rest.iceServers")
        guard !outgoingICEServers.isEmpty else {
            throw CallServerError.invalidResponse
        }
        return outgoingICEServers
    }

    func delivered(callID _: CallID, body _: CallDeliveredBody) async throws {
        deliveredCount += 1
        await recorder.append("rest.delivered")
        if deliveredFailuresRemaining > 0 {
            deliveredFailuresRemaining -= 1
            throw CallServerError.transport
        }
        if let deliveredError { throw deliveredError }
    }

    func nativeDelivered(callID _: CallID, body _: CallNativeDeliveredBody) async throws {
        nativeDeliveredCount += 1
        await recorder.append("rest.nativeDelivered")
    }

    func answer(callID _: CallID, body: CallAnswerBody) async throws -> CallAnswerResponse {
        answerBodies.append(body)
        await recorder.append("rest.answer")
        if let answerError { throw answerError }
        return CallAnswerResponse(
            status: .active,
            acceptedAt: Date(timeIntervalSince1970: 100),
            answerFromUserID: try CallUserID("ios-user"),
            answerSDPPresent: true
        )
    }

    func sendICE(callID: CallID, body: CallICEBody) async throws {
        iceBodies.append((callID, body))
        await recorder.append("rest.ice")
    }

    func hangup(callID _: CallID) async throws {
        hangupCount += 1
        await recorder.append("rest.hangup")
    }
    func reject(callID _: CallID) async throws { await recorder.append("rest.reject") }
    func nativeReject(callID _: CallID, body _: CallNativeRejectBody) async throws {
        await recorder.append("rest.nativeReject")
    }

    func setup(callID _: CallID) async throws -> CallSetupSnapshot {
        setupCount += 1
        await recorder.append("rest.setup")
        if let setupError { throw setupError }
        if setupResponses.count > 1 { return setupResponses.removeFirst() }
        return setupResponses[0]
    }
}

private actor SuspendedSetupREST: CallRESTServing {
    private let recorder: EventRecorder
    private var setupEntered = false
    private var setupContinuation: CheckedContinuation<CallSetupSnapshot, Never>?

    init(recorder: EventRecorder) { self.recorder = recorder }

    func waitUntilSetupEntered() async {
        while !setupEntered { await Task.yield() }
    }

    func resumeSetup(with snapshot: CallSetupSnapshot) {
        setupContinuation?.resume(returning: snapshot)
        setupContinuation = nil
    }

    func delivered(callID _: CallID, body _: CallDeliveredBody) async throws {
        await recorder.append("rest.delivered")
    }

    func nativeDelivered(callID _: CallID, body _: CallNativeDeliveredBody) async throws {}
    func answer(callID _: CallID, body _: CallAnswerBody) async throws -> CallAnswerResponse {
        CallAnswerResponse(status: .active)
    }
    func sendICE(callID _: CallID, body _: CallICEBody) async throws {}
    func hangup(callID _: CallID) async throws {}
    func reject(callID _: CallID) async throws {}
    func nativeReject(callID _: CallID, body _: CallNativeRejectBody) async throws {}

    func setup(callID _: CallID) async throws -> CallSetupSnapshot {
        setupEntered = true
        await recorder.append("rest.setup.suspended")
        return await withCheckedContinuation { continuation in
            setupContinuation = continuation
        }
    }
}

private actor FakeSignaling: CallSignalingSending {
    private let recorder: EventRecorder
    private(set) var events: [CallSignalingOutboundEvent] = []

    init(recorder: EventRecorder) { self.recorder = recorder }

    func send(_ event: CallSignalingOutboundEvent) async throws {
        events.append(event)
        await recorder.append("signaling.send")
    }
}

private actor FakePeer: CallPeerConnection {
    private let recorder: EventRecorder
    private var localDescriptionCallback: (@Sendable () async -> Void)?
    private(set) var closeCount = 0
    private(set) var remoteCandidates: [CallICECandidate] = []
    private(set) var remoteDescriptions: [CallSessionDescription] = []
    private(set) var localDescriptions: [CallSessionDescription] = []

    init(recorder: EventRecorder) { self.recorder = recorder }

    func setLocalDescriptionCallback(
        _ callback: @escaping @Sendable () async -> Void
    ) {
        localDescriptionCallback = callback
    }

    func addLocalTracks(video _: Bool) async throws {
        await recorder.append("peer.tracks")
    }

    func setRemoteDescription(_ description: CallSessionDescription) async throws {
        remoteDescriptions.append(description)
        await recorder.append("peer.remote")
    }

    func createOffer() async throws -> CallSessionDescription {
        await recorder.append("peer.createOffer")
        return CallSessionDescription(
            type: .offer,
            sdp: try CallSensitiveString("LOCAL_OFFER_SECRET")
        )
    }

    func createAnswer() async throws -> CallSessionDescription {
        await recorder.append("peer.createAnswer")
        return CallSessionDescription(
            type: .answer,
            sdp: try CallSensitiveString("LOCAL_ANSWER_SECRET")
        )
    }

    func setLocalDescription(_ description: CallSessionDescription) async throws {
        localDescriptions.append(description)
        await recorder.append("peer.local")
        await localDescriptionCallback?()
    }

    func addRemoteICECandidate(_ candidate: CallICECandidate) async throws {
        remoteCandidates.append(candidate)
        await recorder.append("peer.remoteICE")
    }

    func close() async {
        closeCount += 1
        await recorder.append("peer.close")
    }
}

private actor FakePeerFactory: CallPeerConnectionFactory {
    private let peer: FakePeer
    private let recorder: EventRecorder
    private(set) var makeCount = 0
    private(set) var callIDs: [CallID] = []
    private(set) var iceServerBatches: [[RTCICEServerConfiguration]] = []

    init(peer: FakePeer, recorder: EventRecorder) {
        self.peer = peer
        self.recorder = recorder
    }

    func makePeerConnection(
        callID: CallID,
        iceServers: [RTCICEServerConfiguration]
    ) async throws -> any CallPeerConnection {
        makeCount += 1
        callIDs.append(callID)
        iceServerBatches.append(iceServers)
        await recorder.append("peer.factory")
        return peer
    }
}

private actor FakeCallKit: CallKitReporting {
    private let recorder: EventRecorder
    private(set) var incoming: [CallKitIncomingCall] = []
    private(set) var ended: [(CallID, UUID, CallTerminalDisposition)] = []
    private(set) var outgoingStarted: [UUID] = []
    private(set) var outgoingConnected: [(CallID, UUID)] = []

    init(recorder: EventRecorder) { self.recorder = recorder }

    func reportIncoming(_ call: CallKitIncomingCall) async throws {
        incoming.append(call)
        await recorder.append("callkit.incoming")
    }

    func reportOutgoingStartedConnecting(uuid: UUID, at _: Date) async {
        outgoingStarted.append(uuid)
        await recorder.append("callkit.outgoing.started")
    }

    func reportOutgoingConnected(
        callID: CallID,
        uuid: UUID,
        at _: Date
    ) async {
        outgoingConnected.append((callID, uuid))
        await recorder.append("callkit.outgoing.connected")
    }

    func reportEnded(
        callID: CallID,
        uuid: UUID,
        at _: Date,
        disposition: CallTerminalDisposition
    ) async {
        ended.append((callID, uuid, disposition))
        await recorder.append("callkit.ended")
    }
}

private actor FakeAnswerAction: CallAnswerActionCompleting {
    private let recorder: EventRecorder
    private(set) var fulfillCount = 0
    private(set) var failCount = 0

    init(recorder: EventRecorder) { self.recorder = recorder }

    func fulfill() async {
        fulfillCount += 1
        await recorder.append("action.fulfill")
    }

    func fail() async {
        failCount += 1
        await recorder.append("action.fail")
    }
}

private actor FakeAnswerPreflight: CallAnswerPreflighting {
    private let granted: Bool
    private let recorder: EventRecorder?
    private(set) var prepareCount = 0

    init(granted: Bool, recorder: EventRecorder? = nil) {
        self.granted = granted
        self.recorder = recorder
    }

    func prepareForAnswer() async -> Bool {
        prepareCount += 1
        await recorder?.append("preflight")
        return granted
    }
}

private actor FakeMicrophonePermissionProvider:
    CallMicrophonePermissionProviding
{
    private let state: CallMicrophoneAuthorization
    private let requestResult: Bool
    private(set) var requestCount = 0

    init(
        authorization: CallMicrophoneAuthorization,
        requestResult: Bool
    ) {
        state = authorization
        self.requestResult = requestResult
    }

    func authorization() async -> CallMicrophoneAuthorization { state }

    func requestAccess() async -> Bool {
        requestCount += 1
        return requestResult
    }
}

private actor ManualExpirySleeper {
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private(set) var durations: [Duration] = []

    func sleep(for duration: Duration) async throws {
        durations.append(duration)
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
        try Task.checkCancellation()
    }

    func waitUntilCount(_ expected: Int) async {
        while waiters.count < expected { await Task.yield() }
    }

    func waitUntilDurationCount(_ expected: Int) async {
        while durations.count < expected { await Task.yield() }
    }

    func releaseNext() {
        guard !waiters.isEmpty else { return }
        waiters.removeFirst().resume()
    }
}

private actor CallDeliverySessionValidity {
    private var valid = true

    func invalidate() { valid = false }
    func isValid() -> Bool { valid }
}

private actor NonCooperativeExpirySleeper {
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func sleep(for _: Duration) async {
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }

    func waitUntilCount(_ expected: Int) async {
        while waiters.count < expected { await Task.yield() }
    }

    func releaseNext() {
        guard !waiters.isEmpty else { return }
        waiters.removeFirst().resume()
    }
}

private func eventually(
    attempts: Int = 200,
    _ condition: @escaping @Sendable () async -> Bool
) async -> Bool {
    for _ in 0..<attempts {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return await condition()
}

private actor SuspendedCallAccessTokenProvider {
    private var continuation:
        CheckedContinuation<CallSensitiveString?, Never>?
    private var requested = false

    func provide(for _: String) async -> CallSensitiveString? {
        requested = true
        return await withCheckedContinuation { continuation in
            self.continuation = continuation
        }
    }

    func waitUntilRequested() async {
        while !requested || continuation == nil {
            await Task.yield()
        }
    }

    func release(_ token: CallSensitiveString?) {
        continuation?.resume(returning: token)
        continuation = nil
    }
}

private final class CallWebSocketFactoryRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var sockets: [any CallSignalingWebSocket]
    private var creations = 0

    init(sockets: [any CallSignalingWebSocket]) {
        self.sockets = sockets
    }

    var creationCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return creations
    }

    func make(
        url _: URL,
        protocols _: [String]
    ) -> any CallSignalingWebSocket {
        lock.lock()
        defer { lock.unlock() }
        creations += 1
        guard !sockets.isEmpty else {
            preconditionFailure("Unexpected call-signaling socket creation")
        }
        return sockets.removeFirst()
    }
}

private enum ManualCallWebSocketFailure: Error {
    case closed
}

private actor ManualCallWebSocketInbox {
    private enum Outcome: @unchecked Sendable {
        case message(URLSessionWebSocketTask.Message)
        case failure
    }

    private var outcomes: [Outcome] = []
    private var waiter: CheckedContinuation<
        URLSessionWebSocketTask.Message,
        any Error
    >?
    private(set) var receiveCount = 0

    func receive() async throws -> URLSessionWebSocketTask.Message {
        receiveCount += 1
        if !outcomes.isEmpty {
            return try consume(outcomes.removeFirst())
        }
        return try await withCheckedThrowingContinuation { continuation in
            waiter = continuation
        }
    }

    func deliver(_ message: URLSessionWebSocketTask.Message) {
        if let waiter {
            self.waiter = nil
            waiter.resume(returning: message)
        } else {
            outcomes.append(.message(message))
        }
    }

    func fail() {
        if let waiter {
            self.waiter = nil
            waiter.resume(throwing: ManualCallWebSocketFailure.closed)
        } else {
            outcomes.append(.failure)
        }
    }

    func waitUntilReceiving() async {
        while receiveCount == 0 || waiter == nil {
            await Task.yield()
        }
    }

    private func consume(
        _ outcome: Outcome
    ) throws -> URLSessionWebSocketTask.Message {
        switch outcome {
        case let .message(message):
            return message
        case .failure:
            throw ManualCallWebSocketFailure.closed
        }
    }
}

private final class ManualCallSignalingWebSocket: CallSignalingWebSocket,
    @unchecked Sendable
{
    let platformTask: URLSessionWebSocketTask? = nil
    private let inbox = ManualCallWebSocketInbox()
    private let lock = NSLock()
    private var storedCloseCode =
        URLSessionWebSocketTask.CloseCode.normalClosure.rawValue

    var closeCodeValue: Int {
        lock.lock()
        defer { lock.unlock() }
        return storedCloseCode
    }

    func resume() {}

    func cancel(
        with _: URLSessionWebSocketTask.CloseCode,
        reason _: Data?
    ) {}

    func send(_: URLSessionWebSocketTask.Message) async throws {}

    func receive() async throws -> URLSessionWebSocketTask.Message {
        try await inbox.receive()
    }

    func probeOpen(timeout _: Duration) async throws {}

    func waitUntilReceiving() async {
        await inbox.waitUntilReceiving()
    }

    func deliver(_ message: URLSessionWebSocketTask.Message) async {
        await inbox.deliver(message)
    }

    func failPendingReceive(
        closeCode: URLSessionWebSocketTask.CloseCode = .normalClosure
    ) async {
        lock.withLock {
            storedCloseCode = closeCode.rawValue
        }
        await inbox.fail()
    }
}

private actor CallInboundEventRecorder {
    private var events: [CallSignalingInboundEvent] = []

    var callIDs: [String] {
        events.map(\.callID.rawValue)
    }

    func append(_ event: CallSignalingInboundEvent) {
        events.append(event)
    }
}

private actor CallDisconnectRecorder {
    private(set) var reasons: [CallSignalingDisconnectReason] = []
    private(set) var shouldReconnectValues: [Bool] = []
    private(set) var updateLatchValues: [Bool] = []

    var count: Int { shouldReconnectValues.count }

    func append(
        reason: CallSignalingDisconnectReason,
        updateWasLatched: Bool
    ) {
        reasons.append(reason)
        shouldReconnectValues.append(reason.shouldReconnect)
        updateLatchValues.append(updateWasLatched)
    }
}

private actor SuspendedFirstConnectTransport: CallSignalingTransport {
    private(set) var connectCount = 0
    private var firstConnectContinuation: CheckedContinuation<Void, Never>?

    func connect(configuration _: CallSignalingConfiguration) async {
        connectCount += 1
        guard connectCount == 1 else { return }
        await withCheckedContinuation { continuation in
            firstConnectContinuation = continuation
        }
    }

    func waitUntilFirstConnectIsSuspended() async {
        while firstConnectContinuation == nil {
            await Task.yield()
        }
    }

    func releaseFirstConnect() {
        firstConnectContinuation?.resume()
        firstConnectContinuation = nil
    }

    func send(_: CallSignalingOutboundEvent) async throws {}
    func sendPong(_: Data?) async throws {}
    func disconnect() async {}
}

private enum SuspendedSendFailure: Error {
    case failed
}

private actor SuspendedFirstSendTransport: CallSignalingTransport {
    private var firstSendContinuation:
        CheckedContinuation<Void, any Error>?
    private(set) var successfulEvents: [CallSignalingOutboundEvent] = []
    private var sendCount = 0

    func connect(configuration _: CallSignalingConfiguration) async throws {}

    func send(_ event: CallSignalingOutboundEvent) async throws {
        sendCount += 1
        if sendCount == 1 {
            try await withCheckedThrowingContinuation { continuation in
                firstSendContinuation = continuation
            }
        } else {
            successfulEvents.append(event)
        }
    }

    func waitUntilFirstSendIsSuspended() async {
        while firstSendContinuation == nil {
            await Task.yield()
        }
    }

    func failFirstSend() {
        firstSendContinuation?.resume(throwing: SuspendedSendFailure.failed)
        firstSendContinuation = nil
    }

    func sendPong(_: Data?) async throws {}
    func disconnect() async {}
}

private actor FakeTransport: CallSignalingTransport {
    private(set) var connectCount = 0
    private(set) var disconnectCount = 0
    private(set) var pongCount = 0
    private(set) var sent: [CallSignalingOutboundEvent] = []

    func connect(configuration _: CallSignalingConfiguration) async throws {
        connectCount += 1
    }

    func send(_ event: CallSignalingOutboundEvent) async throws { sent.append(event) }
    func sendPong(_: Data?) async throws { pongCount += 1 }
    func disconnect() async { disconnectCount += 1 }
}

private struct OutgoingCoordinatorFixture {
    let now: Date
    let uuid: UUID
    let callID: CallID
    let peerID: CallUserID
    let iceServers: [RTCICEServerConfiguration]
    let recorder: EventRecorder
    let rest: FakeREST
    let signaling: FakeSignaling
    let peer: FakePeer
    let factory: FakePeerFactory
    let callKit: FakeCallKit
    let coordinator: CallCoordinator

    static func make(
        outgoingSleep: @escaping CallExpirySleep = { duration in
            try await Task.sleep(for: duration)
        }
    ) async throws -> Self {
        let now = Date(timeIntervalSince1970: 2_000)
        let uuid = UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE")!
        let callID = try CallID("outgoing-call-1")
        let peerID = try CallUserID("android-user")
        let iceServers = [
            RTCICEServerConfiguration(
                urls: ["turn:turn.nexus.test:3478"],
                username: "ios-user",
                credential: try CallSensitiveString("TURN_SECRET")
            ),
        ]
        let recorder = EventRecorder()
        let rest = FakeREST(
            recorder: recorder,
            setup: CallSetupSnapshot(status: .ringing)
        )
        await rest.configureOutgoing(
            response: CallStartResponse(callID: callID, status: .ringing),
            iceServers: iceServers
        )
        let signaling = FakeSignaling(recorder: recorder)
        let peer = FakePeer(recorder: recorder)
        let factory = FakePeerFactory(peer: peer, recorder: recorder)
        let callKit = FakeCallKit(recorder: recorder)
        let coordinator = CallCoordinator(
            rest: rest,
            signaling: signaling,
            peerFactory: factory,
            callKit: callKit,
            answerPreflight: FakeAnswerPreflight(
                granted: true,
                recorder: recorder
            ),
            now: { now },
            outgoingTimeout: .seconds(45),
            outgoingSleep: outgoingSleep
        )
        return Self(
            now: now,
            uuid: uuid,
            callID: callID,
            peerID: peerID,
            iceServers: iceServers,
            recorder: recorder,
            rest: rest,
            signaling: signaling,
            peer: peer,
            factory: factory,
            callKit: callKit,
            coordinator: coordinator
        )
    }
}

private struct CoordinatorFixture {
    let now: Date
    let callID: CallID
    let payload: IncomingCallPayload
    let recorder: EventRecorder
    let rest: FakeREST
    let signaling: FakeSignaling
    let peer: FakePeer
    let factory: FakePeerFactory
    let callKit: FakeCallKit
    let coordinator: CallCoordinator

    static func make(
        expiresAt: Date? = nil,
        answerPreflight: (any CallAnswerPreflighting)? = nil,
        expirySleep: @escaping CallExpirySleep = { duration in
            try await Task.sleep(for: duration)
        },
        deliveryAcknowledgementSleep: @escaping CallExpirySleep = { duration in
            try await Task.sleep(for: duration)
        },
        peerDisconnectSleep: @escaping CallExpirySleep = { duration in
            try await Task.sleep(for: duration)
        }
    ) async throws -> Self {
        let now = Date(timeIntervalSince1970: 1_000)
        let callID = try CallID("call-1")
        let recorder = EventRecorder()
        let rest = FakeREST(
            recorder: recorder,
            setup: CallSetupSnapshot(
                status: .ringing,
                offer: CallSessionDescription(
                    type: .offer,
                    sdp: try CallSensitiveString("AUTHORITATIVE_OFFER")
                ),
                iceServers: [RTCICEServerConfiguration(
                    urls: ["turns:turn.nexus.test:5349"],
                    username: "ios-user",
                    credential: try CallSensitiveString("TURN_SECRET")
                )]
            )
        )
        let signaling = FakeSignaling(recorder: recorder)
        let peer = FakePeer(recorder: recorder)
        let factory = FakePeerFactory(peer: peer, recorder: recorder)
        let callKit = FakeCallKit(recorder: recorder)
        let payload = IncomingCallPayload(
            callID: callID,
            callerID: try CallUserID("android-user"),
            offer: CallSessionDescription(
                type: .offer,
                sdp: try CallSensitiveString("PUSH_OFFER")
            ),
            mediaType: .audio,
            deliverySecret: try CallSensitiveString("DELIVERY_SECRET"),
            expiresAt: expiresAt ?? now.addingTimeInterval(300)
        )
        let coordinator = CallCoordinator(
            rest: rest,
            signaling: signaling,
            peerFactory: factory,
            callKit: callKit,
            answerPreflight: answerPreflight
                ?? FakeAnswerPreflight(granted: true),
            now: { now },
            uuid: { UUID(uuidString: "00000000-0000-0000-0000-000000000001")! },
            expirySleep: expirySleep,
            deliveryAcknowledgementSleep: deliveryAcknowledgementSleep,
            peerDisconnectSleep: peerDisconnectSleep
        )
        await peer.setLocalDescriptionCallback {
            try? await coordinator.localICEGenerated(
                callID: callID,
                candidate: CallICECandidate(
                    candidate: try CallSensitiveString("LOCAL_ICE_DURING_SET_LOCAL"),
                    sdpMid: "0",
                    sdpMLineIndex: 0
                )
            )
        }
        return Self(
            now: now,
            callID: callID,
            payload: payload,
            recorder: recorder,
            rest: rest,
            signaling: signaling,
            peer: peer,
            factory: factory,
            callKit: callKit,
            coordinator: coordinator
        )
    }
}
