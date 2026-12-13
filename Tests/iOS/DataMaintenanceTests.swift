import XCTest
import SwiftUI
import WebKit
@testable import phplus

@MainActor final class DataMaintenanceTests: XCTestCase {
    func ready(_ view: WKWebView) async throws {
        for _ in 0..<600 {
            if (try? await view.evaluateJavaScript("document.readyState==='complete' && !!document.getElementById('fixtureReady')")) as? Bool == true { return }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        throw NSError(domain: "FixtureTimeout", code: 14)
    }
    func fixture(privateMode: Bool = false, diagnostics: Bool = true) async throws -> (WebState, UIWindow) {
        for _ in 0..<200 {
            if UIApplication.shared.applicationState == .active { break }
            try await Task.sleep(nanoseconds:100_000_000)
        }
        XCTAssertEqual(UIApplication.shared.applicationState,.active)
        let state = WebState(websiteDataStore: privateMode ? .nonPersistent() : .default(), isPrivate: privateMode, videoDiagnosticsEnabled: diagnostics)
        state.entry = URL(string: "https://localhost:8843/dashboard")!
        state.setAuthorization(true)
        let host = state.prepareHost(url:state.entry!)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene:scene); let root = UIViewController()
        window.rootViewController = root; window.frame = CGRect(x:0,y:0,width:390,height:844)
        host.frame = window.bounds; root.view.addSubview(host); window.makeKeyAndVisible(); host.layoutIfNeeded()
        return (state,window)
    }
    func setCookie(_ store: WKWebsiteDataStore, domain: String, name: String) async {
        let cookie = HTTPCookie(properties: [.domain:domain,.path:"/",.name:name,.value:"synthetic",.secure:"TRUE",.expires:Date().addingTimeInterval(3600)])!
        await withCheckedContinuation { (c: CheckedContinuation<Void,Never>) in store.httpCookieStore.setCookie(cookie) { c.resume() } }
    }
    func testCacheOnlyKeepsCookiesAndLocalStorage() async throws {
        let (state,window) = try await fixture(); defer { state.dispose(); window.isHidden = true }
        let view = try XCTUnwrap(state.view); try await ready(view)
        await setCookie(state.websiteDataStore, domain:"localhost",name:"keep_cookie")
        _ = try await view.evaluateJavaScript("localStorage.setItem('cleanup_fixture','keep')")
        let data = WebsiteDataController(store:state.websiteDataStore)
        await data.remove(.cache)
        let cookies = await state.websiteDataStore.httpCookieStore.phplusCookieSnapshot()
        XCTAssertTrue(cookies.contains { $0.name == "keep_cookie" })
        let local = try await view.evaluateJavaScript("localStorage.getItem('cleanup_fixture')") as? String
        XCTAssertEqual(local,"keep")
        XCTAssertFalse(WebsiteDataPolicy.cacheTypes.contains(WKWebsiteDataTypeCookies))
        XCTAssertFalse(WebsiteDataPolicy.cacheTypes.contains(WKWebsiteDataTypeLocalStorage))
        XCTAssertFalse(WebsiteDataPolicy.cacheTypes.contains(WKWebsiteDataTypeIndexedDBDatabases))
    }
    func testCookieRemovalTargetsSelectedDomainAndKeepsLocalStorage() async throws {
        let (state,window) = try await fixture(); defer { state.dispose(); window.isHidden = true }
        let view = try XCTUnwrap(state.view); try await ready(view)
        await setCookie(state.websiteDataStore,domain:"localhost",name:"remove_cookie")
        await setCookie(state.websiteDataStore,domain:"unrelated.invalid",name:"other_cookie")
        _ = try await view.evaluateJavaScript("localStorage.setItem('cleanup_fixture','keep')")
        let data = WebsiteDataController(store:state.websiteDataStore)
        await data.refresh(hosts:["localhost"])
        XCTAssertFalse(data.selected.isEmpty)
        await data.remove(.cookies)
        let cookies = await state.websiteDataStore.httpCookieStore.phplusCookieSnapshot()
        XCTAssertFalse(cookies.contains { $0.name == "remove_cookie" })
        XCTAssertTrue(cookies.contains { $0.name == "other_cookie" })
        let local = try await view.evaluateJavaScript("localStorage.getItem('cleanup_fixture')") as? String
        XCTAssertEqual(local,"keep")
    }
    func testFullResetRemovesSiteStorageWithoutAutomaticNavigation() async throws {
        let (state,window) = try await fixture(); defer { state.dispose(); window.isHidden = true }
        let view = try XCTUnwrap(state.view); try await ready(view)
        _ = try await view.evaluateJavaScript("localStorage.setItem('cleanup_fixture','remove')")
        let data = WebsiteDataController(store:state.websiteDataStore)
        await data.refresh(hosts:["localhost"])
        XCTAssertFalse(data.selected.isEmpty)
        state.resetForDataRemoval()
        await data.remove(.site)
        XCTAssertTrue(state.pageWasReset); XCTAssertTrue(state.recoveryVisible)
        let nextHost = state.prepareHost(url:state.entry!)
        let parent = try XCTUnwrap(window.rootViewController?.view)
        parent.subviews.forEach { $0.removeFromSuperview() }
        nextHost.frame = parent.bounds; parent.addSubview(nextHost); nextHost.layoutIfNeeded()
        XCTAssertNil(state.view?.url, "Deleting data must not replay a page or operation")
        state.openEntry()
        let next = try XCTUnwrap(state.view); try await ready(next)
        let value = try await next.evaluateJavaScript("localStorage.getItem('cleanup_fixture')")
        XCTAssertTrue(value is NSNull)
        XCTAssertFalse(state.pageWasReset)
    }
    func testPrivateSessionDoesNotInheritNormalCookies() async throws {
        let (first,firstWindow) = try await fixture(privateMode:true)
        let (second,secondWindow) = try await fixture(privateMode:true)
        defer { first.dispose(); second.dispose(); firstWindow.isHidden = true; secondWindow.isHidden = true }
        await setCookie(first.websiteDataStore,domain:"localhost",name:"private_only")
        let next = await second.websiteDataStore.httpCookieStore.phplusCookieSnapshot()
        XCTAssertFalse(next.contains { $0.name == "private_only" })
        XCTAssertFalse(first.websiteDataStore.isPersistent)
        XCTAssertFalse(second.websiteDataStore.isPersistent)
        XCTAssertFalse(first.websiteDataStore === second.websiteDataStore)
    }
    func testPersistentDataRemovalDoesNotDestroyPrivateWindow() async throws {
        let normal = WebState()
        let (temporary,window) = try await fixture(privateMode:true)
        defer { normal.dispose(); temporary.dispose(); window.isHidden = true }
        _ = normal.prepareHost(url:URL(string:"https://portal.invalid")!)
        let privateView = temporary.view
        WebSessionRegistry.shared.prepareRemoval(resetPages:true)
        XCTAssertTrue(normal.pageWasReset)
        XCTAssertFalse(temporary.pageWasReset)
        XCTAssertTrue(temporary.view === privateView)
        XCTAssertTrue(WebsiteDataPolicy.relates(host:"login.example.invalid",domain:"example.invalid"))
        XCTAssertFalse(WebsiteDataPolicy.relates(host:"example.invalid.attacker.invalid",domain:"example.invalid"))
    }
    func testKeyboardHostResizesWithoutReplacingBrowser() async throws {
        let (state,window) = try await fixture(); defer { state.dispose(); window.isHidden = true }
        let host = try XCTUnwrap(state.retainedHost)
        let view = try XCTUnwrap(state.view)
        host.frame = window.bounds
        host.layoutIfNeeded()
        XCTAssertEqual(view.frame.width,host.bounds.width,accuracy:1)
        XCTAssertGreaterThan(view.frame.height,0)
        host.frame = CGRect(x:0,y:0,width:844,height:390); host.layoutIfNeeded()
        XCTAssertEqual(view.frame.width,844,accuracy:1)
        XCTAssertLessThanOrEqual(view.frame.maxY,host.bounds.height+1)
        XCTAssertTrue(state.view === view); XCTAssertEqual(state.creationCount,1)
    }
    func testDelayedSyntheticPlaybackUsesCompatibilityPolicyWithoutReload() async throws {
        let (state, window) = try await fixture()
        defer { state.dispose(); window.isHidden = true }
        let view = try XCTUnwrap(state.view)
        XCTAssertEqual(view.configuration.mediaTypesRequiringUserActionForPlayback, [])
        XCTAssertTrue(view.configuration.allowsInlineMediaPlayback)
        view.load(URLRequest(url: URL(string: "https://localhost:8843/preview")!))
        try await ready(view)
        let playing = try await view.callAsyncJavaScript("""
        const v=document.getElementById('preview'); v.muted=false;
        await new Promise(resolve=>setTimeout(resolve,600));
        await Promise.race([v.play(),new Promise((_,reject)=>setTimeout(()=>reject(new Error('synthetic play timeout')),10000))]);
        await new Promise(resolve=>setTimeout(resolve,300));
        return !v.paused && v.readyState>=2 && v.currentTime>0;
        """, arguments: [:], in: nil, contentWorld: .page) as? Bool
        XCTAssertEqual(playing, true)
        XCTAssertFalse(state.mediaSuspended)
        XCTAssertEqual(state.creationCount, 1)
        XCTAssertEqual(state.initialLoadCount, 1)
        // Synthetic MP4 fixture, no real stream/service, sound or DRM assertion.
    }
    func testPhplusMultiStepHistoryKeepsWebKitNavigationSeparateFromPortalExit() async throws {
        let (state, window) = try await fixture()
        defer { state.dispose(); window.isHidden = true }
        let view = try XCTUnwrap(state.view)
        XCTAssertTrue(view.allowsBackForwardNavigationGestures)
        func waitForPath(_ path: String) async throws {
            for _ in 0..<200 {
                if !view.isLoading,
                   (try? await view.evaluateJavaScript("document.readyState==='complete' && location.pathname==='\(path)' && !!document.getElementById('fixtureReady')")) as? Bool == true { return }
                try await Task.sleep(nanoseconds:50_000_000)
            }
            throw NSError(domain: "HistoryFixtureTimeout", code: 18)
        }
        try await waitForPath("/dashboard")
        view.load(URLRequest(url: URL(string: "https://localhost:8843/navigation-one")!))
        try await waitForPath("/navigation-one")
        view.load(URLRequest(url: URL(string: "https://localhost:8843/navigation-two")!))
        try await waitForPath("/navigation-two")
        XCTAssertTrue(view.canGoBack)
        state.navigateBack()
        try await waitForPath("/navigation-one")
        XCTAssertTrue(view.canGoForward)
        state.navigateForward()
        try await waitForPath("/navigation-two")
        XCTAssertTrue(state.view === view)
        XCTAssertFalse(state.recoveryVisible, "WebKit history must not be confused with the explicit Portali command")
    }

    func testStreamingReportOmitsOriginsAndRecordsNativeSuspension() async throws {
        let (state, window) = try await fixture()
        defer { state.dispose(); window.isHidden = true }
        let view = try XCTUnwrap(state.view); try await ready(view)
        state.events.removeAll(); state.streamingEvents.removeAll()
        state.record("NAVIGAZIONE", "https://private.invalid/path?token=PRIVATE_TOKEN")
        state.suspendAndCheckpoint()
        XCTAssertTrue(state.streamingReport.contains("Interruzione richiesta da phplus: Passaggio in background"))
        state.setAuthorization(true)
        XCTAssertTrue(state.streamingReport.contains("Riproduzione nuovamente consentita"))
        for secret in ["private.invalid", "localhost", "PRIVATE_TOKEN", "https://"] {
            XCTAssertFalse(state.streamingReport.contains(secret))
        }
        XCTAssertTrue(state.streamingReport.contains("[+"))
        XCTAssertFalse(state.mediaSuspended)
        XCTAssertTrue(state.view === view)
    }
    func testPassivePlayerSignalsReachRedactedReportWithoutStoppingPlayback() async throws {
        let (state, window) = try await fixture()
        defer { state.dispose(); window.isHidden = true }
        let view = try XCTUnwrap(state.view); try await ready(view)
        state.streamingEvents.removeAll()
        _ = try await view.callAsyncJavaScript("""
        const v=document.createElement('video'); document.body.appendChild(v);
        await new Promise(resolve=>setTimeout(resolve,100));
        v.dispatchEvent(new Event('encrypted'));
        v.dispatchEvent(new Event('waitingforkey'));
        return true;
        """, arguments: [:], in: nil, contentWorld: .page)
        for _ in 0..<100 {
            if state.streamingReport.contains("attesa della chiave DRM") { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertTrue(state.streamingReport.contains("segnala contenuto cifrato"))
        XCTAssertTrue(state.streamingReport.contains("attesa della chiave DRM"))
        XCTAssertFalse(state.streamingReport.contains("localhost"))
        XCTAssertFalse(state.mediaSuspended)
        // Synthetic DOM events test logging, not DRM detection/decryption success.
    }

    func testExplicitLocalCompatibilityKeepsPageCookiesAndExcludesCameraStreams() async throws {
        let (state, window) = try await fixture()
        defer { state.dispose(); window.isHidden = true }
        let view = try XCTUnwrap(state.view); try await ready(view)
        _ = try await view.evaluateJavaScript("""
        window.compatMarker='retained'; document.cookie='compat_fixture=ok; Path=/; Secure';
        window.compatVideo=document.createElement('video'); document.body.appendChild(compatVideo);
        window.compatCamera=document.createElement('video'); compatCamera.srcObject=new MediaStream(); document.body.appendChild(compatCamera); true;
        """)
        await state.enableLocalVideoCompatibility()
        let result = try await view.evaluateJavaScript("compatVideo.disableRemotePlayback===true && compatCamera.disableRemotePlayback===false && compatMarker==='retained' && document.cookie.includes('compat_fixture=ok')") as? Bool
        XCTAssertEqual(result,true)
        XCTAssertTrue(state.view === view); XCTAssertEqual(state.creationCount,1)
        XCTAssertEqual(state.initialLoadCount,1)
        _ = try await view.evaluateJavaScript("window.laterVideo=document.createElement('video'); document.body.appendChild(laterVideo); true;")
        for _ in 0..<50 {
            if (try? await view.evaluateJavaScript("laterVideo.disableRemotePlayback")) as? Bool == true { break }
            try await Task.sleep(nanoseconds:50_000_000)
        }
        let later = try await view.evaluateJavaScript("laterVideo.disableRemotePlayback") as? Bool
        XCTAssertEqual(later,true)
        XCTAssertFalse(state.mediaSuspended)
        state.setAuthorization(false)
        state.playbackCompatibilityStatus=nil
        await state.enableLocalVideoCompatibility()
        XCTAssertNil(state.playbackCompatibilityStatus,"A locked app must not modify the document")
        // Empty synthetic MediaStream tests exclusion; no physical camera access.
    }
    func testManagedMediaSourceAttachmentBeforeAndAfterExplicitCompatibility() async throws {
        let (state, window) = try await fixture()
        defer { state.dispose(); window.isHidden = true }
        let view = try XCTUnwrap(state.view); try await ready(view)
        XCTAssertFalse(view.configuration.allowsAirPlayForMediaPlayback)
        let baseline = try await view.callAsyncJavaScript("""
        if(typeof ManagedMediaSource!=='function') return {available:false};
        window.compatVideo=document.createElement('video'); compatVideo.muted=true; compatVideo.playsInline=true;
        document.body.appendChild(compatVideo);
        window.compatSource=new ManagedMediaSource();
        window.compatObjectURL=URL.createObjectURL(compatSource);
        compatVideo.src=compatObjectURL;
        await new Promise(resolve=>setTimeout(resolve,750));
        return {available:true,open:compatSource.readyState==='open',remoteDisabled:compatVideo.disableRemotePlayback};
        """, arguments:[:],in:nil,contentWorld:.page) as? [String:Any]
        XCTAssertEqual(baseline?["available"] as? Bool,true,"MMS must be exercised, not silently skipped")
        print("SYNTHETIC MMS baseline: open=\(baseline?["open"] as? Bool ?? false), element remote disabled=\(baseline?["remoteDisabled"] as? Bool ?? false)")
        for _ in 0..<100 {
            if state.streamingReport.contains("oggetto ManagedMediaSource") { break }
            try await Task.sleep(nanoseconds:50_000_000)
        }
        XCTAssertTrue(state.streamingReport.contains("oggetto ManagedMediaSource"), "The opt-in source diagnostic must classify the real MMS attachment")
        XCTAssertFalse(state.streamingReport.contains("blob:"))
        await state.enableLocalVideoCompatibility()
        let opened = try await view.callAsyncJavaScript("""
        // Simulates the site's next explicit retry, not an automatic app reload.
        compatVideo.removeAttribute('src'); compatVideo.load(); URL.revokeObjectURL(compatObjectURL);
        window.compatSource=new ManagedMediaSource(); compatObjectURL=URL.createObjectURL(compatSource);
        const source=compatSource;
        const opened=new Promise(resolve=>source.addEventListener('sourceopen',()=>resolve(true),{once:true}));
        compatVideo.src=compatObjectURL;
        return await Promise.race([opened,new Promise(resolve=>setTimeout(()=>resolve(false),5000))]);
        """,arguments:[:],in:nil,contentWorld:.page) as? Bool
        XCTAssertEqual(opened,true,"A local-only MMS must attach with remote playback disabled")
        XCTAssertFalse(state.mediaSuspended)
        // Real WebKit sourceopen on simulator; no video bytes/DRM/provider test.
    }

    func testCompatibilityRepairsSiteAttributeResetsWithoutInfiniteLoopAndExpiresWithDocument() async throws {
        let (state, window) = try await fixture()
        defer { state.dispose(); window.isHidden = true }
        let view = try XCTUnwrap(state.view); try await ready(view)
        _ = try await view.evaluateJavaScript("window.compatVideo=document.createElement('video'); document.body.appendChild(compatVideo); window.oldDocMarker=true; document.cookie='repair_fixture=ok; Path=/; Secure'; true;")
        await state.enableLocalVideoCompatibility()
        let result = try await view.callAsyncJavaScript("""
        const helper=window[Symbol.for('phplus.local-video-compatibility')];
        let repaired=true;
        for(let i=0;i<3;i++) {
          compatVideo.disableRemotePlayback=false;
          await new Promise(resolve=>setTimeout(resolve,50));
          repaired=repaired && compatVideo.disableRemotePlayback;
        }
        compatVideo.disableRemotePlayback=false;
        await new Promise(resolve=>setTimeout(resolve,50));
        return {repaired,stopped:!compatVideo.disableRemotePlayback,...helper.snapshot()};
        """, arguments:[:],in:nil,contentWorld:.page) as? [String:Any]
        XCTAssertEqual(result?["repaired"] as? Bool,true)
        XCTAssertEqual(result?["stopped"] as? Bool,true)
        XCTAssertEqual(result?["restored"] as? Int,3)
        XCTAssertEqual(result?["limited"] as? Int,1)
        XCTAssertFalse(state.mediaSuspended)
        XCTAssertTrue(state.view === view); XCTAssertEqual(state.initialLoadCount,1)
        for _ in 0..<150 { state.recordStreaming("STREAMING","Synthetic rolling event") }
        XCTAssertTrue(state.streamingReport.contains("Ultimo comando esplicito: Applicata"))
        view.load(URLRequest(url:state.entry!)) // Explicit test-only document replacement.
        var replaced=false
        for _ in 0..<200 {
            if (try? await view.evaluateJavaScript("typeof oldDocMarker==='undefined' && !!document.getElementById('fixtureReady')")) as? Bool == true { replaced=true;break }
            try await Task.sleep(nanoseconds:50_000_000)
        }
        XCTAssertTrue(replaced)
        let next = try await view.evaluateJavaScript("typeof window[Symbol.for('phplus.local-video-compatibility')]==='undefined' && document.cookie.includes('repair_fixture=ok')") as? Bool
        XCTAssertEqual(next,true,"No automatic compatibility hook in the next document; cookies remain")
        XCTAssertTrue(state.view === view)
    }

    func testGuidedReportKeepsCumulativePlayerEvidenceWhenTimelineRolls() {
        let recorder = StreamingTestRecorder(browser: .clean)
        recorder.start(instrumentation: true)
        XCTAssertTrue(recorder.report.contains("RAPPORTO INCOMPLETO"))
        recorder.record("STREAMING", "Evento sintetico", tag: "playbackPlaying")
        recorder.record("STREAMING", "Avanzamento sintetico", tag: "playbackTimeProgress")
        recorder.record("SORGENTE", "Sorgente sintetica", tag: "sourceSelected")
        recorder.record("FORMATO / CODEC", "Supporto sintetico", tag: "formatCapability")
        recorder.record("MSE / MMS", "Sorgente sintetica", tag: "sourceObjectCreated")
        recorder.record("DRM / EME", "Richiesta sintetica", tag: "emeAccessRequested")
        recorder.record("HTTP RISORSA", "Risposta sintetica", tag: "httpResourceObserved")
        for _ in 0..<600 { recorder.record("WEBKIT", "Evento sintetico di rotazione") }
        recorder.stop()
        XCTAssertEqual(recorder.events.count, 500)
        XCTAssertTrue(recorder.report.contains("eventi player: 2"))
        XCTAssertTrue(recorder.report.contains("osservato in almeno un evento timeupdate"))
        XCTAssertTrue(recorder.report.contains("Copertura sorgente: 1 osservazioni"))
        XCTAssertTrue(recorder.report.contains("Copertura MIME/codec: 1 controlli"))
        XCTAssertTrue(recorder.report.contains("Copertura MediaSource/ManagedMediaSource: 1 eventi"))
        XCTAssertTrue(recorder.report.contains("Copertura EME/DRM: 1 operazioni"))
        XCTAssertTrue(recorder.report.contains("Copertura HTTP risorse: 1 risposte"))
        XCTAssertFalse(recorder.report.contains("RAPPORTO INCOMPLETO"))
    }

    func testSnapshotSchemaRejectsHostileStringsNumbersAndNonBooleanValues() {
        let detail = MediaDiagnostics.snapshotDetail(from: [
            "code": "playbackPause",
            "snapshot": [
                "ready": 4, "network": 2, "error": 0, "time": 12.345,
                "paused": NSNumber(value: true), "muted": NSNumber(value: 1),
                "inline": "https://PRIVATE.invalid/?token=SECRET",
                "fullscreen": false, "hidden": false,
                "unexpected": "PRIVATE_DO_NOT_EXPORT"
            ]
        ])
        XCTAssertTrue(detail.contains("readyState=4"))
        XCTAssertTrue(detail.contains("networkState=2"))
        XCTAssertTrue(detail.contains("currentTime=12.35s"))
        XCTAssertTrue(detail.contains("pausa=sì"))
        XCTAssertFalse(detail.contains("muto="), "Numeric 1 is not an accepted boolean")
        for privateValue in ["PRIVATE", "SECRET", "https://", "unexpected"] {
            XCTAssertFalse(detail.contains(privateValue))
        }
        let invalid = MediaDiagnostics.snapshotDetail(from: ["snapshot": [
            "ready": 99, "network": -2, "error": 8, "time": Double.infinity,
            "paused": "true", "hidden": 1
        ]])
        XCTAssertEqual(invalid, "")
    }

    func testGuidedPhplusRecorderIsIndependentFromLegacyPreferenceAndRedactsSnapshots() async throws {
        let (state, window) = try await fixture(diagnostics: false)
        defer { state.dispose(); window.isHidden = true }
        let view = try XCTUnwrap(state.view); try await ready(view)
        XCTAssertTrue(view.configuration.userContentController.userScripts.isEmpty)
        state.startStreamingTest()
        XCTAssertTrue(state.streamingTest.isActive)
        XCTAssertTrue(state.diagnosticScriptsWanted)
        XCTAssertEqual(view.configuration.userContentController.userScripts.count, 1)
        _ = try await view.evaluateJavaScript("""
        const video=document.createElement('video');document.body.appendChild(video);
        Object.defineProperty(video,'currentTime',{value:0.4,writable:true});
        video.dispatchEvent(new Event('playing'));video.dispatchEvent(new Event('timeupdate'));true;
        """)
        for _ in 0..<100 {
            if state.streamingTest.report.contains("osservato in almeno un evento timeupdate") { break }
            try await Task.sleep(nanoseconds:50_000_000)
        }
        XCTAssertTrue(state.streamingTest.report.contains("Modalità: Browser phplus"))
        XCTAssertTrue(state.streamingTest.report.contains("Riproduzione avviata"))
        XCTAssertTrue(state.streamingTest.report.contains("Avanzamento currentTime osservato"))
        XCTAssertFalse(state.streamingTest.report.contains("RAPPORTO INCOMPLETO"))
        state.retainedCoordinator?.suspendCapture(reason: "Ritorno esplicito alla scelta dei portali")
        XCTAssertTrue(state.streamingTest.report.contains("Ritorno esplicito alla scelta dei portali"))
        state.stopStreamingTest()
        XCTAssertTrue(view.configuration.userContentController.userScripts.isEmpty)
        XCTAssertTrue(state.streamingEvents.isEmpty, "Guided session must not require or populate the legacy report")
        for privateValue in ["localhost", "https://", "PRIVATE"] {
            XCTAssertFalse(state.streamingTest.report.contains(privateValue))
        }
    }

    func testNativePortalPopGesturesAreScopedWhileHistoryButtonsRemainAvailable() async throws {
        for _ in 0..<200 {
            if UIApplication.shared.applicationState == .active { break }
            try await Task.sleep(nanoseconds:100_000_000)
        }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive })
        let nav=UINavigationController(rootViewController:UIViewController())
        nav.loadViewIfNeeded()
        let page=UIHostingController(rootView:Text("Synthetic portal").background(BrowserNavigationGestureScope().frame(width:0,height:0)))
        nav.pushViewController(page,animated:false)
        var full: UIGestureRecognizer?
        if #available(iOS 26.0, *) { full = nav.interactiveContentPopGestureRecognizer }
        let edge=try XCTUnwrap(nav.interactivePopGestureRecognizer)
        full?.isEnabled=true; edge.isEnabled=true
        let window=UIWindow(windowScene:scene); window.frame=CGRect(x:0,y:0,width:390,height:844);window.rootViewController=nav
        window.makeKeyAndVisible(); nav.view.layoutIfNeeded()
        defer { window.isHidden=true }
        func findScope(_ root:UIViewController) -> BrowserNavigationGestureController? {
            if let scope=root as? BrowserNavigationGestureController { return scope }
            for child in root.children { if let scope=findScope(child) { return scope } }
            return nil
        }
        var scope:BrowserNavigationGestureController?
        for _ in 0..<200 {
            scope=findScope(page)
            if scope != nil && !edge.isEnabled && full?.isEnabled != true { break }
            try await Task.sleep(nanoseconds:50_000_000)
        }
        let controller=try XCTUnwrap(scope)
        if #available(iOS 26.0, *) {
            XCTAssertFalse(full?.isEnabled ?? true,"The full-content recognizer must be disabled through the actual SwiftUI embedding")
        }
        XCTAssertFalse(edge.isEnabled,"The leading-edge recognizer must not pop the portal destination")
        full?.isEnabled=true; edge.isEnabled=true // Container updates may re-enable recognizers.
        controller.requestUpdate()
        XCTAssertFalse(full?.isEnabled ?? false)
        XCTAssertFalse(edge.isEnabled)
        controller.beginAppearanceTransition(false,animated:false); controller.endAppearanceTransition()
        XCTAssertTrue(full?.isEnabled ?? true,"Leaving the browser restores full-content state captured on entry")
        XCTAssertTrue(edge.isEnabled,"Leaving the browser restores leading-edge state captured on entry")
        controller.beginAppearanceTransition(true,animated:false); controller.endAppearanceTransition()
        XCTAssertFalse(full?.isEnabled ?? false)
        XCTAssertFalse(edge.isEnabled)
        let popped=nav.popViewController(animated:false)
        XCTAssertTrue(popped === page,"Explicit native Back and the Portali action remain available")
        XCTAssertEqual(nav.viewControllers.count,1)
        // Real UIKit recognizers/SwiftUI containment; no physical swipe/site test.
    }

    func testAlternativeBrowserProfileChangesSyntheticPlayerSelectionAndPreservesStorage() async throws {
        let agent = "Mozilla/5.0 (iPhone; CPU iPhone OS 26_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148"
        XCTAssertNotNil(VideoBrowserProfile.alternative(defaultAgent: agent, systemVersion: "26.5"))
        XCTAssertNil(VideoBrowserProfile.alternative(defaultAgent: agent + " https://private.invalid/?token=SECRET", systemVersion: "26.5"))
        XCTAssertNil(VideoBrowserProfile.alternative(defaultAgent: agent, systemVersion: "26.5 SECRET"))
        let (state, window) = try await fixture()
        defer { state.dispose(); window.isHidden = true }
        let view = try XCTUnwrap(state.view)
        let standardOverride = view.customUserAgent
        state.setAuthorization(false)
        await state.setAlternativeVideoProfile(true)
        XCTAssertEqual(view.customUserAgent,standardOverride); XCTAssertFalse(state.alternativeVideoProfile)
        state.setAuthorization(true)
        view.load(URLRequest(url: URL(string:"https://localhost:8843/profile-player")!))
        try await ready(view)
        let failed = try await view.callAsyncJavaScript("""
        document.cookie='profile_fixture=ok; Path=/; Secure'; localStorage.setItem('profile_fixture','ok');
        window.beforeProfileChange=true;
        const v=document.getElementById('profileVideo');
        for(let i=0;i<100 && !v.error;i++)await new Promise(r=>setTimeout(r,50));
        return !!v.error;
        """, arguments:[:],in:nil,contentWorld:.page) as? Bool
        XCTAssertEqual(failed,true,"Fixture intentionally rejects the standard profile; not a real provider restriction")
        let standardAgent = try await view.evaluateJavaScript("navigator.userAgent") as? String
        XCTAssertNotNil(standardAgent)
        state.navigationMethods[ObjectIdentifier(view)] = "POST"
        await state.setAlternativeVideoProfile(true)
        XCTAssertEqual(view.customUserAgent,standardOverride); XCTAssertFalse(state.alternativeVideoProfile)
        state.navigationMethods[ObjectIdentifier(view)] = "GET"
        await state.setAlternativeVideoProfile(true)
        XCTAssertTrue(state.alternativeVideoProfile)
        XCTAssertTrue(view.customUserAgent?.contains("Safari/") == true)
        var replaced=false
        for _ in 0..<200 {
            if (try? await view.evaluateJavaScript("typeof beforeProfileChange==='undefined' && !!document.getElementById('profileVideo')")) as? Bool == true { replaced=true;break }
            try await Task.sleep(nanoseconds:50_000_000)
        }
        XCTAssertTrue(replaced)
        let played = try await view.callAsyncJavaScript("""
        const v=document.getElementById('profileVideo');
        await Promise.race([v.play(),new Promise((_,reject)=>setTimeout(()=>reject(new Error('fixture timeout')),10000))]);
        await new Promise(r=>setTimeout(r,300));
        return !v.paused && v.currentTime>0 && localStorage.getItem('profile_fixture')==='ok' && document.cookie.includes('profile_fixture=ok');
        """,arguments:[:],in:nil,contentWorld:.page) as? Bool
        XCTAssertEqual(played,true)
        XCTAssertTrue(state.view === view); XCTAssertEqual(state.creationCount,1)
        XCTAssertFalse(state.mediaSuspended)
        _ = try await view.evaluateJavaScript("window.beforeStandardChange=true")
        await state.setAlternativeVideoProfile(false)
        XCTAssertFalse(state.alternativeVideoProfile); XCTAssertEqual(view.customUserAgent,standardOverride)
        var standardReloaded=false
        for _ in 0..<200 {
            if (try? await view.evaluateJavaScript("typeof beforeStandardChange==='undefined' && !!document.getElementById('profileVideo')")) as? Bool == true { standardReloaded=true;break }
            try await Task.sleep(nanoseconds:50_000_000)
        }
        XCTAssertTrue(standardReloaded)
        let restoredAgent = try await view.evaluateJavaScript("navigator.userAgent") as? String
        XCTAssertEqual(restoredAgent,standardAgent,"Restoring standard must restore the effective UA, regardless of nil/empty getter representation")
        XCTAssertTrue(state.view === view)
        // Controlled server fixture + MP4 only: no real site, DRM or iPhone proof.
    }

    func testDetailedPlayerErrorsAreCategorizedWithoutExportingMessagesOrSources() async throws {
        let (state, window) = try await fixture()
        defer { state.dispose(); window.isHidden = true }
        let view = try XCTUnwrap(state.view); try await ready(view)
        state.clearDiagnostics()
        _ = try await view.callAsyncJavaScript("""
        const v=document.createElement('video');document.body.appendChild(v);
        await new Promise(r=>setTimeout(r,100));
        Object.defineProperty(v,'error',{value:{code:4,message:'AVFoundationErrorDomain Code=-11850 https://PRIVATE.invalid/path?token=SECRET'}});
        v.dispatchEvent(new Event('error'));
        document.dispatchEvent(new SecurityPolicyViolationEvent('securitypolicyviolation',{effectiveDirective:'media-src',blockedURI:'https://PRIVATE.invalid/?token=SECRET'}));
        return true;
        """,arguments:[:],in:nil,contentWorld:.page)
        for _ in 0..<100 {
            if state.streamingReport.contains("AVFoundation -11850") && state.streamingReport.contains("CSP media-src") { break }
            try await Task.sleep(nanoseconds:50_000_000)
        }
        XCTAssertTrue(state.streamingReport.contains("AVFoundation -11850"))
        XCTAssertTrue(state.streamingReport.contains("CSP media-src"))
        for secret in ["PRIVATE","SECRET","localhost","https://"] { XCTAssertFalse(state.streamingReport.contains(secret)) }
        XCTAssertFalse(state.mediaSuspended); XCTAssertTrue(state.view === view)
        // Synthetic events exercise redaction; they do not prove the real cause.
    }

    func testOptInPlayDiagnosticsCaptureHandledRejectionWithoutChangingPromise() async throws {
        let defaults = WebState()
        XCTAssertFalse(defaults.videoDiagnosticsEnabled, "Production instrumentation must start disabled")
        let (state, window) = try await fixture(diagnostics: false)
        defer { state.dispose(); window.isHidden = true }
        let view = try XCTUnwrap(state.view); try await ready(view)
        XCTAssertTrue(view.configuration.userContentController.userScripts.isEmpty)
        _ = try await view.evaluateJavaScript("""
        window.fixtureOriginalPlay=HTMLMediaElement.prototype.play;
        window.fixturePlayError={name:'AbortError',message:'PRIVATE_DO_NOT_EXPORT'};
        window.fixturePlayPromise=Promise.reject(window.fixturePlayError);
        window.fixturePlayPromise.catch(()=>{});
        HTMLMediaElement.prototype.play=function(){return window.fixturePlayPromise;};
        window.fixtureInstrumentedPlay=HTMLMediaElement.prototype.play;
        true;
        """)
        state.setVideoDiagnostics(true)
        for _ in 0..<100 {
            if (try? await view.evaluateJavaScript("HTMLMediaElement.prototype.play!==window.fixtureInstrumentedPlay")) as? Bool == true { break }
            try await Task.sleep(nanoseconds:50_000_000)
        }
        XCTAssertEqual(view.configuration.userContentController.userScripts.count,1)
        let preserved = try await view.callAsyncJavaScript("""
        const v=document.createElement('video');document.body.appendChild(v);
        window.fixtureSamePromise=(v.play()===window.fixturePlayPromise);
        window.fixtureHandled=await v.play().catch(error=>error.name);
        return window.fixtureSamePromise && window.fixtureHandled==='AbortError';
        """,arguments:[:],in:nil,contentWorld:.page) as? Bool
        XCTAssertEqual(preserved,true)
        for _ in 0..<100 {
            if state.streamingReport.contains("Promise di play() rifiutata con AbortError") { break }
            try await Task.sleep(nanoseconds:50_000_000)
        }
        XCTAssertTrue(state.streamingReport.contains("Promise di play() rifiutata con AbortError"))
        XCTAssertFalse(state.streamingReport.contains("PRIVATE_DO_NOT_EXPORT"))
        state.setVideoDiagnostics(false)
        XCTAssertTrue(view.configuration.userContentController.userScripts.isEmpty)
        XCTAssertTrue(state.streamingEvents.isEmpty)
        // The current document keeps inert observers until reload; native drops
        // their messages immediately and future documents receive no script.
    }

    func testSelectionSchemaExportsOnlyBoundedEnumsAndFixedLabels() {
        let detail = MediaDiagnostics.selectionDetail(from: [
            "type": ["api": 1, "container": 1, "video": 3, "audio": 1, "result": 3,
                     "raw": "https://PRIVATE.invalid/?token=SECRET"],
            "source": ["scheme": 4, "container": 2, "url": "blob:https://PRIVATE.invalid/SECRET"],
            "eme": ["system": 1, "error": 1, "persistent": 2, "keys": 0,
                    "keySystem": "com.apple.fps.PRIVATE"],
            "http": ["class": 4, "initiator": 1, "container": 2, "at": 125,
                     "name": "https://PRIVATE.invalid/SECRET"]
        ])
        for expected in ["MP4", "H.264+HEVC", "AAC", "probably", "sorgente=blob", "HLS", "FairPlay", "NotSupportedError", "HTTP=403", "navigazione+125ms"] {
            XCTAssertTrue(detail.contains(expected), "Missing fixed category \(expected)")
        }
        for secret in ["PRIVATE", "SECRET", "https://", "com.apple.fps", "url", "keySystem"] {
            XCTAssertFalse(detail.contains(secret))
        }
        let invalid = MediaDiagnostics.selectionDetail(from: [
            "type": ["api": NSNumber(value: true), "container": 99, "video": -1, "audio": 256, "result": 4,
                     "raw": "PRIVATE"],
            "source": ["scheme": 0, "container": 8],
            "eme": ["system": 9, "error": 99, "persistent": true, "keys": 3],
            "http": ["class": 0, "initiator": 7, "container": 9, "at": Double.infinity]
        ])
        XCTAssertEqual(invalid, "")
    }

    func testEmptyGuidedCoverageIsExplicitlyUnobservable() {
        let recorder = StreamingTestRecorder(browser: .phplus)
        recorder.start(instrumentation: true)
        for expected in ["Copertura sorgente: Non osservabile", "Copertura MIME/codec: Non osservabile", "Copertura MediaSource/ManagedMediaSource: Non osservabile", "Copertura EME/DRM: Non osservabile", "Copertura HTTP risorse: Non osservabile"] {
            XCTAssertTrue(recorder.report.contains(expected))
        }
        recorder.stop()
    }

}
