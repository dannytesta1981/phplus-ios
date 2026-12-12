import SwiftUI
import UIKit

// Scope only the public, full-content navigation-controller gesture. WebKit's
// own history swipe is disabled separately. Never replace gesture delegates or
// touch recognizers installed by the site / WKWebView scroll view.
struct BrowserNavigationGestureScope: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> BrowserNavigationGestureController {
        BrowserNavigationGestureController()
    }
    func updateUIViewController(_ controller: BrowserNavigationGestureController, context: Context) {
        controller.requestUpdate()
    }
    static func dismantleUIViewController(_ controller: BrowserNavigationGestureController, coordinator: ()) {
        controller.releaseGesture()
    }
}

@MainActor final class BrowserNavigationGestureController: UIViewController {
    private weak var ownedGesture: UIGestureRecognizer?
    private var originalEnabled: Bool?
    private var visible = false

    override func loadView() {
        let plain = UIView()
        plain.backgroundColor = .clear
        plain.isUserInteractionEnabled = false
        plain.accessibilityElementsHidden = true
        view = plain
    }
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        visible = true
        requestUpdate()
    }
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        visible = true
        requestUpdate()
        DispatchQueue.main.async { [weak self] in self?.requestUpdate() }
    }
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        requestUpdate()
    }
    override func didMove(toParent parent: UIViewController?) {
        super.didMove(toParent: parent)
        if parent == nil { visible = false; releaseGesture() }
        else { requestUpdate() }
    }
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        visible = false
        releaseGesture()
    }
    func requestUpdate() {
        guard visible, viewIfLoaded?.window != nil else { return }
        if #available(iOS 26.0, *), let gesture = navigationController?.interactiveContentPopGestureRecognizer {
            if ownedGesture !== gesture {
                releaseGesture()
                ownedGesture = gesture
                originalEnabled = gesture.isEnabled
            }
            if gesture.isEnabled { gesture.isEnabled = false }
        }
        // interactivePopGestureRecognizer (leading-edge only) is untouched.
    }
    func releaseGesture() {
        if let gesture = ownedGesture, let previous = originalEnabled {
            gesture.isEnabled = previous
        }
        ownedGesture = nil
        originalEnabled = nil
    }
}
