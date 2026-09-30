import Foundation
import NexusCore
import Observation

@MainActor
@Observable
public final class NotificationSettingsStore {
    public private(set) var settings: NotificationSettings = .allEnabled
    public private(set) var phase: NotificationSettingsPhase = .idle
    public private(set) var source: NotificationSettingsSource = .defaults
    public private(set) var isSaving = false
    public private(set) var warningMessage: String?
    public private(set) var errorMessage: String?
    public private(set) var noticeMessage: String?

    @ObservationIgnored private let repository: NotificationSettingsRepository
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var loadGeneration = UUID()
    @ObservationIgnored private var saveGeneration = UUID()
    @ObservationIgnored private var rollbackSettings: NotificationSettings?

    public init(repository: NotificationSettingsRepository) {
        self.repository = repository
    }

    deinit {
        loadTask?.cancel()
        saveTask?.cancel()
    }

    public var canEdit: Bool { phase == .loaded && !isSaving }

    public func load() {
        guard loadTask == nil, !isSaving else { return }
        let id = UUID()
        loadGeneration = id
        phase = .loading
        warningMessage = nil
        errorMessage = nil
        noticeMessage = nil
        let repository = repository
        loadTask = Task { [weak self] in
            do {
                let result = try await repository.load()
                guard let self,
                      !Task.isCancelled,
                      self.loadGeneration == id
                else { return }
                self.settings = result.settings
                self.source = result.source
                self.warningMessage = result.warning
                self.phase = .loaded
            } catch {
                guard let self,
                      !Task.isCancelled,
                      self.loadGeneration == id,
                      !Self.isCancellation(error)
                else { return }
                self.phase = .loaded
                self.errorMessage = Self.message(for: error)
            }
            if let self, self.loadGeneration == id { self.loadTask = nil }
        }
    }

    public func retry() {
        guard !isSaving else { return }
        loadTask?.cancel()
        loadTask = nil
        load()
    }

    /// Cache/default fallback remains useful for rendering, but cannot prove
    /// that a durable realtime invalidation was reconciled.
    public func reconcileAuthoritatively() async -> Bool {
        guard !isSaving else { return false }
        retry()
        let expectedGeneration = loadGeneration
        let expectedTask = loadTask
        guard expectedTask != nil else { return false }
        await expectedTask?.value
        return !Task.isCancelled
            && loadGeneration == expectedGeneration
            && phase == .loaded
            && source == .remote
            && warningMessage == nil
            && errorMessage == nil
    }

    public func setMasterEnabled(_ enabled: Bool) {
        persist(enabled ? .allEnabled : .allDisabled)
    }

    public func set(
        _ category: NotificationCategory,
        enabled: Bool
    ) {
        persist(settings.setting(category, enabled: enabled))
    }

    public func clearMessages() {
        warningMessage = nil
        errorMessage = nil
        noticeMessage = nil
    }

    /// Invalidates in-flight work when the owning account/session disappears.
    /// A cancelled optimistic mutation is rolled back locally.
    public func cancel() {
        loadGeneration = UUID()
        saveGeneration = UUID()
        loadTask?.cancel()
        saveTask?.cancel()
        loadTask = nil
        saveTask = nil
        if let rollbackSettings { settings = rollbackSettings }
        rollbackSettings = nil
        isSaving = false
        if phase == .loading { phase = .idle }
    }

    public func beginCancellationBarrier() -> Task<Void, Never> {
        let tasks = [loadTask, saveTask].compactMap { $0 }
        cancel()
        return Task {
            for task in tasks { await task.value }
        }
    }

    public func waitForCurrentOperation() async {
        let load = loadTask
        let save = saveTask
        await load?.value
        await save?.value
    }

    private func persist(_ requested: NotificationSettings) {
        guard canEdit, requested != settings else { return }
        let previous = settings
        let id = UUID()
        saveGeneration = id
        rollbackSettings = previous
        settings = requested
        isSaving = true
        warningMessage = nil
        errorMessage = nil
        noticeMessage = nil
        let repository = repository
        saveTask = Task { [weak self] in
            do {
                let confirmed = try await repository.save(requested)
                guard let self,
                      !Task.isCancelled,
                      self.saveGeneration == id
                else { return }
                self.settings = confirmed
                self.source = .remote
                self.rollbackSettings = nil
                self.noticeMessage = "Настройки уведомлений сохранены"
            } catch {
                guard let self,
                      !Task.isCancelled,
                      self.saveGeneration == id,
                      !Self.isCancellation(error)
                else { return }
                self.settings = previous
                self.rollbackSettings = nil
                self.errorMessage = Self.message(for: error)
            }
            if let self, self.saveGeneration == id {
                self.isSaving = false
                self.saveTask = nil
            }
        }
    }

    private static func message(for error: Error) -> String {
        let unknownCode: NexusUserFacingErrorCode
        switch error {
        case NotificationSettingsRemoteError.malformedResponse:
            unknownCode = .invalidResponse
        case NotificationSettingsRemoteError.responseTooLarge:
            unknownCode = .payloadTooLarge
        default:
            unknownCode = .generic
        }
        return NexusUserFacingError.message(
            for: error,
            unknownCode: unknownCode
        ) ?? "Не удалось сохранить настройки уведомлений"
    }

    private static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        return (error as? NexusError) == .cancelled
    }
}
