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
    @State private var isZoomed = false
    @State private var resetZoom = UUID()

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
                FeedFormBackground()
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
            .navigationTitle(copy.text("Вложения", "Attachments"))
            .feedInlineTitle()
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    if isZoomed {
                        Button(copy.text("Сбросить масштаб", "Reset zoom"), systemImage: "arrow.down.right.and.arrow.up.left") { resetZoom = UUID() }
                    }
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button(copy.text("Закрыть", "Close")) { dismiss() }
                        .accessibilityIdentifier("feed-photo-close")
                }
            }
            .onChange(of: selectedID) { _, _ in isZoomed = false; resetZoom = UUID() }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("feed-photo-viewer")
        }
        .presentationDetents([.large])
        .interactiveDismissDisabled(isZoomed)
    }

    private var photoPages: some View {
        GeometryReader { geometry in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(Array(media.enumerated()), id: \.element.id) { index, item in
                        Group {
                            if item.kind == .video {
                                FeedLocalVideoView(store: store, media: item, isActive: item.id == selectedID)
                            } else if item.kind == .audio {
                                FeedPostAudioView(store: store, media: item)
                            } else {
                                FeedZoomablePhoto(store: store, media: item, isZoomed: $isZoomed, reset: resetZoom)
                                    .accessibilityLabel(copy.text("Фотография \(index + 1) из \(media.count)", "Photo \(index + 1) of \(media.count)"))
                                    .accessibilityAddTraits(.isImage)
                            }
                        }
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .accessibilityIdentifier("feed-photo-page-\(item.id)")
                        .id(item.id)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollDisabled(isZoomed)
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $selectedID, anchor: .center)
            .scrollIndicators(.hidden)
            .accessibilityIdentifier("feed-photo-pages")
            .simultaneousGesture(DragGesture(minimumDistance: 30).onEnded { value in
                guard !isZoomed, abs(value.translation.height) > 110,
                      abs(value.translation.height) > abs(value.translation.width) * 1.7 else { return }
                dismiss()
            })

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
                if !caption.isEmpty { FeedFormattedText(text: caption).font(.body) }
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


private struct FeedZoomablePhoto: View {
    let store: NexusFeedStore
    let media: FeedMedia
    @Binding var isZoomed: Bool
    let reset: UUID
    @FeedReduceMotion private var reduceMotion
    @State private var scale: CGFloat = 1
    @GestureState private var magnification: CGFloat = 1
    @State private var offset: CGSize = .zero
    @GestureState private var drag: CGSize = .zero
    private var displayedScale: CGFloat { min(4, max(1, scale * magnification)) }

    var body: some View {
        GeometryReader { geometry in
            FeedMediaTileView(store: store, media: media, contentMode: .fit, maximumPixelSize: 1_600)
                .frame(width: geometry.size.width, height: geometry.size.height)
                .scaleEffect(displayedScale)
                .offset(bounded(CGSize(width: offset.width + drag.width, height: offset.height + drag.height), size: geometry.size))
                .contentShape(Rectangle())
                .simultaneousGesture(MagnificationGesture().updating($magnification) { value, state, _ in state = value }.onEnded { value in
                    scale = min(4, max(1, scale * value))
                    offset = bounded(offset, size: geometry.size)
                    isZoomed = scale > 1.01
                })
                .simultaneousGesture(DragGesture().updating($drag) { value, state, _ in
                    if scale > 1.01 { state = value.translation }
                }.onEnded { value in
                    guard scale > 1.01 else { return }
                    offset = bounded(CGSize(width: offset.width + value.translation.width, height: offset.height + value.translation.height), size: geometry.size)
                }, including: scale > 1.01 ? .all : .none)
                .onTapGesture(count: 2) {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                        scale = scale > 1.01 ? 1 : 2.5; offset = .zero; isZoomed = scale > 1.01
                    }
                }
                .onChange(of: magnification) { _, value in if value != 1 { isZoomed = true } }
                .onChange(of: reset) { _, _ in scale = 1; offset = .zero; isZoomed = false }
                .accessibilityElement(children: .ignore)
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: scale = min(4, scale + 0.5)
                    case .decrement: scale = max(1, scale - 0.5)
                    @unknown default: break
                    }
                    offset = bounded(offset, size: geometry.size); isZoomed = scale > 1.01
                }
        }.clipped()
    }
    private func bounded(_ value: CGSize, size: CGSize) -> CGSize {
        let x = size.width * (displayedScale - 1) / 2
        let y = size.height * (displayedScale - 1) / 2
        return CGSize(width: min(x, max(-x, value.width)), height: min(y, max(-y, value.height)))
    }
}
