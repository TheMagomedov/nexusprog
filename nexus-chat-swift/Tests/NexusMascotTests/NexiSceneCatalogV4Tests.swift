import Foundation
import Testing

@testable import NexusMascot

@Suite("Nexi V4 autonomous storyboard catalog")
struct NexiSceneCatalogV4Tests {
  @Test("Catalog contains exactly the complete valid 45-scene vocabulary")
  func completeCatalogIsValid() {
    #expect(NexiSceneCatalogV4.validationIssues.isEmpty)
    #expect(NexiSceneCatalogV4.standard.count == 45)
    #expect(NexiV4SceneID.allCases.count == 45)
    #expect(
      Set(NexiSceneCatalogV4.standard.map(\.id))
        == Set(NexiV4SceneID.allCases)
    )
    #expect(NexiSceneCatalogV4.byID.count == 45)
    #expect(NexiSceneCatalogV4.byBehaviorID.count == 45)
  }

  @Test("Every identifier supports semantic and behavior-ID lookup")
  func lookupByID() throws {
    for id in NexiV4SceneID.allCases {
      let bySceneID = try #require(
        NexiSceneCatalogV4.definition(for: id)
      )
      let byBehaviorID = try #require(
        NexiSceneCatalogV4.definition(for: bySceneID.behaviorID)
      )
      #expect(bySceneID.id == id)
      #expect(byBehaviorID == bySceneID)
      #expect(bySceneID.behaviorID.rawValue == id.rawValue)
    }
  }

  @Test("Each empty state has four unique stories plus five universals")
  func contextLookup() {
    for context in NexiSceneID.allCases {
      let scoped = NexiSceneCatalogV4.definitions(
        for: context,
        includingUniversal: false
      )
      let complete = NexiSceneCatalogV4.definitions(for: context)

      #expect(scoped.count == 4)
      #expect(complete.count == 9)
      #expect(Set(scoped.map(\.id)).count == 4)
      #expect(
        scoped.allSatisfy {
          $0.context == .emptyState(context)
        })
      #expect(complete.filter { $0.context == .universal }.count == 5)
    }
  }

  @Test("Universal and contextual story tiers are deliberately balanced")
  func tierCoverage() {
    let universal = NexiSceneCatalogV4.standard.filter {
      $0.context == .universal
    }
    #expect(universal.count == 5)
    #expect(Set(universal.map(\.tier)) == [.micro, .behavior, .rare])

    for context in NexiSceneID.allCases {
      let scoped = NexiSceneCatalogV4.definitions(
        for: context,
        includingUniversal: false
      )
      let tiers = Set(scoped.map(\.tier))
      #expect(tiers.contains(.behavior))
      #expect(tiers.contains(.hero))
      #expect(tiers.contains(.rare))
      #expect(!tiers.contains(.micro))
    }
  }

  @Test("Every story has authored props, faces and five ordered beats")
  func authoredStoryData() {
    for definition in NexiSceneCatalogV4.standard {
      #expect(definition.validationIssues.isEmpty)
      #expect(definition.duration.isFinite)
      #expect(definition.duration > 0)
      #expect(!definition.props.isEmpty)
      #expect(!definition.faceSequence.isEmpty)
      #expect(
        definition.beats.map(\.marker)
          == NexiV4BeatMarker.standardOrder
      )
      #expect(
        definition.beats.allSatisfy {
          !$0.cue.trimmingCharacters(
            in: .whitespacesAndNewlines
          ).isEmpty
        })
    }
  }

  @Test("Storyboard values are Codable and Sendable")
  func valueSemantics() throws {
    let original = try #require(
      NexiSceneCatalogV4.definition(for: .nexusConstellation)
    )
    let data = try JSONEncoder().encode(original)
    let decoded = try JSONDecoder().decode(
      NexiV4SceneDefinition.self,
      from: data
    )
    #expect(decoded == original)
    Self.acceptSendable(original)
    Self.acceptSendable(NexiV4SceneID.allCases)
    Self.acceptSendable(NexiSceneCatalogV4.standard)
  }

  private static func acceptSendable<T: Sendable>(_: T) {}
}
