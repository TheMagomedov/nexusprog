import NexusDesignSystem
import NexusDomain
import SwiftUI

struct ForwardMessageSheet: View {
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  @Bindable var store: MessagingStore
  let copy: (String, String) -> String

  @State private var forwardingTargetID: ChatID?

  var body: some View {
    ZStack {
      NexusFormBackground()
      content
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .safeAreaInset(edge: .top, spacing: 0) { header }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("forward-message-sheet")
        .onChange(of: store.isForwarding) { _, isForwarding in
          guard !isForwarding else { return }
          withAnimation(
            NexusMotion.resolved(
              .quick,
              reduceMotion: reduceMotion
            )
          ) {
            forwardingTargetID = nil
          }
        }
    }
    .tint(NexusColor.electricBlue)
  }

  private var header: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack(spacing: 12) {
        Text(copy("Переслать", "Forward"))
          .font(.title2.weight(.bold))
          .foregroundStyle(NexusColor.textPrimary)
          .frame(maxWidth: .infinity, alignment: .leading)
          .accessibilityAddTraits(.isHeader)
        Button(action: store.cancelForward) {
          NexusLiquidCapsule {
            Text(copy("Отмена", "Cancel"))
              .font(.body.weight(.medium))
              .padding(.horizontal, 16)
              .frame(minHeight: 48)
              .contentShape(Capsule())
          }
        }
        .buttonStyle(NexusLiquidPressStyle())
        .disabled(store.isForwarding)
        .accessibilityLabel(copy("Отмена", "Cancel"))
        .accessibilityIdentifier("forward-message-cancel")
      }
      NexusLiquidCapsule {
        HStack(spacing: 10) {
          Image(systemName: "magnifyingglass")
            .foregroundStyle(NexusColor.textSecondary)
            .accessibilityHidden(true)
          TextField(
            copy("Поиск чата", "Search chats"),
            text: $store.forwardSearchQuery
          )
          .font(.body)
          .textFieldStyle(.plain)
          .frame(minHeight: 48)
          .accessibilityIdentifier("forward-chat-search")
          if !store.forwardSearchQuery.isEmpty {
            Button {
              store.forwardSearchQuery = ""
            } label: {
              Image(systemName: "xmark.circle.fill")
                .foregroundStyle(NexusColor.textSecondary)
                .frame(width: 48, height: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(copy("Очистить поиск", "Clear search"))
          }
        }
        .padding(.leading, 16)
        .padding(.trailing, store.forwardSearchQuery.isEmpty ? 16 : 4)
        .frame(minHeight: 50)
      }
    }
    .padding(.horizontal, 20)
    .padding(.top, 16)
    .padding(.bottom, 16)
  }

  @ViewBuilder
  private var content: some View {
    if store.isLoadingForwardTargets {
      VStack(spacing: NexusSpacing.sm) {
        ProgressView().tint(NexusColor.loadingIndicator)
          .controlSize(.regular)
          .tint(NexusColor.loadingIndicator)
        Text(copy("Загружаем чаты…", "Loading chats…"))
          .font(.subheadline)
          .foregroundStyle(NexusColor.textSecondary)
      }
    } else if store.visibleForwardTargets.isEmpty {
      ContentUnavailableView {
        Label(
          emptyTitle,
          systemImage: store.errorMessage == nil
            ? "paperplane" : "wifi.exclamationmark"
        )
      } description: {
        Text(emptyDescription)
      } actions: {
        if store.forwardSearchQuery.isEmpty {
          Button(
            copy("Повторить", "Retry"),
            action: store.reloadForwardTargets
          )
          .disabled(store.isForwarding)
        }
      }
    } else {
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 10) {
          if let errorMessage = store.errorMessage {
            forwardingErrorNotice(errorMessage)
          }
          Text(copy("Выберите чат", "Choose a chat"))
            .font(.subheadline.weight(.medium))
            .foregroundStyle(NexusColor.textSecondary)
            .padding(.horizontal, 4)
            .padding(.bottom, 2)
          ForEach(store.visibleForwardTargets) { target in
            forwardTargetButton(target)
          }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 20)
      }
      .scrollDismissesKeyboard(.interactively)
      .accessibilityIdentifier("forward-targets-scroll")
    }
  }

  private func forwardTargetButton(
    _ target: MessagingForwardTarget
  ) -> some View {
    Button {
      guard !store.isForwarding else { return }
      withAnimation(
        NexusMotion.resolved(.quick, reduceMotion: reduceMotion)
      ) {
        forwardingTargetID = target.id
      }
      store.forward(to: target)
    } label: {
      NexusLiquidPanel(cornerRadius: 20) {
        HStack(spacing: 12) {
          targetAvatar(target)

          VStack(alignment: .leading, spacing: 1) {
            Text(target.title)
              .font(.body.weight(.semibold))
              .foregroundStyle(NexusColor.textPrimary)
              .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
            Text(kindTitle(target.kind))
              .font(.subheadline)
              .foregroundStyle(NexusColor.textSecondary)
              .lineLimit(1)
          }

          Spacer(minLength: 8)

          ZStack {
            if store.isForwarding,
              forwardingTargetID == target.id
            {
              ProgressView().tint(NexusColor.loadingIndicator)
                .controlSize(.small)
                .tint(NexusColor.loadingIndicator)
                .transition(
                  .opacity.combined(
                    with: .scale(scale: 0.86)
                  ))
            } else {
              Image(systemName: "paperplane")
                .font(.system(size: 16, weight: .semibold))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(NexusColor.electricBlue)
                .transition(
                  .opacity.combined(
                    with: .scale(scale: 0.86)
                  ))
            }
          }
          .frame(
            width: NexusControlMetric.minimumTouch,
            height: NexusControlMetric.minimumTouch
          )
          .accessibilityHidden(true)
        }
        .padding(.leading, NexusSpacing.md)
        .padding(.trailing, NexusSpacing.sm)
        .padding(.vertical, 8)
        .frame(
          minHeight: dynamicTypeSize.isAccessibilitySize ? 64 : 52
        )
        .contentShape(Rectangle())
        .opacity(
          store.isForwarding
            && forwardingTargetID != target.id ? 0.46 : 1
        )
      }
    }
    .buttonStyle(NexusLiquidPressStyle())
    .disabled(store.isForwarding)
    .accessibilityIdentifier(
      "forward-target-\(target.chatID.rawValue)"
    )
    .accessibilityValue(
      store.isForwarding && forwardingTargetID == target.id
        ? copy("Отправляется", "Sending") : ""
    )
  }

  private func targetAvatar(
    _ target: MessagingForwardTarget
  ) -> some View {
    ZStack {
      Circle()
        .fill(
          NexusColor.electricBlue.opacity(
            colorScheme == .dark ? 0.16 : 0.10
          ))
      Image(systemName: icon(for: target.kind))
        .font(.system(size: 17, weight: .semibold))
        .foregroundStyle(NexusColor.electricBlue)
    }
    .frame(width: 42, height: 42)
    .accessibilityHidden(true)
  }

  private func forwardingErrorNotice(_ message: String) -> some View {
    Label {
      Text(message)
        .font(.footnote)
        .fixedSize(horizontal: false, vertical: true)
    } icon: {
      Image(systemName: "exclamationmark.triangle.fill")
    }
    .foregroundStyle(NexusColor.danger)
    .padding(.horizontal, NexusSpacing.sm)
    .padding(.vertical, 10)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(
      NexusColor.danger.opacity(0.09),
      in: RoundedRectangle(
        cornerRadius: NexusRadius.compact,
        style: .continuous
      )
    )
    .accessibilityIdentifier("forward-message-error")
  }

  private var emptyTitle: String {
    if store.errorMessage != nil {
      return copy("Не удалось загрузить чаты", "Unable to load chats")
    }
    return store.forwardSearchQuery.isEmpty
      ? copy("Нет доступных чатов", "No available chats")
      : copy("Ничего не найдено", "No results")
  }

  private var emptyDescription: String {
    if let errorMessage = store.errorMessage {
      return errorMessage
    }
    if !store.forwardSearchQuery.isEmpty {
      return copy(
        "Попробуйте изменить запрос.",
        "Try a different search."
      )
    }
    return copy(
      "Секретные и недоступные для публикации чаты скрыты.",
      "Secret and read-only chats are hidden."
    )
  }

  private func icon(for kind: ChatKind) -> String {
    switch kind {
    case .personal: "person.fill"
    case .group: "person.2.fill"
    case .channel: "megaphone.fill"
    case .saved: "bookmark.fill"
    default: "bubble.left.fill"
    }
  }

  private func kindTitle(_ kind: ChatKind) -> String {
    switch kind {
    case .personal: copy("Личный чат", "Private chat")
    case .group: copy("Группа", "Group")
    case .channel: copy("Канал", "Channel")
    case .saved: copy("Избранное", "Saved messages")
    default: copy("Чат", "Chat")
    }
  }
}
