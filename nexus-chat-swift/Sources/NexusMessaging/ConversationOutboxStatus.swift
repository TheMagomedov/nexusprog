import NexusDesignSystem
import SwiftUI

/// Describes local transport work only; none of these states claims delivery.
enum ConversationOutboxNotice: Equatable {
    case hidden
    case offline(queued: Int)
    case queued(Int)
    case submitting(Int)
    case failed(Int)

    static func resolve(
        connectivity: MessagingConnectivity,
        outbox: MessagingOutboxState
    ) -> Self {
        if connectivity == .offline { return .offline(queued: outbox.queued) }
        if outbox.submitting > 0 { return .submitting(outbox.submitting) }
        if outbox.queued > 0 { return .queued(outbox.queued) }
        if outbox.failed > 0 { return .failed(outbox.failed) }
        return .hidden
    }
}

struct ConversationOutboxStatus: View {
    let notice: ConversationOutboxNotice
    let copy: (String, String) -> String

    var body: some View {
        if notice != .hidden {
            Label(title, systemImage: systemImage)
                .font(.caption.weight(.medium))
                .foregroundStyle(NexusColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("conversation-outbox-status")
        }
    }

    private var title: String {
        switch notice {
        case .hidden: ""
        case let .offline(queued) where queued > 0:
            copy("Нет соединения · в очереди: \(queued.formatted())",
                 "Offline · queued: \(queued.formatted())")
        case .offline:
            copy("Нет соединения", "Offline")
        case let .queued(count):
            copy("В очереди: \(count.formatted())", "Queued: \(count.formatted())")
        case let .submitting(count):
            copy("Отправка: \(count.formatted())", "Sending: \(count.formatted())")
        case let .failed(count):
            copy("Не отправлено: \(count.formatted())", "Not sent: \(count.formatted())")
        }
    }

    private var systemImage: String {
        switch notice {
        case .hidden: ""
        case .offline: "wifi.slash"
        case .queued: "clock"
        case .submitting: "arrow.up.circle"
        case .failed: "exclamationmark.circle"
        }
    }
}
