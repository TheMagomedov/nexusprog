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
    private let coordinator: NexusAppCoordinator?
    private let bootstrapError: String?

    init() {
        let outcome: (NexusAppCoordinator?, String?)
        do {
            let value = try NexusAppComposition.production(
                rollout: .bundledProduction
            )
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("--nexus-ui-preview") {
                value.activateDevelopmentPreview()
            }
            #endif
            outcome = (value, nil)
        } catch {
            outcome = (nil, error.localizedDescription)
        }

        coordinator = outcome.0
        bootstrapError = outcome.1

        if let value = outcome.0 {
            applicationDelegate.notificationHandler = { [weak value] data, tap in
                value?.receiveRemoteNotification(
                    data,
                    openedBySystemTap: tap
                )
            }
            applicationDelegate.messagingTokenHandler = { [weak value] token in
                value?.receiveFCMRegistrationToken(token)
            }
            applicationDelegate.deepLinkHandler = { [weak value] url in
                value?.receiveDeepLink(url)
            }
        }
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if let coordinator {
                    NexusAppRootView(coordinator: coordinator)
                } else {
                    BootstrapFailureView(
                        message: bootstrapError ?? "Неизвестная ошибка запуска"
                    )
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
        notificationHandler?(userInfo, false)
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
        deepLinkHandler?(url)
        return true
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler:
            @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        _ = center
        notificationHandler?(
            notification.request.content.userInfo,
            false
        )
        completionHandler([.banner, .list, .badge, .sound])
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        _ = center
        notificationHandler?(
            response.notification.request.content.userInfo,
            true
        )
        completionHandler()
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
                self.messagingTokenHandler?(clean)
            }
        }
        #endif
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
        messagingTokenHandler?(clean)
    }
}
#endif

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
