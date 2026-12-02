import NexusAppFeature
import SwiftUI
import UIKit
@preconcurrency import UserNotifications
#if canImport(FirebaseCore) && canImport(FirebaseMessaging)
@preconcurrency import FirebaseCore
@preconcurrency import FirebaseMessaging
#endif

@main
@MainActor
struct NexusApp: App {
    @UIApplicationDelegateAdaptor(NexusApplicationDelegate.self)
    private var applicationDelegate
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var coordinator: NexusAppCoordinator?
    @State private var bootstrapError: String?
    @State private var isBootstrapping = false
    @State private var bootstrapAttemptID = UUID()
    @State private var accountStartup: NexusAppAccountStartup?
    @State private var requestedAccount: String?
    @State private var openOtherSources = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            Group {
                if let coordinator {
                    NexusAppRootView(coordinator: coordinator)
                        .transition(.opacity)
                } else if let accountStartup, !openOtherSources {
                    LocalAccountsView(route: accountStartup,
                                      select: refreshAccounts, openOtherSources: openOtherAccounts)
                        .disabled(isBootstrapping)
                } else if let bootstrapError {
                    BootstrapFailureView(
                        message: bootstrapError,
                        retry: retryBootstrap
                    )
                        .transition(.opacity)
                } else {
                    BootstrapProgressView()
                        .transition(.opacity)
                }
            }
            .task(id: bootstrapAttemptID) {
                guard coordinator == nil, bootstrapError == nil,
                      !isBootstrapping
                else { return }
                isBootstrapping = true
                defer { isBootstrapping = false }
                do {
                    var languagePreferenceSuiteName: String?
                    var systemPreferredLanguages = Locale.preferredLanguages
                    #if DEBUG && targetEnvironment(simulator)
                    let localeTestProcess = ProcessInfo.processInfo
                    let signedOutArgument = localeTestProcess.arguments
                        .contains("--nexus-ui-auth-signed-out")
                    let signedOutMode = localeTestProcess.environment[
                        "NEXUS_UI_TEST_AUTH_MODE"
                    ]
                    let signedOutRunIDValue = localeTestProcess.environment[
                        "NEXUS_UI_TEST_AUTH_RUN_ID"
                    ]
                    let hasSignedOutTestMarker = signedOutArgument
                        || signedOutMode != nil
                        || signedOutRunIDValue != nil
                    let signedOutTestRunID: UUID?
                    if hasSignedOutTestMarker {
                        guard signedOutArgument,
                              signedOutMode == "signed-out",
                              let signedOutRunIDValue,
                              let runID = UUID(uuidString: signedOutRunIDValue)
                        else {
                            throw NexusUITestBootstrapError
                                .invalidSignedOutConfiguration
                        }
                        signedOutTestRunID = runID
                    } else {
                        signedOutTestRunID = nil
                    }
                    let argumentLanguage: String? = if localeTestProcess
                        .arguments.contains("--nexus-ui-auth-language-en")
                    {
                        "en"
                    } else if localeTestProcess.arguments.contains(
                        "--nexus-ui-auth-language-ru"
                    ) {
                        "ru"
                    } else {
                        nil
                    }
                    let environmentLanguage = localeTestProcess.environment[
                        "NEXUS_UI_TEST_AUTH_LANGUAGE"
                    ]
                    let uiAuthLanguage = argumentLanguage
                        ?? environmentLanguage
                    if let signedOutTestRunID {
                        // Preview accounts reuse their fixture user ID. Every
                        // isolated run needs its own preferences as well as DB;
                        // otherwise an English/theme test changes the next run.
                        let suiteName = "com.nexuscorp.chat.ui-preferences.\(signedOutTestRunID.uuidString)"
                        languagePreferenceSuiteName = suiteName
                        let defaults = UserDefaults(suiteName: suiteName)
                        if let uiAuthLanguage, uiAuthLanguage == "ru" || uiAuthLanguage == "en" {
                            systemPreferredLanguages = [uiAuthLanguage]
                            defaults?.set(uiAuthLanguage, forKey: "language")
                        }
                        if localeTestProcess.arguments.contains("--nexus-ui-preview"),
                           localeTestProcess.environment["NEXUS_UI_TEST_PREVIEW"] == "1",
                           defaults?.object(forKey: "theme_dark_nexus-preview-user") == nil {
                            // Seed a new preview once. Subsequent in-app theme
                            // changes and relaunches use normal saved settings.
                            defaults?.set(!localeTestProcess.arguments.contains("--nexus-ui-preview-light"),
                                          forKey: "theme_dark_nexus-preview-user")
                        }
                    } else if let uiAuthLanguage, uiAuthLanguage == "ru" || uiAuthLanguage == "en" {
                        let suiteName = "com.nexuscorp.chat.ui-auth-locale.\(uiAuthLanguage)"
                        languagePreferenceSuiteName = suiteName
                        systemPreferredLanguages = [uiAuthLanguage]
                        UserDefaults(suiteName: suiteName)?.set(uiAuthLanguage, forKey: "language")
                    }
                    #endif
                    #if DEBUG && targetEnvironment(simulator)
                    let inspectInstallation = signedOutTestRunID == nil
                    #else
                    let inspectInstallation = true
                    #endif
                    if inspectInstallation && !openOtherSources {
                        let previous: NexusInstalledAccountCatalog?
                        if case let .accounts(catalog, _) = accountStartup { previous = catalog }
                        else { previous = nil }
                        let route = try await NexusAppAccountStartup.inspect(
                            previous: previous, selecting: requestedAccount,
                            previouslyObserved: accountStartup != nil, read: NexusAppAccountStartup.inspectInstalled
                        )
                        try Task.checkCancellation()
                        requestedAccount = nil
                        if route != .otherAccountSources {
                            accountStartup = route
                            return
                        }
                    }
                    #if DEBUG && targetEnvironment(simulator)
                    let value: NexusAppCoordinator
                    if let signedOutTestRunID {
                        value = try await NexusAppComposition
                            .signedOutSimulatorUITestAsync(
                                runID: signedOutTestRunID,
                                languagePreferenceSuiteName:
                                    languagePreferenceSuiteName,
                                systemPreferredLanguages:
                                    systemPreferredLanguages
                            )
                    } else {
                        value = try await makeProductionCoordinator(
                            languagePreferenceSuiteName:
                                languagePreferenceSuiteName,
                            systemPreferredLanguages:
                                systemPreferredLanguages
                        )
                    }
                    #else
                    let value = try await makeProductionCoordinator(
                        languagePreferenceSuiteName:
                            languagePreferenceSuiteName,
                        systemPreferredLanguages: systemPreferredLanguages
                    )
                    #endif
                    try Task.checkCancellation()
                    #if DEBUG && targetEnvironment(simulator)
                    let process = ProcessInfo.processInfo
                    if process.arguments.contains("--nexus-ui-preview"),
                       process.environment["NEXUS_UI_TEST_PREVIEW"] == "1"
                    {
                        value.activateDevelopmentPreview()
                    }
                    #endif
                    applicationDelegate.install(coordinator: value)
                    withAnimation(
                        reduceMotion ? nil : .easeOut(duration: 0.28)
                    ) {
                        coordinator = value
                    }
                } catch is CancellationError {
                    return
                } catch {
                    withAnimation(
                        reduceMotion ? nil : .easeOut(duration: 0.22)
                    ) {
                        bootstrapError = NexusBootstrapFailurePresentation
                            .message(for: error)
                    }
                }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active, coordinator == nil, accountStartup != nil, !openOtherSources {
                    refreshAccounts(nil)
                }
            }
            .onOpenURL { url in
                applicationDelegate.handleDeepLink(url)
            }
            .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
                guard let url = activity.webpageURL else { return }
                applicationDelegate.handleDeepLink(url)
            }
        }
    }

    private func refreshAccounts(_ selection: String?) {
        guard !isBootstrapping else { return }
        requestedAccount = selection
        retryBootstrap()
    }

    private func openOtherAccounts() {
        guard !isBootstrapping else { return }
        openOtherSources = true
        retryBootstrap()
    }

    private func retryBootstrap() {
        guard coordinator == nil, !isBootstrapping else { return }
        bootstrapError = nil
        bootstrapAttemptID = UUID()
    }

    private func makeProductionCoordinator(
        languagePreferenceSuiteName: String?,
        systemPreferredLanguages: [String]
    ) async throws -> NexusAppCoordinator {
        try await NexusAppComposition.productionAsync(
            rollout: .bundledProduction,
            languagePreferenceSuiteName: languagePreferenceSuiteName,
            systemPreferredLanguages: systemPreferredLanguages
        )
    }
}

#if DEBUG && targetEnvironment(simulator)
private enum NexusUITestBootstrapError: Error {
    case invalidSignedOutConfiguration
}
#endif

@MainActor
private final class NexusApplicationDelegate: NSObject, UIApplicationDelegate,
    @MainActor UNUserNotificationCenterDelegate
{
    var notificationHandler: (([AnyHashable: Any], Bool) -> Void)?
    var foregroundNotificationHandler:
        (@MainActor ([AnyHashable: Any]) async
            -> NexusForegroundNotificationPresentation)?
    var backgroundNotificationHandler:
        (@MainActor ([AnyHashable: Any]) async
            -> NexusBackgroundNotificationResult)?
    var messagingTokenHandler: ((String?) -> Void)?
    var deepLinkHandler: ((URL) -> Void)?

    private var retryTask: Task<Void, Never>?
    private var failedAttempt = 0
    private var notificationsDenied = false
    private var pendingNotifications: [([AnyHashable: Any], Bool)] = []
    private var pendingMessagingToken: String?
    private var pendingDeepLinks: [URL] = []

    func install(coordinator: NexusAppCoordinator) {
        notificationHandler = { [weak coordinator] data, tap in
            coordinator?.receiveRemoteNotification(
                data,
                openedBySystemTap: tap
            )
        }
        foregroundNotificationHandler = { [weak coordinator] data in
            guard let coordinator else { return .none }
            return await coordinator.receiveForegroundRemoteNotification(data)
        }
        backgroundNotificationHandler = { [weak coordinator] data in
            guard let coordinator else { return .noData }
            return await coordinator.receiveBackgroundRemoteNotification(data)
        }
        messagingTokenHandler = { [weak coordinator] token in
            coordinator?.receiveFCMRegistrationToken(token)
        }
        deepLinkHandler = { [weak coordinator] url in
            coordinator?.receiveDeepLink(url)
        }

        let notifications = pendingNotifications
        let messagingToken = pendingMessagingToken
        let deepLinks = pendingDeepLinks
        pendingNotifications.removeAll(keepingCapacity: false)
        pendingMessagingToken = nil
        pendingDeepLinks.removeAll(keepingCapacity: false)
        for (data, openedBySystemTap) in notifications {
            notificationHandler?(data, openedBySystemTap)
        }
        if let messagingToken {
            messagingTokenHandler?(messagingToken)
        }
        for url in deepLinks {
            deepLinkHandler?(url)
        }
    }

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions:
            [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        _ = launchOptions
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        guard NexusApplicationReleasePolicy
            .productionMessagePushEnrollmentEnabled
        else { return true }
        configureFirebaseMessagingIfAvailable()
        inspectAuthorization(center: center, application: application)
        return true
    }

    func application(
        _ application: UIApplication,
        didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
    ) {
        guard NexusApplicationReleasePolicy
            .productionMessagePushEnrollmentEnabled
        else { return }
        #if canImport(FirebaseCore) && canImport(FirebaseMessaging)
        guard FirebaseApp.app() != nil else { return }
        Messaging.messaging().apnsToken = deviceToken
        requestMessagingToken()
        #else
        _ = application
        _ = deviceToken
        #endif
    }

    func application(
        _ application: UIApplication,
        didFailToRegisterForRemoteNotificationsWithError error: Error
    ) {
        _ = application
        _ = error
        guard NexusApplicationReleasePolicy
            .productionMessagePushEnrollmentEnabled
        else { return }
        scheduleRetry()
    }

    func application(
        _ application: UIApplication,
        didReceiveRemoteNotification userInfo: [AnyHashable: Any],
        fetchCompletionHandler completionHandler:
            @escaping (UIBackgroundFetchResult) -> Void
    ) {
        _ = application
        guard NexusApplicationReleasePolicy
            .productionMessagePushEnrollmentEnabled
        else {
            completionHandler(.noData)
            return
        }
        let handler = backgroundNotificationHandler
        Task { @MainActor in
            let result = await NexusBackgroundNotificationDeadline.resolve {
                await handler?(userInfo) ?? .noData
            }
            completionHandler(uiBackgroundFetchResult(for: result))
        }
    }

    func application(
        _ app: UIApplication,
        open url: URL,
        options: [UIApplication.OpenURLOptionsKey: Any] = [:]
    ) -> Bool {
        _ = app
        _ = options
        return handleDeepLink(url)
    }

    func application(
        _ application: UIApplication,
        continue userActivity: NSUserActivity,
        restorationHandler: @escaping ([any UIUserActivityRestoring]?) -> Void
    ) -> Bool {
        _ = application
        _ = restorationHandler
        guard userActivity.activityType == NSUserActivityTypeBrowsingWeb,
              let url = userActivity.webpageURL
        else { return false }
        return handleDeepLink(url)
    }

    @discardableResult
    func handleDeepLink(_ url: URL) -> Bool {
        guard NexusDeepLinkParser.parse(url) != nil else { return false }
        if let deepLinkHandler {
            deepLinkHandler(url)
        } else {
            pendingDeepLinks.append(url)
            if pendingDeepLinks.count > 8 {
                pendingDeepLinks.removeFirst(
                    pendingDeepLinks.count - 8
                )
            }
        }
        return true
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler:
            @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        _ = center
        guard NexusApplicationReleasePolicy
            .productionMessagePushEnrollmentEnabled
        else {
            completionHandler([])
            return
        }
        let userInfo = notification.request.content.userInfo
        let handler = foregroundNotificationHandler
        Task { @MainActor in
            let presentation = await NexusForegroundNotificationDeadline
                .resolve {
                    await handler?(userInfo) ?? .none
                }
            completionHandler(presentationOptions(for: presentation))
        }
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        _ = center
        guard NexusApplicationReleasePolicy
            .productionMessagePushEnrollmentEnabled
        else {
            completionHandler()
            return
        }
        deliverNotification(
            response.notification.request.content.userInfo,
            openedBySystemTap: true
        )
        completionHandler()
    }

    private func presentationOptions(
        for presentation: NexusForegroundNotificationPresentation
    ) -> UNNotificationPresentationOptions {
        switch presentation {
        case .none:
            []
        case .badgeOnly:
            [.badge]
        case .alert:
            [.banner, .list, .badge, .sound]
        }
    }

    private func deliverNotification(
        _ userInfo: [AnyHashable: Any],
        openedBySystemTap: Bool
    ) {
        if let notificationHandler {
            notificationHandler(userInfo, openedBySystemTap)
        } else {
            pendingNotifications.append((userInfo, openedBySystemTap))
            if pendingNotifications.count > 16 {
                pendingNotifications.removeFirst(
                    pendingNotifications.count - 16
                )
            }
        }
    }

    private func inspectAuthorization(
        center: UNUserNotificationCenter,
        application: UIApplication
    ) {
        guard NexusApplicationReleasePolicy
            .productionMessagePushEnrollmentEnabled
        else { return }
        center.getNotificationSettings { [weak self] settings in
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch settings.authorizationStatus {
                case .notDetermined:
                    self.requestAuthorization(
                        center: center,
                        application: application
                    )
                case .authorized, .provisional, .ephemeral:
                    self.notificationsDenied = false
                    application.registerForRemoteNotifications()
                case .denied:
                    self.notificationsDenied = true
                    self.retryTask?.cancel()
                    self.retryTask = nil
                @unknown default:
                    self.notificationsDenied = true
                }
            }
        }
    }

    private func requestAuthorization(
        center: UNUserNotificationCenter,
        application: UIApplication
    ) {
        guard NexusApplicationReleasePolicy
            .productionMessagePushEnrollmentEnabled
        else { return }
        center.requestAuthorization(options: [.alert, .badge, .sound]) {
            [weak self] granted, error in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if granted {
                    self.notificationsDenied = false
                    application.registerForRemoteNotifications()
                } else if error != nil {
                    self.scheduleRetry()
                } else {
                    self.notificationsDenied = true
                }
            }
        }
    }

    private func configureFirebaseMessagingIfAvailable() {
        guard NexusApplicationReleasePolicy
            .productionMessagePushEnrollmentEnabled
        else { return }
        #if canImport(FirebaseCore) && canImport(FirebaseMessaging)
        if FirebaseApp.app() == nil,
           let path = Bundle.main.path(
               forResource: "GoogleService-Info",
               ofType: "plist"
           ),
           let options = FirebaseOptions(contentsOfFile: path)
        {
            FirebaseApp.configure(options: options)
        }
        guard FirebaseApp.app() != nil else { return }
        Messaging.messaging().delegate = self
        #endif
    }

    private func requestMessagingToken() {
        guard NexusApplicationReleasePolicy
            .productionMessagePushEnrollmentEnabled
        else { return }
        #if canImport(FirebaseCore) && canImport(FirebaseMessaging)
        guard FirebaseApp.app() != nil else { return }
        Messaging.messaging().token { [weak self] token, error in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let clean = token?.trimmingCharacters(
                    in: .whitespacesAndNewlines
                )
                guard error == nil, clean?.isEmpty == false else {
                    self.scheduleRetry()
                    return
                }
                self.failedAttempt = 0
                self.retryTask?.cancel()
                self.retryTask = nil
                if let clean {
                    self.deliverMessagingToken(clean)
                }
            }
        }
        #endif
    }

    private func deliverMessagingToken(_ token: String) {
        guard NexusApplicationReleasePolicy
            .productionMessagePushEnrollmentEnabled
        else { return }
        if let messagingTokenHandler {
            messagingTokenHandler(token)
        } else {
            pendingMessagingToken = token
        }
    }

    private func scheduleRetry() {
        guard NexusApplicationReleasePolicy
            .productionMessagePushEnrollmentEnabled,
            !notificationsDenied, retryTask == nil
        else { return }
        let delays: [Duration] = [
            .seconds(2), .seconds(4), .seconds(8), .seconds(15),
            .seconds(30), .seconds(60), .seconds(120), .seconds(180),
        ]
        let delay = delays[min(failedAttempt, delays.count - 1)]
        failedAttempt += 1
        retryTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: delay)
            } catch {
                return
            }
            guard let self else { return }
            self.retryTask = nil
            let application = UIApplication.shared
            application.registerForRemoteNotifications()
            self.requestMessagingToken()
        }
    }
}

private func uiBackgroundFetchResult(
    for result: NexusBackgroundNotificationResult
) -> UIBackgroundFetchResult {
    switch result {
    case .newData: .newData
    case .noData: .noData
    case .failed: .failed
    }
}

#if canImport(FirebaseCore) && canImport(FirebaseMessaging)
extension NexusApplicationDelegate: @MainActor MessagingDelegate {
    func messaging(
        _ messaging: Messaging,
        didReceiveRegistrationToken fcmToken: String?
    ) {
        _ = messaging
        guard NexusApplicationReleasePolicy
            .productionMessagePushEnrollmentEnabled
        else { return }
        let clean = fcmToken?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean?.isEmpty == false else {
            scheduleRetry()
            return
        }
        failedAttempt = 0
        retryTask?.cancel()
        retryTask = nil
        if let clean {
            deliverMessagingToken(clean)
        }
    }
}
#endif

private struct BootstrapProgressView: View {
    var body: some View {
        NexusStartupSplash()
    }
}

private struct BootstrapFailureView: View {
    @Environment(\.locale) private var locale
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let message: String
    let retry: () -> Void

    private var isRussian: Bool { locale.language.languageCode?.identifier == "ru" }
    private var localizedMessage: String {
        guard !isRussian,
              message == "Не удалось безопасно запустить Nexus. Повторите попытку."
        else { return message }
        return "Nexus could not start safely. Please try again."
    }

    var body: some View {
        ZStack {
            Group {
                if reduceTransparency {
                    Color(uiColor: .systemBackground)
                } else {
                    LinearGradient(
                        colors: colorScheme == .dark
                            ? [Color(uiColor: .secondarySystemBackground), Color(uiColor: .systemBackground)]
                            : [Color(red: 0.93, green: 0.96, blue: 1), Color(red: 0.97, green: 0.98, blue: 0.99)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                }
            }
            .ignoresSafeArea()

            GeometryReader { proxy in
                ScrollView {
                    VStack(spacing: 20) {
                        Image(systemName: "exclamationmark.shield")
                            .font(.system(size: 44, weight: .regular))
                            .foregroundStyle(.secondary)
                            .frame(width: 96, height: 96)
                            .background(Color.primary.opacity(0.05), in: Circle())
                            .accessibilityHidden(true)
                        Text(isRussian ? "Не удалось открыть Nexus" : "Nexus could not open")
                            .font(.title2.bold())
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityAddTraits(.isHeader)
                        Text(localizedMessage)
                            .font(.body)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                        Button(action: retry) {
                            Text(isRussian ? "Повторить" : "Try again")
                                .font(.headline)
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity, minHeight: 54)
                                .padding(.horizontal, 16)
                                .background(Color.accentColor, in: Capsule())
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 8)
                        .accessibilityIdentifier("bootstrap-retry")
                    }
                    .frame(maxWidth: 410)
                    .padding(24)
                    .frame(maxWidth: .infinity, minHeight: proxy.size.height)
                }
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.basedOnSize)
            }
        }
    }
}

/// Startup can fail before feature stores exist, so this boundary deliberately
/// owns a single context-specific message and never renders NSError domains,
/// SQLite diagnostics, filesystem paths or `localizedDescription`.
private enum NexusBootstrapFailurePresentation {
    static func message(for _: any Error) -> String {
        "Не удалось безопасно запустить Nexus. Повторите попытку."
    }
}
