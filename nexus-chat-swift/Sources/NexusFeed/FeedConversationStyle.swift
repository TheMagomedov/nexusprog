import Foundation
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// Presentation values supplied by the native conversation theme. They carry
/// no messaging state, credentials or native account identifiers into Feed.
public struct FeedConversationStyle: Sendable {
    public let incomingBubble: Color
    public let outgoingBubble: Color
    /// Preserve every native gradient stop. The scalar colors above are only
    /// fallbacks; local SwiftUI gradients do not reproduce screen-wide animation.
    public let incomingBubbleColors: [Color]
    public let outgoingBubbleColors: [Color]
    public let incomingText: Color
    public let outgoingText: Color
    public let incomingSecondaryText: Color
    public let outgoingSecondaryText: Color
    public let accent: Color
    public let inputBackground: Color
    public let inputStroke: Color
    public let inputText: Color
    public let inputPlaceholder: Color
    public let inputControl: Color
    public let panelControl: Color
    public let actionForeground: Color
    public let serviceBackground: Color
    public let serviceText: Color
    public let fontSize: CGFloat
    public let cornerRadius: CGFloat
    public let mergedCornerRadius: CGFloat
    #if os(iOS)
    fileprivate var nativeWallpaper: FeedNativeConversationWallpaper?
    #endif

    public init(
        incomingBubbleColors: [Color], outgoingBubbleColors: [Color],
        incomingText: Color, outgoingText: Color,
        incomingSecondaryText: Color, outgoingSecondaryText: Color,
        accent: Color, inputBackground: Color, inputStroke: Color,
        inputText: Color, inputPlaceholder: Color, inputControl: Color,
        panelControl: Color, actionForeground: Color,
        serviceBackground: Color, serviceText: Color,
        fontSize: CGFloat, cornerRadius: CGFloat, mergedCornerRadius: CGFloat
    ) {
        self.incomingBubble = incomingBubbleColors.first ?? .clear
        self.outgoingBubble = outgoingBubbleColors.first ?? .clear
        self.incomingBubbleColors = incomingBubbleColors
        self.outgoingBubbleColors = outgoingBubbleColors
        self.incomingText = incomingText
        self.outgoingText = outgoingText
        self.incomingSecondaryText = incomingSecondaryText
        self.outgoingSecondaryText = outgoingSecondaryText
        self.accent = accent
        self.inputBackground = inputBackground
        self.inputStroke = inputStroke
        self.inputText = inputText
        self.inputPlaceholder = inputPlaceholder
        self.inputControl = inputControl
        self.panelControl = panelControl
        self.actionForeground = actionForeground
        self.serviceBackground = serviceBackground
        self.serviceText = serviceText
        self.fontSize = fontSize
        self.cornerRadius = cornerRadius
        self.mergedCornerRadius = mergedCornerRadius
    }

    #if os(iOS)
    /// Each discussion receives a new native view. A view from an open native
    /// chat must never be reparented into another controller or SwiftUI sheet.
    @MainActor
    public func withNativeWallpaper(_ makeView: @escaping @MainActor () -> UIView) -> Self {
        var result = self
        result.nativeWallpaper = FeedNativeConversationWallpaper(makeView: makeView)
        return result
    }
    #endif
}

private enum FeedConversationStyleKey: EnvironmentKey {
    static let defaultValue: FeedConversationStyle? = nil
}

public extension EnvironmentValues {
    var nexusFeedConversationStyle: FeedConversationStyle? {
        get { self[FeedConversationStyleKey.self] }
        set { self[FeedConversationStyleKey.self] = newValue }
    }
}

/// The native host supplies the actual current chat wallpaper. Standalone Feed
/// keeps a plain adaptive canvas when no native presentation is installed.
public struct FeedConversationBackground: View {
    @Environment(\.nexusFeedConversationStyle) private var style
    @Environment(\.colorScheme) private var colorScheme

    public init() {}

    public var body: some View {
        Group {
            #if os(iOS)
            if let wallpaper = style?.nativeWallpaper {
                FeedNativeConversationBackground(wallpaper: wallpaper)
                    .id(wallpaper.id)
            } else {
                FeedSurface.canvas(colorScheme)
            }
            #else
            FeedSurface.canvas(colorScheme)
            #endif
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

#if os(iOS)
fileprivate struct FeedNativeConversationWallpaper: Sendable {
    let id = UUID()
    let makeView: @MainActor () -> UIView
}

private struct FeedNativeConversationBackground: UIViewRepresentable {
    let wallpaper: FeedNativeConversationWallpaper

    func makeUIView(context: Context) -> UIView { wallpaper.makeView() }
    func updateUIView(_ uiView: UIView, context: Context) {}
}
#endif
