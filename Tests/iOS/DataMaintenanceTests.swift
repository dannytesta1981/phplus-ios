import XCTest
import WebKit
@testable import phplus

@MainActor final class DataMaintenanceTests: XCTestCase {
    func ready(_ view: WKWebView) async throws {
        for _ in 0..<200 {
            if (try? await view.evaluateJavaScript("document.readyState==='complete' && !!document.getElementById('fixtureReady')")) as? Bool == true { return }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        throw NSError(domain: "FixtureTimeout", code: 14)
    }
    func fixture(privateMode: Bool = false) -> WebState {
        let state = WebState(websiteDataStore: privateMode ? .nonPersistent() : .default(), isPrivate: privateMode)
        state.entry = URL(string: "https://localhost:8843/dashboard")!
        state.setAuthorization(true); _ = state.prepareHost(url: state.entry!)
        return state
    }
    func setCookie(_ store: WKWebsiteDataStore, domain: String, name: String) async {
        let cookie = HTTPCookie(properties: [.domain:domain,.path:"/",.name:name,.value:"synthetic",.secure:"TRUE",.expires:Date().addingTimeInterval(3600)])!
        await withCheckedContinuation { (c: CheckedContinuation<Void,Never>) in store.httpCookieStore.setCookie(cookie) { c.resume() } }
    }
    func testCacheOnlyKeepsCookiesAndLocalStorage() async throws {
        let state = fixture(); defer { state.dispose() }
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
        let state = fixture(); defer { state.dispose() }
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
        let state = fixture(); defer { state.dispose() }
        let view = try XCTUnwrap(state.view); try await ready(view)
        _ = try await view.evaluateJavaScript("localStorage.setItem('cleanup_fixture','remove')")
        let data = WebsiteDataController(store:state.websiteDataStore)
        await data.refresh(hosts:["localhost"])
        XCTAssertFalse(data.selected.isEmpty)
        state.resetForDataRemoval()
        await data.remove(.site)
        XCTAssertTrue(state.pageWasReset); XCTAssertTrue(state.recoveryVisible)
        _ = state.prepareHost(url:state.entry!)
        XCTAssertNil(state.view?.url, "Deleting data must not replay a page or operation")
        state.openEntry()
        let next = try XCTUnwrap(state.view); try await ready(next)
        let value = try await next.evaluateJavaScript("localStorage.getItem('cleanup_fixture')")
        XCTAssertTrue(value is NSNull)
        XCTAssertFalse(state.pageWasReset)
    }
    func testPrivateSessionDoesNotInheritNormalCookies() async throws {
        let first = fixture(privateMode:true); let second = fixture(privateMode:true)
        defer { first.dispose(); second.dispose() }
        await setCookie(first.websiteDataStore,domain:"localhost",name:"private_only")
        let next = await second.websiteDataStore.httpCookieStore.phplusCookieSnapshot()
        XCTAssertFalse(next.contains { $0.name == "private_only" })
        XCTAssertFalse(first.websiteDataStore.isPersistent)
        XCTAssertFalse(second.websiteDataStore.isPersistent)
        XCTAssertFalse(first.websiteDataStore === second.websiteDataStore)
    }
    func testPersistentDataRemovalDoesNotDestroyPrivateWindow() {
        let normal = WebState(); let temporary = fixture(privateMode:true)
        defer { normal.dispose(); temporary.dispose() }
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
        let state = fixture(); defer { state.dispose() }
        let host = try XCTUnwrap(state.retainedHost)
        let view = try XCTUnwrap(state.view)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene:scene); let root = UIViewController()
        window.rootViewController = root; window.frame = CGRect(x:0,y:0,width:390,height:844)
        root.view.addSubview(host); host.frame = window.bounds; window.makeKeyAndVisible()
        defer { window.isHidden = true }
        host.layoutIfNeeded()
        XCTAssertEqual(view.frame.width,host.bounds.width,accuracy:1)
        XCTAssertGreaterThan(view.frame.height,0)
        host.frame = CGRect(x:0,y:0,width:844,height:390); host.layoutIfNeeded()
        XCTAssertEqual(view.frame.width,844,accuracy:1)
        XCTAssertLessThanOrEqual(view.frame.maxY,host.bounds.height+1)
        XCTAssertTrue(state.view === view); XCTAssertEqual(state.creationCount,1)
    }
}
