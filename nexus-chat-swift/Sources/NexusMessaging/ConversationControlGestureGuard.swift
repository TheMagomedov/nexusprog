#if os(iOS)
import SwiftUI
import UIKit

/// iOS 26 also owns a content-wide native pop gesture. Give a scrub beginning
/// inside visible player controls priority without replacing UIKit's delegate
/// or changing the system edge gesture. Other conversation drags are unchanged.
struct ConversationControlGestureGuard: UIViewControllerRepresentable {
    let regions: ConversationControlGestureRegions

    func makeUIViewController(context: Context) -> ConversationControlGestureGuardController {
        let controller = ConversationControlGestureGuardController()
        controller.configure(regions: regions)
        return controller
    }

    func updateUIViewController(
        _ controller: ConversationControlGestureGuardController,
        context: Context
    ) {
        controller.configure(regions: regions)
    }

    static func dismantleUIViewController(
        _ controller: ConversationControlGestureGuardController,
        coordinator: Void
    ) {
        controller.releaseOwnership()
    }
}

final class ConversationControlGestureGuardController: UIViewController {
    private weak var regions: ConversationControlGestureRegions?
    private weak var boundPan: ConversationControlPriorityPan?
    private var isDestinationVisible = false

    override func loadView() {
        view = UIView(frame: .zero)
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
    }

    func configure(regions: ConversationControlGestureRegions) {
        if self.regions !== regions { releaseOwnership() }
        self.regions = regions
        if isDestinationVisible { bindPriority() }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        isDestinationVisible = true
        bindPriority()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        isDestinationVisible = false
        releaseOwnership()
    }

    func releaseOwnership() {
        // A newly revealed conversation may already have taken ownership.
        if boundPan?.regions === regions { boundPan?.regions = nil }
        boundPan = nil
    }

    private func bindPriority() {
        guard #available(iOS 26.0, *), let regions,
              let navigation = owningNavigationController(),
              let contentPop = navigation.interactiveContentPopGestureRecognizer
        else { return }

        let pan: ConversationControlPriorityPan
        if let existing = navigation.view.gestureRecognizers?
            .compactMap({ $0 as? ConversationControlPriorityPan }).first
        {
            pan = existing
        } else {
            pan = ConversationControlPriorityPan(target: nil, action: nil)
            pan.cancelsTouchesInView = false
            pan.delaysTouchesBegan = false
            pan.delaysTouchesEnded = false
            pan.maximumNumberOfTouches = 1
            pan.delegate = pan
            navigation.view.addGestureRecognizer(pan)
            contentPop.require(toFail: pan)
        }
        // Keep one inert, reusable guard per navigation controller. Repeated
        // chat visits must not accumulate native failure dependencies.
        pan.regions = regions
        boundPan = pan
    }

    private func owningNavigationController() -> UINavigationController? {
        var ancestor: UIViewController? = self
        while let controller = ancestor {
            if let navigation = controller as? UINavigationController {
                return navigation
            }
            if let navigation = controller.navigationController {
                return navigation
            }
            ancestor = controller.parent
        }
        return nil
    }
}

private final class ConversationControlPriorityPan:
    UIPanGestureRecognizer, UIGestureRecognizerDelegate
{
    weak var regions: ConversationControlGestureRegions?

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldReceive touch: UITouch
    ) -> Bool {
        guard let window = view?.window else { return false }
        return regions?.contains(touch.location(in: window)) ?? false
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        // The guard establishes navigation priority; the native slider and
        // SwiftUI's extended touch strips still own the actual seek operation.
        true
    }
}
#endif
