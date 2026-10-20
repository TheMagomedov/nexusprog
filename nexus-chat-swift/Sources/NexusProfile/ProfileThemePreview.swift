import NexusDesignSystem
import SwiftUI

/// A decorative sample uses the account's actual wallpaper selection. It does
/// not write preferences until the surrounding theme choice is selected.
struct ProfileThemePreview: View {
    let appearance: ProfileAppearance
    let accountID: String?
    @Environment(\.locale) private var locale

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 5) {
                Image(systemName: "chevron.left").font(.system(size: 10, weight: .semibold))
                Spacer(minLength: 0)
                Text("Nexus").font(.system(size: 12, weight: .semibold))
                Spacer(minLength: 0)
                Circle().fill(Color.secondary.opacity(0.18)).frame(width: 16, height: 16)
            }
            .foregroundStyle(appearance == .dark ? Color.white : Color.black)
            .padding(.horizontal, 10).frame(height: 32)
            .background(ProfileGroupedPalette.row(scheme))
            VStack(spacing: 8) {
                Text(ProfileSettingsCopy.text("Привет! Как дела?", "Hi! How are you?", locale: locale))
                    .font(.system(size: 11)).foregroundStyle(messagePalette.incomingText)
                    .padding(8).background(messagePalette.incomingBubble, in: RoundedRectangle(cornerRadius: 11))
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(ProfileSettingsCopy.text("Всё отлично ✨", "All good ✨", locale: locale))
                    .font(.system(size: 11)).foregroundStyle(messagePalette.outgoingText)
                    .padding(8).background(messagePalette.outgoingBubble, in: RoundedRectangle(cornerRadius: 11))
                    .frame(maxWidth: .infinity, alignment: .trailing)
                Spacer(minLength: 0)
                Capsule().fill(ProfileGroupedPalette.row(scheme)).frame(height: 17)
            }
            .padding(9)
            .background { NexusLiveChatBackground(accountID: accountID).environment(\.colorScheme, scheme) }
        }
        .frame(height: 164)
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    private var messagePalette: NexusMessagePalette {
        .resolved(colorScheme: scheme, contrast: .standard)
    }

    private var scheme: ColorScheme { appearance == .dark ? .dark : .light }
}
