import Foundation
import NexusDesignSystem
import SwiftUI

#if canImport(WebKit) && canImport(UIKit)
@preconcurrency import WebKit
#endif

/// Figma-derived sheet geometry for `6971:30793` (browser) and
/// `6972:31055` (Mini App). The page itself is always rendered by WKWebView;
/// no screenshot or bundled imitation is used as interactive content.
public struct NexusBotWebApplicationView: View {
    @Environment(\.locale) private var locale
    @State private var blockedMessage: String?
    @State private var canGoBack = false
    @State private var canGoForward = false
    @State private var loadingProgress = 0.0
    @State private var command = BotWebNavigationCommand.none
    @State private var commandSequence = 0

    private let descriptor: BotWebApplicationDescriptor
    private let onClose: () -> Void

    public init(
        descriptor: BotWebApplicationDescriptor,
        onClose: @escaping () -> Void
    ) {
        self.descriptor = descriptor
        self.onClose = onClose
    }

    public var body: some View {
        ZStack(alignment: .top) {
            Color(red: 0.52, green: 0.70, blue: 0.93)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                Capsule()
                    .fill(Color.secondary.opacity(0.42))
                    .frame(width: 36, height: 5)
                    .padding(.top, 8)
                    .padding(.bottom, 5)
                    .accessibilityHidden(true)

                topBar

                ZStack {
                    Color.white
                    if let validationMessage {
                        unavailable(message: validationMessage)
                    } else {
                        secureWebContent
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if descriptor.style == .browser {
                    browserToolbar
                        // Preserve the Figma geometry even for a rejected
                        // descriptor, but never expose its URL through Share
                        // or an external-browser escape hatch.
                        .allowsHitTesting(validationMessage == nil)
                        .accessibilityHidden(validationMessage != nil)
                }
            }
            .background(.white)
            .clipShape(
                UnevenRoundedRectangle(
                    topLeadingRadius: 34,
                    bottomLeadingRadius: 0,
                    bottomTrailingRadius: 0,
                    topTrailingRadius: 34,
                    style: .continuous
                )
            )
        }
        .interactiveDismissDisabled(false)
        .alert(
            copy("Действие заблокировано", "Action blocked"),
            isPresented: Binding(
                get: { blockedMessage != nil },
                set: { if !$0 { blockedMessage = nil } }
            )
        ) {
            Button(copy("Понятно", "OK"), role: .cancel) {
                blockedMessage = nil
            }
        } message: {
            Text(blockedMessage ?? "")
        }
    }

    private var topBar: some View {
        ZStack {
            VStack(spacing: 0) {
                Text(topTitle)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.black)
                    .lineLimit(1)
                if descriptor.style == .miniApplication,
                   let subtitle = descriptor.subtitle,
                   !subtitle.isEmpty
                {
                    Text(subtitle)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 68)

            HStack {
                Button(action: onClose) {
                    NexusLiquidOrb {
                        Image(systemName: "xmark")
                            .font(.system(size: 23, weight: .regular))
                            .foregroundStyle(.black)
                            .frame(width: 44, height: 44)
                    }
                }
                .buttonStyle(NexusLiquidPressStyle())
                .accessibilityLabel(copy("Закрыть", "Close"))

                Spacer()

                Menu {
                    Button { issue(.reload) } label: {
                        Label(copy("Обновить", "Reload"), systemImage: "arrow.clockwise")
                    }
                    Button {
                        blockedMessage = copy(
                            "Закладки Mini App появятся после подтверждения локального контракта хранения.",
                            "Mini App bookmarks require a verified local storage contract."
                        )
                    } label: {
                        Label(copy("В закладки", "Bookmark"), systemImage: "bookmark")
                    }
                    Divider()
                    Button(role: .cancel, action: onClose) {
                        Label(copy("Закрыть", "Close"), systemImage: "xmark")
                    }
                } label: {
                    NexusLiquidOrb {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(.black)
                            .frame(width: 44, height: 44)
                    }
                }
                .buttonStyle(NexusLiquidPressStyle())
                .accessibilityLabel(copy("Меню", "Menu"))
            }
            .padding(.horizontal, 16)
        }
        .frame(height: 60)
        .overlay(alignment: .bottom) {
            if loadingProgress > 0, loadingProgress < 1 {
                GeometryReader { proxy in
                    Rectangle()
                        .fill(NexusColor.electricBlue)
                        .frame(width: proxy.size.width * loadingProgress, height: 2)
                }
                .frame(height: 2)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
    }

    @ViewBuilder
    private var secureWebContent: some View {
        #if canImport(WebKit) && canImport(UIKit)
        NexusSecureBotWebView(
            descriptor: descriptor,
            command: command,
            canGoBack: $canGoBack,
            canGoForward: $canGoForward,
            loadingProgress: $loadingProgress,
            onBlockedNavigation: {
                blockedMessage = BotExperienceStore.userFacingMessage(
                    for: BotExperienceError.blockedNavigation
                )
            }
        )
        #else
        unavailable(message: copy(
            "Mini App доступно только в iOS-приложении Nexus.",
            "Mini Apps are available only in the Nexus iOS app."
        ))
        #endif
    }

    private var browserToolbar: some View {
        HStack(spacing: 0) {
            browserButton(
                symbol: "chevron.left",
                label: copy("Назад", "Back"),
                enabled: canGoBack
            ) { issue(.back) }
            browserButton(
                symbol: "chevron.right",
                label: copy("Вперёд", "Forward"),
                enabled: canGoForward
            ) { issue(.forward) }

            ShareLink(item: descriptor.launchURL) {
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 25, weight: .regular))
                    .foregroundStyle(.black)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .accessibilityLabel(copy("Поделиться", "Share"))

            browserButton(
                symbol: "bookmark",
                label: copy("Закладка", "Bookmark")
            ) {
                blockedMessage = copy(
                    "Закладки недоступны без подтверждённого хранилища.",
                    "Bookmarks require a verified storage contract."
                )
            }

            Link(destination: descriptor.launchURL) {
                Image(systemName: "safari")
                    .font(.system(size: 25, weight: .regular))
                    .foregroundStyle(.black)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .accessibilityLabel(copy("Открыть в браузере", "Open in browser"))
        }
        .padding(.horizontal, 28)
        .padding(.top, 4)
        .padding(.bottom, 28)
        .frame(height: 80)
        .background(.ultraThinMaterial)
    }

    private func browserButton(
        symbol: String,
        label: String,
        enabled: Bool = true,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 25, weight: .regular))
                .foregroundStyle(enabled ? .black : Color.secondary)
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }

    private func unavailable(message: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 40, weight: .medium))
                .foregroundStyle(NexusColor.electricBlue)
            Text(copy("Приложение недоступно", "Application unavailable"))
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(.black)
            Text(message)
                .font(.system(size: 15, weight: .regular))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)
        }
        .accessibilityElement(children: .combine)
    }

    private var validationMessage: String? {
        do {
            try BotWebSecurityPolicy.validate(descriptor)
            return nil
        } catch {
            return BotExperienceStore.userFacingMessage(for: error)
        }
    }

    private var topTitle: String {
        if descriptor.style == .browser {
            return descriptor.launchURL.host ?? descriptor.title
        }
        return descriptor.title
    }

    private func issue(_ kind: BotWebNavigationKind) {
        commandSequence += 1
        command = BotWebNavigationCommand(
            sequence: commandSequence,
            kind: kind
        )
    }

    private func copy(_ russian: String, _ english: String) -> String {
        locale.language.languageCode?.identifier == "ru" ? russian : english
    }
}

private enum BotWebNavigationKind: Equatable {
    case none
    case back
    case forward
    case reload
}

private struct BotWebNavigationCommand: Equatable {
    let sequence: Int
    let kind: BotWebNavigationKind

    static let none = BotWebNavigationCommand(sequence: 0, kind: .none)
}

#if canImport(WebKit) && canImport(UIKit)
private struct NexusSecureBotWebView: UIViewRepresentable {
    let descriptor: BotWebApplicationDescriptor
    let command: BotWebNavigationCommand
    @Binding var canGoBack: Bool
    @Binding var canGoForward: Bool
    @Binding var loadingProgress: Double
    let onBlockedNavigation: @MainActor () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(
            descriptor: descriptor,
            canGoBack: $canGoBack,
            canGoForward: $canGoForward,
            loadingProgress: $loadingProgress,
            onBlockedNavigation: onBlockedNavigation
        )
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        // Cookies/cache remain process-ephemeral, not nonexistent: arbitrary
        // JavaScript and subresources are still governed by WebKit. The
        // production adapter therefore stays disabled until backend launch
        // provenance and network-isolation requirements are implemented.
        configuration.websiteDataStore = .nonPersistent()
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.preferences.isFraudulentWebsiteWarningEnabled = true
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        configuration.applicationNameForUserAgent = "NexusBotWeb/1"

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.allowsLinkPreview = false
        webView.allowsBackForwardNavigationGestures = true
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        if #available(iOS 16.4, *) { webView.isInspectable = false }

        var request = URLRequest(
            url: descriptor.launchURL,
            cachePolicy: .reloadIgnoringLocalCacheData,
            timeoutInterval: 30
        )
        request.httpShouldHandleCookies = false
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        request.setValue("no-cache", forHTTPHeaderField: "Pragma")
        webView.load(request)
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        guard command.sequence != context.coordinator.lastCommandSequence else {
            return
        }
        context.coordinator.lastCommandSequence = command.sequence
        switch command.kind {
        case .none:
            break
        case .back where webView.canGoBack:
            webView.goBack()
        case .forward where webView.canGoForward:
            webView.goForward()
        case .reload:
            webView.reloadFromOrigin()
        default:
            break
        }
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate {
        let descriptor: BotWebApplicationDescriptor
        var canGoBack: Binding<Bool>
        var canGoForward: Binding<Bool>
        var loadingProgress: Binding<Double>
        let onBlockedNavigation: @MainActor () -> Void
        var lastCommandSequence = 0

        init(
            descriptor: BotWebApplicationDescriptor,
            canGoBack: Binding<Bool>,
            canGoForward: Binding<Bool>,
            loadingProgress: Binding<Double>,
            onBlockedNavigation: @escaping @MainActor () -> Void
        ) {
            self.descriptor = descriptor
            self.canGoBack = canGoBack
            self.canGoForward = canGoForward
            self.loadingProgress = loadingProgress
            self.onBlockedNavigation = onBlockedNavigation
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction
        ) async -> WKNavigationActionPolicy {
            // Bot web applications are single-window surfaces. Reject popup and
            // `_blank` navigations instead of silently escaping the verified
            // main-frame allowlist.
            guard navigationAction.targetFrame?.isMainFrame == true,
                  let url = navigationAction.request.url,
                  BotWebSecurityPolicy.allowsNavigation(
                      to: url,
                      descriptor: descriptor
                  )
            else {
                onBlockedNavigation()
                return .cancel
            }
            return .allow
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationResponse: WKNavigationResponse
        ) async -> WKNavigationResponsePolicy {
            // Resource loads do not pass through this main-document gate.
            // If WebKit reports a non-main-frame navigation response, retain
            // its existing behavior instead of treating it as a top-level URL.
            guard navigationResponse.isForMainFrame else { return .allow }
            guard let response = navigationResponse.response
                    as? HTTPURLResponse,
                  let url = response.url,
                  BotWebSecurityPolicy.allowsTopLevelResponse(
                      url: url,
                      statusCode: response.statusCode,
                      mimeType: response.mimeType,
                      canShowMIMEType: navigationResponse.canShowMIMEType,
                      contentDisposition: response.value(
                          forHTTPHeaderField: "Content-Disposition"
                      ),
                      descriptor: descriptor
                  )
            else {
                webView.stopLoading()
                onBlockedNavigation()
                return .cancel
            }
            return .allow
        }

        func webView(
            _ webView: WKWebView,
            didReceive challenge: URLAuthenticationChallenge,
            completionHandler: @escaping (
                URLSession.AuthChallengeDisposition,
                URLCredential?
            ) -> Void
        ) {
            _ = webView
            if BotWebSecurityPolicy.allowsDefaultAuthenticationHandling(
                method: challenge.protectionSpace.authenticationMethod
            ) {
                // Default server-trust handling performs ordinary platform TLS
                // validation. No URLCredential is manufactured or retrieved.
                completionHandler(.performDefaultHandling, nil)
            } else {
                completionHandler(.cancelAuthenticationChallenge, nil)
            }
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation: WKNavigation!) {
            updateState(webView, progress: max(0.05, webView.estimatedProgress))
        }

        func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
            updateState(webView, progress: webView.estimatedProgress)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            updateState(webView, progress: 1)
        }

        func webView(
            _ webView: WKWebView,
            didFail navigation: WKNavigation!,
            withError error: Error
        ) {
            _ = error
            updateState(webView, progress: 0)
        }

        func webView(
            _ webView: WKWebView,
            didFailProvisionalNavigation navigation: WKNavigation!,
            withError error: Error
        ) {
            _ = error
            updateState(webView, progress: 0)
        }

        private func updateState(_ webView: WKWebView, progress: Double) {
            canGoBack.wrappedValue = webView.canGoBack
            canGoForward.wrappedValue = webView.canGoForward
            loadingProgress.wrappedValue = min(1, max(0, progress))
        }
    }
}
#endif
