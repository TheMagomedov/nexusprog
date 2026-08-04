import Foundation

/// The narrative scale of an autonomous Nexi action.
///
/// The director deliberately has no input-oriented event type. A renderer asks
/// for the next event when its autonomous timer fires; taps and gestures never
/// participate in selection.
enum NexiBehaviorEventClass: String, CaseIterable, Codable, Hashable, Sendable {
    case micro
    case behavior
    case hero
    case rare
}

/// A small, explicit emotional state used to bias autonomous direction.
enum NexiBehaviorMood: String, CaseIterable, Codable, Hashable, Sendable {
    case serene
    case curious
    case playful
    case focused
    case sleepy
}

/// Stable semantic identity. Renderers can map an identifier to the best clip
/// available in their current rig without coupling the director to animation
/// implementation details.
struct NexiBehaviorID: RawRepresentable, Hashable, Codable, Sendable,
    ExpressibleByStringLiteral
{
    let rawValue: String

    init(rawValue: String) {
        self.rawValue = rawValue
    }

    init(stringLiteral value: StringLiteralType) {
        rawValue = value
    }
}

/// Product context supplied by the empty-state surface.
struct NexiBehaviorContext: Equatable, Sendable {
    let scene: NexiSceneID
    let mood: NexiBehaviorMood
    /// Normalized 0...1 animation energy.
    let energy: Double

    init(
        scene: NexiSceneID,
        mood: NexiBehaviorMood,
        energy: Double
    ) {
        self.scene = scene
        self.mood = mood
        if energy.isFinite {
            self.energy = min(max(energy, 0), 1)
        } else {
            self.energy = 0.5
        }
    }
}

/// Per-performance variation. Values are resolved once so the renderer can
/// replay, log or test an event without consuming more randomness.
struct NexiBehaviorVariation: Equatable, Sendable {
    let speed: Double
    let amplitude: Double
    let isMirrored: Bool
}

/// A fully resolved autonomous direction cue.
struct NexiBehaviorEvent: Equatable, Sendable {
    let sequence: UInt64
    let behaviorID: NexiBehaviorID
    let eventClass: NexiBehaviorEventClass
    let context: NexiBehaviorContext
    let variation: NexiBehaviorVariation
    let issuedAt: TimeInterval
    /// A suggested quiet interval after the performance. The renderer remains
    /// free to wait longer when off-screen or under a playback constraint.
    let suggestedRest: TimeInterval
}

/// Authored selection metadata. This remains a pure value and intentionally
/// contains no animation clip, layer, view or callback.
struct NexiBehaviorDefinition: Equatable, Sendable {
    let id: NexiBehaviorID
    let eventClass: NexiBehaviorEventClass
    /// Empty means every Nexi scene.
    let scenes: Set<NexiSceneID>
    /// Empty means every mood.
    let moods: Set<NexiBehaviorMood>
    let energyRange: ClosedRange<Double>
    let weight: UInt32
    let cooldown: TimeInterval
    let speedRange: ClosedRange<Double>
    let amplitudeRange: ClosedRange<Double>
    let mirrorProbability: Double
    let restRange: ClosedRange<TimeInterval>

    var validationIssues: [String] {
        var issues: [String] = []
        let label = id.rawValue.isEmpty ? "<empty>" : id.rawValue
        if id.rawValue.isEmpty {
            issues.append("Behavior identifier must not be empty")
        }
        if weight == 0 {
            issues.append("\(label) has zero weight")
        }
        if cooldown < 0 || !cooldown.isFinite {
            issues.append("\(label) has an invalid cooldown")
        }
        if !Self.validRange(energyRange, boundedBy: 0...1) {
            issues.append("\(label) has an invalid energy range")
        }
        if !Self.validPositiveRange(speedRange) {
            issues.append("\(label) has an invalid speed range")
        }
        if !Self.validPositiveRange(amplitudeRange) {
            issues.append("\(label) has an invalid amplitude range")
        }
        if !mirrorProbability.isFinite
            || !(0...1).contains(mirrorProbability)
        {
            issues.append("\(label) has an invalid mirror probability")
        }
        if !Self.validPositiveRange(restRange, allowingZero: true) {
            issues.append("\(label) has an invalid rest range")
        }
        return issues
    }

    func matches(_ context: NexiBehaviorContext) -> Bool {
        (scenes.isEmpty || scenes.contains(context.scene))
            && (moods.isEmpty || moods.contains(context.mood))
            && energyRange.contains(context.energy)
    }

    private static func validRange(
        _ range: ClosedRange<Double>,
        boundedBy bounds: ClosedRange<Double>
    ) -> Bool {
        range.lowerBound.isFinite
            && range.upperBound.isFinite
            && bounds.contains(range.lowerBound)
            && bounds.contains(range.upperBound)
    }

    private static func validPositiveRange(
        _ range: ClosedRange<Double>,
        allowingZero: Bool = false
    ) -> Bool {
        range.lowerBound.isFinite
            && range.upperBound.isFinite
            && (allowingZero ? range.lowerBound >= 0 : range.lowerBound > 0)
    }
}

/// Semantic behavior library for the V3 director. Scene-specific hero moments
/// make an empty archive feel different from search or calls, while universal
/// micro/behavior/rare events keep the character coherent across the product.
enum NexiBehaviorCatalog {
    /// Runtime vocabulary: proven lightweight cues plus every authored V4
    /// story. V4 identifiers resolve into their deterministic procedural clips,
    /// while the original cues remain available for lightweight performances.
    static let standard: [NexiBehaviorDefinition] = baseline
        + NexiSceneCatalogV4.standard.map { makeDefinition(from: $0) }

    private static let baseline: [NexiBehaviorDefinition] = [
        universal(
            "micro.eyeScan", class: .micro, moods: [], energy: 0...1,
            weight: 30, cooldown: 3.0, speed: 0.86...1.14,
            amplitude: 0.65...1.05, mirror: 0.52, rest: 0.65...1.45
        ),
        universal(
            "micro.earListen", class: .micro, moods: [], energy: 0...1,
            weight: 27, cooldown: 4.0, speed: 0.88...1.18,
            amplitude: 0.72...1.16, mirror: 0.50, rest: 0.70...1.55
        ),
        universal(
            "micro.tailSettle", class: .micro, moods: [], energy: 0...1,
            weight: 23, cooldown: 4.8, speed: 0.84...1.10,
            amplitude: 0.70...1.18, mirror: 0.35, rest: 0.75...1.60
        ),
        universal(
            "micro.noseSniff", class: .micro,
            moods: [.curious, .playful, .focused], energy: 0.18...1,
            weight: 18, cooldown: 6.5, speed: 0.92...1.20,
            amplitude: 0.68...1.08, mirror: 0.50, rest: 0.80...1.75
        ),
        universal(
            "micro.sleepyBlink", class: .micro,
            moods: [.serene, .sleepy], energy: 0...0.58,
            weight: 19, cooldown: 7.0, speed: 0.78...1.02,
            amplitude: 0.62...0.94, mirror: 0, rest: 1.0...2.1
        ),

        universal(
            "behavior.lookAround", class: .behavior, moods: [],
            energy: 0...1, weight: 28, cooldown: 10,
            speed: 0.86...1.15, amplitude: 0.75...1.18,
            mirror: 0.52, rest: 2.1...4.2
        ),
        universal(
            "behavior.stretch", class: .behavior, moods: [],
            energy: 0.12...1, weight: 23, cooldown: 14,
            speed: 0.80...1.08, amplitude: 0.78...1.16,
            mirror: 0.48, rest: 2.6...4.8
        ),
        universal(
            "behavior.friendlyWave", class: .behavior,
            moods: [.serene, .curious, .playful], energy: 0.30...1,
            weight: 22, cooldown: 16, speed: 0.90...1.20,
            amplitude: 0.78...1.20, mirror: 0.50, rest: 2.4...4.6
        ),
        universal(
            "behavior.listenAndReact", class: .behavior,
            moods: [.curious, .focused], energy: 0.24...1,
            weight: 22, cooldown: 13, speed: 0.88...1.16,
            amplitude: 0.74...1.14, mirror: 0.52, rest: 2.2...4.5
        ),
        universal(
            "behavior.joyfulBounce", class: .behavior,
            moods: [.curious, .playful], energy: 0.56...1,
            weight: 18, cooldown: 18, speed: 0.94...1.22,
            amplitude: 0.88...1.24, mirror: 0.48, rest: 2.8...5.0
        ),

        scoped(
            "hero.paperPlaneChase", class: .hero,
            scenes: [.emptyInbox, .emptyConversation], energy: 0.30...1,
            weight: 30, cooldown: 42, speed: 0.90...1.15,
            amplitude: 0.88...1.22, mirror: 0.50, rest: 5.5...9.0
        ),
        scoped(
            "hero.archiveDream", class: .hero,
            scenes: [.emptyArchive], energy: 0...1,
            weight: 32, cooldown: 42, speed: 0.78...1.04,
            amplitude: 0.72...1.05, mirror: 0.42, rest: 6.0...10.0
        ),
        scoped(
            "hero.detectiveSearch", class: .hero,
            scenes: [.emptySearch, .emptyRecentSearch], energy: 0.24...1,
            weight: 31, cooldown: 42, speed: 0.86...1.13,
            amplitude: 0.82...1.18, mirror: 0.50, rest: 5.8...9.4
        ),
        scoped(
            "hero.phoneDiscovery", class: .hero,
            scenes: [.emptyCalls, .noMissedCalls], energy: 0.28...1,
            weight: 30, cooldown: 42, speed: 0.88...1.16,
            amplitude: 0.84...1.20, mirror: 0.50, rest: 5.6...9.2
        ),
        scoped(
            "hero.noteAdventure", class: .hero,
            scenes: [.emptySavedMessages], energy: 0.22...1,
            weight: 30, cooldown: 42, speed: 0.84...1.12,
            amplitude: 0.80...1.16, mirror: 0.50, rest: 5.8...9.5
        ),
        scoped(
            "hero.friendConstellation", class: .hero,
            scenes: [.emptyContacts, .emptyCommunities], energy: 0.32...1,
            weight: 31, cooldown: 42, speed: 0.90...1.18,
            amplitude: 0.88...1.22, mirror: 0.50, rest: 5.5...9.0
        ),

        universal(
            "rare.tailSurprise", class: .rare, moods: [], energy: 0...1,
            weight: 28, cooldown: 150, speed: 0.84...1.14,
            amplitude: 0.90...1.28, mirror: 0.50, rest: 8.0...13.0
        ),
        universal(
            "rare.sparkleSneeze", class: .rare, moods: [], energy: 0.18...1,
            weight: 25, cooldown: 180, speed: 0.90...1.18,
            amplitude: 0.82...1.20, mirror: 0.50, rest: 8.5...14.0
        ),
        universal(
            "rare.nexusSignature", class: .rare, moods: [], energy: 0.34...1,
            weight: 18, cooldown: 240, speed: 0.86...1.12,
            amplitude: 0.86...1.20, mirror: 0.50, rest: 10.0...16.0
        ),
        scoped(
            "rare.sleepwalking", class: .rare,
            scenes: [.emptyArchive], energy: 0...0.62,
            weight: 20, cooldown: 210, speed: 0.76...1.02,
            amplitude: 0.70...1.06, mirror: 0.50, rest: 10.0...16.0
        ),
    ]

    /// Deterministic conversion from storyboard scale to runtime scheduling.
    /// Context controls eligibility, tier controls motion character, and the
    /// authored duration controls weight, cooldown and recovery cadence.
    static func makeDefinition(
        from storyboard: NexiV4SceneDefinition
    ) -> NexiBehaviorDefinition {
        let duration = storyboard.duration.isFinite && storyboard.duration > 0
            ? storyboard.duration
            : 1
        let metadata = runtimeMetadata(
            for: storyboard.tier,
            duration: duration
        )
        let scenes: Set<NexiSceneID>
        switch storyboard.context {
        case .universal:
            scenes = []
        case .emptyState(let scene):
            scenes = [scene]
        }

        return NexiBehaviorDefinition(
            id: storyboard.behaviorID,
            eventClass: storyboard.tier,
            scenes: scenes,
            moods: [],
            energyRange: 0...1,
            weight: metadata.weight,
            cooldown: metadata.cooldown,
            speedRange: metadata.speed,
            amplitudeRange: metadata.amplitude,
            mirrorProbability: metadata.mirrorProbability,
            restRange: metadata.rest
        )
    }

    static var validationIssues: [String] {
        var issues = NexiSceneCatalogV4.validationIssues.map {
            "V4 storyboard: \($0)"
        }
        issues += standard.flatMap(\.validationIssues)
        let ids = standard.map(\.id)
        if Set(ids).count != ids.count {
            issues.append("Behavior identifiers must be unique")
        }
        let v4IDs = Set(NexiSceneCatalogV4.standard.map(\.behaviorID))
        if !v4IDs.isSubset(of: Set(ids)) {
            issues.append("Behavior catalog does not contain every V4 story")
        }
        for eventClass in NexiBehaviorEventClass.allCases
        where !standard.contains(where: { $0.eventClass == eventClass }) {
            issues.append("Missing \(eventClass.rawValue) behavior class")
        }
        return issues
    }

    private struct RuntimeMetadata {
        let weight: UInt32
        let cooldown: TimeInterval
        let speed: ClosedRange<Double>
        let amplitude: ClosedRange<Double>
        let mirrorProbability: Double
        let rest: ClosedRange<TimeInterval>
    }

    private static func runtimeMetadata(
        for tier: NexiBehaviorEventClass,
        duration: TimeInterval
    ) -> RuntimeMetadata {
        let weightNumerator: Double
        let cooldownMultiplier: Double
        let speed: ClosedRange<Double>
        let amplitude: ClosedRange<Double>
        let mirrorProbability: Double
        let rest: ClosedRange<TimeInterval>

        switch tier {
        case .micro:
            weightNumerator = 32
            cooldownMultiplier = 3
            speed = 0.88...1.18
            amplitude = 0.66...1.08
            mirrorProbability = 0.46
            rest = max(0.65, duration * 0.45)...max(
                1.45, duration * 0.90
            )
        case .behavior:
            weightNumerator = 64
            cooldownMultiplier = 4
            speed = 0.86...1.16
            amplitude = 0.74...1.18
            mirrorProbability = 0.50
            rest = max(1.80, duration * 0.65)...max(
                3.20, duration * 1.25
            )
        case .hero:
            weightNumerator = 90
            cooldownMultiplier = 10
            speed = 0.88...1.13
            amplitude = 0.82...1.22
            mirrorProbability = 0.50
            rest = max(3.40, duration * 1.05)...max(
                6.20, duration * 1.75
            )
        case .rare:
            weightNumerator = 92
            cooldownMultiplier = 32
            speed = 0.84...1.10
            amplitude = 0.86...1.26
            mirrorProbability = 0.46
            rest = max(7.20, duration * 1.50)...max(
                12.0, duration * 2.70
            )
        }

        return RuntimeMetadata(
            weight: UInt32(max(1, (weightNumerator / duration).rounded())),
            cooldown: max(0.30, duration * cooldownMultiplier),
            speed: speed,
            amplitude: amplitude,
            mirrorProbability: mirrorProbability,
            rest: rest
        )
    }

    private static func universal(
        _ id: NexiBehaviorID,
        class eventClass: NexiBehaviorEventClass,
        moods: Set<NexiBehaviorMood>,
        energy: ClosedRange<Double>,
        weight: UInt32,
        cooldown: TimeInterval,
        speed: ClosedRange<Double>,
        amplitude: ClosedRange<Double>,
        mirror: Double,
        rest: ClosedRange<TimeInterval>
    ) -> NexiBehaviorDefinition {
        NexiBehaviorDefinition(
            id: id,
            eventClass: eventClass,
            scenes: [],
            moods: moods,
            energyRange: energy,
            weight: weight,
            cooldown: cooldown,
            speedRange: speed,
            amplitudeRange: amplitude,
            mirrorProbability: mirror,
            restRange: rest
        )
    }

    private static func scoped(
        _ id: NexiBehaviorID,
        class eventClass: NexiBehaviorEventClass,
        scenes: Set<NexiSceneID>,
        energy: ClosedRange<Double>,
        weight: UInt32,
        cooldown: TimeInterval,
        speed: ClosedRange<Double>,
        amplitude: ClosedRange<Double>,
        mirror: Double,
        rest: ClosedRange<TimeInterval>
    ) -> NexiBehaviorDefinition {
        NexiBehaviorDefinition(
            id: id,
            eventClass: eventClass,
            scenes: scenes,
            moods: [],
            energyRange: energy,
            weight: weight,
            cooldown: cooldown,
            speedRange: speed,
            amplitudeRange: amplitude,
            mirrorProbability: mirror,
            restRange: rest
        )
    }
}

/// Deterministic autonomous selector with a four-item anti-repeat memory and
/// monotonic cooldowns. It is intentionally a value type: a preview, test and
/// production renderer can own independent copies without shared mutable state.
struct NexiBehaviorDirector: Sendable {
    private var generator: NexiBehaviorRandomGenerator
    private let catalog: [NexiBehaviorDefinition]
    private var cooldownUntil: [NexiBehaviorID: TimeInterval] = [:]
    private var lastClassPerformance: [NexiBehaviorEventClass: TimeInterval] = [:]
    private var lastTimestamp: TimeInterval?
    private(set) var recentBehaviorIDs: [NexiBehaviorID] = []
    private(set) var eventCount: UInt64 = 0

    init(
        seed: UInt64,
        catalog: [NexiBehaviorDefinition] = NexiBehaviorCatalog.standard
    ) {
        generator = NexiBehaviorRandomGenerator(seed: seed)
        self.catalog = catalog.filter { $0.validationIssues.isEmpty }
    }

    /// Selects the next autonomous performance. `timestamp` should use a
    /// monotonic clock; backwards or non-finite input is safely clamped.
    mutating func nextEvent(
        in context: NexiBehaviorContext,
        at timestamp: TimeInterval
    ) -> NexiBehaviorEvent? {
        let now = normalizedTimestamp(timestamp)
        cooldownUntil = cooldownUntil.filter { $0.value > now }

        let structurallyMatching = catalog.filter { $0.matches(context) }
        guard !structurallyMatching.isEmpty else { return nil }

        let cooled = structurallyMatching.filter {
            (cooldownUntil[$0.id] ?? -.infinity) <= now
        }
        let antiRepeated = cooled.filter {
            !recentBehaviorIDs.contains($0.id)
        }

        // Relax one constraint at a time so a deliberately tiny custom catalog
        // still makes progress, while the production catalog keeps the full
        // four-event memory and cooldown guarantees.
        let pool: [NexiBehaviorDefinition]
        if !antiRepeated.isEmpty {
            pool = antiRepeated
        } else if !cooled.isEmpty {
            let withoutImmediateRepeat = cooled.filter {
                $0.id != recentBehaviorIDs.last
            }
            pool = withoutImmediateRepeat.isEmpty ? cooled : withoutImmediateRepeat
        } else {
            let withoutImmediateRepeat = structurallyMatching.filter {
                $0.id != recentBehaviorIDs.last
            }
            pool = withoutImmediateRepeat.isEmpty
                ? structurallyMatching
                : withoutImmediateRepeat
        }

        let classes = Set(pool.map(\.eventClass))
        let cadenceEligible = classes.filter {
            classIsReady($0, at: now)
        }
        let availableClasses = cadenceEligible.isEmpty ? classes : cadenceEligible
        guard let eventClass = chooseClass(
            from: availableClasses,
            context: context
        ) else { return nil }

        let classPool = pool.filter { $0.eventClass == eventClass }
        guard let definition = chooseDefinition(
            from: classPool,
            context: context
        ) else { return nil }

        let variation = NexiBehaviorVariation(
            speed: random(in: definition.speedRange),
            amplitude: random(in: definition.amplitudeRange),
            isMirrored: randomUnit() < definition.mirrorProbability
        )
        let rest = random(in: definition.restRange)

        eventCount &+= 1
        record(definition.id)
        cooldownUntil[definition.id] = now + definition.cooldown
        lastClassPerformance[eventClass] = now

        return NexiBehaviorEvent(
            sequence: eventCount,
            behaviorID: definition.id,
            eventClass: eventClass,
            context: context,
            variation: variation,
            issuedAt: now,
            suggestedRest: rest
        )
    }

    func cooldownRemaining(
        for behaviorID: NexiBehaviorID,
        at timestamp: TimeInterval
    ) -> TimeInterval {
        let safeTimestamp = timestamp.isFinite ? timestamp : (lastTimestamp ?? 0)
        return max(0, (cooldownUntil[behaviorID] ?? safeTimestamp) - safeTimestamp)
    }

    private mutating func normalizedTimestamp(
        _ timestamp: TimeInterval
    ) -> TimeInterval {
        let finiteTimestamp = timestamp.isFinite ? timestamp : (lastTimestamp ?? 0)
        let result = max(finiteTimestamp, lastTimestamp ?? finiteTimestamp)
        lastTimestamp = result
        return result
    }

    private func classIsReady(
        _ eventClass: NexiBehaviorEventClass,
        at timestamp: TimeInterval
    ) -> Bool {
        guard let previous = lastClassPerformance[eventClass] else { return true }
        return timestamp - previous >= Self.classCooldown(eventClass)
    }

    private static func classCooldown(
        _ eventClass: NexiBehaviorEventClass
    ) -> TimeInterval {
        switch eventClass {
        case .micro: 0.30
        case .behavior: 1.8
        case .hero: 14
        case .rare: 50
        }
    }

    private mutating func chooseClass(
        from available: Set<NexiBehaviorEventClass>,
        context: NexiBehaviorContext
    ) -> NexiBehaviorEventClass? {
        let weighted: [(NexiBehaviorEventClass, UInt32)] =
            NexiBehaviorEventClass.allCases.compactMap { eventClass in
                guard available.contains(eventClass) else { return nil }
                return (eventClass, classWeight(eventClass, context: context))
            }
        let total = weighted.reduce(UInt64.zero) { $0 + UInt64($1.1) }
        guard total > 0 else { return weighted.first?.0 }
        var target = generator.next() % total
        for (eventClass, weight) in weighted {
            if target < weight { return eventClass }
            target -= UInt64(weight)
        }
        return weighted.last?.0
    }

    private func classWeight(
        _ eventClass: NexiBehaviorEventClass,
        context: NexiBehaviorContext
    ) -> UInt32 {
        var weights: [NexiBehaviorEventClass: UInt32]
        switch context.energy {
        case ..<0.25:
            weights = [.micro: 78, .behavior: 18, .hero: 3, .rare: 1]
        case ..<0.56:
            weights = [.micro: 62, .behavior: 28, .hero: 8, .rare: 2]
        case ..<0.82:
            weights = [.micro: 50, .behavior: 33, .hero: 14, .rare: 3]
        default:
            weights = [.micro: 40, .behavior: 37, .hero: 18, .rare: 5]
        }

        switch context.mood {
        case .serene:
            weights[.micro, default: 0] += 10
            weights[.hero, default: 0] = max(1, weights[.hero, default: 0] - 3)
        case .curious:
            weights[.behavior, default: 0] += 8
            weights[.hero, default: 0] += 3
        case .playful:
            weights[.behavior, default: 0] += 7
            weights[.hero, default: 0] += 7
            weights[.rare, default: 0] += 2
        case .focused:
            weights[.micro, default: 0] += 5
            weights[.behavior, default: 0] += 8
        case .sleepy:
            weights[.micro, default: 0] += 22
            weights[.behavior, default: 0] = max(
                1, weights[.behavior, default: 0] - 8
            )
            weights[.hero, default: 0] = max(1, weights[.hero, default: 0] / 2)
        }
        return weights[eventClass, default: 1]
    }

    private mutating func chooseDefinition(
        from source: [NexiBehaviorDefinition],
        context: NexiBehaviorContext
    ) -> NexiBehaviorDefinition? {
        guard !source.isEmpty else { return nil }
        let weighted = source.map { definition in
            let sceneBonus: UInt32 = definition.scenes.contains(context.scene) ? 8 : 0
            let moodBonus: UInt32 = definition.moods.contains(context.mood) ? 5 : 0
            return (definition, definition.weight + sceneBonus + moodBonus)
        }
        let total = weighted.reduce(UInt64.zero) { $0 + UInt64($1.1) }
        guard total > 0 else { return source.first }
        var target = generator.next() % total
        for (definition, weight) in weighted {
            if target < weight { return definition }
            target -= UInt64(weight)
        }
        return weighted.last?.0
    }

    private mutating func record(_ behaviorID: NexiBehaviorID) {
        recentBehaviorIDs.append(behaviorID)
        if recentBehaviorIDs.count > 4 {
            recentBehaviorIDs.removeFirst(recentBehaviorIDs.count - 4)
        }
    }

    private mutating func random(
        in range: ClosedRange<Double>
    ) -> Double {
        range.lowerBound
            + (range.upperBound - range.lowerBound) * randomUnit()
    }

    private mutating func randomUnit() -> Double {
        // Use the high 53 bits to produce a stable IEEE-754 value in 0..<1.
        Double(generator.next() >> 11) * (1.0 / 9_007_199_254_740_992.0)
    }
}

private struct NexiBehaviorRandomGenerator: RandomNumberGenerator, Sendable {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed == 0 ? 0xD1B5_4A32_D192_ED03 : seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}
