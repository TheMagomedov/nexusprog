import Foundation
import NexusDesignSystem
import Observation
import SwiftUI

#if os(iOS)
import UIKit
#endif

struct NexusAppIconChoice: Identifiable, Hashable, Sendable {
    let id: String
    let alternateIconName: String?
    let previewAssetName: String
    let title: String

    static let primary = NexusAppIconChoice(
        id: "primary",
        alternateIconName: nil,
        previewAssetName: "IconPreview_NexusPrimary",
        title: "По умолчанию"
    )
}

enum NexusAppIconCatalog {
    static let choices: [NexusAppIconChoice] = [
        .primary,
        NexusAppIconChoice(
            id: "nexus-blue",
            alternateIconName: "NexusBlue",
            previewAssetName: "IconPreview_NexusBlue",
            title: "Синий"
        ),
        NexusAppIconChoice(
            id: "nexus-cyan",
            alternateIconName: "NexusCyan",
            previewAssetName: "IconPreview_NexusCyan",
            title: "Циан"
        ),
        NexusAppIconChoice(
            id: "nexus-nexi",
            alternateIconName: "NexusNexi",
            previewAssetName: "IconPreview_NexusNexi",
            title: "Nexi"
        ),
        NexusAppIconChoice(
            id: "nexus-teal",
            alternateIconName: "NexusTeal",
            previewAssetName: "IconPreview_NexusTeal",
            title: "Бирюзовый"
        ),
        NexusAppIconChoice(
            id: "nexus-violet",
            alternateIconName: "NexusViolet",
            previewAssetName: "IconPreview_NexusViolet",
            title: "Фиолетовый"
        ),
        NexusAppIconChoice(
            id: "nexus-aurora",
            alternateIconName: "NexusAurora",
            previewAssetName: "IconPreview_NexusAurora",
            title: "Аврора"
        ),
        NexusAppIconChoice(
            id: "nexus-midnight",
            alternateIconName: "NexusMidnight",
            previewAssetName: "IconPreview_NexusMidnight",
            title: "Полночь"
        ),
        NexusAppIconChoice(
            id: "nexus-graphite",
            alternateIconName: "NexusGraphite",
            previewAssetName: "IconPreview_NexusGraphite",
            title: "Графит"
        ),
        NexusAppIconChoice(
            id: "nexus-emerald",
            alternateIconName: "NexusEmerald",
            previewAssetName: "IconPreview_NexusEmerald",
            title: "Изумруд"
        ),
        NexusAppIconChoice(
            id: "nexus-sunset",
            alternateIconName: "NexusSunset",
            previewAssetName: "IconPreview_NexusSunset",
            title: "Закат"
        ),
        NexusAppIconChoice(
            id: "nexus-arctic",
            alternateIconName: "NexusArctic",
            previewAssetName: "IconPreview_NexusArctic",
            title: "Арктика"
        ),
        NexusAppIconChoice(
            id: "nexus-cosmos",
            alternateIconName: "NexusCosmos",
            previewAssetName: "IconPreview_NexusCosmos",
            title: "Космос"
        ),
        NexusAppIconChoice(
            id: "nexus-mono",
            alternateIconName: "NexusMono",
            previewAssetName: "IconPreview_NexusMono",
            title: "Моно"
        ),
    ]

    static let alternateIconNames: [String] = choices.compactMap(
        \.alternateIconName
    )

    static func choice(
        for alternateIconName: String?
    ) -> NexusAppIconChoice {
        choices.first(where: {
            $0.alternateIconName == alternateIconName
        }) ?? .primary
    }
}

@MainActor
protocol NexusAppIconClient: AnyObject {
    var supportsAlternateIcons: Bool { get }
    var alternateIconName: String? { get }

    func setAlternateIconName(_ name: String?) async throws
}

#if os(iOS)
@MainActor
private final class SystemNexusAppIconClient: NexusAppIconClient {
    var supportsAlternateIcons: Bool {
        UIApplication.shared.supportsAlternateIcons
    }

    var alternateIconName: String? {
        UIApplication.shared.alternateIconName
    }

    func setAlternateIconName(_ name: String?) async throws {
        try await withCheckedThrowingContinuation {
            (continuation: CheckedContinuation<Void, any Error>) in
            UIApplication.shared.setAlternateIconName(name) { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: ())
                }
            }
        }
    }
}
#else
@MainActor
private final class SystemNexusAppIconClient: NexusAppIconClient {
    var supportsAlternateIcons: Bool { false }
    var alternateIconName: String? { nil }

    func setAlternateIconName(_: String?) async throws {
        throw NexusAppIconSelectionError.unsupported
    }
}
#endif

private enum NexusAppIconSelectionError: Error {
    case unsupported
}

@MainActor
@Observable
final class NexusAppIconStore {
    private let client: any NexusAppIconClient

    private(set) var supportsAlternateIcons: Bool
    private(set) var currentAlternateIconName: String?
    private(set) var changingChoiceID: String?
    private(set) var errorMessage: String?

    init(client: any NexusAppIconClient = SystemNexusAppIconClient()) {
        self.client = client
        supportsAlternateIcons = client.supportsAlternateIcons
        currentAlternateIconName = client.alternateIconName
    }

    var isChanging: Bool {
        changingChoiceID != nil
    }

    var currentChoice: NexusAppIconChoice {
        NexusAppIconCatalog.choice(for: currentAlternateIconName)
    }

    func refresh() {
        supportsAlternateIcons = client.supportsAlternateIcons
        currentAlternateIconName = client.alternateIconName
    }

    func select(_ choice: NexusAppIconChoice) async {
        guard !isChanging else { return }
        guard NexusAppIconCatalog.choices.contains(choice) else { return }
        guard supportsAlternateIcons else {
            errorMessage = "Смена иконки недоступна на этом устройстве."
            return
        }
        guard choice.alternateIconName != currentAlternateIconName else {
            return
        }

        changingChoiceID = choice.id
        errorMessage = nil
        defer { changingChoiceID = nil }

        do {
            try await client.setAlternateIconName(choice.alternateIconName)
            currentAlternateIconName = client.alternateIconName
        } catch {
            currentAlternateIconName = client.alternateIconName
            errorMessage =
                "Не удалось изменить иконку приложения. Попробуйте ещё раз."
        }
    }
}

public struct ProfileAppIconView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var store: NexusAppIconStore

    public init() {
        _store = State(initialValue: NexusAppIconStore())
    }

    init(store: NexusAppIconStore) {
        _store = State(initialValue: store)
    }

    private var columns: [GridItem] {
        let count = dynamicTypeSize.isAccessibilitySize ? 2 : 3
        return Array(
            repeating: GridItem(.flexible(), spacing: 10),
            count: count
        )
    }

    public var body: some View {
        List {
            Section {
                ProfileInlineNotice(
                    message:
                        "Иконка меняется для Nexus на этом устройстве. "
                        + "Стандартный вариант всегда можно вернуть.",
                    tint: NexusColor.electricBlue,
                    systemImage: "app.badge.checkmark"
                )
            }
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)

            if let errorMessage = store.errorMessage {
                Section {
                    ProfileInlineNotice(
                        message: errorMessage,
                        tint: NexusColor.danger,
                        systemImage: "exclamationmark.triangle.fill"
                    )
                }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }

            Section {
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(NexusAppIconCatalog.choices) { choice in
                        iconButton(choice)
                    }
                }
                .padding(.vertical, 4)
            } header: {
                Text("Выберите иконку")
            } footer: {
                Text(
                    store.supportsAlternateIcons
                        ? "iOS покажет подтверждение после выбора."
                        : "Смена иконки не поддерживается на этом устройстве."
                )
            }
        }
        .profileGroupedListStyle()
        .padding(.bottom, 112)
        .navigationTitle("Иконка приложения")
        .profileCompactNavigationTitle()
        .task { store.refresh() }
        .animation(
            NexusLiquidMotion.morph(reduceMotion: reduceMotion),
            value: store.currentAlternateIconName
        )
    }

    private func iconButton(_ choice: NexusAppIconChoice) -> some View {
        let isSelected = store.currentChoice == choice
        let isChanging = store.changingChoiceID == choice.id

        return Button {
            Task { await store.select(choice) }
        } label: {
            VStack(spacing: 8) {
                ZStack(alignment: .bottomTrailing) {
                    Image(choice.previewAssetName)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 74, height: 74)
                        .clipShape(RoundedRectangle(
                            cornerRadius: 17,
                            style: .continuous
                        ))
                        .overlay {
                            RoundedRectangle(
                                cornerRadius: 17,
                                style: .continuous
                            )
                            .stroke(
                                isSelected
                                    ? NexusColor.electricBlue
                                    : Color.primary.opacity(0.10),
                                lineWidth: isSelected ? 3 : 1
                            )
                        }
                        .shadow(
                            color: Color.black.opacity(0.15),
                            radius: 5,
                            y: 3
                        )

                    if isChanging {
                        ProgressView()
                            .controlSize(.small)
                            .tint(.white)
                            .frame(width: 24, height: 24)
                            .background(
                                NexusColor.electricBlue,
                                in: Circle()
                            )
                            .offset(x: 4, y: 4)
                    } else if isSelected {
                        Image(systemName: "checkmark")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 24, height: 24)
                            .background(
                                NexusColor.electricBlue,
                                in: Circle()
                            )
                            .overlay {
                                Circle().stroke(.white, lineWidth: 2)
                            }
                            .offset(x: 4, y: 4)
                            .transition(.scale.combined(with: .opacity))
                    }
                }

                Text(choice.title)
                    .font(.caption.weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected
                        ? NexusColor.electricBlue : Color.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(
                isSelected
                    ? NexusColor.electricBlue.opacity(0.10)
                    : Color.primary.opacity(0.035),
                in: RoundedRectangle(cornerRadius: 18, style: .continuous)
            )
            .contentShape(RoundedRectangle(
                cornerRadius: 18,
                style: .continuous
            ))
        }
        .buttonStyle(NexusLiquidPressStyle())
        .disabled(store.isChanging || !store.supportsAlternateIcons)
        .accessibilityIdentifier("appearance.appIcon.choice.\(choice.id)")
        .accessibilityLabel(choice.title)
        .accessibilityValue(
            isChanging ? "Изменяется" : isSelected ? "Выбрано" : ""
        )
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
