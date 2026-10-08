import NexusDesignSystem
import SwiftUI

/// Explains the verified manual archive/mute actions. No claim is made about
/// incoming messages automatically moving a conversation out of the archive.
struct ChatListArchiveHelp: View {
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let acknowledge: () -> Void

    var body: some View {
        ZStack {
            NexusFormBackground()
            VStack(spacing: 0) {
                ScrollView {
                    content
                }
                .scrollIndicators(.hidden)
                .clipped()
                .accessibilityIdentifier("chat-archive-help-scroll")

                confirmation
            }
        }
        .foregroundStyle(NexusColor.textPrimary)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("chat-archive-help")
#if os(iOS)
        .presentationDetents(dynamicTypeSize.isAccessibilitySize ? [.large] : [.height(660), .large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(32)
#endif
    }

    private var content: some View {
        VStack(spacing: 24) {
            VStack(spacing: 18) {
                Circle()
                    .fill(LinearGradient(
                        colors: [NexusColor.electricBlue, NexusColor.cyan],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ))
                    .frame(width: 120, height: 120)
                    .overlay {
                        Image(systemName: "archivebox.fill")
                            .font(.system(size: 54, weight: .medium))
                            .foregroundStyle(.white)
                    }
                    .accessibilityHidden(true)
                Text(copy("Архив чатов", "Chat archive"))
                    .font(.largeTitle.weight(.bold))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("chat-archive-help-title")
            }

            NexusLiquidPanel(cornerRadius: 26) {
                VStack(alignment: .leading, spacing: 22) {
                    tip(
                        "tray.and.arrow.down",
                        title: copy("Меньше чатов в основном списке", "A quieter chat list"),
                        detail: copy("Перенесите переписки в архив. Сообщения и история останутся на месте.",
                                     "Move conversations to the archive. Their messages and history stay intact."),
                        identifier: "chat-archive-help-history"
                    )
                    tip(
                        "arrow.uturn.backward",
                        title: copy("Легко вернуть обратно", "Easy to bring back"),
                        detail: copy("В архиве удержите чат и выберите «Вернуть из архива». Можно выбрать сразу несколько чатов через меню.",
                                     "In the archive, touch and hold a chat and choose Unarchive. The menu also lets you select several chats."),
                        identifier: "chat-archive-help-restore"
                    )
                    tip(
                        "bell",
                        title: copy("Уведомления — отдельно", "Notifications are separate"),
                        detail: copy("Архивирование не меняет настройки уведомлений. Их можно отключить или включить в меню самого чата.",
                                     "Archiving does not change notification settings. Mute or unmute a conversation from its own menu."),
                        identifier: "chat-archive-help-notifications"
                    )
                }
                .padding(20)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 30)
        .padding(.bottom, 20)
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity)
    }

    private var confirmation: some View {
        Button(action: acknowledge) {
            Text(copy("Понятно", "Got it"))
                .font(.body.weight(.semibold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 54)
                .padding(.vertical, dynamicTypeSize.isAccessibilitySize ? 6 : 0)
                .background(NexusColor.electricBlue, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(NexusLiquidPressStyle())
        .accessibilityIdentifier("chat-archive-help-done")
        .padding(.horizontal, 24)
        .padding(.top, 10)
        .padding(.bottom, 12)
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity)
    }

    private func tip(_ symbol: String, title: String, detail: String, identifier: String) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 14))
        return layout {
            Image(systemName: symbol)
                .font(.system(size: 23, weight: .medium))
                .foregroundStyle(NexusColor.textSecondary)
                .frame(width: 28, height: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(NexusColor.textSecondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(identifier)
    }

    private func copy(_ russian: String, _ english: String) -> String {
        locale.language.languageCode?.identifier == "ru" ? russian : english
    }
}
