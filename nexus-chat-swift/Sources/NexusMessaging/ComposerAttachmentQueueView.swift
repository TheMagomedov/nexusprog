import NexusDesignSystem
import SwiftUI

struct ComposerAttachmentQueueView: View {
    let attachments: [PendingFileAttachment]
    let isEnabled: Bool
    let copy: (String, String) -> String
    let inspect: (PendingFileAttachment) -> Void
    let move: (Int, Int) -> Void
    let remove: (Int) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(copy("\(attachments.count) вложений · отдельными сообщениями",
                      "\(attachments.count) attachments · separate messages"))
                .font(.caption).foregroundStyle(.secondary)
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(Array(attachments.enumerated()), id: \.element.id) { index, attachment in
                        Button { inspect(attachment) } label: {
                            HStack(spacing: 5) {
                                Text("\(index + 1)").font(.caption.bold().monospacedDigit())
                                Image(systemName: attachment.kind == .photo ? "photo" : "doc")
                                Text(attachment.fileName).lineLimit(1).frame(maxWidth: 110)
                            }
                            .font(.caption).padding(10)
                            .frame(minHeight: NexusControlMetric.minimumTouch)
                            .background(.regularMaterial, in: Capsule())
                        }
                        .buttonStyle(NexusLiquidPressStyle())
                        .contextMenu {
                            if index > 0 {
                                Button(copy("Переместить раньше", "Move earlier"), systemImage: "arrow.left") {
                                    move(index, index - 1)
                                }
                            }
                            if index + 1 < attachments.count {
                                Button(copy("Переместить позже", "Move later"), systemImage: "arrow.right") {
                                    move(index, index + 1)
                                }
                            }
                            Button(copy("Убрать", "Remove"), systemImage: "xmark", role: .destructive) { remove(index) }
                        }
                        .accessibilityLabel(copy("Вложение \(index + 1): ", "Attachment \(index + 1): ") + attachment.fileName)
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
        .disabled(!isEnabled)
        .accessibilityIdentifier("composer-attachment-queue")
    }
}
