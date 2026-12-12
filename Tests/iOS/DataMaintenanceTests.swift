import XCTest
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
    func fixture(privateMode: Bool = false) async throws -> (WebState, UIWindow) {
        for _ in 0..<200 {
            if UIApplication.shared.applicationState == .active { break }
            try await Task.sleep(nanoseconds:100_000_000)
        }
        XCTAssertEqual(UIApplication.shared.applicationState,.active)
        let state = WebState(websiteDataStore: privateMode ? .nonPersistent() : .default(), isPrivate: privateMode)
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

}
