import Foundation
import NexusCore
import NexusDomain
import Observation

public typealias ProfileAppearanceChangeHandler =
    @MainActor @Sendable (ProfileAppearance) -> Void
public typealias ProfileLanguageChangeHandler =
    @MainActor @Sendable (ProfileLanguage) -> Void

@MainActor
@Observable
public final class ProfileStore {
    public let accountID: UserID?

    public var usernameDraft = ""
    public var displayNameDraft = ""
    public var bioDraft = ""
    public var statusDraft = ""

    public private(set) var profile: UserProfile?
    public private(set) var profilePhase: ProfileLoadPhase = .idle
    public private(set) var profilePhotos: [ProfilePhoto] = []
    public private(set) var photoPhase: ProfileLoadPhase = .idle
    public private(set) var sessions: [ActiveSession] = []
    public private(set) var sessionsPhase: ProfileLoadPhase = .idle
    public private(set) var privacy: PrivacySettings?
    public private(set) var privacyPhase: ProfileLoadPhase = .idle
    public private(set) var blockedUsers: [UserProfile] = []
    public private(set) var blockedUsersPhase: ProfileLoadPhase = .idle
    public private(set) var localPreferences = ProfileLocalPreferences()
    public private(set) var preferencesPhase: ProfileLoadPhase = .idle
    public private(set) var dataSnapshot: ProfileDataSnapshot?
    public private(set) var dataPhase: ProfileLoadPhase = .idle
    public private(set) var qrCode: ProfileQRCode?
    public private(set) var qrCodePhase: ProfileLoadPhase = .idle
    public private(set) var entitlements: ProfileEntitlements?
    public private(set) var entitlementsPhase: ProfileLoadPhase = .idle
    public private(set) var billingProducts: [ProfileBillingProduct] = []
    public private(set) var billingPhase: ProfileLoadPhase = .idle
    public private(set) var checkoutURL: URL?
    public private(set) var appLockState: ProfileAppLockState?
    public private(set) var appLockPhase: ProfileLoadPhase = .idle

    public private(set) var isProfileMutationRunning = false
    public private(set) var revokingSessionIDs: Set<String> = []
    public private(set) var unblockingUserIDs: Set<String> = []
    public private(set) var isRevokingOtherSessions = false
    public private(set) var isPrivacyMutationRunning = false
    public private(set) var isPreferenceMutationRunning = false
    public private(set) var clearingDataCategories: Set<ProfileDataCategory> = []
    public private(set) var isClearingAllData = false
    public private(set) var isCreatingCheckout = false
    public private(set) var isAppLockMutationRunning = false
    public private(set) var noticeMessage: String?
    public private(set) var errorMessage: String?

    @ObservationIgnored private let api: any ProfileRemoteAPI
    @ObservationIgnored private let preferences: any ProfilePreferences
    @ObservationIgnored private let dataManager: any ProfileDataManaging
    @ObservationIgnored private let currentDeviceName: String
    @ObservationIgnored private let onAppearanceChanged:
        ProfileAppearanceChangeHandler
    @ObservationIgnored private let onLanguageChanged:
        ProfileLanguageChangeHandler

    @ObservationIgnored private var profileTask: Task<Void, Never>?
    @ObservationIgnored private var photoTask: Task<Void, Never>?
    @ObservationIgnored private var sessionTask: Task<Void, Never>?
    @ObservationIgnored private var privacyTask: Task<Void, Never>?
    @ObservationIgnored private var blockedTask: Task<Void, Never>?
    @ObservationIgnored private var preferenceTask: Task<Void, Never>?
    @ObservationIgnored private var dataTask: Task<Void, Never>?
    @ObservationIgnored private var mutationTask: Task<Void, Never>?
    @ObservationIgnored private var sessionMutationTasks:
        [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var revokeOtherSessionsTask: Task<Void, Never>?
    @ObservationIgnored private var privacyMutationTask: Task<Void, Never>?
    @ObservationIgnored private var blockedMutationTasks:
        [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var preferenceMutationTask: Task<Void, Never>?
    @ObservationIgnored private var dataMutationTasks:
        [ProfileDataCategory: Task<Void, Never>] = [:]
    @ObservationIgnored private var clearAllDataTask: Task<Void, Never>?
    @ObservationIgnored private var qrCodeTask: Task<Void, Never>?
    @ObservationIgnored private var entitlementsTask: Task<Void, Never>?
    @ObservationIgnored private var billingTask: Task<Void, Never>?
    @ObservationIgnored private var checkoutTask: Task<Void, Never>?
    @ObservationIgnored private var appLockTask: Task<Void, Never>?
    @ObservationIgnored private var appLockMutationTask: Task<Void, Never>?

    @ObservationIgnored private var profileGeneration = UUID()
    @ObservationIgnored private var photoGeneration = UUID()
    @ObservationIgnored private var sessionGeneration = UUID()
    @ObservationIgnored private var privacyGeneration = UUID()
    @ObservationIgnored private var blockedGeneration = UUID()
    @ObservationIgnored private var preferenceGeneration = UUID()
    @ObservationIgnored private var dataGeneration = UUID()
    @ObservationIgnored private var mutationGeneration = UUID()
    @ObservationIgnored private var qrCodeGeneration = UUID()
    @ObservationIgnored private var entitlementsGeneration = UUID()
    @ObservationIgnored private var billingGeneration = UUID()
    @ObservationIgnored private var appLockGeneration = UUID()

    public init(
        api: any ProfileRemoteAPI,
        preferences: any ProfilePreferences = UserDefaultsProfilePreferences(),
        dataManager: any ProfileDataManaging = UnavailableProfileDataManager(),
        currentDeviceName: String,
        accountID: UserID? = nil,
        onAppearanceChanged: @escaping ProfileAppearanceChangeHandler = { _ in },
        onLanguageChanged: @escaping ProfileLanguageChangeHandler = { _ in }
    ) {
        self.accountID = accountID
        self.api = api
        self.preferences = preferences
        self.dataManager = dataManager
        self.currentDeviceName = currentDeviceName
        self.onAppearanceChanged = onAppearanceChanged
        self.onLanguageChanged = onLanguageChanged
    }

    deinit {
        profileTask?.cancel()
        photoTask?.cancel()
        sessionTask?.cancel()
        privacyTask?.cancel()
        blockedTask?.cancel()
        preferenceTask?.cancel()
        dataTask?.cancel()
        mutationTask?.cancel()
        for task in sessionMutationTasks.values { task.cancel() }
        revokeOtherSessionsTask?.cancel()
        privacyMutationTask?.cancel()
        for task in blockedMutationTasks.values { task.cancel() }
        preferenceMutationTask?.cancel()
        for task in dataMutationTasks.values { task.cancel() }
        clearAllDataTask?.cancel()
        qrCodeTask?.cancel()
        entitlementsTask?.cancel()
        billingTask?.cancel()
        checkoutTask?.cancel()
        appLockTask?.cancel()
        appLockMutationTask?.cancel()
    }

    public var capabilities: ProfileRemoteCapabilities { api.capabilities }

    public func loadProfile() {
        let id = replace(&profileGeneration, cancelling: &profileTask)
        profilePhase = .loading
        errorMessage = nil
        let api = api
        profileTask = Task { [weak self] in
            do {
                let value = try await api.loadMe()
                guard let self, self.isCurrent(id, generation: self.profileGeneration)
                else { return }
                self.acceptProfile(value, replaceDrafts: true)
                self.profilePhase = .loaded
                self.loadPreferences()
            } catch {
                guard let self,
                      self.isCurrent(id, generation: self.profileGeneration),
                      !Self.isCancellation(error)
                else { return }
                self.profilePhase = .failed(message: Self.message(for: error))
            }
            if let self, self.profileGeneration == id { self.profileTask = nil }
        }
    }

    public func loadProfilePhotos() {
        let id = replace(&photoGeneration, cancelling: &photoTask)
        photoPhase = .loading
        let api = api
        photoTask = Task { [weak self] in
            do {
                let values = try await api.loadProfilePhotos()
                guard let self, self.isCurrent(id, generation: self.photoGeneration)
                else { return }
                self.profilePhotos = values
                self.photoPhase = .loaded
            } catch {
                guard let self,
                      self.isCurrent(id, generation: self.photoGeneration),
                      !Self.isCancellation(error)
                else { return }
                self.photoPhase = .failed(message: Self.message(for: error))
            }
            if let self, self.photoGeneration == id { self.photoTask = nil }
        }
    }

    public func saveUsername() {
        let draft = usernameDraft
        performProfileMutation(successNotice: "Username сохранён") { api in
            try await api.updateUsername(draft)
        }
    }

    public func saveDisplayName() {
        guard capabilities.displayNameEditing.isAvailable else {
            showError(ProfileRemoteError.displayNameContractUnverified)
            return
        }
        let draft = displayNameDraft
        performProfileMutation(successNotice: "Имя сохранено") { api in
            try await api.updateDisplayName(draft)
        }
    }

    public func saveBio() {
        let draft = bioDraft
        performProfileMutation(successNotice: "Описание сохранено") { api in
            try await api.updateBio(draft)
        }
    }

    public func saveStatus() {
        let draft = statusDraft
        performProfileMutation(successNotice: "Статус сохранён") { api in
            try await api.updateStatus(draft)
        }
    }

    /// Saves the compact profile editor as one user action while continuing to
    /// use the backend's verified, field-specific mutations. The server does
    /// not currently expose an atomic profile endpoint, so a failure triggers a
    /// canonical `/me` refresh before the UI is updated. This prevents the
    /// client from presenting stale drafts as committed data after a partial
    /// server-side update.
    public func saveProfileDrafts() {
        guard let current = profile, !isProfileMutationRunning else { return }

        let username: String
        let displayName: String
        let bio: String
        let status: String
        do {
            username = try ProfileInputPolicy.username(usernameDraft)
            displayName = try ProfileInputPolicy.displayName(displayNameDraft)
            bio = try ProfileInputPolicy.bio(bioDraft)
            status = try ProfileInputPolicy.status(statusDraft)
        } catch {
            showError(error)
            return
        }

        let changesUsername = username != current.username
        let changesDisplayName = displayName != current.displayName
        let changesBio = bio != (current.bio ?? "")
        let changesStatus = status != (current.status ?? "")
        guard changesUsername || changesDisplayName || changesBio || changesStatus
        else { return }
        guard !changesDisplayName || capabilities.displayNameEditing.isAvailable
        else {
            showError(ProfileRemoteError.displayNameContractUnverified)
            return
        }

        let id = replace(&mutationGeneration, cancelling: &mutationTask)
        isProfileMutationRunning = true
        errorMessage = nil
        noticeMessage = nil
        let api = api
        mutationTask = Task { [weak self] in
            do {
                var value = current
                if changesDisplayName {
                    value = try await api.updateDisplayName(displayName)
                }
                if changesUsername {
                    value = try await api.updateUsername(username)
                }
                if changesBio {
                    value = try await api.updateBio(bio)
                }
                if changesStatus {
                    value = try await api.updateStatus(status)
                }
                guard let self,
                      self.isCurrent(id, generation: self.mutationGeneration)
                else { return }
                self.acceptProfile(value, replaceDrafts: true)
                self.noticeMessage = "Профиль сохранён"
            } catch {
                let refreshed = try? await api.loadMe()
                guard let self,
                      self.isCurrent(id, generation: self.mutationGeneration),
                      !Self.isCancellation(error)
                else { return }
                if let refreshed {
                    self.acceptProfile(refreshed, replaceDrafts: true)
                }
                self.showError(error)
            }
            if let self, self.mutationGeneration == id {
                self.isProfileMutationRunning = false
                self.mutationTask = nil
            }
        }
    }

    public func discardProfileDraftChanges() {
        guard let profile else { return }
        usernameDraft = profile.username
        displayNameDraft = profile.displayName
        bioDraft = profile.bio ?? ""
        statusDraft = profile.status ?? ""
        errorMessage = nil
    }

    public func uploadAvatar(_ upload: AvatarUpload) {
        guard !isProfileMutationRunning else { return }
        let id = replace(&mutationGeneration, cancelling: &mutationTask)
        isProfileMutationRunning = true
        errorMessage = nil
        noticeMessage = nil
        let api = api
        mutationTask = Task { [weak self] in
            do {
                let url = try await api.uploadAvatar(upload)
                guard let self,
                      self.isCurrent(id, generation: self.mutationGeneration)
                else { return }
                if var value = self.profile {
                    value.avatarURL = url
                    self.profile = value
                }
                self.noticeMessage = "Фото профиля обновлено"
                self.loadProfilePhotos()
            } catch {
                guard let self,
                      self.isCurrent(id, generation: self.mutationGeneration),
                      !Self.isCancellation(error)
                else { return }
                self.showError(error)
            }
            if let self, self.mutationGeneration == id {
                self.isProfileMutationRunning = false
                self.mutationTask = nil
            }
        }
    }

    public func setCurrentPhoto(_ photo: ProfilePhoto) {
        guard !photo.isCurrent, !isProfileMutationRunning else { return }
        let id = replace(&mutationGeneration, cancelling: &mutationTask)
        isProfileMutationRunning = true
        errorMessage = nil
        let api = api
        mutationTask = Task { [weak self] in
            do {
                let result = try await api.setCurrentProfilePhoto(photo.id)
                let freshPhotos = try? await api.loadProfilePhotos()
                guard let self,
                      self.isCurrent(id, generation: self.mutationGeneration)
                else { return }
                self.profilePhotos = freshPhotos ?? self.profilePhotos.map {
                    ProfilePhoto(
                        id: $0.id,
                        avatarURL: $0.avatarURL,
                        isCurrent: $0.id == photo.id,
                        createdAt: $0.createdAt
                    )
                }
                self.photoPhase = .loaded
                let avatarURL = result.currentPhoto?.avatarURL
                    ?? result.photo?.avatarURL
                    ?? result.avatarURL
                    ?? photo.avatarURL
                if var value = self.profile {
                    value.avatarURL = avatarURL
                    self.profile = value
                }
                self.noticeMessage = "Основное фото изменено"
            } catch {
                guard let self,
                      self.isCurrent(id, generation: self.mutationGeneration),
                      !Self.isCancellation(error)
                else { return }
                self.showError(error)
            }
            if let self, self.mutationGeneration == id {
                self.isProfileMutationRunning = false
                self.mutationTask = nil
            }
        }
    }

    public func deletePhoto(_ photo: ProfilePhoto) {
        guard !isProfileMutationRunning else { return }
        let id = replace(&mutationGeneration, cancelling: &mutationTask)
        isProfileMutationRunning = true
        errorMessage = nil
        let api = api
        mutationTask = Task { [weak self] in
            do {
                let result = try await api.deleteProfilePhoto(photo.id)
                let freshPhotos = try? await api.loadProfilePhotos()
                let freshProfile = photo.isCurrent ? try? await api.loadMe() : nil
                guard let self,
                      self.isCurrent(id, generation: self.mutationGeneration)
                else { return }
                self.profilePhotos = freshPhotos
                    ?? self.profilePhotos.filter { $0.id != photo.id }
                self.photoPhase = .loaded
                if let freshProfile {
                    self.acceptProfile(freshProfile, replaceDrafts: false)
                } else if var value = self.profile {
                    if let avatarURL = result.currentPhoto?.avatarURL
                        ?? result.avatarURL
                    {
                        value.avatarURL = avatarURL
                    } else if photo.isCurrent {
                        // The deletion is server-confirmed, while the replacement
                        // avatar is unknown because refresh failed. Never retain a
                        // URL known to reference the deleted current photo.
                        value.avatarURL = nil
                    }
                    self.profile = value
                }
                self.noticeMessage = "Фото удалено"
            } catch {
                guard let self,
                      self.isCurrent(id, generation: self.mutationGeneration),
                      !Self.isCancellation(error)
                else { return }
                self.showError(error)
            }
            if let self, self.mutationGeneration == id {
                self.isProfileMutationRunning = false
                self.mutationTask = nil
            }
        }
    }

    public func loadQRCode() {
        let id = replace(&qrCodeGeneration, cancelling: &qrCodeTask)
        qrCodePhase = .loading
        let api = api
        qrCodeTask = Task { [weak self] in
            do {
                let value = try await api.loadQRCode()
                guard let self, self.isCurrent(id, generation: self.qrCodeGeneration)
                else { return }
                self.qrCode = value
                self.qrCodePhase = .loaded
            } catch {
                guard let self,
                      self.isCurrent(id, generation: self.qrCodeGeneration),
                      !Self.isCancellation(error)
                else { return }
                self.qrCode = nil
                self.qrCodePhase = .failed(message: Self.message(for: error))
            }
            if let self, self.qrCodeGeneration == id { self.qrCodeTask = nil }
        }
    }

    public func loadEntitlements() {
        let id = replace(&entitlementsGeneration, cancelling: &entitlementsTask)
        entitlementsPhase = .loading
        let api = api
        entitlementsTask = Task { [weak self] in
            do {
                let value = try await api.loadEntitlements()
                guard let self,
                      self.isCurrent(id, generation: self.entitlementsGeneration)
                else { return }
                self.entitlements = value
                self.entitlementsPhase = .loaded
            } catch {
                guard let self,
                      self.isCurrent(id, generation: self.entitlementsGeneration),
                      !Self.isCancellation(error)
                else { return }
                self.entitlementsPhase = .failed(message: Self.message(for: error))
            }
            if let self, self.entitlementsGeneration == id {
                self.entitlementsTask = nil
            }
        }
    }

    public func loadBillingProducts() {
        let id = replace(&billingGeneration, cancelling: &billingTask)
        billingPhase = .loading
        let api = api
        billingTask = Task { [weak self] in
            do {
                let values = try await api.loadBillingProducts()
                guard let self, self.isCurrent(id, generation: self.billingGeneration)
                else { return }
                self.billingProducts = values
                self.billingPhase = .loaded
            } catch {
                guard let self,
                      self.isCurrent(id, generation: self.billingGeneration),
                      !Self.isCancellation(error)
                else { return }
                self.billingPhase = .failed(message: Self.message(for: error))
            }
            if let self, self.billingGeneration == id { self.billingTask = nil }
        }
    }

    public func createSubscriptionCheckout(_ product: ProfileBillingProduct) {
        guard capabilities.webCheckout.isAvailable, !isCreatingCheckout else {
            return
        }
        checkoutTask?.cancel()
        isCreatingCheckout = true
        errorMessage = nil
        checkoutURL = nil
        let api = api
        checkoutTask = Task { [weak self] in
            do {
                let url = try await api.createSubscriptionCheckout(
                    productID: product.id
                )
                guard !Task.isCancelled else { return }
                self?.checkoutURL = url
            } catch {
                guard let self, !Self.isCancellation(error) else { return }
                self.showError(error)
            }
            self?.isCreatingCheckout = false
            self?.checkoutTask = nil
        }
    }

    public func consumeCheckoutURL() {
        checkoutURL = nil
    }

    public func loadAppLockState() {
        let id = replace(&appLockGeneration, cancelling: &appLockTask)
        appLockPhase = .loading
        let api = api
        appLockTask = Task { [weak self] in
            do {
                let value = try await api.loadAppLockState()
                guard let self, self.isCurrent(id, generation: self.appLockGeneration)
                else { return }
                self.appLockState = value
                self.appLockPhase = .loaded
            } catch {
                guard let self,
                      self.isCurrent(id, generation: self.appLockGeneration),
                      !Self.isCancellation(error)
                else { return }
                self.appLockPhase = .failed(message: Self.message(for: error))
            }
            if let self, self.appLockGeneration == id { self.appLockTask = nil }
        }
    }

    public func setAppLockPIN(_ pin: String) {
        performAppLockMutation(successNotice: "Код-пароль включён") { api in
            try await api.setAppLockPIN(pin)
        }
    }

    public func disableAppLock(pin: String) {
        performAppLockMutation(successNotice: "Код-пароль отключён") { api in
            try await api.disableAppLock(pin: pin)
        }
    }

    /// Verifies a transient PIN with the authoritative backend. The value is
    /// never persisted by this store and is not copied into observable state.
    /// Transport, cancellation and malformed responses fail closed.
    public func verifyAppLockPIN(_ pin: String) async -> Bool {
        guard !isAppLockMutationRunning else { return false }
        isAppLockMutationRunning = true
        errorMessage = nil
        defer { isAppLockMutationRunning = false }
        do {
            let verification = try await api.verifyAppLockPIN(pin)
            guard !Task.isCancelled else { return false }
            appLockState = verification.state
            appLockPhase = .loaded
            return verification.isValid
        } catch {
            guard !Self.isCancellation(error) else { return false }
            showError(error)
            return false
        }
    }

    public func loadSessions() {
        let id = replace(&sessionGeneration, cancelling: &sessionTask)
        sessionsPhase = .loading
        let api = api
        let deviceName = currentDeviceName
        sessionTask = Task { [weak self] in
            do {
                let values = try await api.loadSessions(
                    currentDeviceName: deviceName
                )
                guard let self, self.isCurrent(id, generation: self.sessionGeneration)
                else { return }
                self.sessions = values
                self.sessionsPhase = .loaded
            } catch {
                guard let self,
                      self.isCurrent(id, generation: self.sessionGeneration),
                      !Self.isCancellation(error)
                else { return }
                self.sessionsPhase = .failed(message: Self.message(for: error))
            }
            if let self, self.sessionGeneration == id { self.sessionTask = nil }
        }
    }

    public func revokeSession(_ session: ActiveSession) {
        guard !session.isCurrent,
              !isRevokingOtherSessions,
              !revokingSessionIDs.contains(session.id)
        else {
            if session.isCurrent {
                showError(ProfileRemoteError.currentSessionCannotBeRevoked)
            }
            return
        }
        revokingSessionIDs.insert(session.id)
        errorMessage = nil
        let api = api
        sessionMutationTasks[session.id] = Task { [weak self] in
            do {
                try await api.revokeSession(session.id)
                guard let self else { return }
                self.sessions.removeAll { $0.id == session.id }
                self.noticeMessage = "Сессия отозвана"
            } catch {
                guard let self, !Self.isCancellation(error) else { return }
                self.showError(error)
            }
            self?.revokingSessionIDs.remove(session.id)
            self?.sessionMutationTasks[session.id] = nil
        }
    }

    public func revokeOtherSessions() {
        guard !isRevokingOtherSessions, revokingSessionIDs.isEmpty else { return }
        isRevokingOtherSessions = true
        errorMessage = nil
        let api = api
        let deviceName = currentDeviceName
        revokeOtherSessionsTask = Task { [weak self] in
            do {
                try await api.revokeOtherSessions(currentDeviceName: deviceName)
                guard let self else { return }
                self.sessions.removeAll { !$0.isCurrent }
                self.noticeMessage = "Другие сессии отозваны"
            } catch {
                guard let self, !Self.isCancellation(error) else { return }
                self.showError(error)
            }
            self?.isRevokingOtherSessions = false
            self?.revokeOtherSessionsTask = nil
        }
    }

    public func loadPrivacy() {
        let id = replace(&privacyGeneration, cancelling: &privacyTask)
        // Never retain an older permissive-looking snapshot while the
        // authoritative response is incomplete, malformed, or being reloaded.
        privacy = nil
        privacyPhase = .loading
        let api = api
        privacyTask = Task { [weak self] in
            do {
                let value = try await api.loadPrivacy()
                guard let self, self.isCurrent(id, generation: self.privacyGeneration)
                else { return }
                self.privacy = value
                self.privacyPhase = .loaded
            } catch {
                guard let self,
                      self.isCurrent(id, generation: self.privacyGeneration),
                      !Self.isCancellation(error)
                else { return }
                self.privacy = nil
                self.privacyPhase = .failed(message: Self.message(for: error))
            }
            if let self, self.privacyGeneration == id { self.privacyTask = nil }
        }
    }

    public func updatePrivacy(_ change: PrivacyChange) {
        guard privacyPhase == .loaded,
              !isPrivacyMutationRunning,
              privacy != nil
        else { return }
        isPrivacyMutationRunning = true
        errorMessage = nil
        let api = api
        privacyMutationTask = Task { [weak self] in
            do {
                try await api.updatePrivacy(change)
                guard let self else { return }
                self.apply(change)
                self.noticeMessage = change == .reset
                    ? "Настройки приватности сброшены" : "Настройка сохранена"
            } catch {
                guard let self, !Self.isCancellation(error) else { return }
                self.showError(error)
            }
            self?.isPrivacyMutationRunning = false
            self?.privacyMutationTask = nil
        }
    }

    public func loadBlockedUsers() {
        let id = replace(&blockedGeneration, cancelling: &blockedTask)
        blockedUsersPhase = .loading
        let api = api
        blockedTask = Task { [weak self] in
            do {
                let values = try await api.loadBlockedUsers()
                guard let self, self.isCurrent(id, generation: self.blockedGeneration)
                else { return }
                self.blockedUsers = values
                self.blockedUsersPhase = .loaded
            } catch {
                guard let self,
                      self.isCurrent(id, generation: self.blockedGeneration),
                      !Self.isCancellation(error)
                else { return }
                self.blockedUsersPhase = .failed(message: Self.message(for: error))
            }
            if let self, self.blockedGeneration == id { self.blockedTask = nil }
        }
    }

    public func unblockUser(_ user: UserProfile) {
        let rawID = user.userID.rawValue
        guard !unblockingUserIDs.contains(rawID) else { return }
        unblockingUserIDs.insert(rawID)
        let api = api
        blockedMutationTasks[rawID] = Task { [weak self] in
            do {
                try await api.unblockUser(rawID)
                guard let self else { return }
                self.blockedUsers.removeAll { $0.userID == user.userID }
                self.noticeMessage = "Пользователь разблокирован"
            } catch {
                guard let self, !Self.isCancellation(error) else { return }
                self.showError(error)
            }
            self?.unblockingUserIDs.remove(rawID)
            self?.blockedMutationTasks[rawID] = nil
        }
    }

    public func loadPreferences() {
        guard let accountID = profile?.userID else { return }
        let id = replace(&preferenceGeneration, cancelling: &preferenceTask)
        preferencesPhase = .loading
        let preferences = preferences
        preferenceTask = Task { [weak self] in
            do {
                let value = try await preferences.load(accountID: accountID)
                guard let self,
                      self.isCurrent(id, generation: self.preferenceGeneration)
                else { return }
                self.localPreferences = value
                self.preferencesPhase = .loaded
                self.onAppearanceChanged(value.appearance)
                self.onLanguageChanged(value.language)
            } catch {
                guard let self,
                      self.isCurrent(id, generation: self.preferenceGeneration),
                      !Self.isCancellation(error)
                else { return }
                self.preferencesPhase = .failed(message: Self.message(for: error))
            }
            if let self, self.preferenceGeneration == id {
                self.preferenceTask = nil
            }
        }
    }

    public func setAppearance(_ appearance: ProfileAppearance) {
        guard let accountID = profile?.userID,
              appearance != localPreferences.appearance,
              !isPreferenceMutationRunning
        else { return }
        isPreferenceMutationRunning = true
        errorMessage = nil
        let preferences = preferences
        preferenceMutationTask = Task { [weak self] in
            do {
                try await preferences.saveAppearance(
                    appearance,
                    accountID: accountID
                )
                guard let self else { return }
                self.localPreferences.appearance = appearance
                self.onAppearanceChanged(appearance)
            } catch {
                guard let self, !Self.isCancellation(error) else { return }
                self.showError(error)
            }
            self?.isPreferenceMutationRunning = false
            self?.preferenceMutationTask = nil
        }
    }

    public func setLanguage(_ language: ProfileLanguage) {
        guard let accountID = profile?.userID,
              language != localPreferences.language,
              !isPreferenceMutationRunning
        else { return }
        isPreferenceMutationRunning = true
        errorMessage = nil
        let preferences = preferences
        preferenceMutationTask = Task { [weak self] in
            do {
                try await preferences.saveLanguage(language, accountID: accountID)
                guard let self else { return }
                self.localPreferences.language = language
                self.onLanguageChanged(language)
            } catch {
                guard let self, !Self.isCancellation(error) else { return }
                self.showError(error)
            }
            self?.isPreferenceMutationRunning = false
            self?.preferenceMutationTask = nil
        }
    }

    public func loadDataSnapshot() {
        guard let accountID = profile?.userID else {
            dataPhase = .failed(message: "Сначала загрузите профиль")
            return
        }
        let id = replace(&dataGeneration, cancelling: &dataTask)
        dataPhase = .loading
        let dataManager = dataManager
        dataTask = Task { [weak self] in
            do {
                let snapshot = try await dataManager.snapshot(accountID: accountID)
                guard let self, self.isCurrent(id, generation: self.dataGeneration)
                else { return }
                self.dataSnapshot = snapshot
                self.dataPhase = .loaded
            } catch {
                guard let self,
                      self.isCurrent(id, generation: self.dataGeneration),
                      !Self.isCancellation(error)
                else { return }
                self.dataSnapshot = nil
                self.dataPhase = .failed(message: Self.message(for: error))
            }
            if let self, self.dataGeneration == id { self.dataTask = nil }
        }
    }

    public func clearData(_ category: ProfileDataCategory) {
        guard let accountID = profile?.userID,
              !clearingDataCategories.contains(category),
              !isClearingAllData,
              dataSnapshot?.items.first(where: { $0.category == category })?
                .canClear == true
        else { return }
        clearingDataCategories.insert(category)
        let dataManager = dataManager
        dataMutationTasks[category] = Task { [weak self] in
            do {
                try await dataManager.clear(category, accountID: accountID)
                guard let self else { return }
                self.noticeMessage = "Данные очищены"
                self.loadDataSnapshot()
            } catch {
                guard let self, !Self.isCancellation(error) else { return }
                self.showError(error)
            }
            self?.clearingDataCategories.remove(category)
            self?.dataMutationTasks[category] = nil
        }
    }

    public func clearAllData() {
        guard let accountID = profile?.userID,
              dataSnapshot != nil,
              !isClearingAllData,
              clearingDataCategories.isEmpty
        else { return }
        isClearingAllData = true
        let dataManager = dataManager
        clearAllDataTask = Task { [weak self] in
            do {
                try await dataManager.clearAll(accountID: accountID)
                guard let self else { return }
                self.noticeMessage = "Все очищаемые данные удалены"
                self.loadDataSnapshot()
            } catch {
                guard let self, !Self.isCancellation(error) else { return }
                self.showError(error)
            }
            self?.isClearingAllData = false
            self?.clearAllDataTask = nil
        }
    }

    public func clearMessages() {
        noticeMessage = nil
        errorMessage = nil
    }

    public func presentLocalError(_ message: String) {
        noticeMessage = nil
        errorMessage = message
    }

    #if DEBUG
    /// Installs deterministic data exclusively for simulator screenshots and
    /// UI tests. Production builds never compile this path and therefore can
    /// never replace an unavailable backend response with fixture data.
    public func activateDevelopmentPreview(profile value: UserProfile) {
        cancel()
        acceptProfile(value, replaceDrafts: true)
        profilePhase = .loaded
        profilePhotos = []
        photoPhase = .loaded
        sessions = [
            ActiveSession(
                id: "nexus-preview-current-session",
                deviceName: "iPhone 17 Pro",
                deviceType: "ios",
                ipAddress: "192.0.2.1",
                userAgent: "Nexus iOS Preview",
                createdAt: Date(timeIntervalSince1970: 1_752_883_200),
                lastActiveAt: Date(timeIntervalSince1970: 1_752_969_600),
                hasPushToken: true,
                notificationStatus: .enabled,
                isCurrent: true
            )
        ]
        sessionsPhase = .loaded
        privacy = PrivacySettings(
            lastSeen: .contacts,
            profilePhoto: .everyone,
            bio: .contacts,
            status: .everyone,
            calls: .contacts,
            groups: .contacts,
            readReceipts: .everyone,
            blockUnknown: false,
            hideMyOnline: false
        )
        privacyPhase = .loaded
        blockedUsers = []
        blockedUsersPhase = .loaded
        preferencesPhase = .loaded
        dataSnapshot = ProfileDataSnapshot(items: [
            ProfileDataItem(
                category: .messageCache,
                byteCount: 18_874_368,
                canClear: true
            ),
            ProfileDataItem(
                category: .chatCache,
                byteCount: 6_291_456,
                canClear: true
            ),
            ProfileDataItem(
                category: .temporaryFiles,
                byteCount: 3_145_728,
                canClear: true
            ),
            ProfileDataItem(
                category: .documentsAndMedia,
                byteCount: 117_440_512,
                canClear: true
            ),
        ])
        dataPhase = .loaded
        qrCode = ProfileQRCode(value: "https://nexus-corp.ru/u/nexus")
        qrCodePhase = .loaded
        entitlements = ProfileEntitlements(
            plan: .plus,
            provider: "app_store",
            productID: "nexus.plus.monthly",
            expiresAt: Date(timeIntervalSince1970: 1_785_542_400),
            maximumFileSizeBytes: 4_294_967_296,
            maximumBioLength: 500,
            enabledCapabilities: ["animated_avatar", "hidden_chats"]
        )
        entitlementsPhase = .loaded
        billingProducts = []
        billingPhase = .loaded
        appLockState = ProfileAppLockState(isEnabled: false, pinLength: 6)
        appLockPhase = .loaded
        noticeMessage = nil
        errorMessage = nil
    }
    #endif

    public func cancel() {
        profileGeneration = UUID()
        photoGeneration = UUID()
        sessionGeneration = UUID()
        privacyGeneration = UUID()
        blockedGeneration = UUID()
        preferenceGeneration = UUID()
        dataGeneration = UUID()
        mutationGeneration = UUID()
        qrCodeGeneration = UUID()
        entitlementsGeneration = UUID()
        billingGeneration = UUID()
        appLockGeneration = UUID()
        profileTask?.cancel()
        photoTask?.cancel()
        sessionTask?.cancel()
        privacyTask?.cancel()
        blockedTask?.cancel()
        preferenceTask?.cancel()
        dataTask?.cancel()
        mutationTask?.cancel()
        for task in sessionMutationTasks.values { task.cancel() }
        revokeOtherSessionsTask?.cancel()
        privacyMutationTask?.cancel()
        for task in blockedMutationTasks.values { task.cancel() }
        preferenceMutationTask?.cancel()
        for task in dataMutationTasks.values { task.cancel() }
        clearAllDataTask?.cancel()
        qrCodeTask?.cancel()
        entitlementsTask?.cancel()
        billingTask?.cancel()
        checkoutTask?.cancel()
        appLockTask?.cancel()
        appLockMutationTask?.cancel()
        profileTask = nil
        photoTask = nil
        sessionTask = nil
        privacyTask = nil
        blockedTask = nil
        preferenceTask = nil
        dataTask = nil
        mutationTask = nil
        sessionMutationTasks.removeAll()
        revokeOtherSessionsTask = nil
        privacyMutationTask = nil
        blockedMutationTasks.removeAll()
        preferenceMutationTask = nil
        dataMutationTasks.removeAll()
        clearAllDataTask = nil
        qrCodeTask = nil
        entitlementsTask = nil
        billingTask = nil
        checkoutTask = nil
        appLockTask = nil
        appLockMutationTask = nil
        isProfileMutationRunning = false
        revokingSessionIDs.removeAll()
        unblockingUserIDs.removeAll()
        isRevokingOtherSessions = false
        isPrivacyMutationRunning = false
        isPreferenceMutationRunning = false
        clearingDataCategories.removeAll()
        isClearingAllData = false
        isCreatingCheckout = false
        isAppLockMutationRunning = false
        checkoutURL = nil
    }

    public func waitForProfileOperation() async { await profileTask?.value }
    public func waitForPhotoOperation() async { await photoTask?.value }
    public func waitForSessionOperation() async { await sessionTask?.value }
    public func waitForPrivacyOperation() async { await privacyTask?.value }
    public func waitForBlockedUsersOperation() async { await blockedTask?.value }
    public func waitForDataOperation() async { await dataTask?.value }
    public func waitForMutation() async { await mutationTask?.value }
    public func waitForQRCodeOperation() async { await qrCodeTask?.value }
    public func waitForEntitlementsOperation() async { await entitlementsTask?.value }
    public func waitForBillingOperation() async { await billingTask?.value }
    public func waitForAppLockOperation() async { await appLockTask?.value }

    /// Reloads every server-owned profile projection used by the profile
    /// surface and succeeds only if neither exact request was superseded.
    public func reconcileProfileAuthoritatively() async -> Bool {
        loadProfile()
        let expectedProfileGeneration = profileGeneration
        let expectedProfileTask = profileTask
        loadProfilePhotos()
        let expectedPhotoGeneration = photoGeneration
        let expectedPhotoTask = photoTask

        await expectedProfileTask?.value
        await expectedPhotoTask?.value
        return !Task.isCancelled
            && profileGeneration == expectedProfileGeneration
            && photoGeneration == expectedPhotoGeneration
            && profilePhase == .loaded
            && photoPhase == .loaded
    }

    public func reconcileSessionsAuthoritatively() async -> Bool {
        loadSessions()
        let expectedGeneration = sessionGeneration
        let expectedTask = sessionTask
        await expectedTask?.value
        return !Task.isCancelled
            && sessionGeneration == expectedGeneration
            && sessionsPhase == .loaded
    }

    /// The realtime `settings` projection spans privacy, app-lock and blocked
    /// users in this store. All three exact remote operations must complete.
    public func reconcileSettingsAuthoritatively() async -> Bool {
        loadPrivacy()
        let expectedPrivacyGeneration = privacyGeneration
        let expectedPrivacyTask = privacyTask
        loadAppLockState()
        let expectedAppLockGeneration = appLockGeneration
        let expectedAppLockTask = appLockTask
        loadBlockedUsers()
        let expectedBlockedGeneration = blockedGeneration
        let expectedBlockedTask = blockedTask

        await expectedPrivacyTask?.value
        await expectedAppLockTask?.value
        await expectedBlockedTask?.value
        return !Task.isCancelled
            && privacyGeneration == expectedPrivacyGeneration
            && appLockGeneration == expectedAppLockGeneration
            && blockedGeneration == expectedBlockedGeneration
            && privacyPhase == .loaded
            && appLockPhase == .loaded
            && blockedUsersPhase == .loaded
    }

    private func performProfileMutation(
        successNotice: String,
        operation: @escaping @Sendable (any ProfileRemoteAPI) async throws
            -> UserProfile
    ) {
        guard !isProfileMutationRunning else { return }
        let id = replace(&mutationGeneration, cancelling: &mutationTask)
        isProfileMutationRunning = true
        errorMessage = nil
        noticeMessage = nil
        let api = api
        mutationTask = Task { [weak self] in
            do {
                let value = try await operation(api)
                guard let self,
                      self.isCurrent(id, generation: self.mutationGeneration)
                else { return }
                self.acceptProfile(value, replaceDrafts: true)
                self.noticeMessage = successNotice
            } catch {
                guard let self,
                      self.isCurrent(id, generation: self.mutationGeneration),
                      !Self.isCancellation(error)
                else { return }
                self.showError(error)
            }
            if let self, self.mutationGeneration == id {
                self.isProfileMutationRunning = false
                self.mutationTask = nil
            }
        }
    }

    private func performAppLockMutation(
        successNotice: String,
        operation: @escaping @Sendable (any ProfileRemoteAPI) async throws
            -> ProfileAppLockState
    ) {
        guard !isAppLockMutationRunning else { return }
        appLockMutationTask?.cancel()
        isAppLockMutationRunning = true
        errorMessage = nil
        noticeMessage = nil
        let api = api
        appLockMutationTask = Task { [weak self] in
            do {
                let state = try await operation(api)
                guard !Task.isCancelled else { return }
                self?.appLockState = state
                self?.appLockPhase = .loaded
                self?.noticeMessage = successNotice
            } catch {
                guard let self, !Self.isCancellation(error) else { return }
                self.showError(error)
            }
            self?.isAppLockMutationRunning = false
            self?.appLockMutationTask = nil
        }
    }

    private func acceptProfile(_ value: UserProfile, replaceDrafts: Bool) {
        profile = value
        if replaceDrafts {
            usernameDraft = value.username
            displayNameDraft = value.displayName
            bioDraft = value.bio ?? ""
            statusDraft = value.status ?? ""
        }
    }

    private func apply(_ change: PrivacyChange) {
        guard var value = privacy else { return }
        switch change {
        case let .visibility(category, visibility):
            value[category] = visibility
        case let .blockUnknown(enabled):
            value.blockUnknown = enabled
        case let .hideMyOnline(enabled):
            value.hideMyOnline = enabled
        case .reset:
            value = .legacyDefaults
        }
        privacy = value
    }

    private func showError(_ error: Error) {
        errorMessage = Self.message(for: error)
    }

    private func replace(
        _ generation: inout UUID,
        cancelling task: inout Task<Void, Never>?
    ) -> UUID {
        task?.cancel()
        let id = UUID()
        generation = id
        return id
    }

    private func isCurrent(_ id: UUID, generation: UUID) -> Bool {
        !Task.isCancelled && id == generation
    }

    private static func message(for error: Error) -> String {
        (error as? LocalizedError)?.errorDescription
            ?? "Не удалось выполнить операцию"
    }

    private static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        return (error as? NexusError) == .cancelled
    }
}
