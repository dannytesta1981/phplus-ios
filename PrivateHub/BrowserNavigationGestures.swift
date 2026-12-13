import SwiftUI
import UIKit

// Disable only UIKit/SwiftUI navigation-controller pop gestures while a portal
// is visible. WKWebView and the site's own recognizers are never replaced.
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
    private weak var ownedContentGesture: UIGestureRecognizer?
    private weak var ownedEdgeGesture: UIGestureRecognizer?
    private var originalContentEnabled: Bool?
    private var originalEdgeEnabled: Bool?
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
    private func disable(_ gesture: UIGestureRecognizer?, owned: inout UIGestureRecognizer?, original: inout Bool?) {
        guard let gesture else { return }
        if owned !== gesture {
            owned = gesture
            original = gesture.isEnabled
        }
        if gesture.isEnabled { gesture.isEnabled = false }
    }
    func requestUpdate() {
        guard visible, viewIfLoaded?.window != nil, let navigationController else { return }
        if #available(iOS 26.0, *) {
            disable(navigationController.interactiveContentPopGestureRecognizer,
                    owned: &ownedContentGesture, original: &originalContentEnabled)
        }
        // On iOS 27.3 this leading-edge recognizer otherwise pops the SwiftUI
        // destination and returns to portal selection. Disable it explicitly.
        disable(navigationController.interactivePopGestureRecognizer,
                owned: &ownedEdgeGesture, original: &originalEdgeEnabled)
    }
    func releaseGesture() {
        if let gesture = ownedContentGesture, let previous = originalContentEnabled {
            gesture.isEnabled = previous
        }
        if let gesture = ownedEdgeGesture, let previous = originalEdgeEnabled {
            gesture.isEnabled = previous
        }
        ownedContentGesture = nil
        ownedEdgeGesture = nil
        originalContentEnabled = nil
        originalEdgeEnabled = nil
    }
}
