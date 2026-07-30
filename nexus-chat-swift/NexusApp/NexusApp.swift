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

    var body: some Scene {
        WindowGroup {
            Group {
                if let coordinator {
                    NexusAppRootView(coordinator: coordinator)
                        .transition(.opacity)
                } else if let bootstrapError {
                    BootstrapFailureView(message: bootstrapError)
                        .transition(.opacity)
                } else {
                    BootstrapProgressView()
                        .transition(.opacity)
                }
            }
            .task {
                guard coordinator == nil, bootstrapError == nil,
                      !isBootstrapping
                else { return }
                isBootstrapping = true
                defer { isBootstrapping = false }
                do {
                    let value = try await NexusAppComposition.productionAsync(
                        rollout: .bundledProduction
                    )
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
                        bootstrapError = error.localizedDescription
                    }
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
}

@MainActor
private final class NexusApplicationDelegate: NSObject, UIApplicationDelegate,
    @MainActor UNUserNotificationCenterDelegate
{
    var notificationHandler: (([AnyHashable: Any], Bool) -> Void)?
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
        configureFirebaseMessagingIfAvailable()
        inspectAuthorization(center: center, application: application)
        return true
    }

    func application(
        _ application: UIApplication,
        didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
    ) {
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
        scheduleRetry()
    }

    func application(
        _ application: UIApplication,
        didReceiveRemoteNotification userInfo: [AnyHashable: Any],
        fetchCompletionHandler completionHandler:
            @escaping (UIBackgroundFetchResult) -> Void
    ) {
        _ = application
        deliverNotification(userInfo, openedBySystemTap: false)
        completionHandler(.noData)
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
        deliverNotification(
            notification.request.content.userInfo,
            openedBySystemTap: false
        )
        completionHandler([.banner, .list, .badge, .sound])
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        _ = center
        deliverNotification(
            response.notification.request.content.userInfo,
            openedBySystemTap: true
        )
        completionHandler()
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
        if let messagingTokenHandler {
            messagingTokenHandler(token)
        } else {
            pendingMessagingToken = token
        }
    }

    private func scheduleRetry() {
        guard !notificationsDenied, retryTask == nil else { return }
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

#if canImport(FirebaseCore) && canImport(FirebaseMessaging)
extension NexusApplicationDelegate: @MainActor MessagingDelegate {
    func messaging(
        _ messaging: Messaging,
        didReceiveRegistrationToken fcmToken: String?
    ) {
        _ = messaging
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isPresented = false

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color.black, Color(red: 0.03, green: 0.08, blue: 0.18)],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
            VStack(spacing: 18) {
                Image(systemName: "bubble.left.and.bubble.right.fill")
                    .font(.system(size: 46, weight: .semibold))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, Color.blue)
                    .frame(width: 92, height: 92)
                    .background(
                        LinearGradient(
                            colors: [
                                Color.cyan,
                                Color.blue,
                                Color.indigo,
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        in: RoundedRectangle(
                            cornerRadius: 26,
                            style: .continuous
                        )
                    )
                    .shadow(
                        color: Color.blue.opacity(0.42),
                        radius: 20,
                        y: 10
                    )

                Text("Nexus")
                    .font(.title.bold())
                    .foregroundStyle(.white)

                ProgressView()
                    .tint(.white)
                    .controlSize(.large)
            }
            .scaleEffect(reduceMotion || isPresented ? 1 : 0.9)
            .offset(y: reduceMotion || isPresented ? 0 : 10)
            .opacity(reduceMotion || isPresented ? 1 : 0)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Запуск Nexus")
        }
        .preferredColorScheme(.dark)
        .onAppear {
            guard !isPresented else { return }
            if reduceMotion {
                isPresented = true
            } else {
                withAnimation(
                    .spring(response: 0.48, dampingFraction: 0.82)
                ) {
                    isPresented = true
                }
            }
        }
    }
}

private struct BootstrapFailureView: View {
    let message: String

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color.black, Color(red: 0.03, green: 0.08, blue: 0.18)],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
            ContentUnavailableView(
                "Nexus не запустился",
                systemImage: "exclamationmark.shield.fill",
                description: Text(message)
            )
            .foregroundStyle(.white)
            .padding()
        }
        .preferredColorScheme(.dark)
    }
}
