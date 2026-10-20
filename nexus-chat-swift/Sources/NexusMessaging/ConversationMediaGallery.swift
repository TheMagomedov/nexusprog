import NexusDesignSystem
import NexusDomain
import SwiftUI

enum ConversationMediaGalleryPolicy {
    static func visibleAttachments(_ attachments: [MediaAttachment]) -> [MediaAttachment] {
        var seen: Set<AssetID> = []
        return attachments.filter {
            NexusMediaViewerPolicy.ordinary(attachment: $0).canOpen
                && seen.insert($0.assetID).inserted
        }
    }

    static func loadedIDs(_ ids: [AssetID], selected: AssetID) -> Set<AssetID> {
        guard let index = ids.firstIndex(of: selected) else { return [] }
        return Set(ids[max(0, index - 1)...min(ids.count - 1, index + 1)])
    }
}

/// Owns only paging. The caller supplies its existing protected-resource
/// viewer and receives isCurrent to pause video/audio on a page change.
/// No URL resolution, export permission or playback policy is bypassed here.
struct ConversationMediaGallery<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let attachments: [MediaAttachment]
    @Binding var selection: AssetID
    let copy: (String, String) -> String
    @ViewBuilder let content: (MediaAttachment, Bool) -> Content

    private var items: [MediaAttachment] { ConversationMediaGalleryPolicy.visibleAttachments(attachments) }
    private var ids: [AssetID] { items.map(\.assetID) }
    private var currentIndex: Int { ids.firstIndex(of: selection) ?? 0 }

    var body: some View {
        Group {
            if items.isEmpty {
                ContentUnavailableView(copy("Медиа недоступно", "Media unavailable"), systemImage: "photo")
            } else {
                pages
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        if items.count > 1 { pageControls }
                    }
            }
        }
        .background(.black)
        .onChange(of: ids, initial: true) { _, values in
            guard !values.contains(selection), let first = values.first else { return }
            selection = first
        }
        .accessibilityIdentifier("conversation-media-gallery")
    }

    @ViewBuilder private var pages: some View {
#if os(iOS)
        TabView(selection: $selection) {
            ForEach(items) { item in
                Group {
                    if ConversationMediaGalleryPolicy.loadedIDs(ids, selected: selection).contains(item.assetID) {
                        content(item, item.assetID == selection)
                    } else {
                        Color.black
                    }
                }
                .tag(item.assetID)
                .accessibilityHidden(item.assetID != selection)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
#else
        if let item = items.first(where: { $0.assetID == selection }) ?? items.first {
            content(item, true)
        }
#endif
    }

    private var pageControls: some View {
        HStack(spacing: 16) {
            Button { move(by: -1) } label: {
                Image(systemName: "chevron.left").font(.system(size: 18, weight: .medium))
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .disabled(currentIndex == 0)
            .accessibilityLabel(copy("Предыдущее медиа", "Previous media"))
            .accessibilityIdentifier("conversation-media-previous")
            Text(copy("\(currentIndex + 1) из \(items.count)", "\(currentIndex + 1) of \(items.count)"))
                .font(.subheadline.monospacedDigit()).accessibilityIdentifier("conversation-media-page")
            Button { move(by: 1) } label: {
                Image(systemName: "chevron.right").font(.system(size: 18, weight: .medium))
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .disabled(currentIndex >= items.count - 1)
            .accessibilityLabel(copy("Следующее медиа", "Next media"))
            .accessibilityIdentifier("conversation-media-next")
        }
        .foregroundStyle(.white).buttonStyle(.plain)
        .padding(.horizontal, 12).background(.ultraThinMaterial, in: Capsule())
        .padding(.bottom, 6).frame(maxWidth: .infinity)
    }

    private func move(by step: Int) {
        let next = currentIndex + step
        guard items.indices.contains(next) else { return }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { selection = items[next].assetID }
    }
}
