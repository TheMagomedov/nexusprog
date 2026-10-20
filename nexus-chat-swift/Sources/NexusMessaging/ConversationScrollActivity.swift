import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

struct ConversationScrollActivity: ViewModifier {
    let changed: (Bool) -> Void
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 18, macOS 15, *) {
            content.onScrollPhaseChange { _, phase in
                changed(phase == .tracking || phase == .interacting || phase == .decelerating)
            }
        } else { content }
    }
}

struct ComposerKeyboardHeightObserver: ViewModifier {
    @Binding var height: CGFloat
    @ViewBuilder func body(content: Content) -> some View {
#if canImport(UIKit)
        content.onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { note in
            guard let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect,
                  frame.height.isFinite, frame.height > 100 else { return }
            height = min(460, frame.height)
        }
#else
        content
#endif
    }
}
