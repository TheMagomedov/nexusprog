import SwiftUI

#if os(iOS)
import UIKit
#endif

extension View {
    /// Keeps UIKit's native leading-edge swipe-to-go-back interaction available
    /// when a SwiftUI destination hides the navigation bar.
    ///
    /// The modifier reuses the recognizer already owned by the enclosing
    /// `UINavigationController`; it does not install a competing drag gesture.
    /// While this destination is visible, a scoped delegate restores the native
    /// begin decision hidden navigation bars otherwise suppress.
    func nexusSystemInteractivePopGesture(
        isEnabled: Bool = true,
        minimumNavigationDepth: Int = 2
    ) -> some View {
#if os(iOS)
        background {
            NexusSystemInteractivePopGestureBridge(
                isEnabled: isEnabled,
                minimumNavigationDepth: minimumNavigationDepth
            )
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
#else
        self
#endif
    }
}

#if os(iOS)
private struct NexusSystemInteractivePopGestureBridge:
    UIViewControllerRepresentable
{
    let isEnabled: Bool
    let minimumNavigationDepth: Int

    func makeUIViewController(
        context: Context
    ) -> NexusSystemInteractivePopGestureViewController {
        let controller = NexusSystemInteractivePopGestureViewController()
        controller.configure(
            isEnabled: isEnabled,
            minimumNavigationDepth: minimumNavigationDepth
        )
        return controller
    }

    func updateUIViewController(
        _ controller: NexusSystemInteractivePopGestureViewController,
        context: Context
    ) {
        controller.configure(
            isEnabled: isEnabled,
            minimumNavigationDepth: minimumNavigationDepth
        )
    }

    static func dismantleUIViewController(
        _ controller: NexusSystemInteractivePopGestureViewController,
        coordinator: Void
    ) {
        controller.dismantle()
    }
}

private final class NexusSystemInteractivePopGestureViewController:
    UIViewController
{
    private var requestsEnabledState = true
    private var minimumNavigationDepth = 2
    private var isDestinationVisible = false

    private weak var managedRecognizer: UIGestureRecognizer?
    private var delegateProxy: NexusSystemInteractivePopGestureDelegate?
    private var isDismantled = false

    override func loadView() {
        view = UIView(frame: .zero)
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
    }

    func configure(
        isEnabled: Bool,
        minimumNavigationDepth: Int
    ) {
        isDismantled = false
        requestsEnabledState = isEnabled
        self.minimumNavigationDepth = max(2, minimumNavigationDepth)
        reconcileRecognizer()
    }

    override func didMove(toParent parent: UIViewController?) {
        super.didMove(toParent: parent)

        if parent == nil {
            isDestinationVisible = false
            restoreManagedRecognizer()
        } else if isDestinationVisible {
            reconcileRecognizer()
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // Wait for `viewDidAppear` so a destination revealed by an in-flight
        // interactive pop cannot replace the active recognizer's delegate.
        isDestinationVisible = false
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        isDestinationVisible = true
        reconcileRecognizer()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        isDestinationVisible = false
        restoreManagedRecognizer()
    }

    func dismantle() {
        isDismantled = true
        isDestinationVisible = false
        restoreManagedRecognizer()
    }

    private func reconcileRecognizer() {
        guard !isDismantled, isDestinationVisible else { return }
        guard
            let navigationController = owningNavigationController(),
            let recognizer =
                navigationController.interactivePopGestureRecognizer
        else {
            return
        }

        if managedRecognizer !== recognizer {
            restoreManagedRecognizer()
            managedRecognizer = recognizer
        }

        let hasEnoughNavigationDepth =
            navigationController.viewControllers.count
                >= minimumNavigationDepth
        guard requestsEnabledState && hasEnoughNavigationDepth else {
            restoreManagedRecognizer()
            return
        }

        installDelegateProxy(
            on: recognizer,
            navigationController: navigationController
        )
    }

    private func restoreManagedRecognizer() {
        delegateProxy?.restoreIfOwner()
        managedRecognizer = nil
        delegateProxy = nil
    }

    /// SwiftUI keeps the recognizer enabled while its private delegate prevents
    /// recognition when a destination hides the navigation bar. Replace that
    /// decision only for this scoped destination. Dismantling restores the
    /// exact original delegate instance.
    ///
    /// The private delegate is deliberately not forwarded: its failure filters
    /// suppress the edge recognizer before `gestureRecognizerShouldBegin` when
    /// the bar is hidden. UIKit still owns the recognizer, transition target and
    /// interactive progress.
    private func installDelegateProxy(
        on recognizer: UIGestureRecognizer,
        navigationController: UINavigationController
    ) {
        let proxy: NexusSystemInteractivePopGestureDelegate
        if let delegateProxy {
            proxy = delegateProxy
        } else {
            proxy = NexusSystemInteractivePopGestureDelegate()
            delegateProxy = proxy
        }
        proxy.navigationController = navigationController
        proxy.minimumNavigationDepth = minimumNavigationDepth
        proxy.install(on: recognizer)
    }

    private func owningNavigationController() -> UINavigationController? {
        if let navigationController {
            return navigationController
        }

        var ancestor = parent
        while let controller = ancestor {
            if let navigationController = controller as? UINavigationController {
                return navigationController
            }
            if let navigationController = controller.navigationController {
                return navigationController
            }
            ancestor = controller.parent
        }

        return nil
    }
}

private final class NexusSystemInteractivePopGestureDelegate:
    NSObject,
    UIGestureRecognizerDelegate
{
    weak var navigationController: UINavigationController?
    var minimumNavigationDepth = 2
    private weak var recognizer: UIGestureRecognizer?
    private var originalDelegate: UIGestureRecognizerDelegate?
    private var originalEnabledState: Bool?
    private var changedEnabledState = false
    private var deferredRestoreTask: Task<Void, Never>?

    func install(on recognizer: UIGestureRecognizer) {
        if self.recognizer === recognizer, recognizer.delegate === self {
            if !recognizer.isEnabled {
                recognizer.isEnabled = true
                changedEnabledState = true
            }
            return
        }

        restoreIfOwner()

        if
            let previousOwner =
                recognizer.delegate
                as? NexusSystemInteractivePopGestureDelegate
        {
            originalDelegate = previousOwner.originalDelegate
            originalEnabledState = previousOwner.originalEnabledState
            changedEnabledState = previousOwner.changedEnabledState
            previousOwner.relinquishOwnership()
        } else {
            originalDelegate = recognizer.delegate
            originalEnabledState = recognizer.isEnabled
            changedEnabledState = false
        }

        self.recognizer = recognizer
        if !recognizer.isEnabled {
            recognizer.isEnabled = true
            changedEnabledState = true
        }
        recognizer.delegate = self
    }

    func restoreIfOwner() {
        guard let recognizer else {
            relinquishOwnership()
            return
        }
        guard recognizer.delegate === self else {
            relinquishOwnership()
            return
        }

        if recognizer.state == .began || recognizer.state == .changed {
            scheduleRestoreAfterGestureEnds()
            return
        }

        recognizer.delegate = originalDelegate
        if changedEnabledState, let originalEnabledState {
            recognizer.isEnabled = originalEnabledState
        }
        relinquishOwnership()
    }

    private func relinquishOwnership() {
        deferredRestoreTask?.cancel()
        deferredRestoreTask = nil
        recognizer = nil
        originalDelegate = nil
        originalEnabledState = nil
        changedEnabledState = false
    }

    private func scheduleRestoreAfterGestureEnds() {
        guard deferredRestoreTask == nil else { return }
        deferredRestoreTask = Task { @MainActor [self] in
            while
                !Task.isCancelled,
                let recognizer,
                recognizer.state == .began || recognizer.state == .changed
            {
                try? await Task.sleep(for: .milliseconds(16))
            }
            guard !Task.isCancelled else { return }
            deferredRestoreTask = nil
            restoreIfOwner()
        }
    }

    func gestureRecognizerShouldBegin(
        _ gestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        guard
            let navigationController,
            navigationController.viewControllers.count
                >= minimumNavigationDepth,
            navigationController.transitionCoordinator == nil
        else {
            return false
        }
        return true
    }
}
#endif
