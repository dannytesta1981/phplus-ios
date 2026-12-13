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
        XCTAssertTrue(view.allowsBackForwardNavigationGestures)
        XCTAssertEqual(view.configuration.mediaTypesRequiringUserActionForPlayback, defaults.mediaTypesRequiringUserActionForPlayback)
        XCTAssertEqual(view.customUserAgent, WKWebView(frame: .zero, configuration: WKWebViewConfiguration()).customUserAgent)
        XCTAssertTrue(view.configuration.userContentController.userScripts.isEmpty)
        XCTAssertFalse(view.isInspectable, "Web Inspector must be off for every new process until explicit consent")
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

    func testGuidedNativeOnlyTestKeepsCleanBaselineAndMarksPlayerUnobservable() async throws {
        let (state, window) = try await fixture(path: "/gesture-context", authorized: false)
        defer { state.dispose(); window.isHidden = true }
        let view = try XCTUnwrap(state.view)
        state.startStreamingTest(useJavaScript: false)
        XCTAssertTrue(state.streamingTest.isActive)
        XCTAssertFalse(state.diagnosticScriptsWanted)
        XCTAssertTrue(view.configuration.userContentController.userScripts.isEmpty)
        XCTAssertTrue(state.streamingTest.report.contains("Modalità: Browser pulito"))
        XCTAssertTrue(state.streamingTest.report.contains("RAPPORTO INCOMPLETO"))
        XCTAssertTrue(state.streamingTest.report.contains("Non osservabili senza diagnostica JavaScript"))
        state.backgrounded()
        XCTAssertTrue(state.mediaSuspended)
        XCTAssertTrue(state.streamingTest.report.contains("Interruzione richiesta da phplus: Passaggio in background"))
        state.becameActive()
        XCTAssertFalse(state.mediaSuspended)
        state.stopStreamingTest()
        XCTAssertTrue(view.configuration.userContentController.userScripts.isEmpty)
        XCTAssertTrue(state.streamingTest.report.contains("Registrazione terminata esplicitamente"))
    }

    func testExplicitInstrumentationCapturesProgressAndNativeCauseThenRemovesScripts() async throws {
        let (state, window) = try await fixture(path: "/preview")
        defer { state.dispose(); window.isHidden = true }
        let view = try XCTUnwrap(state.view)
        try await ready(view, path: "/preview")
        XCTAssertTrue(view.configuration.userContentController.userScripts.isEmpty)
        state.startStreamingTest(useJavaScript: true)
        XCTAssertTrue(state.diagnosticScriptsWanted)
        XCTAssertEqual(view.configuration.userContentController.userScripts.count, 1)
        try await waitFor {
            (try? await view.evaluateJavaScript("!!window[Symbol.for('phplus.media-diagnostics.play')]")) as? Bool == true
        }
        let played = try await view.callAsyncJavaScript("""
        const video=document.getElementById('preview');video.muted=true;
        await Promise.race([video.play(),new Promise((_,reject)=>setTimeout(()=>reject(new Error('guided preview timeout')),10000))]);
        await new Promise(resolve=>setTimeout(resolve,450));
        return !video.paused && video.currentTime>0;
        """, arguments: [:], in: nil, contentWorld: .page) as? Bool
        XCTAssertEqual(played, true)
        try await waitFor { state.streamingTest.report.contains("osservato in almeno un evento timeupdate") }
        XCTAssertTrue(state.streamingTest.report.contains("Promise di play() risolta"))
        XCTAssertTrue(state.streamingTest.report.contains("readyState="))
        XCTAssertFalse(state.streamingTest.report.contains("RAPPORTO INCOMPLETO"))
        state.backgrounded()
        XCTAssertTrue(state.streamingTest.report.contains("Interruzione richiesta da phplus: Passaggio in background"))
        state.stopStreamingTest()
        XCTAssertTrue(view.configuration.userContentController.userScripts.isEmpty)
        for privateValue in ["localhost", "https://", "preview.mp4"] {
            XCTAssertFalse(state.streamingTest.report.contains(privateValue))
        }
        // Synthetic MP4 and DOM instrumentation only; no real-provider conclusion.
    }

    func testGuidedSourceDiagnosticsObserveRealWebKitSelectionWithoutExportingAddresses() async throws {
        let (state, window) = try await fixture(path: "/source-diagnostics", authorized: false)
        defer { state.dispose(); window.isHidden = true }
        let view = try XCTUnwrap(state.view)
        state.startStreamingTest(useJavaScript: true)
        state.setAuthorization(true)
        try await ready(view, path: "/source-diagnostics")
        let created = try await view.evaluateJavaScript("""
        const blob=new Blob(['synthetic'],{type:'video/mp4; codecs="avc1.42E01E, mp4a.40.2"'});
        window.fixtureObjectURL=URL.createObjectURL(blob); URL.revokeObjectURL(fixtureObjectURL);
        typeof fixtureObjectURL==='string';
        """) as? Bool
        XCTAssertEqual(created, true)
        try await waitFor {
            state.streamingTest.report.contains("sorgente=HTTPS") && state.streamingTest.report.contains("sorgente=Blob")
        }
        for expected in ["H.264", "AAC", "MP4", "Copertura MIME/codec:"] {
            XCTAssertTrue(state.streamingTest.report.contains(expected), "Missing \(expected)")
        }
        XCTAssertTrue(state.streamingTest.report.contains("MIME/codec dichiarato da un elemento source"))
        XCTAssertFalse(state.streamingTest.report.contains("RAPPORTO INCOMPLETO"))
        for privateValue in ["localhost", "https://", "preview.mp4", "avc1.42E01E", "mp4a.40.2"] {
            XCTAssertFalse(state.streamingTest.report.contains(privateValue))
        }
        state.stopStreamingTest()
        XCTAssertTrue(view.configuration.userContentController.userScripts.isEmpty)
        // Real WebKit selection plus a synthetic Blob; no real provider, DRM or stream extraction.
    }

    func testWebKitMultiStepHistoryIframeAndHorizontalSliderRemainUsable() async throws {
        let (state, window) = try await fixture(path: "/navigation-one")
        defer { state.dispose(); window.isHidden = true }
        let view = try XCTUnwrap(state.view)
        try await ready(view, path: "/navigation-one")
        view.load(URLRequest(url: URL(string: "https://localhost:8843/navigation-two")!))
        try await ready(view, path: "/navigation-two")
        XCTAssertTrue(view.canGoBack)
        view.goBack()
        try await ready(view, path: "/navigation-one")
        XCTAssertTrue(view.canGoForward)
        view.goForward()
        try await ready(view, path: "/navigation-two")

        view.load(URLRequest(url: URL(string: "https://localhost:8843/gesture-context")!))
        try await ready(view, path: "/gesture-context")
        let result = try await view.evaluateJavaScript("""
        const slider=document.getElementById('horizontalSlider');
        slider.dispatchEvent(new PointerEvent('pointerdown',{bubbles:true,pointerId:1,clientX:240}));
        slider.dispatchEvent(new PointerEvent('pointermove',{bubbles:true,pointerId:1,clientX:40}));
        slider.dispatchEvent(new PointerEvent('pointerup',{bubbles:true,pointerId:1,clientX:40}));
        const frame=document.querySelector('iframe');
        return {moves:window.sliderMoves,ended:window.sliderEnded,frames:document.querySelectorAll('iframe').length,
          autoplay:(frame.getAttribute('allow')||'').includes('autoplay'),
          encrypted:(frame.getAttribute('allow')||'').includes('encrypted-media')};
        """) as? [String: Any]
        XCTAssertEqual(result?["moves"] as? Int, 1)
        XCTAssertEqual(result?["ended"] as? Bool, true)
        XCTAssertEqual(result?["frames"] as? Int, 1)
        XCTAssertEqual(result?["autoplay"] as? Bool, true)
        XCTAssertEqual(result?["encrypted"] as? Bool, true)
        // Synthetic DOM gestures plus real WebKit history; no physical edge swipe.
    }

    func testWebInspectorConsentAppliesToExistingAndFutureViewsWithoutScripts() async throws {
        WebSessionRegistry.shared.setWebInspector(false)
        let (state, window) = try await fixture(authorized: false)
        defer {
            WebSessionRegistry.shared.setWebInspector(false)
            state.dispose()
            window.isHidden = true
        }
        let view = try XCTUnwrap(state.view)
        XCTAssertFalse(view.isInspectable)
        WebSessionRegistry.shared.setWebInspector(true)
        XCTAssertTrue(view.isInspectable)
        XCTAssertTrue(view.configuration.userContentController.userScripts.isEmpty)
        XCTAssertFalse(state.diagnosticScriptsWanted)

        let (nextState, nextWindow) = try await fixture(authorized: false)
        defer { nextState.dispose(); nextWindow.isHidden = true }
        XCTAssertTrue(try XCTUnwrap(nextState.view).isInspectable, "Future clean views inherit current consent")

        let phplus = WebState()
        defer { phplus.dispose() }
        _ = phplus.prepareHost(url: URL(string: "https://localhost:8843/dashboard")!)
        XCTAssertTrue(try XCTUnwrap(phplus.view).isInspectable, "Future phplus views inherit the same consent")
        XCTAssertTrue(phplus.view?.configuration.userContentController.userScripts.isEmpty == true)

        WebSessionRegistry.shared.setWebInspector(false)
        XCTAssertFalse(view.isInspectable)
        XCTAssertFalse(try XCTUnwrap(nextState.view).isInspectable)
        XCTAssertFalse(try XCTUnwrap(phplus.view).isInspectable)
        XCTAssertTrue(view.configuration.userContentController.userScripts.isEmpty)
        // Actual Mac Safari inspection is not available in simulator automation.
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
