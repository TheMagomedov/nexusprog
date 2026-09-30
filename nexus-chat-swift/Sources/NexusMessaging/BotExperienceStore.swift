import Foundation
import NexusCore
import Observation

public enum BotActionExecutionState: Equatable, Sendable {
    case idle
    case running(actionID: String)
    case accepted(actionID: String, receipt: BotActionReceipt)
    case unavailable(actionID: String, message: String)
}

@MainActor
@Observable
public final class BotExperienceStore {
    public let presentation: BotPresentation
    public private(set) var actionState: BotActionExecutionState = .idle
    public private(set) var presentedApplication:
        BotWebApplicationDescriptor?

    @ObservationIgnored
    private let service: any BotExperienceService
    @ObservationIgnored
    private var actionTask: Task<Void, Never>?

    public init(
        presentation: BotPresentation,
        service: any BotExperienceService = ProductionBotExperienceService()
    ) {
        self.presentation = presentation
        self.service = service
    }

    deinit { actionTask?.cancel() }

    public func start() {
        execute(
            BotAction(
                id: "start",
                title: "Start",
                intent: .start
            )
        )
    }

    public func execute(_ action: BotAction) {
        if case .running = actionState { return }
        actionTask?.cancel()
        actionState = .running(actionID: action.id)
        let service = service
        let chatID = presentation.chatID
        actionTask = Task { [weak self] in
            do {
                switch action.intent {
                case .start:
                    let receipt = try await service.startBot(chatID: chatID)
                    try Task.checkCancellation()
                    self?.actionState = .accepted(
                        actionID: action.id,
                        receipt: receipt
                    )
                case .command:
                    let receipt = try await service.perform(
                        action: action,
                        chatID: chatID
                    )
                    try Task.checkCancellation()
                    self?.actionState = .accepted(
                        actionID: action.id,
                        receipt: receipt
                    )
                case let .webApplication(applicationID):
                    let application = try await service.fetchApplication(
                        applicationID: applicationID,
                        chatID: chatID,
                        style: .browser
                    )
                    try BotWebSecurityPolicy.validate(application)
                    try Task.checkCancellation()
                    self?.presentedApplication = application
                    self?.actionState = .idle
                case let .miniApplication(applicationID):
                    let application = try await service.fetchApplication(
                        applicationID: applicationID,
                        chatID: chatID,
                        style: .miniApplication
                    )
                    try BotWebSecurityPolicy.validate(application)
                    try Task.checkCancellation()
                    self?.presentedApplication = application
                    self?.actionState = .idle
                }
            } catch is CancellationError {
                self?.actionState = .idle
            } catch {
                guard let message = Self.userFacingMessage(for: error) else {
                    self?.actionState = .idle
                    return
                }
                self?.actionState = .unavailable(
                    actionID: action.id,
                    message: message
                )
            }
        }
    }

    public func presentProfileActionUnavailable(actionID: String) {
        guard let message = Self.userFacingMessage(
            for: BotExperienceError.unavailable(.profileAction)
        ) else { return }
        actionState = .unavailable(
            actionID: actionID,
            message: message
        )
    }

    public func dismissApplication() {
        presentedApplication = nil
    }

    public func dismissStatus() {
        actionState = .idle
    }

    public func cancel() {
        actionTask?.cancel()
        actionTask = nil
        actionState = .idle
    }

    nonisolated static func userFacingMessage(
        for error: any Error
    ) -> String? {
        let unknownCode: NexusUserFacingErrorCode
        if let botError = error as? BotExperienceError {
            switch botError {
            case .unavailable:
                unknownCode = .serviceUnavailable
            case .invalidApplicationURL,
                 .disallowedApplicationHost,
                 .blockedNavigation:
                unknownCode = .permissionDenied
            case .malformedPresentation:
                unknownCode = .invalidResponse
            }
        } else {
            unknownCode = .generic
        }
        return NexusUserFacingError.message(
            for: error,
            unknownCode: unknownCode
        )
    }
}
