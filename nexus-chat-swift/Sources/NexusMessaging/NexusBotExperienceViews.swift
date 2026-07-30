import NexusDesignSystem
import Observation
import SwiftUI

/// Figma-derived geometry for nodes `6865:14622`, `6865:14645`,
/// `6967:27162`, `6967:27243`, `6967:28977`, and `6967:28396`.
public enum NexusBotMetric {
    public static let referenceWidth: CGFloat = 402
    public static let referenceHeight: CGFloat = 874
    public static let toolbarHeight: CGFloat = 54
    public static let toolbarControlSize: CGFloat = 44
    public static let toolbarAvatarSize: CGFloat = 38
    public static let horizontalInset: CGFloat = 16
    public static let startHorizontalInset: CGFloat = 28
    public static let startButtonHeight: CGFloat = 52
    public static let profileHeaderHeight: CGFloat = 266
    public static let profileAvatarSize: CGFloat = 104
    public static let profileActionHeight: CGFloat = 60
    public static let profileGroupRadius: CGFloat = 26
    public static let replyKeyboardButtonHeight: CGFloat = 42
    public static let replyKeyboardSpacing: CGFloat = 6
    public static let commandRowHeight: CGFloat = 52
}

public struct NexusBotGreetingScreen: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.locale) private var locale
    @Environment(\.dismiss) private var dismiss
    @State private var store: BotExperienceStore

    private let onBack: (() -> Void)?
    private let onProfile: (() -> Void)?

    public init(
        presentation: BotPresentation,
        service: any BotExperienceService = ProductionBotExperienceService(),
        onBack: (() -> Void)? = nil,
        onProfile: (() -> Void)? = nil
    ) {
        _store = State(initialValue: BotExperienceStore(
            presentation: presentation,
            service: service
        ))
        self.onBack = onBack
        self.onProfile = onProfile
    }

    public var body: some View {
        ZStack {
            NexusBotWallpaper(tint: Color(red: 0.54, green: 0.76, blue: 0.94))
                .ignoresSafeArea()

            VStack(spacing: 0) {
                NexusBotHeader(
                    presentation: store.presentation,
                    onBack: { onBack?() ?? dismiss() },
                    onProfile: onProfile
                )

                Spacer(minLength: 12)

                NexusBotIntroductionCard(
                    presentation: store.presentation
                )
                .padding(.horizontal, 7)

                Spacer(minLength: 12)

                Button { store.start() } label: {
                    HStack(spacing: 8) {
                        if isStartRunning {
                            ProgressView()
                                .controlSize(.small)
                                .tint(.white)
                        }
                        Text(copy("Запустить", "Start"))
                            .font(.system(size: 17, weight: .medium))
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: NexusBotMetric.startButtonHeight)
                    .background(NexusColor.electricBlue, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(NexusLiquidPressStyle())
                .disabled(isStartRunning)
                .padding(.horizontal, NexusBotMetric.startHorizontalInset)
                .padding(.top, 4)
                .padding(.bottom, 8)
                .accessibilityLabel(copy("Запустить бота", "Start bot"))
                .accessibilityHint(copy(
                    "Команда будет отправлена только после подтверждения сервера",
                    "The command is sent only after server confirmation"
                ))
            }
        }
        .overlay(alignment: .top) { statusBanner }
        .sheet(item: presentedApplicationBinding) { application in
            NexusBotWebApplicationView(
                descriptor: application,
                onClose: { store.dismissApplication() }
            )
        }
        .animation(
            reduceMotion ? nil : .easeOut(duration: 0.18),
            value: store.actionState
        )
        .onDisappear { store.cancel() }
    }

    private var isStartRunning: Bool {
        if case .running(actionID: "start") = store.actionState { return true }
        return false
    }

    @ViewBuilder
    private var statusBanner: some View {
        if case let .unavailable(_, message) = store.actionState {
            NexusBotStatusBanner(
                message: message,
                dismiss: { store.dismissStatus() }
            )
            .padding(.top, NexusSpacing.xs)
            .padding(.horizontal, NexusSpacing.md)
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }

    private var presentedApplicationBinding:
        Binding<BotWebApplicationDescriptor?>
    {
        Binding(
            get: { store.presentedApplication },
            set: { if $0 == nil { store.dismissApplication() } }
        )
    }

    private func copy(_ russian: String, _ english: String) -> String {
        locale.language.languageCode?.identifier == "ru" ? russian : english
    }
}

public struct NexusBotProfileView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @State private var store: BotExperienceStore
    @State private var selectedSection = BotProfileSection.preview

    private let onBack: (() -> Void)?
    private let onSearch: (() -> Void)?

    public init(
        presentation: BotPresentation,
        service: any BotExperienceService = ProductionBotExperienceService(),
        onBack: (() -> Void)? = nil,
        onSearch: (() -> Void)? = nil
    ) {
        _store = State(initialValue: BotExperienceStore(
            presentation: presentation,
            service: service
        ))
        self.onBack = onBack
        self.onSearch = onSearch
    }

    public var body: some View {
        ZStack(alignment: .top) {
            groupedBackground.ignoresSafeArea()

            ScrollView {
                VStack(spacing: 0) {
                    profileHeader
                    profileInformation
                        .padding(.horizontal, NexusBotMetric.horizontalInset)
                    profileSections
                        .padding(.top, 16)
                    previewContent
                        .padding(.top, 14)
                }
            }
            .scrollIndicators(.hidden)

            if case let .unavailable(_, message) = store.actionState {
                NexusBotStatusBanner(
                    message: message,
                    dismiss: { store.dismissStatus() }
                )
                .padding(.horizontal, NexusSpacing.md)
                .padding(.top, 8)
            }
        }
        .sheet(item: presentedApplicationBinding) { application in
            NexusBotWebApplicationView(
                descriptor: application,
                onClose: { store.dismissApplication() }
            )
        }
        .onDisappear { store.cancel() }
    }

    private var profileHeader: some View {
        VStack(spacing: 0) {
            ZStack {
                HStack {
                    Button { onBack?() ?? dismiss() } label: {
                        NexusLiquidOrb {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(NexusColor.textPrimary)
                                .frame(width: 44, height: 44)
                        }
                    }
                    .buttonStyle(NexusLiquidPressStyle())
                    .accessibilityLabel(copy("Назад", "Back"))

                    Spacer()

                    Button {
                        store.presentProfileActionUnavailable(actionID: "edit")
                    } label: {
                        NexusLiquidCapsule {
                            Text(copy("Изм.", "Edit"))
                                .font(.system(size: 17, weight: .medium))
                                .foregroundStyle(NexusColor.electricBlue)
                                .frame(height: 44)
                                .padding(.horizontal, 12)
                        }
                    }
                    .buttonStyle(NexusLiquidPressStyle())
                }

                NexusBotAvatar(
                    presentation: store.presentation,
                    size: NexusBotMetric.profileAvatarSize
                )
                .accessibilityHidden(true)
            }
            .frame(height: 112, alignment: .top)
            .padding(.horizontal, NexusBotMetric.horizontalInset)

            HStack(spacing: 6) {
                Text(store.presentation.displayName)
                    .font(.system(size: 28, weight: .bold))
                    .lineLimit(1)
                if store.presentation.isVerified {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(NexusColor.electricBlue)
                        .accessibilityLabel(copy("Подтверждён", "Verified"))
                }
            }
            .frame(height: 34)

            Text(copy("бот", "bot"))
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(NexusColor.textSecondary)
                .frame(height: 20)

            HStack(spacing: 8) {
                profileAction(
                    id: "mute",
                    title: copy("звук", "mute"),
                    symbol: "bell.fill"
                )
                profileAction(
                    id: "search",
                    title: copy("поиск", "search"),
                    symbol: "magnifyingglass",
                    action: onSearch
                )
                profileAction(
                    id: "block",
                    title: copy("блок", "block"),
                    symbol: "minus.circle.fill"
                )
                profileAction(
                    id: "more",
                    title: copy("ещё", "more"),
                    symbol: "ellipsis"
                )
            }
            .padding(.horizontal, NexusBotMetric.horizontalInset)
            .padding(.top, 8)
            .padding(.bottom, 16)
        }
        .frame(height: NexusBotMetric.profileHeaderHeight, alignment: .top)
        .background(backgroundColor)
        .accessibilityElement(children: .contain)
    }

    private func profileAction(
        id: String,
        title: String,
        symbol: String,
        action: (() -> Void)? = nil
    ) -> some View {
        Button {
            if let action { action() }
            else { store.presentProfileActionUnavailable(actionID: id) }
        } label: {
            VStack(spacing: 2) {
                Image(systemName: symbol)
                    .font(.system(size: 24, weight: .medium))
                    .frame(height: 30)
                Text(title)
                    .font(.system(size: 12, weight: .regular))
                    .lineLimit(1)
            }
            .foregroundStyle(NexusColor.electricBlue)
            .frame(maxWidth: .infinity)
            .frame(height: NexusBotMetric.profileActionHeight)
            .background(
                backgroundColor.opacity(colorScheme == .dark ? 0.92 : 0.78),
                in: RoundedRectangle(cornerRadius: 24, style: .continuous)
            )
        }
        .buttonStyle(NexusLiquidPressStyle())
        .accessibilityLabel(title)
    }

    private var profileInformation: some View {
        VStack(spacing: 0) {
            if let username = store.presentation.username, !username.isEmpty {
                NexusBotInformationRow(
                    label: copy("имя пользователя", "username"),
                    value: username.hasPrefix("@") ? username : "@\(username)",
                    valueTint: NexusColor.electricBlue,
                    minimumHeight: 68
                )
            }

            NexusBotInformationRow(
                label: copy("о боте", "about"),
                value: store.presentation.about,
                valueTint: NexusColor.textPrimary,
                minimumHeight: 96
            )

            if let applicationID = store.presentation.applicationID {
                Button {
                    store.execute(BotAction(
                        id: "open-app",
                        title: copy("Открыть приложение", "Open App"),
                        intent: .miniApplication(applicationID: applicationID)
                    ))
                } label: {
                    HStack {
                        Spacer()
                        if isOpeningApplication {
                            ProgressView().controlSize(.small).tint(.white)
                        }
                        Text(copy("Открыть приложение", "Open App"))
                            .font(.system(size: 17, weight: .medium))
                        Spacer()
                    }
                    .foregroundStyle(.white)
                    .frame(height: 50)
                    .background(NexusColor.electricBlue, in: Capsule())
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                }
                .buttonStyle(NexusLiquidPressStyle())
                .disabled(isOpeningApplication)
            }
        }
        .background(
            backgroundColor,
            in: RoundedRectangle(
                cornerRadius: NexusBotMetric.profileGroupRadius,
                style: .continuous
            )
        )
    }

    private var profileSections: some View {
        Picker(copy("Раздел профиля", "Profile section"), selection: $selectedSection) {
            ForEach(BotProfileSection.allCases) { section in
                Text(section.title(locale: locale)).tag(section)
            }
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, 44)
        .accessibilityLabel(copy("Материалы бота", "Bot content"))
    }

    @ViewBuilder
    private var previewContent: some View {
        switch selectedSection {
        case .preview, .media:
            if store.presentation.previews.isEmpty {
                NexusBotUnavailableContent(
                    symbol: selectedSection == .preview
                        ? "rectangle.stack" : "photo.on.rectangle",
                    title: copy("Материалов пока нет", "No content yet")
                )
                .padding(.horizontal, NexusSpacing.md)
            } else {
                LazyVGrid(
                    columns: Array(
                        repeating: GridItem(.flexible(), spacing: 2),
                        count: 3
                    ),
                    spacing: 2
                ) {
                    ForEach(store.presentation.previews) { preview in
                        NexusBotPreviewTile(preview: preview)
                    }
                }
            }
        case .links:
            NexusBotUnavailableContent(
                symbol: "link",
                title: copy("Ссылок пока нет", "No links yet")
            )
            .padding(.horizontal, NexusSpacing.md)
        case .gifs:
            NexusBotUnavailableContent(
                symbol: "sparkles.rectangle.stack",
                title: copy("GIF пока нет", "No GIFs yet")
            )
            .padding(.horizontal, NexusSpacing.md)
        }
    }

    private var isOpeningApplication: Bool {
        if case .running(actionID: "open-app") = store.actionState {
            return true
        }
        return false
    }

    private var presentedApplicationBinding:
        Binding<BotWebApplicationDescriptor?>
    {
        Binding(
            get: { store.presentedApplication },
            set: { if $0 == nil { store.dismissApplication() } }
        )
    }

    private var backgroundColor: Color {
        colorScheme == .dark ? Color(white: 0.115) : .white
    }

    private var groupedBackground: Color {
        colorScheme == .dark ? .black : Color(white: 0.95)
    }

    private func copy(_ russian: String, _ english: String) -> String {
        locale.language.languageCode?.identifier == "ru" ? russian : english
    }
}

public struct NexusBotInlineActionGrid: View {
    @Bindable private var store: BotExperienceStore

    public init(store: BotExperienceStore) {
        self.store = store
    }

    public var body: some View {
        VStack(spacing: 2) {
            ForEach(Array(store.presentation.actionLayout.rows.enumerated()), id: \.offset) {
                _, row in
                HStack(spacing: 2) {
                    ForEach(row) { action in
                        actionButton(action)
                    }
                }
            }
        }
        .frame(maxWidth: 235)
        .accessibilityElement(children: .contain)
    }

    private func actionButton(_ action: BotAction) -> some View {
        Button { store.execute(action) } label: {
            HStack(spacing: 4) {
                if isRunning(action) {
                    ProgressView().controlSize(.mini)
                }
                Text(action.title)
                    .font(.system(size: 17, weight: .regular))
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
            }
            .foregroundStyle(action.role == .destructive
                ? NexusColor.danger : NexusColor.textPrimary)
            .frame(maxWidth: .infinity)
            .frame(minHeight: 44)
            .background(.thinMaterial)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isRunning(action))
        .accessibilityLabel(action.title)
    }

    private func isRunning(_ action: BotAction) -> Bool {
        if case .running(actionID: action.id) = store.actionState { return true }
        return false
    }
}

public struct NexusBotReplyKeyboard: View {
    @Bindable private var store: BotExperienceStore

    public init(store: BotExperienceStore) {
        self.store = store
    }

    public var body: some View {
        VStack(spacing: NexusBotMetric.replyKeyboardSpacing) {
            ForEach(Array(store.presentation.actionLayout.rows.enumerated()), id: \.offset) {
                _, row in
                HStack(spacing: NexusBotMetric.replyKeyboardSpacing) {
                    ForEach(row) { action in
                        Button { store.execute(action) } label: {
                            Text(action.title)
                                .font(.system(size: 17, weight: .regular))
                                .foregroundStyle(action.role == .destructive
                                    ? NexusColor.danger : NexusColor.textPrimary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.72)
                                .frame(maxWidth: .infinity)
                                .frame(height: NexusBotMetric.replyKeyboardButtonHeight)
                                .background(
                                    Color.white.opacity(0.84),
                                    in: RoundedRectangle(
                                        cornerRadius: 8,
                                        style: .continuous
                                    )
                                )
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(NexusLiquidPressStyle())
                        .disabled(isRunning(action))
                        .accessibilityLabel(action.title)
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 18)
        .background(.ultraThinMaterial)
        .clipShape(
            UnevenRoundedRectangle(
                topLeadingRadius: 32,
                bottomLeadingRadius: 0,
                bottomTrailingRadius: 0,
                topTrailingRadius: 32,
                style: .continuous
            )
        )
        .accessibilityElement(children: .contain)
    }

    private func isRunning(_ action: BotAction) -> Bool {
        if case .running(actionID: action.id) = store.actionState { return true }
        return false
    }
}

public struct NexusBotCommandMenu: View {
    @Bindable private var store: BotExperienceStore

    public init(store: BotExperienceStore) {
        self.store = store
    }

    public var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(store.presentation.commands.enumerated()), id: \.element.id) {
                index, action in
                Button { store.execute(action) } label: {
                    HStack(spacing: 10) {
                        Text(action.icon ?? fallbackIcon(index))
                            .font(.system(size: 22))
                            .frame(width: 28)
                            .accessibilityHidden(true)
                        Text(action.title)
                            .font(.system(size: 17, weight: .medium))
                            .foregroundStyle(action.role == .destructive
                                ? NexusColor.danger : NexusColor.textPrimary)
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        Text(commandLabel(action))
                            .font(.system(size: 17, weight: .regular))
                            .foregroundStyle(NexusColor.textSecondary)
                            .lineLimit(1)
                    }
                    .frame(height: NexusBotMetric.commandRowHeight)
                    .padding(.horizontal, 16)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(isRunning(action))
                .accessibilityLabel("\(action.title), \(commandLabel(action))")

                if index < store.presentation.commands.count - 1 {
                    Divider().padding(.leading, 52)
                }
            }
        }
        .padding(.bottom, 82)
        .background(.ultraThinMaterial)
        .accessibilityElement(children: .contain)
    }

    private func fallbackIcon(_ index: Int) -> String {
        ["📝", "ℹ️", "💔"][index % 3]
    }

    private func commandLabel(_ action: BotAction) -> String {
        if case let .command(command) = action.intent { return command }
        return ""
    }

    private func isRunning(_ action: BotAction) -> Bool {
        if case .running(actionID: action.id) = store.actionState { return true }
        return false
    }
}

private struct NexusBotHeader: View {
    let presentation: BotPresentation
    let onBack: () -> Void
    let onProfile: (() -> Void)?

    var body: some View {
        ZStack {
            NexusLiquidCapsule {
                VStack(spacing: 0) {
                    HStack(spacing: 4) {
                        if presentation.isVerified {
                            Image(systemName: "checkmark.seal.fill")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(NexusColor.electricBlue)
                                .accessibilityHidden(true)
                        }
                        Text(presentation.displayName)
                            .font(.system(size: 15, weight: .semibold))
                            .lineLimit(1)
                    }
                    .frame(height: 18)
                    Text("bot")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(NexusColor.textSecondary)
                        .frame(height: 14)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
                .frame(height: 44)
            }
            .fixedSize()
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)

            HStack {
                Button(action: onBack) {
                    NexusLiquidOrb {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(NexusColor.textPrimary)
                            .frame(width: 44, height: 44)
                    }
                }
                .buttonStyle(NexusLiquidPressStyle())
                .accessibilityLabel("Back")

                Spacer()

                Button { onProfile?() } label: {
                    NexusLiquidOrb {
                        NexusBotAvatar(
                            presentation: presentation,
                            size: NexusBotMetric.toolbarAvatarSize
                        )
                        .padding(3)
                    }
                    .frame(width: 44, height: 44)
                }
                .buttonStyle(NexusLiquidPressStyle())
                .disabled(onProfile == nil)
                .accessibilityLabel("\(presentation.displayName), profile")
            }
            .padding(.horizontal, NexusBotMetric.horizontalInset)
        }
        .frame(height: NexusBotMetric.toolbarHeight, alignment: .top)
    }
}

private struct NexusBotIntroductionCard: View {
    let presentation: BotPresentation

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            NexusBotIntroductionArtwork(presentation: presentation)
                .frame(height: 220)
                .clipped()

            VStack(alignment: .leading, spacing: 2) {
                Text("What can this bot do?")
                    .font(.system(size: 17, weight: .semibold))
                Text(presentation.about)
                    .font(.system(size: 17, weight: .regular))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(.black)
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 14)
        }
        .frame(maxWidth: .infinity)
        .background(.white)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("What can this bot do? \(presentation.about)")
    }
}

private struct NexusBotIntroductionArtwork: View {
    let presentation: BotPresentation

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    NexusColor.electricBlue.opacity(0.92),
                    NexusColor.cyan.opacity(0.70),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            if let url = presentation.introductionArtworkURL {
                NexusRemoteImage(url: url) { phase in
                    switch phase {
                    case let .success(image):
                        image.resizable().scaledToFill()
                    case .empty:
                        ProgressView().tint(.white)
                    case .failure:
                        fallbackArtwork
                    }
                }
            } else {
                fallbackArtwork
            }
        }
        .accessibilityHidden(true)
    }

    private var fallbackArtwork: some View {
        ZStack {
            Circle()
                .fill(.white.opacity(0.18))
                .frame(width: 154, height: 154)
            NexusLogoGlyph(size: 132)
            Image(systemName: "sparkles")
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(.yellow)
                .offset(x: 78, y: -62)
        }
    }
}

private struct NexusBotAvatar: View {
    let presentation: BotPresentation
    let size: CGFloat

    var body: some View {
        ZStack {
            Circle().fill(
                LinearGradient(
                    colors: [NexusColor.cyan, NexusColor.electricBlue],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            if let avatarURL = presentation.avatarURL {
                NexusRemoteImage(
                    url: avatarURL,
                    targetSize: CGSize(width: size, height: size)
                ) { phase in
                    switch phase {
                    case let .success(image):
                        image.resizable().scaledToFill()
                    case .empty:
                        ProgressView().tint(.white)
                    case .failure:
                        avatarFallback
                    }
                }
                .clipShape(Circle())
            } else {
                avatarFallback
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityLabel(presentation.displayName)
    }

    private var avatarFallback: some View {
        Image(systemName: "app.badge.fill")
            .font(.system(size: size * 0.42, weight: .semibold))
            .foregroundStyle(.white)
    }
}

private struct NexusBotInformationRow: View {
    let label: String
    let value: String
    let valueTint: Color
    let minimumHeight: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label)
                .font(.system(size: 15, weight: .regular))
                .foregroundStyle(NexusColor.textSecondary)
            Text(value)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(valueTint)
                .tint(NexusColor.electricBlue)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: minimumHeight, alignment: .leading)
        .padding(.horizontal, 16)
        .overlay(alignment: .bottom) {
            Divider().padding(.leading, 0)
        }
        .accessibilityElement(children: .combine)
    }
}

private enum BotProfileSection: String, CaseIterable, Identifiable {
    case preview
    case media
    case links
    case gifs

    var id: String { rawValue }

    func title(locale: Locale) -> String {
        let russian = locale.language.languageCode?.identifier == "ru"
        switch self {
        case .preview: return russian ? "Обзор" : "Preview"
        case .media: return russian ? "Медиа" : "Media"
        case .links: return russian ? "Ссылки" : "Links"
        case .gifs: return "GIFs"
        }
    }
}

private struct NexusBotPreviewTile: View {
    let preview: BotMediaPreview

    var body: some View {
        NexusRemoteImage(
            url: preview.thumbnailURL,
            targetSize: CGSize(width: 400, height: 132)
        ) { phase in
            switch phase {
            case let .success(image):
                image.resizable().scaledToFill()
            case .empty:
                ZStack { Color.secondary.opacity(0.12); ProgressView() }
            case .failure:
                NexusBotUnavailableContent(
                    symbol: "photo",
                    title: "Media unavailable"
                )
            }
        }
        .frame(minHeight: 132)
        .clipped()
        .overlay(alignment: .bottomTrailing) {
            if let duration = preview.duration {
                Text(Self.duration(duration))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white)
                    .padding(5)
                    .shadow(radius: 2)
            }
        }
        .accessibilityLabel("Bot media preview")
    }

    private static func duration(_ value: TimeInterval) -> String {
        let seconds = max(0, Int(value.rounded()))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

private struct NexusBotUnavailableContent: View {
    let symbol: String
    let title: String

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 28, weight: .medium))
                .foregroundStyle(NexusColor.textSecondary)
            Text(title)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(NexusColor.textSecondary)
        }
        .frame(maxWidth: .infinity, minHeight: 132)
        .background(Color.secondary.opacity(0.08))
        .accessibilityElement(children: .combine)
    }
}

struct NexusBotStatusBanner: View {
    let message: String
    let dismiss: () -> Void

    var body: some View {
        NexusLiquidPanel(cornerRadius: 18) {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(NexusColor.warning)
                    .accessibilityHidden(true)
                Text(message)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(NexusColor.textPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button(action: dismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(width: 32, height: 32)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss")
            }
            .padding(.leading, 14)
            .padding(.trailing, 6)
            .padding(.vertical, 8)
        }
        .accessibilityElement(children: .contain)
    }
}

private struct NexusBotWallpaper: View {
    let tint: Color

    private let symbols = [
        "bubble.left", "photo", "star", "paperplane", "heart",
        "music.note", "doc", "camera", "location", "sparkles",
    ]

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                LinearGradient(
                    colors: [tint.opacity(0.62), tint.opacity(0.34)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                ForEach(0 ..< 45, id: \.self) { index in
                    Image(systemName: symbols[index % symbols.count])
                        .font(.system(size: CGFloat(16 + (index % 4) * 4)))
                        .foregroundStyle(Color.black.opacity(0.07))
                        .rotationEffect(.degrees(Double((index * 17) % 38) - 19))
                        .position(
                            x: CGFloat(index % 5) * proxy.size.width / 4.6 + 12,
                            y: CGFloat(index / 5) * proxy.size.height / 8.2 + 18
                        )
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
