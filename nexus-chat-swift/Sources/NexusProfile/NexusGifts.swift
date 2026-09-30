import Foundation
import NexusCore
import NexusDesignSystem
import Observation
import SwiftUI

// MARK: - Figma source contract

/// Values are extracted from the structured 2026-07-19 handoff rather than
/// inferred from screenshots. The raster gift illustrations in that handoff
/// are reference-only; shipping UI below uses Nexus-owned SF Symbol artwork.
///
/// Source nodes:
/// `6974:42603`, `6975:43555`, `6975:43813`, `6975:44522`,
/// `6975:45744`, `6975:46653`, `6975:47293`.
enum GiftFigmaMetrics {
  static let canvasWidth: CGFloat = 402
  static let canvasHeight: CGFloat = 874
  static let statusBarHeight: CGFloat = 62
  static let toolbarHeight: CGFloat = 54
  static let folderX: CGFloat = 16
  static let folderY: CGFloat = 116
  static let folderWidth: CGFloat = 370
  static let folderHeight: CGFloat = 41
  static let filterY: CGFloat = 167
  static let filterHeight: CGFloat = 29
  static let gridY: CGFloat = 212
  static let gridInset: CGFloat = 16
  static let gridSpacing: CGFloat = 10
  static let cardSide: CGFloat = 116.666_664
  static let callToActionX: CGFloat = 28
  static let callToActionY: CGFloat = 794
  static let callToActionWidth: CGFloat = 346
  static let callToActionHeight: CGFloat = 52
  static let sheetX: CGFloat = 6
  static let sheetWidth: CGFloat = 390
  static let standardSheetY: CGFloat = 366
  static let standardSheetHeight: CGFloat = 502
  static let collectibleSheetY: CGFloat = 262
  static let collectibleSheetHeight: CGFloat = 606
  static let ownedSheetY: CGFloat = 198
  static let ownedSheetHeight: CGFloat = 670
  static let craftSheetY: CGFloat = 250
  static let craftSheetHeight: CGFloat = 618
  static let sheetCornerRadius: CGFloat = 34
  static let tableRowHeight: CGFloat = 40
}

public enum GiftFigmaScreen: String, CaseIterable, Sendable, Identifiable {
  case strangerGallery = "6974:42603"
  case strangerDefaultDetails = "6975:43555"
  case strangerCollectibleDetails = "6975:43813"
  case ownGallery = "6975:44522"
  case ownedDetails = "6975:45744"
  case craftDefault = "6975:46653"
  case craftSelection = "6975:47293"

  public var id: String { rawValue }
}

// MARK: - Domain

public struct GiftParty: Equatable, Sendable, Identifiable {
  public let id: String
  public let displayName: String
  public let avatarSymbol: String

  public init(id: String, displayName: String, avatarSymbol: String) {
    self.id = id
    self.displayName = displayName
    self.avatarSymbol = avatarSymbol
  }
}

public enum GiftKind: String, Equatable, Sendable {
  case standard
  case collectible
}

public enum GiftOwnership: String, Equatable, Sendable {
  case currentUser
  case anotherUser
}

public enum GiftVisualStyle: String, CaseIterable, Equatable, Sendable {
  case rose
  case evergreen
  case sapphire
  case rocket
  case violet
  case olive
  case coral
  case amber
  case sky
  case turquoise
  case gold
  case graphite

  fileprivate var symbol: String {
    switch self {
    case .rose: "heart.fill"
    case .evergreen: "tree.fill"
    case .sapphire: "diamond.fill"
    case .rocket: "paperplane.fill"
    case .violet: "bell.and.waves.left.and.right.fill"
    case .olive: "leaf.fill"
    case .coral: "gift.fill"
    case .amber: "crown.fill"
    case .sky: "snowflake"
    case .turquoise: "beach.umbrella.fill"
    case .gold: "trophy.fill"
    case .graphite: "sparkles"
    }
  }
}

public struct GiftTrait: Equatable, Sendable, Identifiable {
  public let id: String
  public let title: String
  public let value: String
  public let rarityBasisPoints: Int?

  public init(
    id: String,
    title: String,
    value: String,
    rarityBasisPoints: Int? = nil
  ) {
    self.id = id
    self.title = title
    self.value = value
    self.rarityBasisPoints = rarityBasisPoints
  }

  public var rarityLabel: String? {
    guard let rarityBasisPoints else { return nil }
    let whole = rarityBasisPoints / 100
    let fraction = rarityBasisPoints % 100
    return fraction == 0 ? "\(whole)%" : "\(whole),\(fraction)%"
  }
}

public struct NexusGift: Equatable, Sendable, Identifiable {
  public let id: String
  public let title: String
  public let subtitle: String?
  public let kind: GiftKind
  public let ownership: GiftOwnership
  public let owner: GiftParty
  public let sender: GiftParty?
  public let visualStyle: GiftVisualStyle
  public let starValue: Int
  public let fiatValue: String?
  public let serialNumber: Int?
  public let issuedCount: Int?
  public let totalSupply: Int?
  public let sentAt: Date?
  public let note: String?
  public let traits: [GiftTrait]
  public let isVisibleOnProfile: Bool
  public let isOnSale: Bool
  public let canTransfer: Bool
  public let canWear: Bool
  public let canSell: Bool
  public let canCraft: Bool

  public init(
    id: String,
    title: String,
    subtitle: String? = nil,
    kind: GiftKind,
    ownership: GiftOwnership,
    owner: GiftParty,
    sender: GiftParty? = nil,
    visualStyle: GiftVisualStyle,
    starValue: Int,
    fiatValue: String? = nil,
    serialNumber: Int? = nil,
    issuedCount: Int? = nil,
    totalSupply: Int? = nil,
    sentAt: Date? = nil,
    note: String? = nil,
    traits: [GiftTrait] = [],
    isVisibleOnProfile: Bool = true,
    isOnSale: Bool = false,
    canTransfer: Bool = false,
    canWear: Bool = false,
    canSell: Bool = false,
    canCraft: Bool = false
  ) {
    self.id = id
    self.title = title
    self.subtitle = subtitle
    self.kind = kind
    self.ownership = ownership
    self.owner = owner
    self.sender = sender
    self.visualStyle = visualStyle
    self.starValue = max(0, starValue)
    self.fiatValue = fiatValue
    self.serialNumber = serialNumber
    self.issuedCount = issuedCount
    self.totalSupply = totalSupply
    self.sentAt = sentAt
    self.note = note
    self.traits = traits
    self.isVisibleOnProfile = isVisibleOnProfile
    self.isOnSale = isOnSale
    self.canTransfer = canTransfer
    self.canWear = canWear
    self.canSell = canSell
    self.canCraft = canCraft
  }

  public func replacingVisibility(_ value: Bool) -> Self {
    Self(
      id: id,
      title: title,
      subtitle: subtitle,
      kind: kind,
      ownership: ownership,
      owner: owner,
      sender: sender,
      visualStyle: visualStyle,
      starValue: starValue,
      fiatValue: fiatValue,
      serialNumber: serialNumber,
      issuedCount: issuedCount,
      totalSupply: totalSupply,
      sentAt: sentAt,
      note: note,
      traits: traits,
      isVisibleOnProfile: value,
      isOnSale: isOnSale,
      canTransfer: canTransfer,
      canWear: canWear,
      canSell: canSell,
      canCraft: canCraft
    )
  }
}

public struct GiftPage: Equatable, Sendable {
  public let owner: GiftParty
  public let ownership: GiftOwnership
  public let gifts: [NexusGift]
  public let nextCursor: String?

  public init(
    owner: GiftParty,
    ownership: GiftOwnership,
    gifts: [NexusGift],
    nextCursor: String? = nil
  ) {
    self.owner = owner
    self.ownership = ownership
    self.gifts = gifts
    self.nextCursor = nextCursor
  }
}

public struct GiftCraftOutcome: Equatable, Sendable, Identifiable {
  public let id: String
  public let title: String
  public let visualStyle: GiftVisualStyle
  public let probabilityBasisPoints: Int

  public init(
    id: String,
    title: String,
    visualStyle: GiftVisualStyle,
    probabilityBasisPoints: Int
  ) {
    self.id = id
    self.title = title
    self.visualStyle = visualStyle
    self.probabilityBasisPoints = max(0, min(10_000, probabilityBasisPoints))
  }
}

public struct GiftCraftPlan: Equatable, Sendable, Identifiable {
  public let id: String
  public let baseGiftID: String
  public let selectedGiftIDs: [String]
  public let successBasisPoints: Int
  public let resultTitle: String
  public let resultSerialNumber: Int?
  public let outcomes: [GiftCraftOutcome]

  public init(
    id: String,
    baseGiftID: String,
    selectedGiftIDs: [String],
    successBasisPoints: Int,
    resultTitle: String,
    resultSerialNumber: Int? = nil,
    outcomes: [GiftCraftOutcome]
  ) {
    self.id = id
    self.baseGiftID = baseGiftID
    self.selectedGiftIDs = selectedGiftIDs
    self.successBasisPoints = max(0, min(10_000, successBasisPoints))
    self.resultTitle = resultTitle
    self.resultSerialNumber = resultSerialNumber
    self.outcomes = outcomes
  }
}

public struct GiftCraftSelection: Equatable, Sendable {
  public static let maximumCount = 4
  public private(set) var giftIDs: [String]

  public init(giftIDs: [String] = []) {
    var seen = Set<String>()
    self.giftIDs = giftIDs.filter { !$0.isEmpty && seen.insert($0).inserted }
      .prefix(Self.maximumCount)
      .map { $0 }
  }

  @discardableResult
  public mutating func toggle(_ giftID: String) -> Bool {
    guard !giftID.isEmpty else { return false }
    if let index = giftIDs.firstIndex(of: giftID) {
      giftIDs.remove(at: index)
      return true
    }
    guard giftIDs.count < Self.maximumCount else { return false }
    giftIDs.append(giftID)
    return true
  }
}

public enum GiftAction: String, Equatable, Sendable {
  case send
  case buy
  case transfer
  case wear
  case sell
}

public enum GiftServiceError: Error, Equatable, Sendable {
  case unavailable(reason: String)
  case forbidden
  case notFound
  case conflict
  case invalidSelection
  case rateLimited(retryAfterSeconds: Int?)
  case malformedResponse
}

extension GiftServiceError: LocalizedError {
  public var errorDescription: String? {
    switch self {
    case let .unavailable(reason): reason
    case .forbidden: "Недостаточно прав для этого действия"
    case .notFound: "Подарок больше недоступен"
    case .conflict: "Состояние подарка изменилось. Обновите экран"
    case .invalidSelection: "Выбранные подарки нельзя объединить"
    case let .rateLimited(seconds):
      seconds.map { "Слишком много запросов. Повторите через \($0) сек." }
        ?? "Слишком много запросов. Повторите позже"
    case .malformedResponse: "Сервер вернул неподдерживаемый ответ"
    }
  }
}

extension GiftServiceError: NexusUserPresentableError {
  public var nexusUserFacingErrorCode: NexusUserFacingErrorCode {
    switch self {
    case .unavailable: .serviceUnavailable
    case .forbidden: .permissionDenied
    case .notFound: .notFound
    case .conflict: .conflict
    case .invalidSelection: .invalidInput
    case .rateLimited: .rateLimited
    case .malformedResponse: .invalidResponse
    }
  }
}

public protocol GiftService: Sendable {
  func loadGallery(
    profileID: String,
    ownership: GiftOwnership,
    cursor: String?
  ) async throws -> GiftPage

  func loadGift(id: String) async throws -> NexusGift

  func perform(
    _ action: GiftAction,
    giftID: String,
    recipientID: String?,
    idempotencyKey: String
  ) async throws -> NexusGift

  func setProfileVisibility(
    giftID: String,
    isVisible: Bool,
    idempotencyKey: String
  ) async throws -> NexusGift

  func prepareCraft(
    baseGiftID: String,
    selectedGiftIDs: [String]
  ) async throws -> GiftCraftPlan

  func craft(
    planID: String,
    idempotencyKey: String
  ) async throws -> NexusGift
}

/// Production adapter intentionally fails closed. No gifts REST or realtime
/// contract was found in the Nexus handoff, so inventing endpoints here would
/// create false success and potentially corrupt a future economy ledger.
public struct ProductionGiftService: GiftService, Sendable {
  public static let missingContractReason =
    "Подарки пока недоступны: серверный контракт Nexus не подключён"

  public init() {}

  public func loadGallery(
    profileID _: String,
    ownership _: GiftOwnership,
    cursor _: String?
  ) async throws -> GiftPage {
    throw GiftServiceError.unavailable(reason: Self.missingContractReason)
  }

  public func loadGift(id _: String) async throws -> NexusGift {
    throw GiftServiceError.unavailable(reason: Self.missingContractReason)
  }

  public func perform(
    _ action: GiftAction,
    giftID: String,
    recipientID: String?,
    idempotencyKey: String
  ) async throws -> NexusGift {
    throw GiftServiceError.unavailable(reason: Self.missingContractReason)
  }

  public func setProfileVisibility(
    giftID: String,
    isVisible: Bool,
    idempotencyKey: String
  ) async throws -> NexusGift {
    throw GiftServiceError.unavailable(reason: Self.missingContractReason)
  }

  public func prepareCraft(
    baseGiftID: String,
    selectedGiftIDs: [String]
  ) async throws -> GiftCraftPlan {
    throw GiftServiceError.unavailable(reason: Self.missingContractReason)
  }

  public func craft(
    planID: String,
    idempotencyKey: String
  ) async throws -> NexusGift {
    throw GiftServiceError.unavailable(reason: Self.missingContractReason)
  }
}

public enum GiftLoadPhase: Equatable, Sendable {
  case idle
  case loading
  case content
  case empty
  case unavailable(String)
  case failed(String)
}

public enum GiftNoticeKind: Equatable, Sendable {
  case error
  case success
}

// MARK: - State

@MainActor
@Observable
public final class NexusGiftsStore {
  public private(set) var phase: GiftLoadPhase = .idle
  public private(set) var page: GiftPage?
  public private(set) var selectedGift: NexusGift?
  public private(set) var craftPlan: GiftCraftPlan?
  public private(set) var craftSelection = GiftCraftSelection()
  public private(set) var isPerformingAction = false
  public private(set) var notice: String?
  public private(set) var noticeKind: GiftNoticeKind?

  private let service: any GiftService

  public init(service: any GiftService) {
    self.service = service
  }

  public func load(profileID: String, ownership: GiftOwnership) async {
    guard phase != .loading else { return }
    phase = .loading
    clearNotice()
    do {
      let result = try await service.loadGallery(
        profileID: profileID,
        ownership: ownership,
        cursor: nil
      )
      try Task.checkCancellation()
      page = result
      selectedGift = nil
      craftSelection = GiftCraftSelection()
      craftPlan = nil
      phase = result.gifts.isEmpty ? .empty : .content
    } catch is CancellationError {
      phase = page == nil ? .idle : .content
    } catch let error as GiftServiceError {
      guard let message = Self.userFacingMessage(for: error) else {
        phase = page == nil ? .idle : .content
        return
      }
      if case .unavailable = error {
        phase = .unavailable(message)
      } else {
        phase = .failed(message)
      }
    } catch {
      guard let message = Self.userFacingMessage(for: error) else {
        phase = page == nil ? .idle : .content
        return
      }
      phase = .failed(message)
    }
  }

  public func selectGift(id: String) async {
    if let local = page?.gifts.first(where: { $0.id == id }) {
      selectedGift = local
      return
    }
    do {
      selectedGift = try await service.loadGift(id: id)
    } catch {
      showError(error)
    }
  }

  public func clearSelection() {
    selectedGift = nil
    craftSelection = GiftCraftSelection()
    craftPlan = nil
  }

  @discardableResult
  public func toggleCraftGift(_ gift: NexusGift) async -> Bool {
    guard gift.canCraft, gift.ownership == .currentUser else { return false }
    var selection = craftSelection
    guard selection.toggle(gift.id) else { return false }
    craftSelection = selection
    await refreshCraftPlan()
    return true
  }

  public func seedCraftSelection(upTo count: Int) async {
    let candidates = page?.gifts.filter { $0.canCraft } ?? []
    for gift in candidates.prefix(max(0, min(count, GiftCraftSelection.maximumCount)))
      where !craftSelection.giftIDs.contains(gift.id)
    {
      _ = craftSelection.toggle(gift.id)
    }
    await refreshCraftPlan()
  }

  public func refreshCraftPlan() async {
    guard let base = selectedGift ?? page?.gifts.first(where: { $0.canCraft }),
          !craftSelection.giftIDs.isEmpty
    else {
      craftPlan = nil
      return
    }
    do {
      craftPlan = try await service.prepareCraft(
        baseGiftID: base.id,
        selectedGiftIDs: craftSelection.giftIDs
      )
      clearNotice()
    } catch {
      craftPlan = nil
      showError(error)
    }
  }

  public func perform(
    _ action: GiftAction,
    gift: NexusGift,
    recipientID: String? = nil
  ) async {
    guard !isPerformingAction else { return }
    isPerformingAction = true
    defer { isPerformingAction = false }
    do {
      let result = try await service.perform(
        action,
        giftID: gift.id,
        recipientID: recipientID,
        idempotencyKey: UUID().uuidString
      )
      replace(result)
      showSuccess(Self.successMessage(action))
    } catch {
      showError(error)
    }
  }

  public func toggleVisibility(of gift: NexusGift) async {
    guard !isPerformingAction else { return }
    isPerformingAction = true
    defer { isPerformingAction = false }
    do {
      let result = try await service.setProfileVisibility(
        giftID: gift.id,
        isVisible: !gift.isVisibleOnProfile,
        idempotencyKey: UUID().uuidString
      )
      replace(result)
      showSuccess(
        result.isVisibleOnProfile
          ? "Подарок показан в профиле"
          : "Подарок скрыт из профиля"
      )
    } catch {
      showError(error)
    }
  }

  public func executeCraft() async {
    guard let plan = craftPlan, !isPerformingAction else { return }
    isPerformingAction = true
    defer { isPerformingAction = false }
    do {
      let gift = try await service.craft(
        planID: plan.id,
        idempotencyKey: UUID().uuidString
      )
      page = page.map {
        GiftPage(
          owner: $0.owner,
          ownership: $0.ownership,
          gifts: $0.gifts.filter { !plan.selectedGiftIDs.contains($0.id) } + [gift],
          nextCursor: $0.nextCursor
        )
      }
      selectedGift = gift
      craftSelection = GiftCraftSelection()
      craftPlan = nil
      showSuccess("Новый подарок создан")
    } catch {
      showError(error)
    }
  }

  public func dismissNotice() { clearNotice() }

  private func replace(_ gift: NexusGift) {
    if let current = page {
      page = GiftPage(
        owner: current.owner,
        ownership: current.ownership,
        gifts: current.gifts.map { $0.id == gift.id ? gift : $0 },
        nextCursor: current.nextCursor
      )
    }
    if selectedGift?.id == gift.id { selectedGift = gift }
  }

  private static func successMessage(_ action: GiftAction) -> String {
    switch action {
    case .send: "Подарок отправлен"
    case .buy: "Покупка завершена"
    case .transfer: "Подарок передан"
    case .wear: "Подарок установлен в профиль"
    case .sell: "Подарок выставлен на продажу"
    }
  }

  static func userFacingMessage(for error: any Error) -> String? {
    NexusUserFacingError.message(for: error)
  }

  private func showError(_ error: any Error) {
    guard let message = Self.userFacingMessage(for: error) else { return }
    notice = message
    noticeKind = .error
  }

  private func showSuccess(_ message: String) {
    notice = message
    noticeKind = .success
  }

  private func clearNotice() {
    notice = nil
    noticeKind = nil
  }
}

#if DEBUG
  /// Deterministic fixtures for previews, visual tests and Demo builds only.
  /// They are deliberately excluded from Release compilation.
  public enum GiftFixtures {
    public static let currentUser = GiftParty(
      id: "nexus-demo-current-user",
      displayName: "Dinosaur",
      avatarSymbol: "person.crop.circle.fill"
    )

    public static let otherUser = GiftParty(
      id: "nexus-demo-profile-cat",
      displayName: "Cat",
      avatarSymbol: "cat.fill"
    )

    public static let sender = GiftParty(
      id: "nexus-demo-sender",
      displayName: "Dolphin",
      avatarSymbol: "water.waves"
    )

    public static let strangerPage: GiftPage = {
      let styles: [GiftVisualStyle] = [
        .rose, .evergreen, .sapphire, .rocket,
        .amber, .turquoise, .violet, .olive,
      ]
      let gifts = styles.enumerated().map { index, style in
        NexusGift(
          id: "nexus-demo-stranger-gift-\(index)",
          title: index == 7 ? "Jingle Bells" : "Gift",
          subtitle: index == 7 ? "Hedgehogs" : nil,
          kind: index >= 4 ? .collectible : .standard,
          ownership: .anotherUser,
          owner: otherUser,
          sender: sender,
          visualStyle: style,
          starValue: [15, 25, 50, 35, 276, 115, 332, 276][index],
          fiatValue: index >= 4 ? "~$118,28" : nil,
          serialNumber: index >= 4 ? 4_321 + index : nil,
          issuedCount: index >= 4 ? 16_187_111 : nil,
          totalSupply: index >= 4 ? 971_000 : nil,
          sentAt: Date(timeIntervalSince1970: 1_764_251_580),
          note: index == 0 ? "Для тебя ✨" : nil,
          traits: index >= 4 ? collectibleTraits : [],
          isOnSale: index == 6
        )
      }
      return GiftPage(
        owner: otherUser,
        ownership: .anotherUser,
        gifts: gifts
      )
    }()

    public static let ownPage: GiftPage = {
      let styles: [GiftVisualStyle] = [
        .coral, .violet, .sky, .rose, .amber,
        .olive, .sapphire, .gold, .turquoise,
        .graphite, .evergreen, .rocket, .violet,
        .coral, .sky,
      ]
      let gifts = styles.enumerated().map { index, style in
        NexusGift(
          id: "nexus-demo-owned-gift-\(index)",
          title: "Jingle Bells",
          subtitle: index == 1 ? "Ice Chrome" : "Nexus Edition",
          kind: index < 6 ? .collectible : .standard,
          ownership: .currentUser,
          owner: currentUser,
          sender: sender,
          visualStyle: style,
          starValue: [871, 276, 115, 276, 312, 132, 332, 276, 115, 332, 276, 132, 312, 276, 115][index],
          fiatValue: index < 6 ? "~$64,28" : nil,
          serialNumber: index < 6 ? [8_711, 4_321, 5_613, 3_771, 8_771, 8_791][index] : nil,
          issuedCount: index < 6 ? 56_187 : nil,
          totalSupply: index < 6 ? 111_122 : nil,
          traits: index < 6 ? collectibleTraits : [],
          isOnSale: index == 0,
          canTransfer: index < 6,
          canWear: index < 6,
          canSell: index < 6,
          canCraft: index < 6
        )
      }
      return GiftPage(
        owner: currentUser,
        ownership: .currentUser,
        gifts: gifts
      )
    }()

    public static let collectibleTraits = [
      GiftTrait(
        id: "model",
        title: "Модель",
        value: "Ice Chrome",
        rarityBasisPoints: 50
      ),
      GiftTrait(
        id: "symbol",
        title: "Символ",
        value: "Snowflake",
        rarityBasisPoints: 130
      ),
      GiftTrait(
        id: "backdrop",
        title: "Фон",
        value: "Sky Blue",
        rarityBasisPoints: 240
      ),
    ]
  }

  public actor MockGiftService: GiftService {
    private var pages: [GiftOwnership: GiftPage]
    private var gifts: [String: NexusGift]

    public init(
      strangerPage: GiftPage = GiftFixtures.strangerPage,
      ownPage: GiftPage = GiftFixtures.ownPage
    ) {
      pages = [.anotherUser: strangerPage, .currentUser: ownPage]
      gifts = Dictionary(
        uniqueKeysWithValues: (strangerPage.gifts + ownPage.gifts).map {
          ($0.id, $0)
        }
      )
    }

    public func loadGallery(
      profileID _: String,
      ownership: GiftOwnership,
      cursor _: String?
    ) async throws -> GiftPage {
      guard let page = pages[ownership] else { throw GiftServiceError.notFound }
      return page
    }

    public func loadGift(id: String) async throws -> NexusGift {
      guard let gift = gifts[id] else { throw GiftServiceError.notFound }
      return gift
    }

    public func perform(
      _ action: GiftAction,
      giftID: String,
      recipientID _: String?,
      idempotencyKey: String
    ) async throws -> NexusGift {
      guard !idempotencyKey.isEmpty else { throw GiftServiceError.conflict }
      guard let gift = gifts[giftID] else { throw GiftServiceError.notFound }
      let allowed = switch action {
      case .send, .buy: true
      case .transfer: gift.canTransfer
      case .wear: gift.canWear
      case .sell: gift.canSell
      }
      guard allowed else { throw GiftServiceError.forbidden }
      return gift
    }

    public func setProfileVisibility(
      giftID: String,
      isVisible: Bool,
      idempotencyKey: String
    ) async throws -> NexusGift {
      guard !idempotencyKey.isEmpty else { throw GiftServiceError.conflict }
      guard let gift = gifts[giftID] else { throw GiftServiceError.notFound }
      let changed = gift.replacingVisibility(isVisible)
      gifts[giftID] = changed
      if let ownership = pages.first(where: { _, page in
        page.gifts.contains { $0.id == giftID }
      })?.key, let page = pages[ownership] {
        pages[ownership] = GiftPage(
          owner: page.owner,
          ownership: page.ownership,
          gifts: page.gifts.map { $0.id == giftID ? changed : $0 },
          nextCursor: page.nextCursor
        )
      }
      return changed
    }

    public func prepareCraft(
      baseGiftID: String,
      selectedGiftIDs: [String]
    ) async throws -> GiftCraftPlan {
      guard gifts[baseGiftID] != nil,
            (1...GiftCraftSelection.maximumCount).contains(selectedGiftIDs.count),
            Set(selectedGiftIDs).count == selectedGiftIDs.count,
            selectedGiftIDs.allSatisfy({ gifts[$0]?.canCraft == true })
      else { throw GiftServiceError.invalidSelection }
      let chance = min(9_200, selectedGiftIDs.count * 2_300)
      return GiftCraftPlan(
        id: "nexus-demo-plan-\(selectedGiftIDs.joined(separator: "-"))",
        baseGiftID: baseGiftID,
        selectedGiftIDs: selectedGiftIDs,
        successBasisPoints: chance,
        resultTitle: "Jingle Bells",
        resultSerialNumber: 18_082,
        outcomes: [
          GiftCraftOutcome(id: "violet", title: "Violet", visualStyle: .violet, probabilityBasisPoints: 1_800),
          GiftCraftOutcome(id: "olive", title: "Olive", visualStyle: .olive, probabilityBasisPoints: 500),
          GiftCraftOutcome(id: "sky", title: "Sky", visualStyle: .sky, probabilityBasisPoints: 1_300),
          GiftCraftOutcome(id: "amber", title: "Amber", visualStyle: .amber, probabilityBasisPoints: 900),
          GiftCraftOutcome(id: "crown", title: "Crown", visualStyle: .gold, probabilityBasisPoints: 1_500),
          GiftCraftOutcome(id: "rocket", title: "Rocket", visualStyle: .rocket, probabilityBasisPoints: 1_000),
          GiftCraftOutcome(id: "snow", title: "Snow", visualStyle: .sky, probabilityBasisPoints: 600),
          GiftCraftOutcome(id: "gift", title: "Gift", visualStyle: .coral, probabilityBasisPoints: 500),
        ]
      )
    }

    public func craft(
      planID: String,
      idempotencyKey: String
    ) async throws -> NexusGift {
      guard !planID.isEmpty, !idempotencyKey.isEmpty else {
        throw GiftServiceError.conflict
      }
      return NexusGift(
        id: "nexus-demo-crafted-gift",
        title: "Jingle Bells",
        subtitle: "Nexus Crafted",
        kind: .collectible,
        ownership: .currentUser,
        owner: GiftFixtures.currentUser,
        visualStyle: .violet,
        starValue: 1_250,
        serialNumber: 18_082,
        traits: GiftFixtures.collectibleTraits,
        canTransfer: true,
        canWear: true,
        canSell: true,
        canCraft: true
      )
    }
  }
#endif

// MARK: - Seven-state SwiftUI implementation

public struct NexusGiftsView: View {
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.colorScheme) private var colorScheme
  @Bindable private var store: NexusGiftsStore

  private let profileID: String
  private let initialScreen: GiftFigmaScreen
  private let onClose: () -> Void
  private let onOpenProfileSettings: () -> Void

  @State private var screen: GiftFigmaScreen
  @State private var primaryTab = GiftPrimaryTab.posts
  @State private var filter = GiftFilter.all
  @State private var didPrepareInitialState = false

  public init(
    store: NexusGiftsStore,
    profileID: String,
    initialScreen: GiftFigmaScreen = .ownGallery,
    onClose: @escaping () -> Void = {},
    onOpenProfileSettings: @escaping () -> Void = {}
  ) {
    self.store = store
    self.profileID = profileID
    self.initialScreen = initialScreen
    self.onClose = onClose
    self.onOpenProfileSettings = onOpenProfileSettings
    _screen = State(initialValue: initialScreen)
  }

  public var body: some View {
    GeometryReader { proxy in
      let scale = min(proxy.size.width / GiftFigmaMetrics.canvasWidth, 1.24)
      ZStack(alignment: .top) {
        GiftPalette.background(colorScheme)
          .ignoresSafeArea()

        Group {
          switch store.phase {
          case .idle, .loading:
            GiftPhaseView(
              symbol: "gift.fill",
              title: "Загружаем подарки",
              message: nil,
              isLoading: true,
              retry: nil
            )
          case .empty:
            GiftPhaseView(
              symbol: "gift",
              title: "Подарков пока нет",
              message: "Здесь появятся полученные подарки",
              isLoading: false,
              retry: { reload() }
            )
          case let .unavailable(message):
            GiftPhaseView(
              symbol: "server.rack",
              title: "Функция пока недоступна",
              message: message,
              isLoading: false,
              retry: { reload() }
            )
          case let .failed(message):
            GiftPhaseView(
              symbol: "exclamationmark.triangle.fill",
              title: "Не удалось загрузить",
              message: message,
              isLoading: false,
              retry: { reload() }
            )
          case .content:
            giftCanvas
          }
        }
        .frame(
          width: GiftFigmaMetrics.canvasWidth,
          height: GiftFigmaMetrics.canvasHeight,
          alignment: .top
        )
        .scaleEffect(scale, anchor: .top)
        .frame(width: proxy.size.width, alignment: .top)

        if let notice = store.notice {
          NexusStatusNotice(
            message: notice,
            tone: store.noticeKind == .success ? .success : .critical,
            accessibilityIdentifier: store.noticeKind == .success
              ? "gifts-feedback-success" : "gifts-feedback-error",
            dismissAccessibilityLabel: "Закрыть сообщение",
            dismiss: store.dismissNotice
          )
            .padding(.horizontal, 16)
            .padding(.top, max(proxy.safeAreaInsets.top, 8))
            .transition(.move(edge: .top).combined(with: .opacity))
            .zIndex(20)
        }
      }
    }
    .giftHideNavigationBar()
    .task(id: "\(profileID)-\(ownership.rawValue)") {
      await store.load(profileID: profileID, ownership: ownership)
      await prepareInitialStateIfNeeded()
    }
    .onChange(of: screen) { _, newValue in
      guard newValue == .ownGallery || newValue == .strangerGallery else {
        return
      }
      store.clearSelection()
    }
  }

  private var ownership: GiftOwnership {
    switch initialScreen {
    case .strangerGallery, .strangerDefaultDetails,
         .strangerCollectibleDetails:
      .anotherUser
    case .ownGallery, .ownedDetails, .craftDefault, .craftSelection:
      .currentUser
    }
  }

  @ViewBuilder
  private var giftCanvas: some View {
    ZStack(alignment: .bottom) {
      GiftGalleryCanvas(
        page: store.page,
        primaryTab: $primaryTab,
        filter: $filter,
        onBack: onClose,
        onSettings: onOpenProfileSettings,
        onGift: openGift,
        onCallToAction: callToAction
      )

      switch screen {
      case .strangerDefaultDetails:
        if let gift = store.selectedGift {
          GiftDetailsSheet(
            mode: .strangerStandard,
            gift: gift,
            craftPlan: nil,
            selectedGifts: [],
            isBusy: store.isPerformingAction,
            onClose: closeSheet,
            onAction: sheetAction,
            onToggleVisibility: {},
            onCraftSlot: {},
            onCraft: {}
          )
          .transition(sheetTransition)
        }
      case .strangerCollectibleDetails:
        if let gift = store.selectedGift {
          GiftDetailsSheet(
            mode: .strangerCollectible,
            gift: gift,
            craftPlan: nil,
            selectedGifts: [],
            isBusy: store.isPerformingAction,
            onClose: closeSheet,
            onAction: sheetAction,
            onToggleVisibility: {},
            onCraftSlot: {},
            onCraft: {}
          )
          .transition(sheetTransition)
        }
      case .ownedDetails:
        if let gift = store.selectedGift {
          GiftDetailsSheet(
            mode: .owned,
            gift: gift,
            craftPlan: nil,
            selectedGifts: [],
            isBusy: store.isPerformingAction,
            onClose: closeSheet,
            onAction: sheetAction,
            onToggleVisibility: {
              Task { await store.toggleVisibility(of: gift) }
            },
            onCraftSlot: beginCraft,
            onCraft: {}
          )
          .transition(sheetTransition)
        }
      case .craftDefault, .craftSelection:
        if let gift = store.selectedGift {
          GiftDetailsSheet(
            mode: .craft,
            gift: gift,
            craftPlan: store.craftPlan,
            selectedGifts: selectedCraftGifts,
            isBusy: store.isPerformingAction,
            onClose: closeCraft,
            onAction: sheetAction,
            onToggleVisibility: {},
            onCraftSlot: addOrRemoveCraftGift,
            onCraft: { Task { await store.executeCraft() } }
          )
          .transition(sheetTransition)
        }
      case .strangerGallery, .ownGallery:
        EmptyView()
      }
    }
    .animation(reduceMotion ? nil : NexusMotion.standard, value: screen)
  }

  private var selectedCraftGifts: [NexusGift] {
    let ids = Set(store.craftSelection.giftIDs)
    return store.page?.gifts.filter { ids.contains($0.id) } ?? []
  }

  private var sheetTransition: AnyTransition {
    reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity)
  }

  private func reload() {
    Task {
      await store.load(profileID: profileID, ownership: ownership)
      didPrepareInitialState = false
      await prepareInitialStateIfNeeded()
    }
  }

  private func prepareInitialStateIfNeeded() async {
    guard !didPrepareInitialState, store.phase == .content else { return }
    didPrepareInitialState = true
    switch initialScreen {
    case .strangerGallery, .ownGallery:
      break
    case .strangerDefaultDetails:
      if let gift = store.page?.gifts.first(where: { $0.kind == .standard }) {
        await store.selectGift(id: gift.id)
      }
    case .strangerCollectibleDetails:
      if let gift = store.page?.gifts.last(where: { $0.kind == .collectible }) {
        await store.selectGift(id: gift.id)
      }
    case .ownedDetails:
      if let gift = store.page?.gifts.first(where: { $0.canCraft }) {
        await store.selectGift(id: gift.id)
      }
    case .craftDefault:
      if let gift = store.page?.gifts.first(where: { $0.canCraft }) {
        await store.selectGift(id: gift.id)
        await store.seedCraftSelection(upTo: 1)
      }
    case .craftSelection:
      if let gift = store.page?.gifts.first(where: { $0.canCraft }) {
        await store.selectGift(id: gift.id)
        await store.seedCraftSelection(upTo: 4)
      }
    }
  }

  private func openGift(_ gift: NexusGift) {
    Task { await store.selectGift(id: gift.id) }
    let destination: GiftFigmaScreen
    if ownership == .currentUser {
      destination = .ownedDetails
    } else {
      destination = gift.kind == .collectible
        ? .strangerCollectibleDetails
        : .strangerDefaultDetails
    }
    withAnimation(reduceMotion ? nil : NexusMotion.standard) {
      screen = destination
    }
  }

  private func closeSheet() {
    withAnimation(reduceMotion ? nil : NexusMotion.standard) {
      screen = ownership == .currentUser ? .ownGallery : .strangerGallery
    }
  }

  private func beginCraft() {
    withAnimation(reduceMotion ? nil : NexusMotion.standard) {
      screen = .craftDefault
    }
    Task { await store.seedCraftSelection(upTo: 1) }
  }

  private func closeCraft() {
    withAnimation(reduceMotion ? nil : NexusMotion.standard) {
      screen = .ownedDetails
    }
  }

  private func addOrRemoveCraftGift() {
    guard let candidates = store.page?.gifts.filter(\.canCraft),
          !candidates.isEmpty
    else { return }
    let currentIDs = Set(store.craftSelection.giftIDs)
    let candidate = candidates.first { !currentIDs.contains($0.id) }
      ?? candidates.last
    guard let candidate else { return }
    Task {
      _ = await store.toggleCraftGift(candidate)
      withAnimation(reduceMotion ? nil : NexusMotion.quick) {
        screen = store.craftSelection.giftIDs.count > 1
          ? .craftSelection
          : .craftDefault
      }
    }
  }

  private func sheetAction(_ action: GiftAction) {
    guard let gift = store.selectedGift else { return }
    Task { await store.perform(action, gift: gift) }
  }

  private func callToAction() {
    guard let gift = store.page?.gifts.first else { return }
    Task { await store.perform(.send, gift: gift) }
  }
}

private enum GiftPrimaryTab: String, CaseIterable, Identifiable {
  case posts = "Публикации"
  case gifts = "Подарки"
  case media = "Медиа"
  case files = "Файлы"
  case music = "Музыка"
  var id: String { rawValue }
}

private enum GiftFilter: String, CaseIterable, Identifiable {
  case all = "Все"
  case collection = "Коллекции"
  case other = "Другое"
  var id: String { rawValue }
}

private struct GiftGalleryCanvas: View {
  let page: GiftPage?
  @Binding var primaryTab: GiftPrimaryTab
  @Binding var filter: GiftFilter
  let onBack: () -> Void
  let onSettings: () -> Void
  let onGift: (NexusGift) -> Void
  let onCallToAction: () -> Void

  private var isOwn: Bool { page?.ownership == .currentUser }

  private var visibleGifts: [NexusGift] {
    guard let gifts = page?.gifts else { return [] }
    return switch filter {
    case .all: gifts
    case .collection: gifts.filter { $0.kind == .collectible }
    case .other: gifts.filter { $0.kind == .standard }
    }
  }

  var body: some View {
    ZStack(alignment: .top) {
      GiftPalette.background(.light)

      VStack(spacing: 0) {
        Color.clear.frame(height: GiftFigmaMetrics.statusBarHeight)
        GiftProfileToolbar(
          owner: page?.owner,
          giftCount: page?.gifts.count ?? 0,
          isOwn: isOwn,
          onBack: onBack,
          onSettings: onSettings
        )
        .frame(height: GiftFigmaMetrics.toolbarHeight)

        GiftPrimaryTabs(
          isOwn: isOwn,
          selection: $primaryTab
        )
        .frame(height: GiftFigmaMetrics.folderHeight)
        .padding(.horizontal, GiftFigmaMetrics.folderX)

        GiftFilterBar(isOwn: isOwn, selection: $filter)
          .frame(height: 55, alignment: .top)

        ScrollView {
          LazyVGrid(
            columns: Array(
              repeating: GridItem(
                .fixed(GiftFigmaMetrics.cardSide),
                spacing: GiftFigmaMetrics.gridSpacing
              ),
              count: 3
            ),
            alignment: .leading,
            spacing: GiftFigmaMetrics.gridSpacing
          ) {
            ForEach(visibleGifts) { gift in
              Button { onGift(gift) } label: {
                GiftCard(gift: gift)
              }
              .buttonStyle(GiftScaleButtonStyle())
              .accessibilityLabel(giftAccessibilityLabel(gift))
              .accessibilityHint("Открывает сведения о подарке")
            }
          }
          .padding(.horizontal, GiftFigmaMetrics.gridInset)
          .padding(.bottom, 112)
        }
        .scrollIndicators(.hidden)
      }

      GiftCallToAction(
        title: isOwn ? "Отправить подарки друзьям" : "Отправить подарок",
        action: onCallToAction
      )
      .frame(
        width: GiftFigmaMetrics.callToActionWidth,
        height: GiftFigmaMetrics.callToActionHeight
      )
      .offset(
        x: GiftFigmaMetrics.callToActionX,
        y: GiftFigmaMetrics.callToActionY
      )
    }
    .frame(
      width: GiftFigmaMetrics.canvasWidth,
      height: GiftFigmaMetrics.canvasHeight
    )
    .clipped()
  }

  private func giftAccessibilityLabel(_ gift: NexusGift) -> String {
    var parts = [gift.title, "\(gift.starValue) звёзд"]
    if let serial = gift.serialNumber { parts.append("номер \(serial)") }
    if gift.isOnSale { parts.append("продаётся") }
    return parts.joined(separator: ", ")
  }
}

private struct GiftProfileToolbar: View {
  let owner: GiftParty?
  let giftCount: Int
  let isOwn: Bool
  let onBack: () -> Void
  let onSettings: () -> Void

  var body: some View {
    HStack(spacing: 12) {
      GiftCircleButton(
        symbol: isOwn ? "qrcode" : "chevron.left",
        label: isOwn ? "QR-код профиля" : "Назад",
        action: isOwn ? onSettings : onBack
      )

      Spacer(minLength: 0)

      VStack(spacing: 0) {
        HStack(spacing: 4) {
          if isOwn {
            Image(systemName: "pentagon.fill")
              .font(.system(size: 14, weight: .bold))
              .foregroundStyle(NexusColor.electricBlue)
              .overlay(Text("5").font(.system(size: 8, weight: .bold)).foregroundStyle(.white))
          }
          Text(owner?.displayName ?? "Nexus")
            .font(.system(size: isOwn ? 17 : 15, weight: .semibold))
            .foregroundStyle(Color(red: 0.20, green: 0.20, blue: 0.20))
          Image(systemName: "star.fill")
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(NexusColor.electricBlue)
        }
        if !isOwn {
          Text("\(giftCount) подарков")
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.secondary)
        }
      }
      .accessibilityElement(children: .combine)

      Spacer(minLength: 0)

      if isOwn {
        Button("Изм.", action: onSettings)
          .font(.system(size: 17, weight: .medium))
          .foregroundStyle(Color(red: 0.10, green: 0.10, blue: 0.10))
          .frame(minWidth: 58, minHeight: 44)
          .background(.ultraThinMaterial, in: Capsule())
          .accessibilityLabel("Изменить профиль")
      } else {
        GiftCircleButton(
          symbol: "line.3.horizontal.decrease",
          label: "Настроить подарки",
          action: onSettings
        )
      }
    }
    .padding(.horizontal, 16)
  }
}

private struct GiftCircleButton: View {
  let symbol: String
  let label: String
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Image(systemName: symbol)
        .font(.system(size: 22, weight: .medium))
        .foregroundStyle(Color(red: 0.10, green: 0.10, blue: 0.10))
        .frame(width: 44, height: 44)
        .background(.ultraThinMaterial, in: Circle())
    }
    .buttonStyle(GiftScaleButtonStyle())
    .accessibilityLabel(label)
  }
}

private struct GiftPrimaryTabs: View {
  let isOwn: Bool
  @Binding var selection: GiftPrimaryTab

  private var tabs: [GiftPrimaryTab] {
    isOwn ? [.posts, .gifts] : GiftPrimaryTab.allCases
  }

  var body: some View {
    HStack(spacing: 0) {
      ForEach(tabs) { tab in
        Button {
          selection = tab
        } label: {
          Text(tab.rawValue)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(.black)
            .frame(maxWidth: isOwn ? 74 : .infinity)
            .frame(height: 35)
            .background(
              selection == tab ? Color.black.opacity(0.075) : .clear,
              in: Capsule()
            )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selection == tab ? .isSelected : [])
      }
    }
    .frame(maxWidth: isOwn ? 150 : .infinity)
    .frame(maxWidth: .infinity)
    .padding(3)
    .background(.ultraThinMaterial, in: Capsule())
    .overlay(Capsule().stroke(.white.opacity(0.8), lineWidth: 1))
  }
}

private struct GiftFilterBar: View {
  let isOwn: Bool
  @Binding var selection: GiftFilter

  var body: some View {
    HStack(spacing: 14) {
      filterButton(.all, icon: nil)
      filterButton(.collection, icon: isOwn ? "hammer.fill" : "gift.fill")
      filterButton(.other, icon: isOwn ? "diamond.fill" : "diamond.fill")
      Spacer(minLength: 0)
    }
    .padding(.horizontal, 16)
    .padding(.top, 10)
  }

  private func filterButton(_ value: GiftFilter, icon: String?) -> some View {
    Button {
      selection = value
    } label: {
      HStack(spacing: 4) {
        if let icon {
          Image(systemName: icon)
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(value == .other ? NexusColor.electricBlue : .red)
        }
        Text(label(value))
          .font(.system(size: 16))
          .foregroundStyle(.black)
      }
      .padding(.horizontal, value == .all ? 12 : 4)
      .frame(height: GiftFigmaMetrics.filterHeight)
      .background(
        selection == value ? Color.black.opacity(0.09) : .clear,
        in: Capsule()
      )
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(selection == value ? .isSelected : [])
  }

  private func label(_ value: GiftFilter) -> String {
    switch value {
    case .all: "Все подарки"
    case .collection: isOwn ? "Создать" : "Коллекция"
    case .other: isOwn ? "Друзья" : "Другое"
    }
  }
}

private struct GiftCard: View {
  let gift: NexusGift

  var body: some View {
    ZStack {
      RoundedRectangle(cornerRadius: 16, style: .continuous)
        .fill(cardBackground)

      GiftGlyph(gift: gift, size: 68)

      VStack {
        HStack {
          GiftMiniAvatar(party: gift.sender ?? gift.owner)
          Spacer()
          if gift.isOnSale {
            Text("В продаже")
              .font(.system(size: 9, weight: .semibold))
              .foregroundStyle(.white)
              .padding(.horizontal, 7)
              .frame(height: 20)
              .background(NexusColor.success, in: Capsule())
          } else if let serial = gift.serialNumber {
            Text("#\(serial)")
              .font(.system(size: 9, weight: .semibold))
              .foregroundStyle(.white)
              .padding(.horizontal, 7)
              .frame(height: 20)
              .background(.black.opacity(0.28), in: Capsule())
          }
        }
        Spacer()
        if gift.kind == .collectible || gift.starValue > 0 {
          Label("\(gift.starValue)", systemImage: "star.fill")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 7)
            .frame(height: 17)
            .background(.black.opacity(0.24), in: Capsule())
        }
      }
      .padding(6)
    }
    .frame(width: GiftFigmaMetrics.cardSide, height: GiftFigmaMetrics.cardSide)
    .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
  }

  private var cardBackground: some ShapeStyle {
    if gift.kind == .collectible {
      return AnyShapeStyle(
        LinearGradient(
          colors: gift.visualStyle.colors.map { $0.opacity(0.78) },
          startPoint: .topLeading,
          endPoint: .bottomTrailing
        )
      )
    }
    return AnyShapeStyle(Color.white.opacity(0.92))
  }
}

private struct GiftGlyph: View {
  let gift: NexusGift
  let size: CGFloat

  var body: some View {
    ZStack {
      Circle()
        .fill(
          RadialGradient(
            colors: [gift.visualStyle.colors[0].opacity(0.30), .clear],
            center: .center,
            startRadius: 0,
            endRadius: size * 0.58
          )
        )
      Image(systemName: gift.visualStyle.symbol)
        .font(.system(size: size * 0.62, weight: .semibold))
        .symbolRenderingMode(.palette)
        .foregroundStyle(
          gift.visualStyle.colors[0],
          gift.visualStyle.colors[1]
        )
        .shadow(color: gift.visualStyle.colors[0].opacity(0.28), radius: 8, y: 5)
    }
    .frame(width: size, height: size)
    .accessibilityHidden(true)
  }
}

private struct GiftMiniAvatar: View {
  let party: GiftParty

  var body: some View {
    Image(systemName: party.avatarSymbol)
      .font(.system(size: 10, weight: .semibold))
      .foregroundStyle(.white)
      .frame(width: 20, height: 20)
      .background(NexusColor.electricBlue, in: Circle())
      .overlay(Circle().stroke(.white, lineWidth: 1))
      .accessibilityHidden(true)
  }
}

private struct GiftCallToAction: View {
  let title: String
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Text(title)
        .font(.system(size: 17, weight: .medium))
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(NexusColor.electricBlue, in: Capsule())
    }
    .buttonStyle(GiftScaleButtonStyle())
  }
}

private enum GiftDetailsMode {
  case strangerStandard
  case strangerCollectible
  case owned
  case craft

  var height: CGFloat {
    switch self {
    case .strangerStandard: GiftFigmaMetrics.standardSheetHeight
    case .strangerCollectible: GiftFigmaMetrics.collectibleSheetHeight
    case .owned: GiftFigmaMetrics.ownedSheetHeight
    case .craft: GiftFigmaMetrics.craftSheetHeight
    }
  }
}

private struct GiftDetailsSheet: View {
  let mode: GiftDetailsMode
  let gift: NexusGift
  let craftPlan: GiftCraftPlan?
  let selectedGifts: [NexusGift]
  let isBusy: Bool
  let onClose: () -> Void
  let onAction: (GiftAction) -> Void
  let onToggleVisibility: () -> Void
  let onCraftSlot: () -> Void
  let onCraft: () -> Void

  var body: some View {
    Group {
      switch mode {
      case .strangerStandard:
        StrangerStandardGiftSheet(
          gift: gift,
          isBusy: isBusy,
          onClose: onClose,
          onAction: onAction
        )
      case .strangerCollectible:
        CollectibleGiftSheet(
          gift: gift,
          isOwned: false,
          isBusy: isBusy,
          onClose: onClose,
          onAction: onAction,
          onToggleVisibility: {},
          onBeginCraft: {}
        )
      case .owned:
        CollectibleGiftSheet(
          gift: gift,
          isOwned: true,
          isBusy: isBusy,
          onClose: onClose,
          onAction: onAction,
          onToggleVisibility: onToggleVisibility,
          onBeginCraft: onCraftSlot
        )
      case .craft:
        CraftGiftSheet(
          baseGift: gift,
          plan: craftPlan,
          selectedGifts: selectedGifts,
          isBusy: isBusy,
          onClose: onClose,
          onSlot: onCraftSlot,
          onCraft: onCraft
        )
      }
    }
    .frame(width: GiftFigmaMetrics.sheetWidth, height: mode.height)
    .clipShape(
      UnevenRoundedRectangle(
        topLeadingRadius: GiftFigmaMetrics.sheetCornerRadius,
        bottomLeadingRadius: 0,
        bottomTrailingRadius: 0,
        topTrailingRadius: GiftFigmaMetrics.sheetCornerRadius,
        style: .continuous
      )
    )
    .shadow(color: .black.opacity(0.18), radius: 38, y: 15)
    .padding(.bottom, 6)
    .accessibilityElement(children: .contain)
  }
}

private struct GiftSheetHeader: View {
  let title: String?
  let dark: Bool
  let showsMore: Bool
  let onClose: () -> Void
  let onMore: () -> Void

  var body: some View {
    HStack(spacing: 10) {
      Button(action: onClose) {
        Image(systemName: "chevron.left")
          .font(.system(size: 22, weight: .medium))
          .foregroundStyle(dark ? .white : .black)
          .frame(width: 44, height: 44)
          .background(.ultraThinMaterial, in: Circle())
      }
      .buttonStyle(GiftScaleButtonStyle())
      .accessibilityLabel("Закрыть")

      Spacer()
      if let title {
        Text(title)
          .font(.system(size: 17, weight: .semibold))
          .foregroundStyle(dark ? .white : .black)
          .lineLimit(1)
      }
      Spacer()

      if showsMore {
        Button(action: onMore) {
          Image(systemName: "ellipsis")
            .font(.system(size: 20, weight: .semibold))
            .foregroundStyle(dark ? .white : .black)
            .frame(width: 44, height: 44)
            .background(.ultraThinMaterial, in: Circle())
        }
        .buttonStyle(GiftScaleButtonStyle())
        .accessibilityLabel("Другие действия")
      } else {
        Color.clear.frame(width: 44, height: 44).accessibilityHidden(true)
      }
    }
    .frame(height: 54)
    .padding(.horizontal, 16)
  }
}

private struct StrangerStandardGiftSheet: View {
  let gift: NexusGift
  let isBusy: Bool
  let onClose: () -> Void
  let onAction: (GiftAction) -> Void

  var body: some View {
    VStack(spacing: 0) {
      GiftSheetHeader(
        title: nil,
        dark: false,
        showsMore: false,
        onClose: onClose,
        onMore: {}
      )

      GiftGlyph(gift: gift, size: 146)
        .frame(height: 150)

      Text("Подарок")
        .font(.system(size: 20, weight: .semibold))
        .foregroundStyle(.black)
        .frame(height: 34)

      GiftInfoTable(rows: standardRows)
        .padding(.horizontal, 22)
        .padding(.top, 8)

      Spacer(minLength: 8)

      GiftSheetButton(
        title: "Готово",
        subtitle: nil,
        colors: [NexusColor.electricBlue, NexusColor.electricBlue],
        isBusy: isBusy
      ) {
        onAction(.send)
      }
      .padding(.horizontal, 22)
      .padding(.bottom, 14)
    }
    .background(Color.white)
  }

  private var standardRows: [GiftInfoRowModel] {
    var values = [
      GiftInfoRowModel(
        id: "from",
        title: "От кого",
        value: gift.sender?.displayName ?? "—",
        badge: nil
      ),
      GiftInfoRowModel(
        id: "date",
        title: "Дата",
        value: gift.sentAt.map(GiftDateFormatter.string) ?? "—",
        badge: nil
      ),
      GiftInfoRowModel(
        id: "value",
        title: "Стоимость",
        value: "\(gift.starValue) ★",
        badge: nil
      ),
    ]
    if let note = gift.note {
      values.append(
        GiftInfoRowModel(id: "note", title: "", value: note, badge: nil)
      )
    }
    return values
  }
}

private struct CollectibleGiftSheet: View {
  let gift: NexusGift
  let isOwned: Bool
  let isBusy: Bool
  let onClose: () -> Void
  let onAction: (GiftAction) -> Void
  let onToggleVisibility: () -> Void
  let onBeginCraft: () -> Void

  var body: some View {
    VStack(spacing: 0) {
      ZStack(alignment: .top) {
        LinearGradient(
          colors: gift.visualStyle.colors.map { $0.opacity(0.78) },
          startPoint: .topLeading,
          endPoint: .bottomTrailing
        )

        GiftPattern(symbol: gift.visualStyle.symbol)

        VStack(spacing: 0) {
          GiftSheetHeader(
            title: nil,
            dark: true,
            showsMore: true,
            onClose: onClose,
            onMore: isOwned ? onBeginCraft : {}
          )

          GiftGlyph(gift: gift, size: isOwned ? 138 : 152)
            .frame(height: isOwned ? 146 : 156)

          Text(gift.title)
            .font(.system(size: 20, weight: .semibold))
            .foregroundStyle(.white)
          Text(gift.subtitle ?? "Nexus Collectible")
            .font(.system(size: 12))
            .foregroundStyle(.white.opacity(0.7))
            .padding(.top, 2)

          if isOwned {
            HStack(spacing: 10) {
              GiftOwnedAction(
                symbol: "diamond.fill",
                title: "передать",
                enabled: gift.canTransfer
              ) { onAction(.transfer) }
              GiftOwnedAction(
                symbol: "crown.fill",
                title: "носить",
                enabled: gift.canWear
              ) { onAction(.wear) }
              GiftOwnedAction(
                symbol: "tag.fill",
                title: "продать",
                enabled: gift.canSell
              ) { onAction(.sell) }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
          }
        }
      }
      .frame(height: isOwned ? 302 : 286)

      GiftInfoTable(rows: collectibleRows)
        .padding(.horizontal, 22)
        .padding(.top, isOwned ? 16 : 14)

      Spacer(minLength: 7)

      if isOwned {
        Button(action: onToggleVisibility) {
          HStack(spacing: 3) {
            Text(gift.isVisibleOnProfile
              ? "Подарок виден. Скрыть из профиля"
              : "Подарок скрыт. Показать в профиле")
            Image(systemName: "chevron.right")
          }
          .font(.system(size: 12))
          .foregroundStyle(NexusColor.electricBlue)
          .frame(minHeight: 32)
        }
        .buttonStyle(.plain)
      }

      GiftSheetButton(
        title: isOwned ? "Готово" : "Купить за 22 000",
        subtitle: nil,
        colors: [NexusColor.electricBlue, NexusColor.electricBlue],
        isBusy: isBusy
      ) {
        isOwned ? onClose() : onAction(.buy)
      }
      .padding(.horizontal, 22)
      .padding(.bottom, 14)
    }
    .background(Color.white)
  }

  private var collectibleRows: [GiftInfoRowModel] {
    var rows: [GiftInfoRowModel] = []
    if !isOwned {
      rows.append(
        GiftInfoRowModel(
          id: "owner",
          title: "Владелец",
          value: gift.owner.displayName,
          badge: nil
        )
      )
    }
    rows.append(contentsOf: gift.traits.prefix(3).map {
      GiftInfoRowModel(
        id: $0.id,
        title: $0.title,
        value: $0.value,
        badge: $0.rarityLabel
      )
    })
    if let issued = gift.issuedCount, let total = gift.totalSupply {
      rows.append(
        GiftInfoRowModel(
          id: "availability",
          title: "Выпущено",
          value: "\(issued.formatted())/\(total.formatted())",
          badge: nil
        )
      )
    }
    rows.append(
      GiftInfoRowModel(
        id: "fiat",
        title: "Стоимость",
        value: gift.fiatValue ?? "\(gift.starValue) ★",
        badge: "подробнее"
      )
    )
    return rows
  }
}

private struct GiftOwnedAction: View {
  let symbol: String
  let title: String
  let enabled: Bool
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      VStack(spacing: 4) {
        Image(systemName: symbol)
          .font(.system(size: 20, weight: .semibold))
        Text(title).font(.system(size: 12))
      }
      .foregroundStyle(.white.opacity(enabled ? 1 : 0.4))
      .frame(maxWidth: .infinity)
      .frame(height: 58)
      .background(.black.opacity(0.30), in: RoundedRectangle(cornerRadius: 14))
    }
    .buttonStyle(GiftScaleButtonStyle())
    .disabled(!enabled)
    .accessibilityLabel(title)
  }
}

private struct GiftInfoRowModel: Identifiable {
  let id: String
  let title: String
  let value: String
  let badge: String?
}

private struct GiftInfoTable: View {
  let rows: [GiftInfoRowModel]

  var body: some View {
    VStack(spacing: 0) {
      ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
        HStack(spacing: 0) {
          Text(row.title)
            .font(.system(size: 16))
            .foregroundStyle(.black)
            .frame(width: 94, alignment: .leading)
            .padding(.leading, 12)

          Rectangle()
            .fill(Color.black.opacity(0.16))
            .frame(width: 0.5)

          HStack(spacing: 5) {
            Text(row.value)
              .font(.system(size: 16))
              .foregroundStyle(.black)
              .lineLimit(1)
              .minimumScaleFactor(0.72)
            if let badge = row.badge {
              Text(badge)
                .font(.system(size: 11))
                .foregroundStyle(NexusColor.electricBlue)
                .padding(.horizontal, 6)
                .frame(height: 20)
                .background(NexusColor.electricBlue.opacity(0.10), in: Capsule())
            }
            Spacer(minLength: 0)
          }
          .padding(.leading, 12)
        }
        .frame(height: GiftFigmaMetrics.tableRowHeight)
        .background(index.isMultiple(of: 2) ? Color.black.opacity(0.035) : .clear)
        .accessibilityElement(children: .combine)

        if index < rows.count - 1 {
          Divider().overlay(Color.black.opacity(0.18))
        }
      }
    }
    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 14, style: .continuous)
        .stroke(Color.black.opacity(0.20), lineWidth: 0.75)
    )
  }
}

private struct GiftSheetButton: View {
  let title: String
  let subtitle: String?
  let colors: [Color]
  let isBusy: Bool
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      ZStack {
        VStack(spacing: 0) {
          Text(title)
            .font(.system(size: 17, weight: .medium))
          if let subtitle {
            Text(subtitle).font(.system(size: 12, weight: .medium))
          }
        }
        .opacity(isBusy ? 0 : 1)
        if isBusy { ProgressView().tint(.white) }
      }
      .foregroundStyle(.white)
      .frame(maxWidth: .infinity)
      .frame(height: 52)
      .background(
        LinearGradient(
          colors: colors,
          startPoint: .leading,
          endPoint: .trailing
        ),
        in: Capsule()
      )
    }
    .buttonStyle(GiftScaleButtonStyle())
    .disabled(isBusy)
  }
}

private struct CraftGiftSheet: View {
  let baseGift: NexusGift
  let plan: GiftCraftPlan?
  let selectedGifts: [NexusGift]
  let isBusy: Bool
  let onClose: () -> Void
  let onSlot: () -> Void
  let onCraft: () -> Void

  private var chance: Int { plan?.successBasisPoints ?? selectedGifts.count * 2_300 }
  private var chancePercent: Int { chance / 100 }

  var body: some View {
    ZStack {
      GiftPalette.craftBackground
      GiftPattern(symbol: "hammer.fill")
        .opacity(0.14)

      VStack(spacing: 0) {
        GiftSheetHeader(
          title: "Создать подарок",
          dark: true,
          showsMore: true,
          onClose: onClose,
          onMore: {}
        )

        craftSlots
          .frame(height: 166)

        Text("Добавьте до 4 подарков, чтобы создать новый\n\(plan?.resultTitle ?? baseGift.title)\(serialSuffix).")
          .font(.system(size: 12))
          .multilineTextAlignment(.center)
          .foregroundStyle(.white)
          .frame(height: 48)

        Text("Если создание не удастся, все использованные\nподарки будут потеряны.")
          .font(.system(size: 12))
          .multilineTextAlignment(.center)
          .foregroundStyle(.white)
          .frame(height: 48)

        GiftOutcomeGrid(outcomes: visibleOutcomes)
          .frame(height: selectedGifts.count > 1 ? 120 : 108)

        Button(action: onSlot) {
          HStack(spacing: 3) {
            Text("Все возможные модели")
            Image(systemName: "chevron.right")
          }
          .font(.system(size: 12))
          .foregroundStyle(.white)
          .padding(.horizontal, 9)
          .frame(height: 22)
          .background(.white.opacity(0.10), in: Capsule())
        }
        .buttonStyle(.plain)

        Spacer(minLength: 8)

        GiftSheetButton(
          title: "Создать \(plan?.resultTitle ?? baseGift.title)\(serialSuffix)",
          subtitle: "Шанс успеха — \(chancePercent)%",
          colors: [NexusColor.success, NexusColor.cyan.opacity(0.75)],
          isBusy: isBusy,
          action: onCraft
        )
        .disabled(plan == nil)
        .opacity(plan == nil ? 0.64 : 1)
        .padding(.horizontal, 22)
        .padding(.bottom, 14)
      }
    }
  }

  private var serialSuffix: String {
    plan?.resultSerialNumber.map { " #\($0.formatted())" } ?? " #18 082"
  }

  private var visibleOutcomes: [GiftCraftOutcome] {
    if let values = plan?.outcomes, !values.isEmpty {
      return selectedGifts.count > 1 ? Array(values.prefix(8)) : Array(values.prefix(2))
    }
    return [
      GiftCraftOutcome(
        id: "preview-color",
        title: "Цвет",
        visualStyle: .violet,
        probabilityBasisPoints: 1_800
      ),
      GiftCraftOutcome(
        id: "preview-model",
        title: "Модель",
        visualStyle: .graphite,
        probabilityBasisPoints: 1_500
      ),
    ]
  }

  private var craftSlots: some View {
    ZStack {
      GiftChanceRing(
        value: chancePercent,
        symbol: "hammer.fill",
        size: 108
      )

      ForEach(0..<GiftCraftSelection.maximumCount, id: \.self) { index in
        let point = slotPoint(index)
        Group {
          if index < selectedGifts.count {
            Button(action: onSlot) {
              ZStack(alignment: .topTrailing) {
                GiftGlyph(gift: selectedGifts[index], size: 62)
                  .frame(width: 68, height: 68)
                  .background(.white.opacity(0.11), in: RoundedRectangle(cornerRadius: 16))
                Text("\(max(1, chancePercent / max(1, selectedGifts.count)))%")
                  .font(.system(size: 11))
                  .foregroundStyle(.white)
                  .padding(.horizontal, 5)
                  .frame(height: 18)
                  .background(.black.opacity(0.30), in: Capsule())
                  .offset(x: 4, y: -4)
              }
            }
            .buttonStyle(GiftScaleButtonStyle())
            .accessibilityLabel("Убрать \(selectedGifts[index].title)")
          } else {
            Button(action: onSlot) {
              Image(systemName: "plus")
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 68, height: 68)
                .background(.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 16))
                .overlay(
                  RoundedRectangle(cornerRadius: 16)
                    .stroke(.white.opacity(0.18), lineWidth: 1)
                )
            }
            .buttonStyle(GiftScaleButtonStyle())
            .accessibilityLabel("Добавить подарок")
          }
        }
        .offset(x: point.x, y: point.y)
      }
    }
  }

  private func slotPoint(_ index: Int) -> CGPoint {
    switch index {
    case 0: CGPoint(x: -122, y: -42)
    case 1: CGPoint(x: -122, y: 47)
    case 2: CGPoint(x: 122, y: -42)
    default: CGPoint(x: 122, y: 47)
    }
  }
}

private struct GiftChanceRing: View {
  let value: Int
  let symbol: String
  let size: CGFloat

  var body: some View {
    ZStack {
      RoundedRectangle(cornerRadius: 20, style: .continuous)
        .fill(.white.opacity(0.10))
        .overlay(
          RoundedRectangle(cornerRadius: 20, style: .continuous)
            .stroke(.white.opacity(0.18), lineWidth: 1)
        )
      Circle()
        .trim(from: 0, to: CGFloat(max(0, min(100, value))) / 100)
        .stroke(.white, style: StrokeStyle(lineWidth: 5, lineCap: .round))
        .rotationEffect(.degrees(-90))
        .padding(18)
      VStack(spacing: 1) {
        Image(systemName: symbol)
          .font(.system(size: 29, weight: .semibold))
        Text("\(value)%")
          .font(.system(size: 16, weight: .semibold))
      }
      .foregroundStyle(.white)
    }
    .frame(width: size, height: size)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Шанс успеха \(value) процентов")
  }
}

private struct GiftOutcomeGrid: View {
  let outcomes: [GiftCraftOutcome]

  var body: some View {
    LazyVGrid(
      columns: Array(repeating: GridItem(.fixed(48), spacing: 18), count: 4),
      spacing: 10
    ) {
      ForEach(outcomes) { outcome in
        ZStack {
          Circle()
            .stroke(.white.opacity(0.20), lineWidth: 4)
          Image(systemName: outcome.visualStyle.symbol)
            .font(.system(size: 19, weight: .semibold))
            .foregroundStyle(.white)
          Text("\(outcome.probabilityBasisPoints / 100)%")
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.white)
            .offset(y: 22)
        }
        .frame(width: 48, height: 48)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
          "\(outcome.title), \(outcome.probabilityBasisPoints / 100) процентов"
        )
      }
    }
  }
}

private struct GiftPattern: View {
  let symbol: String

  var body: some View {
    Canvas { context, size in
      let resolved = context.resolve(
        Text(Image(systemName: symbol))
          .font(.system(size: 18, weight: .semibold))
          .foregroundStyle(.white.opacity(0.12))
      )
      let step: CGFloat = 62
      var y: CGFloat = 20
      var row = 0
      while y < size.height {
        var x: CGFloat = row.isMultiple(of: 2) ? 16 : 46
        while x < size.width {
          context.draw(resolved, at: CGPoint(x: x, y: y))
          x += step
        }
        y += 54
        row += 1
      }
    }
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }
}

private struct GiftPhaseView: View {
  let symbol: String
  let title: String
  let message: String?
  let isLoading: Bool
  let retry: (() -> Void)?

  var body: some View {
    VStack(spacing: 14) {
      Spacer()
      ZStack {
        Circle()
          .fill(NexusColor.electricBlue.opacity(0.12))
          .frame(width: 92, height: 92)
        Image(systemName: symbol)
          .font(.system(size: 38, weight: .medium))
          .foregroundStyle(NexusColor.electricBlue)
      }
      Text(title)
        .font(.title3.weight(.semibold))
        .multilineTextAlignment(.center)
      if let message {
        Text(message)
          .font(.subheadline)
          .foregroundStyle(.secondary)
          .multilineTextAlignment(.center)
          .frame(maxWidth: 310)
      }
      if isLoading {
        ProgressView().tint(NexusColor.loadingIndicator)
      } else if let retry {
        Button("Повторить", action: retry)
          .buttonStyle(.borderedProminent)
          .tint(NexusColor.electricBlue)
          .frame(minHeight: 44)
      }
      Spacer()
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .padding(24)
    .accessibilityElement(children: .contain)
  }
}

private struct GiftScaleButtonStyle: ButtonStyle {
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
      .opacity(configuration.isPressed ? 0.82 : 1)
      .animation(reduceMotion ? nil : NexusMotion.quick, value: configuration.isPressed)
  }
}

private enum GiftPalette {
  static func background(_ scheme: ColorScheme) -> Color {
    scheme == .dark
      ? Color(red: 0.025, green: 0.035, blue: 0.055)
      : Color(red: 0.949, green: 0.949, blue: 0.969)
  }

  static let craftBackground = Color(
    red: 0.098,
    green: 0.184,
    blue: 0.220
  )
}

private extension GiftVisualStyle {
  var colors: [Color] {
    switch self {
    case .rose: [.pink, Color(red: 1.0, green: 0.72, blue: 0.08)]
    case .evergreen: [.green, Color(red: 0.96, green: 0.78, blue: 0.14)]
    case .sapphire: [.blue, .cyan]
    case .rocket: [.red, .orange]
    case .violet: [.purple, .pink]
    case .olive: [Color(red: 0.40, green: 0.64, blue: 0.26), .yellow]
    case .coral: [Color(red: 0.82, green: 0.31, blue: 0.32), .orange]
    case .amber: [Color(red: 0.72, green: 0.53, blue: 0.10), .yellow]
    case .sky: [Color(red: 0.25, green: 0.65, blue: 0.86), .cyan]
    case .turquoise: [.teal, .cyan]
    case .gold: [Color(red: 0.92, green: 0.64, blue: 0.08), .yellow]
    case .graphite: [Color(red: 0.32, green: 0.39, blue: 0.44), .gray]
    }
  }
}

private enum GiftDateFormatter {
  static func string(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "ru_RU")
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.timeZone = TimeZone(secondsFromGMT: 0)
    formatter.dateFormat = "dd.MM.yyyy, HH:mm"
    return formatter.string(from: date)
  }
}

private extension View {
  @ViewBuilder
  func giftHideNavigationBar() -> some View {
    #if os(iOS)
      toolbar(.hidden, for: .navigationBar)
    #else
      self
    #endif
  }
}

#if DEBUG
  #Preview("Gifts — other profile") {
    NexusGiftsView(
      store: NexusGiftsStore(service: MockGiftService()),
      profileID: GiftFixtures.otherUser.id,
      initialScreen: .strangerGallery
    )
    .preferredColorScheme(.light)
  }

  #Preview("Gifts — craft selection") {
    NexusGiftsView(
      store: NexusGiftsStore(service: MockGiftService()),
      profileID: GiftFixtures.currentUser.id,
      initialScreen: .craftSelection
    )
    .preferredColorScheme(.light)
  }
#endif
