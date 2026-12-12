import XCTest
import WebKit
import AVFoundation
@testable import phplus

@MainActor private final class CleanFrameCollector: NSObject, WKScriptMessageHandler {
    var frames: [WKFrameInfo] = []
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        frames.append(message.frameInfo)
    }
}

@MainActor final class CleanBrowserTests: XCTestCase {
    func waitFor(_ condition: () async throws -> Bool) async throws {
        for _ in 0..<200 {
            if (try? await condition()) == true { return }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTFail("Clean Browser synthetic condition timed out")
        throw NSError(domain: "CleanFixtureTimeout", code: 1)
    }

    func fixture(path: String = "/dashboard", authorized: Bool = true) async throws -> (CleanBrowserState, UIWindow) {
        try await waitFor { UIApplication.shared.applicationState == .active }
        let state = CleanBrowserState(portal: Portal(id: 90, title: "Fixture", url: "https://localhost:8843" + path))
        state.authorized = authorized
        let host = state.prepareHost()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let root = UIViewController()
        window.rootViewController = root
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        host.frame = window.bounds
        root.view.addSubview(host)
        window.makeKeyAndVisible()
        host.layoutIfNeeded()
        return (state, window)
    }

    func ready(_ view: WKWebView, path: String = "/dashboard") async throws {
        try await waitFor {
            guard !view.isLoading else { return false }
            return (try? await view.evaluateJavaScript("document.readyState==='complete' && location.pathname==='\(path)' && !!document.getElementById('fixtureReady')")) as? Bool == true
        }
    }

    func testBaselineHasPersistentDataNoHooksAndNoActiveDetachPause() async throws {
        let (state, window) = try await fixture(authorized: false)
        defer { state.dispose(); window.isHidden = true }
        let view = try XCTUnwrap(state.view)
        let host = try XCTUnwrap(state.retainedHost)
        let phplusState = WebState()
        defer { phplusState.dispose() }
        let defaults = WKWebViewConfiguration()
        XCTAssertTrue(view.configuration.websiteDataStore.isPersistent)
        XCTAssertTrue(view.configuration.websiteDataStore === phplusState.websiteDataStore, "Both comparison modes must use the same persistent store")
        XCTAssertTrue(view.configuration.allowsInlineMediaPlayback)
        XCTAssertEqual(view.configuration.mediaTypesRequiringUserActionForPlayback, defaults.mediaTypesRequiringUserActionForPlayback)
        XCTAssertEqual(view.customUserAgent, WKWebView(frame: .zero, configuration: WKWebViewConfiguration()).customUserAgent)
        XCTAssertTrue(view.configuration.userContentController.userScripts.isEmpty)
        host.removeFromSuperview()
        for _ in 0..<5 { await Task.yield() }
        XCTAssertFalse(state.mediaSuspended, "An active hierarchy detach must not pause the clean player")
        state.setAuthorization(false)
        XCTAssertTrue(state.mediaSuspended, "Face ID lock remains a privacy stop")
        state.setAuthorization(true)
        XCTAssertFalse(state.mediaSuspended)
        XCTAssertTrue(state.prepareHost() === host)
        XCTAssertTrue(state.view === view)
    }

    func testCleanPlayerPlaysSyntheticVideoWithoutInstrumentation() async throws {
        let (state, window) = try await fixture(path: "/preview")
        defer { state.dispose(); window.isHidden = true }
        let view = try XCTUnwrap(state.view)
        try await ready(view, path: "/preview")
        XCTAssertTrue(view.configuration.userContentController.userScripts.isEmpty)
        let playing = try await view.callAsyncJavaScript("""
        const video=document.getElementById('preview');
        video.muted=true;
        await Promise.race([video.play(),new Promise((_,reject)=>setTimeout(()=>reject(new Error('clean preview timeout')),10000))]);
        await new Promise(resolve=>setTimeout(resolve,250));
        return !video.paused && video.readyState>=2;
        """, arguments: [:], in: nil, contentWorld: .page) as? Bool
        XCTAssertEqual(playing, true)
        XCTAssertFalse(state.mediaSuspended)
        // Synthetic MP4 only: this is not evidence about the user's real service.
    }

    func testPopupAndLayoutKeepBaselineAndStableGeometry() async throws {
        let (state, window) = try await fixture()
        defer { state.dispose(); window.isHidden = true }
        let view = try XCTUnwrap(state.view)
        let host = try XCTUnwrap(state.retainedHost)
        let coordinator = try XCTUnwrap(state.retainedCoordinator)
        try await ready(view)
        // Test-only preference permits scripted popup creation without a UI tap.
        view.configuration.preferences.javaScriptCanOpenWindowsAutomatically = true
        _ = try await view.evaluateJavaScript("window.open('https://localhost:8843/dashboard','cleanPopup') !== null")
        try await waitFor { state.retainedCoordinator?.windows.count == 2 }
        let popup = try XCTUnwrap(state.retainedCoordinator?.windows.last)
        XCTAssertTrue(popup.configuration.websiteDataStore === view.configuration.websiteDataStore)
        XCTAssertEqual(popup.customUserAgent, WKWebView(frame: .zero, configuration: WKWebViewConfiguration()).customUserAgent)
        XCTAssertTrue(popup.configuration.userContentController.userScripts.isEmpty)
        XCTAssertTrue(popup.configuration.allowsInlineMediaPlayback)
        state.retainedCoordinator?.closeAllPopups()
        XCTAssertTrue(state.view === view)

        host.layoutIfNeeded()
        XCTAssertEqual(view.frame.origin, .zero)
        XCTAssertEqual(view.frame.size, host.bounds.size)
        host.frame = CGRect(x: 0, y: 0, width: 390, height: 700)
        host.layoutIfNeeded()
        XCTAssertEqual(view.frame.size, CGSize(width: 390, height: 700))
        XCTAssertEqual(view.transform, .identity)
        XCTAssertEqual(host.transform, .identity)
        host.removeFromSuperview()
        try XCTUnwrap(window.rootViewController?.view).addSubview(host)
        host.layoutIfNeeded()
        XCTAssertEqual(view.frame.size, host.bounds.size)
        XCTAssertTrue(state.retainedCoordinator === coordinator)
    }

    func testBackgroundRetainsPageAndDoesNotForcePlayOnReturn() async throws {
        let (state, window) = try await fixture()
        defer { state.dispose(); window.isHidden = true }
        let view = try XCTUnwrap(state.view)
        try await ready(view)
        _ = try await view.evaluateJavaScript("window.cleanVolatile='retained';localStorage.setItem('cleanPersistent','retained')")
        let original = state.prepareHost()
        state.backgrounded()
        XCTAssertTrue(state.mediaSuspended)
        XCTAssertTrue(state.prepareHost() === original)
        XCTAssertTrue(state.view === view)
        state.becameActive()
        XCTAssertFalse(state.mediaSuspended)
        let preserved = try await view.evaluateJavaScript("window.cleanVolatile==='retained' && localStorage.getItem('cleanPersistent')==='retained'") as? Bool
        XCTAssertEqual(preserved, true)
    }

    func testCapturePermissionUsesWebKitPromptWithoutAutomaticGrant() async throws {
        let (state, window) = try await fixture(path: "/capture-context", authorized: false)
        defer { state.dispose(); window.isHidden = true }
        let view = try XCTUnwrap(state.view)
        let collector = CleanFrameCollector()
        view.configuration.userContentController.add(collector, name: "fixtureCapture")
        defer { view.configuration.userContentController.removeScriptMessageHandler(forName: "fixtureCapture") }
        // Install the fixture collector before the initial document starts loading.
        state.setAuthorization(true)
        try await ready(view, path: "/capture-context")
        try await waitFor { collector.frames.count >= 2 }
        let main = try XCTUnwrap(collector.frames.first { $0.isMainFrame })
        func decision() -> WKPermissionDecision {
            var result: WKPermissionDecision?
            state.retainedCoordinator?.webView(view, requestMediaCapturePermissionFor: main.securityOrigin, initiatedByFrame: main, type: .camera) { result = $0 }
            return result ?? .deny
        }
        let expected = CaptureConsentPolicy.decision([AVCaptureDevice.authorizationStatus(for: .video)])
        XCTAssertEqual(decision(), expected)
        XCTAssertNotEqual(decision(), .grant)
        state.setAuthorization(false)
        XCTAssertEqual(decision(), .deny)
    }
}
