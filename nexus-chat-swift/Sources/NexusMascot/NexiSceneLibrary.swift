import CoreGraphics
import Foundation

enum NexiSceneLibrary {
    static let rig = NexiRigDefinition(nodes: rigNodes)

    static let scenes: [NexiSceneID: NexiSceneDefinition] = {
        Dictionary(
            uniqueKeysWithValues: NexiSceneID.allCases.map {
                ($0, makeScene($0))
            }
        )
    }()

    static func definition(for id: NexiSceneID) -> NexiSceneDefinition {
        // `allCases` and the dictionary are built from the same source.
        scenes[id]!
    }

    private static let rigNodes: [NexiRigNodeDefinition] = [
        group(.root, parent: nil, pivot: CGPoint(x: 0.5, y: 0.80), z: 0),
        art(
            .tail,
            parent: .root,
            atlas: .character,
            pixels: (96, 438, 266, 311, 1_254, 1_254),
            frame: CGRect(x: 20, y: 105, width: 94, height: 110),
            pivot: CGPoint(x: 0.83, y: 0.83),
            z: 1
        ),
        group(.body, parent: .root, pivot: CGPoint(x: 0.5, y: 0.78), z: 2),
        art(
            .torso,
            parent: .body,
            atlas: .character,
            pixels: (478, 64, 266, 355, 1_254, 1_254),
            frame: CGRect(x: 86.5, y: 108, width: 83, height: 111),
            pivot: CGPoint(x: 0.5, y: 0.16),
            z: 2
        ),
        art(
            .leftArm,
            parent: .body,
            atlas: .character,
            pixels: (445, 469, 135, 270, 1_254, 1_254),
            frame: CGRect(x: 75, y: 111, width: 42, height: 84),
            pivot: CGPoint(x: 0.58, y: 0.08),
            z: 3
        ),
        art(
            .rightArm,
            parent: .body,
            atlas: .character,
            pixels: (708, 469, 135, 270, 1_254, 1_254),
            frame: CGRect(x: 139, y: 111, width: 42, height: 84),
            pivot: CGPoint(x: 0.42, y: 0.08),
            z: 3
        ),
        art(
            .waveArm,
            parent: .body,
            atlas: .character,
            pixels: (952, 483, 229, 196, 1_254, 1_254),
            frame: CGRect(x: 143, y: 79, width: 77, height: 66),
            pivot: CGPoint(x: 0.13, y: 0.76),
            z: 4,
            opacity: 0
        ),
        group(.head, parent: .root, pivot: CGPoint(x: 0.5, y: 0.57), z: 10),
        art(
            .leftEar,
            parent: .head,
            atlas: .character,
            pixels: (797, 86, 202, 270, 1_254, 1_254),
            frame: CGRect(x: 66, y: 18, width: 48, height: 64),
            pivot: CGPoint(x: 0.62, y: 0.90),
            z: 1
        ),
        art(
            .rightEar,
            parent: .head,
            atlas: .character,
            pixels: (1_016, 86, 203, 269, 1_254, 1_254),
            frame: CGRect(x: 141, y: 18, width: 48, height: 64),
            pivot: CGPoint(x: 0.38, y: 0.90),
            z: 1
        ),
        art(
            .headBase,
            parent: .head,
            atlas: .headBase,
            pixels: (159, 150, 961, 857, 1_254, 1_254),
            frame: CGRect(x: 52, y: 40, width: 152, height: 135.5),
            pivot: CGPoint(x: 0.5, y: 0.84),
            z: 2
        ),
        art(
            .eyes,
            parent: .head,
            atlas: .face,
            pixels: (971, 288, 268, 112, 1_774, 887),
            frame: CGRect(x: 88, y: 104, width: 80, height: 34),
            pivot: CGPoint(x: 0.5, y: 0.5),
            z: 4
        ),
        art(
            .closedEyes,
            parent: .head,
            atlas: .face,
            pixels: (1_379, 332, 296, 47, 1_774, 887),
            frame: CGRect(x: 91, y: 113, width: 74, height: 12),
            pivot: CGPoint(x: 0.5, y: 0.5),
            z: 5,
            opacity: 0
        ),
        art(
            .happyMouth,
            parent: .head,
            atlas: .face,
            pixels: (182, 644, 159, 99, 1_774, 887),
            frame: CGRect(x: 110, y: 139, width: 36, height: 22),
            pivot: CGPoint(x: 0.5, y: 0.5),
            z: 5
        ),
        art(
            .surpriseMouth,
            parent: .head,
            atlas: .face,
            pixels: (662, 649, 69, 93, 1_774, 887),
            frame: CGRect(x: 121, y: 139, width: 14, height: 20),
            pivot: CGPoint(x: 0.5, y: 0.5),
            z: 6,
            opacity: 0
        ),
        art(
            .neutralBrows,
            parent: .head,
            atlas: .face,
            pixels: (983, 662, 247, 49, 1_774, 887),
            frame: CGRect(x: 94, y: 96, width: 68, height: 13),
            pivot: CGPoint(x: 0.5, y: 0.5),
            z: 6
        ),
        art(
            .curiousBrows,
            parent: .head,
            atlas: .face,
            pixels: (1_409, 625, 243, 59, 1_774, 887),
            frame: CGRect(x: 94, y: 94, width: 68, height: 16),
            pivot: CGPoint(x: 0.5, y: 0.5),
            z: 7,
            opacity: 0
        ),
        group(.prop, parent: .root, pivot: CGPoint(x: 0.5, y: 0.5), z: 20),
        group(.accentA, parent: .root, pivot: CGPoint(x: 0.5, y: 0.5), z: 21),
        group(.accentB, parent: .root, pivot: CGPoint(x: 0.5, y: 0.5), z: 22),
    ]

    private static func makeScene(_ id: NexiSceneID) -> NexiSceneDefinition {
        let expression: NexiExpression
        let prop: NexiPropKind
        switch id {
        case .emptyInbox, .emptyConversation:
            expression = .happy
            prop = .paperPlane
        case .emptyArchive:
            expression = .sleepy
            prop = .sleep
        case .emptySearch, .emptyRecentSearch:
            expression = .curious
            prop = .magnifier
        case .emptyCalls, .noMissedCalls:
            expression = id == .emptyCalls ? .curious : .happy
            prop = .phone
        case .emptySavedMessages:
            expression = .happy
            prop = .note
        case .emptyContacts, .emptyCommunities:
            expression = .happy
            prop = .chatBubbles
        }

        return NexiSceneDefinition(
            id: id,
            expression: expression,
            prop: prop,
            intro: intro(id),
            ambient: ambient(id),
            moments: [
                NexiWeightedClip(
                    clip: primaryIdle(id, prop: prop),
                    weight: 34
                ),
                NexiWeightedClip(
                    clip: secondaryIdle(id),
                    weight: 27
                ),
                NexiWeightedClip(
                    clip: joyfulBounce(id, prop: prop),
                    weight: 21
                ),
                NexiWeightedClip(
                    clip: friendlyWave(id),
                    weight: 18
                ),
            ]
        )
    }

    private static func intro(_ id: NexiSceneID) -> NexiClipDefinition {
        clip(
            "\(id.rawValue).intro",
            duration: 0.78,
            transforms: [
                track(.root, [
                    frame(0, .offset(y: 14, scaleX: 0.86, scaleY: 0.86), .easeOut),
                    frame(0.58, .offset(y: -2.5, scaleX: 1.035, scaleY: 1.035), .spring),
                    frame(0.82, .offset(y: 0.8, scaleX: 0.992, scaleY: 0.992), .easeInOut),
                    frame(1, .identity, .easeInOut),
                ]),
                track(.head, [
                    frame(0, .offset(y: 3, rotation: -5), .easeOut),
                    frame(0.62, .offset(y: -1, rotation: 2.2), .spring),
                    frame(1, .identity, .easeInOut),
                ]),
                track(.leftEar, [
                    frame(0, .offset(rotation: -9), .easeOut),
                    frame(0.66, .offset(rotation: 4), .spring),
                    frame(1, .identity, .easeInOut),
                ]),
                track(.rightEar, [
                    frame(0, .offset(rotation: 8), .easeOut),
                    frame(0.7, .offset(rotation: -3.5), .spring),
                    frame(1, .identity, .easeInOut),
                ]),
                track(.tail, [
                    frame(0, .offset(rotation: -12, scaleX: 0.94, scaleY: 0.96), .easeOut),
                    frame(0.72, .offset(rotation: 5), .spring),
                    frame(1, .identity, .easeInOut),
                ]),
            ]
        )
    }

    private static func ambient(_ id: NexiSceneID) -> NexiClipDefinition {
        let sleepy = id == .emptyArchive
        let duration: TimeInterval
        let tailAmplitude: Double
        let bodyTravel: Double
        let headTravel: Double
        let earAmplitude: Double
        switch id {
        case .emptyArchive:
            duration = 4.8
            tailAmplitude = 1.7
            bodyTravel = 0.65
            headTravel = 0.9
            earAmplitude = 0.55
        case .emptyCalls, .noMissedCalls:
            duration = 3.15
            tailAmplitude = 6.2
            bodyTravel = 1.1
            headTravel = 1.55
            earAmplitude = 1.65
        case .emptyContacts, .emptyCommunities:
            duration = 3.25
            tailAmplitude = 6.8
            bodyTravel = 1.2
            headTravel = 1.4
            earAmplitude = 1.5
        case .emptySearch, .emptyRecentSearch:
            duration = 3.65
            tailAmplitude = 4.5
            bodyTravel = 0.95
            headTravel = 1.45
            earAmplitude = 1.95
        case .emptyInbox, .emptyConversation, .emptySavedMessages:
            duration = 3.4
            tailAmplitude = 5.7
            bodyTravel = 1.05
            headTravel = 1.35
            earAmplitude = 1.3
        }
        return clip(
            "\(id.rawValue).ambient",
            duration: duration,
            loop: .forever,
            transforms: [
                track(.body, [
                    frame(0, .identity, .easeInOut),
                    frame(0.5, .offset(
                        y: bodyTravel,
                        scaleX: sleepy ? 0.996 : 0.991,
                        scaleY: sleepy ? 1.008 : 1.016
                    ), .easeInOut),
                    frame(1, .identity, .easeInOut),
                ]),
                track(.head, [
                    frame(0, .offset(y: 0.15, rotation: -headTravel * 0.42), .easeInOut),
                    frame(0.5, .offset(y: headTravel, rotation: headTravel * 0.48), .easeInOut),
                    frame(1, .offset(y: 0.15, rotation: -headTravel * 0.42), .easeInOut),
                ]),
                track(.tail, [
                    frame(0, .offset(rotation: -tailAmplitude), .easeInOut),
                    frame(0.5, .offset(rotation: tailAmplitude), .easeInOut),
                    frame(1, .offset(rotation: -tailAmplitude), .easeInOut),
                ]),
                track(.leftEar, [
                    frame(0, .offset(rotation: -earAmplitude), .easeInOut),
                    frame(0.55, .offset(rotation: earAmplitude), .easeInOut),
                    frame(1, .offset(rotation: -earAmplitude), .easeInOut),
                ]),
                track(.rightEar, [
                    frame(0, .offset(rotation: earAmplitude * 0.92), .easeInOut),
                    frame(0.47, .offset(rotation: -earAmplitude * 0.94), .easeInOut),
                    frame(1, .offset(rotation: earAmplitude * 0.92), .easeInOut),
                ]),
            ]
        )
    }

    private static func primaryIdle(
        _ id: NexiSceneID,
        prop: NexiPropKind
    ) -> NexiClipDefinition {
        switch prop {
        case .paperPlane:
            return propSweep(
                id: "\(id.rawValue).watchPlane",
                rotation: -18...16,
                headRotation: -4...5
            )
        case .phone:
            return phoneCheck(id)
        case .magnifier:
            return magnifierScan(id)
        case .sleep:
            return sleepyDream(id)
        case .note:
            return noteRead(id)
        case .chatBubbles:
            return connectBubbles(id)
        case .none:
            return secondaryIdle(id)
        }
    }

    private static func secondaryIdle(_ id: NexiSceneID) -> NexiClipDefinition {
        clip(
            "\(id.rawValue).earCuriosity",
            duration: 1.35,
            transforms: [
                track(.head, [
                    frame(0, .identity, .easeInOut),
                    frame(0.22, .offset(x: -1, y: 0.5, rotation: -2.4), .easeOut),
                    frame(0.48, .offset(x: 1, y: -0.4, rotation: 1.8), .spring),
                    frame(0.72, .offset(rotation: -0.7), .easeInOut),
                    frame(1, .identity, .easeInOut),
                ]),
                track(.eyes, [
                    frame(0, .identity, .easeInOut),
                    frame(0.26, .offset(x: -2.2, y: 0.5), .easeOut),
                    frame(0.52, .offset(x: 2.0, y: -0.25), .easeInOut),
                    frame(1, .identity, .easeInOut),
                ]),
                track(.leftEar, [
                    frame(0, .identity, .easeInOut),
                    frame(0.18, .offset(rotation: -8), .spring),
                    frame(0.36, .offset(rotation: 3), .spring),
                    frame(0.58, .offset(rotation: -2), .easeInOut),
                    frame(1, .identity, .easeInOut),
                ]),
                track(.rightEar, [
                    frame(0, .identity, .easeInOut),
                    frame(0.30, .offset(rotation: 5), .spring),
                    frame(0.54, .offset(rotation: -2), .spring),
                    frame(1, .identity, .easeInOut),
                ]),
                track(.tail, [
                    frame(0, .identity, .easeInOut),
                    frame(0.38, .offset(rotation: 8), .easeOut),
                    frame(0.68, .offset(rotation: -4), .spring),
                    frame(1, .identity, .easeInOut),
                ]),
            ]
        )
    }

    private static func joyfulBounce(
        _ id: NexiSceneID,
        prop: NexiPropKind
    ) -> NexiClipDefinition {
        var transforms = [
            track(.root, [
                frame(0, .identity, .easeInOut),
                frame(0.13, .offset(y: 4, scaleX: 1.035, scaleY: 0.94), .easeOut),
                frame(0.42, .offset(y: -10, scaleX: 0.97, scaleY: 1.06), .spring),
                frame(0.61, .offset(y: 1.5, scaleX: 1.018, scaleY: 0.982), .spring),
                frame(0.80, .offset(y: -1, scaleX: 0.995, scaleY: 1.008), .easeInOut),
                frame(1, .identity, .easeInOut),
            ]),
            track(.head, [
                frame(0, .identity, .easeInOut),
                frame(0.18, .offset(y: 2, rotation: -2), .easeOut),
                frame(0.48, .offset(y: -2.5, rotation: 3), .spring),
                frame(0.74, .offset(rotation: -1), .spring),
                frame(1, .identity, .easeInOut),
            ]),
            track(.leftEar, [
                frame(0, .identity, .easeInOut),
                frame(0.45, .offset(rotation: -8), .spring),
                frame(0.68, .offset(rotation: 3), .spring),
                frame(1, .identity, .easeInOut),
            ]),
            track(.rightEar, [
                frame(0, .identity, .easeInOut),
                frame(0.48, .offset(rotation: 7), .spring),
                frame(0.72, .offset(rotation: -2.5), .spring),
                frame(1, .identity, .easeInOut),
            ]),
            track(.tail, [
                frame(0, .identity, .easeInOut),
                frame(0.30, .offset(rotation: -8), .easeOut),
                frame(0.57, .offset(rotation: 14), .spring),
                frame(0.80, .offset(rotation: -5), .spring),
                frame(1, .identity, .easeInOut),
            ]),
        ]
        var opacity: [NexiOpacityTrack] = []
        if prop != .none {
            transforms.append(track(.prop, [
                frame(0, .offset(y: 8, rotation: -8, scaleX: 0.72, scaleY: 0.72), .easeOut),
                frame(0.44, .offset(y: -7, rotation: 4, scaleX: 1.08, scaleY: 1.08), .spring),
                frame(0.78, .offset(y: -2, rotation: -2, scaleX: 0.98, scaleY: 0.98), .spring),
                frame(1, .identity, .easeInOut),
            ]))
            opacity.append(opacityTrack(.prop, [
                opacityFrame(0, 0, .easeOut),
                opacityFrame(0.14, 1, .easeOut),
                opacityFrame(0.82, 1, .easeInOut),
                opacityFrame(1, 0, .easeInOut),
            ]))
        }
        return clip(
            "\(id.rawValue).joyfulBounce",
            duration: 0.96,
            transforms: transforms,
            opacity: opacity
        )
    }

    private static func friendlyWave(_ id: NexiSceneID) -> NexiClipDefinition {
        clip(
            "\(id.rawValue).friendlyWave",
            duration: 1.12,
            transforms: [
                track(.body, [
                    frame(0, .identity, .easeInOut),
                    frame(0.18, .offset(x: -1.5, rotation: -1.5), .easeOut),
                    frame(0.48, .offset(x: 1, rotation: 1), .spring),
                    frame(1, .identity, .easeInOut),
                ]),
                track(.head, [
                    frame(0, .identity, .easeInOut),
                    frame(0.24, .offset(x: -1, rotation: -3), .easeOut),
                    frame(0.55, .offset(x: 1, rotation: 2), .spring),
                    frame(1, .identity, .easeInOut),
                ]),
                track(.waveArm, [
                    frame(0, .offset(rotation: -20, scaleX: 0.9, scaleY: 0.9), .easeOut),
                    frame(0.22, .offset(rotation: 8), .spring),
                    frame(0.40, .offset(rotation: -12), .easeInOut),
                    frame(0.58, .offset(rotation: 10), .spring),
                    frame(0.76, .offset(rotation: -8), .spring),
                    frame(1, .offset(rotation: -18, scaleX: 0.92, scaleY: 0.92), .easeInOut),
                ]),
                track(.tail, [
                    frame(0, .identity, .easeInOut),
                    frame(0.35, .offset(rotation: 11), .easeOut),
                    frame(0.68, .offset(rotation: -5), .spring),
                    frame(1, .identity, .easeInOut),
                ]),
            ],
            opacity: [
                opacityTrack(.rightArm, [
                    opacityFrame(0, 1, .linear),
                    opacityFrame(0.12, 0, .easeOut),
                    opacityFrame(0.88, 0, .linear),
                    opacityFrame(1, 1, .easeInOut),
                ]),
                opacityTrack(.waveArm, [
                    opacityFrame(0, 0, .linear),
                    opacityFrame(0.12, 1, .easeOut),
                    opacityFrame(0.88, 1, .linear),
                    opacityFrame(1, 0, .easeInOut),
                ]),
            ]
        )
    }

    private static func propSweep(
        id: String,
        rotation: ClosedRange<Double>,
        headRotation: ClosedRange<Double>
    ) -> NexiClipDefinition {
        clip(
            id,
            duration: 1.75,
            transforms: [
                track(.prop, [
                    frame(0, .offset(x: -58, y: 18, rotation: rotation.lowerBound, scaleX: 0.72, scaleY: 0.72), .easeOut),
                    frame(0.38, .offset(x: -15, y: -10, rotation: -5, scaleX: 1, scaleY: 1), .easeInOut),
                    frame(0.67, .offset(x: 19, y: -16, rotation: 5, scaleX: 1.04, scaleY: 1.04), .easeInOut),
                    frame(1, .offset(x: 62, y: -30, rotation: rotation.upperBound, scaleX: 0.78, scaleY: 0.78), .easeInOut),
                ]),
                track(.head, [
                    frame(0, .offset(rotation: headRotation.lowerBound), .easeOut),
                    frame(0.5, .offset(y: -1, rotation: 0), .easeInOut),
                    frame(0.82, .offset(rotation: headRotation.upperBound), .easeInOut),
                    frame(1, .identity, .easeInOut),
                ]),
                track(.eyes, [
                    frame(0, .offset(x: -2.5, y: 1), .easeOut),
                    frame(0.5, .offset(y: -1), .easeInOut),
                    frame(0.82, .offset(x: 2.7, y: -1), .easeInOut),
                    frame(1, .identity, .easeInOut),
                ]),
                track(.tail, [
                    frame(0, .offset(rotation: -5), .easeInOut),
                    frame(0.58, .offset(rotation: 8), .easeInOut),
                    frame(1, .identity, .easeInOut),
                ]),
            ],
            opacity: [
                opacityTrack(.prop, [
                    opacityFrame(0, 0, .easeOut),
                    opacityFrame(0.12, 1, .easeOut),
                    opacityFrame(0.86, 1, .linear),
                    opacityFrame(1, 0, .easeInOut),
                ]),
            ]
        )
    }

    private static func phoneCheck(_ id: NexiSceneID) -> NexiClipDefinition {
        clip(
            "\(id.rawValue).phoneCheck",
            duration: 1.55,
            transforms: [
                track(.prop, [
                    frame(0, .offset(y: 10, rotation: -8, scaleX: 0.8, scaleY: 0.8), .easeOut),
                    frame(0.22, .offset(y: -2, rotation: 0), .spring),
                    frame(0.34, .offset(rotation: -8), .linear),
                    frame(0.42, .offset(rotation: 8), .linear),
                    frame(0.50, .offset(rotation: -6), .linear),
                    frame(0.58, .offset(rotation: 5), .linear),
                    frame(0.72, .identity, .spring),
                    frame(1, .identity, .easeInOut),
                ]),
                track(.head, [
                    frame(0, .identity, .easeInOut),
                    frame(0.30, .offset(x: 1, y: 1.5, rotation: 4), .easeOut),
                    frame(0.64, .offset(y: 2, rotation: 6), .easeInOut),
                    frame(1, .identity, .easeInOut),
                ]),
                track(.rightEar, [
                    frame(0, .identity, .easeInOut),
                    frame(0.32, .offset(rotation: 9), .spring),
                    frame(0.48, .offset(rotation: -5), .spring),
                    frame(0.66, .offset(rotation: 3), .spring),
                    frame(1, .identity, .easeInOut),
                ]),
                track(.rightArm, [
                    frame(0, .identity, .easeInOut),
                    frame(0.24, .offset(x: 5, y: -8, rotation: -22), .spring),
                    frame(0.70, .offset(x: 4, y: -7, rotation: -19), .easeInOut),
                    frame(1, .identity, .easeInOut),
                ]),
                track(.eyes, [
                    frame(0, .identity, .easeInOut),
                    frame(0.28, .offset(x: 2.2, y: 0.8), .easeOut),
                    frame(0.68, .offset(x: 2.6, y: 0.3), .easeInOut),
                    frame(1, .identity, .easeInOut),
                ]),
            ],
            opacity: [
                opacityTrack(.prop, [
                    opacityFrame(0, 0, .easeOut),
                    opacityFrame(0.14, 1, .easeOut),
                    opacityFrame(0.84, 1, .linear),
                    opacityFrame(1, 0, .easeInOut),
                ]),
                opacityTrack(.happyMouth, [
                    opacityFrame(0, 1, .linear),
                    opacityFrame(0.30, 1, .easeOut),
                    opacityFrame(0.38, 0, .easeOut),
                    opacityFrame(0.64, 0, .linear),
                    opacityFrame(0.76, 1, .easeInOut),
                    opacityFrame(1, 1, .linear),
                ]),
                opacityTrack(.surpriseMouth, [
                    opacityFrame(0, 0, .linear),
                    opacityFrame(0.30, 0, .easeOut),
                    opacityFrame(0.38, 1, .easeOut),
                    opacityFrame(0.64, 1, .linear),
                    opacityFrame(0.76, 0, .easeInOut),
                    opacityFrame(1, 0, .linear),
                ]),
            ]
        )
    }

    private static func magnifierScan(
        _ id: NexiSceneID
    ) -> NexiClipDefinition {
        clip(
            "\(id.rawValue).magnifierScan",
            duration: 1.85,
            transforms: [
                track(.prop, [
                    frame(0, .offset(x: -28, y: 7, rotation: -16, scaleX: 0.86, scaleY: 0.86), .easeOut),
                    frame(0.28, .offset(x: -15, y: -8, rotation: -7), .easeInOut),
                    frame(0.58, .offset(x: 16, y: -5, rotation: 8), .easeInOut),
                    frame(0.82, .offset(x: 26, y: 4, rotation: 13), .easeInOut),
                    frame(1, .offset(x: 18, y: 7, rotation: 9, scaleX: 0.9, scaleY: 0.9), .easeInOut),
                ]),
                track(.head, [
                    frame(0, .offset(rotation: -5), .easeOut),
                    frame(0.56, .offset(y: 1, rotation: 4.5), .easeInOut),
                    frame(1, .identity, .easeInOut),
                ]),
                track(.eyes, [
                    frame(0, .offset(x: -2.6, y: -0.5), .easeOut),
                    frame(0.56, .offset(x: 2.7, y: 0.4), .easeInOut),
                    frame(1, .identity, .easeInOut),
                ]),
            ],
            opacity: [
                opacityTrack(.prop, [
                    opacityFrame(0, 0, .easeOut),
                    opacityFrame(0.12, 1, .easeOut),
                    opacityFrame(0.88, 1, .linear),
                    opacityFrame(1, 0, .easeInOut),
                ]),
            ]
        )
    }

    private static func sleepyDream(_ id: NexiSceneID) -> NexiClipDefinition {
        clip(
            "\(id.rawValue).sleepyDream",
            duration: 2.25,
            transforms: [
                track(.head, [
                    frame(0, .offset(y: 1, rotation: -2), .easeInOut),
                    frame(0.42, .offset(y: 4, rotation: 3), .easeInOut),
                    frame(0.72, .offset(y: 2, rotation: -1), .easeInOut),
                    frame(1, .identity, .easeInOut),
                ]),
                track(.prop, [
                    frame(0, .offset(x: -4, y: 12, rotation: -7, scaleX: 0.7, scaleY: 0.7), .easeOut),
                    frame(0.45, .offset(x: 4, y: -10, rotation: 4, scaleX: 1, scaleY: 1), .easeInOut),
                    frame(1, .offset(x: 13, y: -27, rotation: 9, scaleX: 1.18, scaleY: 1.18), .easeInOut),
                ]),
            ],
            opacity: [
                opacityTrack(.prop, [
                    opacityFrame(0, 0, .easeOut),
                    opacityFrame(0.18, 0.8, .easeOut),
                    opacityFrame(0.72, 0.65, .linear),
                    opacityFrame(1, 0, .easeInOut),
                ]),
            ]
        )
    }

    private static func noteRead(_ id: NexiSceneID) -> NexiClipDefinition {
        clip(
            "\(id.rawValue).noteRead",
            duration: 1.65,
            transforms: [
                track(.prop, [
                    frame(0, .offset(y: 9, rotation: -6, scaleX: 0.82, scaleY: 0.82), .easeOut),
                    frame(0.24, .offset(y: -2, rotation: 1), .spring),
                    frame(0.72, .offset(y: -2, rotation: -1), .easeInOut),
                    frame(1, .offset(y: 2, rotation: 3, scaleX: 0.9, scaleY: 0.9), .easeInOut),
                ]),
                track(.head, [
                    frame(0, .identity, .easeInOut),
                    frame(0.34, .offset(y: 2, rotation: 3), .easeOut),
                    frame(0.58, .offset(y: 1, rotation: -1.4), .easeInOut),
                    frame(0.80, .offset(y: 2, rotation: 2.2), .easeInOut),
                    frame(1, .identity, .easeInOut),
                ]),
                track(.eyes, [
                    frame(0, .offset(x: -1.8, y: 0.7), .easeOut),
                    frame(0.38, .offset(x: 1.8, y: 0.7), .easeInOut),
                    frame(0.66, .offset(x: -0.9, y: 0.9), .easeInOut),
                    frame(1, .identity, .easeInOut),
                ]),
            ],
            opacity: [
                opacityTrack(.prop, [
                    opacityFrame(0, 0, .easeOut),
                    opacityFrame(0.14, 1, .easeOut),
                    opacityFrame(0.88, 1, .linear),
                    opacityFrame(1, 0, .easeInOut),
                ]),
            ]
        )
    }

    private static func connectBubbles(
        _ id: NexiSceneID
    ) -> NexiClipDefinition {
        clip(
            "\(id.rawValue).connectBubbles",
            duration: 1.60,
            transforms: [
                track(.prop, [
                    frame(0, .offset(y: 8, scaleX: 0.55, scaleY: 0.55), .easeOut),
                    frame(0.36, .offset(x: -8, y: -4, rotation: -5, scaleX: 1, scaleY: 1), .spring),
                    frame(0.68, .offset(x: 8, y: -4, rotation: 5, scaleX: 1.05, scaleY: 1.05), .spring),
                    frame(1, .offset(y: 1, scaleX: 0.92, scaleY: 0.92), .easeInOut),
                ]),
                track(.head, [
                    frame(0, .offset(rotation: -3), .easeOut),
                    frame(0.50, .offset(rotation: 3), .easeInOut),
                    frame(1, .identity, .easeInOut),
                ]),
                track(.eyes, [
                    frame(0, .offset(x: -1.6), .easeOut),
                    frame(0.50, .offset(x: 1.7, y: -0.3), .easeInOut),
                    frame(1, .identity, .easeInOut),
                ]),
                track(.tail, [
                    frame(0, .offset(rotation: -4), .easeInOut),
                    frame(0.52, .offset(rotation: 10), .spring),
                    frame(1, .identity, .easeInOut),
                ]),
            ],
            opacity: [
                opacityTrack(.prop, [
                    opacityFrame(0, 0, .easeOut),
                    opacityFrame(0.14, 1, .easeOut),
                    opacityFrame(0.86, 1, .linear),
                    opacityFrame(1, 0, .easeInOut),
                ]),
            ]
        )
    }

    private static func clip(
        _ id: String,
        duration: TimeInterval,
        loop: NexiClipLoop = .once,
        transforms: [NexiTransformTrack],
        opacity: [NexiOpacityTrack] = []
    ) -> NexiClipDefinition {
        NexiClipDefinition(
            id: id,
            duration: duration,
            loop: loop,
            transformTracks: transforms,
            opacityTracks: opacity
        )
    }

    private static func track(
        _ node: NexiNodeID,
        _ keyframes: [NexiTransformKeyframe]
    ) -> NexiTransformTrack {
        NexiTransformTrack(node: node, keyframes: keyframes)
    }

    private static func frame(
        _ time: Double,
        _ value: NexiTransformValue,
        _ timing: NexiTiming
    ) -> NexiTransformKeyframe {
        NexiTransformKeyframe(time: time, value: value, timing: timing)
    }

    private static func opacityTrack(
        _ node: NexiNodeID,
        _ keyframes: [NexiOpacityKeyframe]
    ) -> NexiOpacityTrack {
        NexiOpacityTrack(node: node, keyframes: keyframes)
    }

    private static func opacityFrame(
        _ time: Double,
        _ value: Float,
        _ timing: NexiTiming
    ) -> NexiOpacityKeyframe {
        NexiOpacityKeyframe(time: time, value: value, timing: timing)
    }

    private static func group(
        _ id: NexiNodeID,
        parent: NexiNodeID?,
        pivot: CGPoint,
        z: Int
    ) -> NexiRigNodeDefinition {
        NexiRigNodeDefinition(
            id: id,
            parent: parent,
            atlas: nil,
            contentsRect: nil,
            frame: CGRect(origin: .zero, size: NexiRigDefinition.canvasSize),
            pivot: pivot,
            zIndex: z,
            baseOpacity: 1
        )
    }

    private static func art(
        _ id: NexiNodeID,
        parent: NexiNodeID,
        atlas: NexiAtlasID,
        pixels: (
            x: Double,
            y: Double,
            width: Double,
            height: Double,
            atlasWidth: Double,
            atlasHeight: Double
        ),
        frame: CGRect,
        pivot: CGPoint,
        z: Int,
        opacity: Float = 1
    ) -> NexiRigNodeDefinition {
        NexiRigNodeDefinition(
            id: id,
            parent: parent,
            atlas: atlas,
            contentsRect: .pixels(
                x: pixels.x,
                y: pixels.y,
                width: pixels.width,
                height: pixels.height,
                atlasWidth: pixels.atlasWidth,
                atlasHeight: pixels.atlasHeight
            ),
            frame: frame,
            pivot: pivot,
            zIndex: z,
            baseOpacity: opacity
        )
    }
}
