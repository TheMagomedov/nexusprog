import CoreGraphics
import Testing
@testable import NexusProfile

@Suite("Nexus gifts Figma slice")
struct NexusGiftsTests {
  @Test("All seven exported states retain their exact node identity")
  func screenNodeIdentity() {
    #expect(GiftFigmaScreen.allCases.map(\.rawValue) == [
      "6974:42603",
      "6975:43555",
      "6975:43813",
      "6975:44522",
      "6975:45744",
      "6975:46653",
      "6975:47293",
    ])
  }

  @Test("Gallery and sheet geometry comes from the structured export")
  func figmaGeometry() {
    #expect(GiftFigmaMetrics.canvasWidth == 402)
    #expect(GiftFigmaMetrics.canvasHeight == 874)
    #expect(GiftFigmaMetrics.statusBarHeight == 62)
    #expect(GiftFigmaMetrics.toolbarHeight == 54)
    #expect(GiftFigmaMetrics.folderY == 116)
    #expect(GiftFigmaMetrics.folderWidth == 370)
    #expect(GiftFigmaMetrics.folderHeight == 41)
    #expect(GiftFigmaMetrics.filterY == 167)
    #expect(GiftFigmaMetrics.filterHeight == 29)
    #expect(GiftFigmaMetrics.gridY == 212)
    #expect(abs(GiftFigmaMetrics.cardSide - 116.666_664) < 0.000_1)
    #expect(GiftFigmaMetrics.gridSpacing == 10)
    #expect(GiftFigmaMetrics.callToActionX == 28)
    #expect(GiftFigmaMetrics.callToActionY == 794)
    #expect(GiftFigmaMetrics.callToActionWidth == 346)
    #expect(GiftFigmaMetrics.callToActionHeight == 52)
    #expect(GiftFigmaMetrics.sheetWidth == 390)
    #expect(GiftFigmaMetrics.standardSheetHeight == 502)
    #expect(GiftFigmaMetrics.collectibleSheetHeight == 606)
    #expect(GiftFigmaMetrics.ownedSheetHeight == 670)
    #expect(GiftFigmaMetrics.craftSheetHeight == 618)
  }

  @Test("Craft selection uses stable IDs, deduplicates and caps at four")
  func craftSelectionPolicy() {
    var selection = GiftCraftSelection(
      giftIDs: ["one", "one", "two", "three", "four", "five"]
    )
    #expect(selection.giftIDs == ["one", "two", "three", "four"])
    let rejectedFifth = selection.toggle("five")
    #expect(!rejectedFifth)
    let removedSecond = selection.toggle("two")
    #expect(removedSecond)
    #expect(selection.giftIDs == ["one", "three", "four"])
    let addedFifth = selection.toggle("five")
    #expect(addedFifth)
    #expect(selection.giftIDs == ["one", "three", "four", "five"])
  }

  @Test("Production adapter never returns fake gift content")
  func productionFailsClosed() async {
    let service = ProductionGiftService()
    do {
      _ = try await service.loadGallery(
        profileID: "profile",
        ownership: .currentUser,
        cursor: nil
      )
      Issue.record("Production service returned fake gift content")
    } catch let GiftServiceError.unavailable(reason) {
      #expect(reason == ProductionGiftService.missingContractReason)
    } catch {
      Issue.record("Unexpected error: \(error)")
    }

    do {
      _ = try await service.craft(
        planID: "plan",
        idempotencyKey: "request"
      )
      Issue.record("Production service returned fake craft success")
    } catch let GiftServiceError.unavailable(reason) {
      #expect(reason == ProductionGiftService.missingContractReason)
    } catch {
      Issue.record("Unexpected error: \(error)")
    }
  }

  #if DEBUG
    @MainActor
    @Test("Debug fixture drives gallery and four-item craft state")
    func deterministicMockFlow() async {
      let store = NexusGiftsStore(service: MockGiftService())
      await store.load(
        profileID: GiftFixtures.currentUser.id,
        ownership: .currentUser
      )
      #expect(store.phase == .content)
      #expect(store.page?.gifts.count == 15)
      #expect(store.page?.gifts.map(\.id).count == Set(store.page?.gifts.map(\.id) ?? []).count)

      guard let base = store.page?.gifts.first(where: \.canCraft) else {
        Issue.record("Missing deterministic craft fixture")
        return
      }
      await store.selectGift(id: base.id)
      await store.seedCraftSelection(upTo: 4)
      #expect(store.craftSelection.giftIDs.count == 4)
      #expect(store.craftPlan?.successBasisPoints == 9_200)
      #expect(store.craftPlan?.outcomes.count == 8)
    }
  #endif
}
