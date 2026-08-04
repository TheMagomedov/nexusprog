import Foundation
import Testing
@testable import NexusMascot

@Suite("Nexi autonomous behavior director V3")
struct NexiBehaviorDirectorTests {
    @Test("Standard catalog is valid and contains all narrative classes")
    func standardCatalogIsValid() {
        #expect(NexiBehaviorCatalog.validationIssues.isEmpty)
        #expect(NexiBehaviorCatalog.standard.count == 65)
        #expect(
            Set(NexiBehaviorCatalog.standard.map(\.eventClass))
                == Set(NexiBehaviorEventClass.allCases)
        )
    }

    @Test("All 45 V4 stories are deterministic, valid and context-filtered")
    func v4StoryboardIsInRuntimeCatalog() throws {
        let v4IDs = Set(NexiSceneCatalogV4.standard.map(\.behaviorID))
        let runtimeIDs = Set(NexiBehaviorCatalog.standard.map(\.id))

        #expect(v4IDs.count == 45)
        #expect(v4IDs.isSubset(of: runtimeIDs))
        #expect(runtimeIDs.count == NexiBehaviorCatalog.standard.count)
        #expect(NexiBehaviorCatalog.validationIssues.isEmpty)

        for storyboard in NexiSceneCatalogV4.standard {
            let converted = NexiBehaviorCatalog.makeDefinition(
                from: storyboard
            )
            let catalogEntry = try #require(
                NexiBehaviorCatalog.standard.first {
                    $0.id == storyboard.behaviorID
                }
            )
            #expect(catalogEntry == converted)
            #expect(catalogEntry.eventClass == storyboard.tier)
            #expect(catalogEntry.cooldown >= storyboard.duration)
            #expect(catalogEntry.validationIssues.isEmpty)

            switch storyboard.context {
            case .universal:
                #expect(catalogEntry.scenes.isEmpty)
            case .emptyState(let scene):
                #expect(catalogEntry.scenes == [scene])
            }
        }

        for scene in NexiSceneID.allCases {
            let context = NexiBehaviorContext(
                scene: scene,
                mood: .serene,
                energy: 0.5
            )
            let eligibleV4IDs = Set(
                NexiBehaviorCatalog.standard.filter {
                    v4IDs.contains($0.id) && $0.matches(context)
                }.map(\.id)
            )
            let expectedV4IDs = Set(
                NexiSceneCatalogV4.definitions(for: scene)
                    .map(\.behaviorID)
            )
            #expect(eligibleV4IDs == expectedV4IDs)
            #expect(eligibleV4IDs.count == 9)
        }
    }

    @Test("Default runtime director can emit every eligible V4 story")
    func runtimeSelectsV4Stories() throws {
        for (sceneIndex, scene) in NexiSceneID.allCases.enumerated() {
            var director = NexiBehaviorDirector(
                seed: 0x5634_0000 + UInt64(sceneIndex)
            )
            let context = NexiBehaviorContext(
                scene: scene,
                mood: .playful,
                energy: 0.9
            )
            let expected = Set(
                NexiSceneCatalogV4.definitions(for: scene)
                    .map(\.behaviorID)
            )
            var observed: Set<NexiBehaviorID> = []

            for index in 0..<2_000 where observed != expected {
                let selected = director.nextEvent(
                    in: context,
                    at: TimeInterval(index) * 300
                )
                let event = try #require(selected)
                if expected.contains(event.behaviorID) {
                    observed.insert(event.behaviorID)
                }
            }

            #expect(observed == expected)
        }
    }

    @Test("Equal seeds produce an identical autonomous sequence")
    func deterministicSequence() throws {
        var first = NexiBehaviorDirector(seed: 0x4E45_5849_5633)
        var second = NexiBehaviorDirector(seed: 0x4E45_5849_5633)
        let contexts = [
            NexiBehaviorContext(
                scene: .emptyInbox,
                mood: .playful,
                energy: 0.88
            ),
            NexiBehaviorContext(
                scene: .emptySearch,
                mood: .curious,
                energy: 0.66
            ),
            NexiBehaviorContext(
                scene: .emptyArchive,
                mood: .sleepy,
                energy: 0.18
            ),
        ]

        var firstEvents: [NexiBehaviorEvent] = []
        var secondEvents: [NexiBehaviorEvent] = []
        for index in 0..<80 {
            let context = contexts[index % contexts.count]
            let timestamp = TimeInterval(index) * 61
            let firstEvent = first.nextEvent(in: context, at: timestamp)
            let secondEvent = second.nextEvent(in: context, at: timestamp)
            firstEvents.append(try #require(firstEvent))
            secondEvents.append(try #require(secondEvent))
        }

        #expect(firstEvents == secondEvents)
        #expect(firstEvents.map(\.sequence) == Array(1...80).map(UInt64.init))
    }

    @Test("The last four behavior identifiers do not repeat")
    func fourItemAntiRepeatMemory() throws {
        let catalog = (0..<7).map { index in
            Self.definition(
                id: NexiBehaviorID(rawValue: "test.behavior.\(index)"),
                eventClass: .behavior,
                cooldown: 0,
                mirrorProbability: 0.5
            )
        }
        var director = NexiBehaviorDirector(seed: 91, catalog: catalog)
        let context = NexiBehaviorContext(
            scene: .emptyInbox,
            mood: .serene,
            energy: 0.5
        )

        for index in 0..<100 {
            let previousFour = director.recentBehaviorIDs
            let selected = director.nextEvent(
                in: context,
                at: TimeInterval(index)
            )
            let event = try #require(selected)
            #expect(!previousFour.contains(event.behaviorID))
            #expect(director.recentBehaviorIDs.count <= 4)
            #expect(director.recentBehaviorIDs.last == event.behaviorID)
        }
        #expect(director.recentBehaviorIDs.count == 4)
    }

    @Test("A performed behavior enters and leaves its cooldown")
    func cooldownAccounting() throws {
        let catalog = [
            Self.definition(
                id: "test.cooldown.a",
                eventClass: .micro,
                cooldown: 12,
                mirrorProbability: 0
            ),
            Self.definition(
                id: "test.cooldown.b",
                eventClass: .micro,
                cooldown: 12,
                mirrorProbability: 0
            ),
        ]
        var director = NexiBehaviorDirector(seed: 8, catalog: catalog)
        let context = NexiBehaviorContext(
            scene: .emptyCalls,
            mood: .focused,
            energy: 0.5
        )

        let firstSelection = director.nextEvent(in: context, at: 100)
        let first = try #require(firstSelection)
        #expect(director.cooldownRemaining(for: first.behaviorID, at: 100) == 12)
        #expect(director.cooldownRemaining(for: first.behaviorID, at: 107) == 5)
        #expect(director.cooldownRemaining(for: first.behaviorID, at: 112) == 0)

        let secondSelection = director.nextEvent(in: context, at: 101)
        let second = try #require(secondSelection)
        #expect(second.behaviorID != first.behaviorID)
    }

    @Test("Micro, behavior, hero and rare events all occur autonomously")
    func allEventClassesOccur() throws {
        var director = NexiBehaviorDirector(seed: 0xF0A5_CAFE)
        let context = NexiBehaviorContext(
            scene: .emptySearch,
            mood: .playful,
            energy: 0.94
        )
        var classes: Set<NexiBehaviorEventClass> = []

        for index in 0..<1_000 {
            let selected = director.nextEvent(
                in: context,
                at: TimeInterval(index) * 300
            )
            let event = try #require(selected)
            classes.insert(event.eventClass)
        }

        #expect(classes == Set(NexiBehaviorEventClass.allCases))
    }

    @Test("Hero direction follows the current empty-state scene")
    func heroIsContextual() throws {
        var searchDirector = NexiBehaviorDirector(seed: 404)
        var archiveDirector = NexiBehaviorDirector(seed: 404)
        let search = NexiBehaviorContext(
            scene: .emptySearch,
            mood: .curious,
            energy: 0.8
        )
        let archive = NexiBehaviorContext(
            scene: .emptyArchive,
            mood: .sleepy,
            energy: 0.2
        )
        var searchHeroes: Set<NexiBehaviorID> = []
        var archiveHeroes: Set<NexiBehaviorID> = []

        for index in 0..<600 {
            let timestamp = TimeInterval(index) * 300
            let selectedSearch = searchDirector.nextEvent(
                in: search,
                at: timestamp
            )
            let selectedArchive = archiveDirector.nextEvent(
                in: archive,
                at: timestamp
            )
            let searchEvent = try #require(selectedSearch)
            let archiveEvent = try #require(selectedArchive)
            if searchEvent.eventClass == .hero {
                searchHeroes.insert(searchEvent.behaviorID)
            }
            if archiveEvent.eventClass == .hero {
                archiveHeroes.insert(archiveEvent.behaviorID)
            }
        }

        let allowedSearchHeroes: Set<NexiBehaviorID> = [
            "hero.detectiveSearch",
            NexiBehaviorID(rawValue: NexiV4SceneID.questionToIdea.rawValue),
        ]
        let allowedArchiveHeroes: Set<NexiBehaviorID> = [
            "hero.archiveDream",
            NexiBehaviorID(rawValue: NexiV4SceneID.tailPillowNap.rawValue),
        ]
        #expect(searchHeroes == allowedSearchHeroes)
        #expect(archiveHeroes == allowedArchiveHeroes)
    }

    @Test("Mood and energy change the eligible performance vocabulary")
    func moodAndEnergyShapeSelection() throws {
        var sleepyDirector = NexiBehaviorDirector(seed: 0x51EE_9A)
        var playfulDirector = NexiBehaviorDirector(seed: 0x51EE_9A)
        let sleepy = NexiBehaviorContext(
            scene: .emptyArchive,
            mood: .sleepy,
            energy: 0.12
        )
        let playful = NexiBehaviorContext(
            scene: .emptyInbox,
            mood: .playful,
            energy: 0.94
        )
        var sleepyIDs: Set<NexiBehaviorID> = []
        var playfulIDs: Set<NexiBehaviorID> = []

        for index in 0..<800 {
            let timestamp = TimeInterval(index) * 300
            let sleepySelection = sleepyDirector.nextEvent(
                in: sleepy,
                at: timestamp
            )
            let playfulSelection = playfulDirector.nextEvent(
                in: playful,
                at: timestamp
            )
            sleepyIDs.insert(try #require(sleepySelection).behaviorID)
            playfulIDs.insert(try #require(playfulSelection).behaviorID)
        }

        #expect(sleepyIDs.contains("micro.sleepyBlink"))
        #expect(!sleepyIDs.contains("behavior.joyfulBounce"))
        #expect(playfulIDs.contains("behavior.joyfulBounce"))
        #expect(!playfulIDs.contains("micro.sleepyBlink"))
    }

    @Test("Speed, amplitude and mirroring vary within authored bounds")
    func performanceVariation() throws {
        var director = NexiBehaviorDirector(seed: 73)
        let context = NexiBehaviorContext(
            scene: .emptyCommunities,
            mood: .playful,
            energy: 0.91
        )
        var speeds: Set<Int> = []
        var amplitudes: Set<Int> = []
        var mirrors: Set<Bool> = []

        for index in 0..<300 {
            let selected = director.nextEvent(
                in: context,
                at: TimeInterval(index) * 300
            )
            let event = try #require(selected)
            #expect((0.75...1.30).contains(event.variation.speed))
            #expect((0.60...1.30).contains(event.variation.amplitude))
            #expect((0.60...16.1).contains(event.suggestedRest))
            speeds.insert(Int(event.variation.speed * 1_000))
            amplitudes.insert(Int(event.variation.amplitude * 1_000))
            mirrors.insert(event.variation.isMirrored)
        }

        #expect(speeds.count > 100)
        #expect(amplitudes.count > 100)
        #expect(mirrors == [false, true])
    }

    @Test("Energy is normalized and monotonic time never moves backwards")
    func normalizedInputs() throws {
        #expect(NexiBehaviorContext(
            scene: .emptyInbox,
            mood: .serene,
            energy: -12
        ).energy == 0)
        #expect(NexiBehaviorContext(
            scene: .emptyInbox,
            mood: .serene,
            energy: 12
        ).energy == 1)
        #expect(NexiBehaviorContext(
            scene: .emptyInbox,
            mood: .serene,
            energy: .nan
        ).energy == 0.5)

        var director = NexiBehaviorDirector(seed: 11)
        let context = NexiBehaviorContext(
            scene: .emptyInbox,
            mood: .serene,
            energy: 0.5
        )
        let firstSelection = director.nextEvent(in: context, at: 50)
        let secondSelection = director.nextEvent(in: context, at: 5)
        let thirdSelection = director.nextEvent(in: context, at: .nan)
        let first = try #require(firstSelection)
        let second = try #require(secondSelection)
        let third = try #require(thirdSelection)
        #expect(first.issuedAt == 50)
        #expect(second.issuedAt == 50)
        #expect(third.issuedAt == 50)
    }

    private static func definition(
        id: NexiBehaviorID,
        eventClass: NexiBehaviorEventClass,
        cooldown: TimeInterval,
        mirrorProbability: Double
    ) -> NexiBehaviorDefinition {
        NexiBehaviorDefinition(
            id: id,
            eventClass: eventClass,
            scenes: [],
            moods: [],
            energyRange: 0...1,
            weight: 1,
            cooldown: cooldown,
            speedRange: 0.9...1.1,
            amplitudeRange: 0.8...1.2,
            mirrorProbability: mirrorProbability,
            restRange: 1...2
        )
    }
}
