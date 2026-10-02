import NexusDesignSystem
import SwiftUI

/// A separate reading surface preserves the entire photo. Scrolling cards keep
/// their cropped preview, while this view uses bounded 1,600-pixel thumbnails.
struct FeedMediaViewerView: View {
    @Environment(\.locale) private var locale
    private var copy: FeedCommentCopy { FeedCommentCopy(locale: locale) }
    @Environment(\.dismiss) private var dismiss
    let store: NexusFeedStore
    let media: [FeedMedia]
    let title: String
    let caption: String
    @State private var selectedID: String?

    init(store: NexusFeedStore, media: [FeedMedia], initialMediaID: String, title: String, caption: String) {
        self.store = store
        self.media = media
        self.title = title
        self.caption = caption
        _selectedID = State(initialValue: initialMediaID)
    }

    private var selectedIndex: Int {
        media.firstIndex { $0.id == selectedID } ?? 0
    }

    var body: some View {
        NavigationStack {
            ZStack {
                NexusFormBackground()
                GeometryReader { viewport in
                    VStack(spacing: 12) {
                        photoPages
                        if media.count > 1 { pageControls }
                        if !title.isEmpty || !caption.isEmpty {
                            photoCaption.frame(maxHeight: min(160, viewport.size.height * 0.28))
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .navigationTitle(copy.text("Фотография", "Photo"))
            .feedInlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(copy.text("Закрыть", "Close")) { dismiss() }
                        .accessibilityIdentifier("feed-photo-close")
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("feed-photo-viewer")
        }
        .presentationDetents([.large])
    }

    private var photoPages: some View {
        GeometryReader { geometry in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(Array(media.enumerated()), id: \.element.id) { index, item in
                        FeedMediaTileView(store: store, media: item, contentMode: .fit, maximumPixelSize: 1_600)
                            .frame(width: geometry.size.width, height: geometry.size.height)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(copy.text("Фотография \(index + 1) из \(media.count)", "Photo \(index + 1) of \(media.count)"))
                            .accessibilityAddTraits(.isImage)
                            .accessibilityIdentifier("feed-photo-page-\(item.id)")
                            .id(item.id)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $selectedID, anchor: .center)
            .scrollIndicators(.hidden)
            .accessibilityIdentifier("feed-photo-pages")
        }
    }

    private var pageControls: some View {
        HStack(spacing: 16) {
            FeedIconButton(title: copy.text("Предыдущая фотография", "Previous photo"), symbol: "chevron.left", identifier: "feed-photo-previous") {
                moveSelection(by: -1)
            }
            .disabled(selectedIndex == 0)
            Text(copy.text("\(selectedIndex + 1) из \(media.count)", "\(selectedIndex + 1) of \(media.count)"))
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("feed-photo-position")
            FeedIconButton(title: copy.text("Следующая фотография", "Next photo"), symbol: "chevron.right", identifier: "feed-photo-next") {
                moveSelection(by: 1)
            }
            .disabled(selectedIndex >= media.count - 1)
        }
    }

    private var photoCaption: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                if !title.isEmpty { Text(title).font(.headline) }
                if !caption.isEmpty { Text(caption).font(.body) }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
            .padding(.vertical, 4)
        }
        .accessibilityLabel(copy.text("Подпись к фотографии", "Photo caption"))
        .accessibilityIdentifier("feed-photo-caption")
    }

    private func moveSelection(by offset: Int) {
        let index = selectedIndex + offset
        guard media.indices.contains(index) else { return }
        selectedID = media[index].id
    }
}
