import XCTest
import WebKit
import AuthenticationServices
import SafariServices
import SwiftUI
@testable import phplus

@MainActor final class AgeKeyPrivacyTests: XCTestCase {
    func testExternalOpeningUsesOnlyOriginalPortalAndNeverClaimsVerification() async {
        var received: URL?
        var completion: ((Bool) -> Void)?
        var opens = 0
        let controller = SystemBrowserController { url, done in received = url; completion = done; opens += 1 }
        let entry = URL(string: "https://portal.invalid/dashboard")!
        controller.open(portal: entry)
        controller.open(portal: entry)
        XCTAssertEqual(received, entry); XCTAssertEqual(opens, 1)
        controller.backgrounded() // External tabs are not cancelled on app background.
        completion?(true)
        await Task.yield(); await Task.yield()
        XCTAssertFalse(controller.active)
        XCTAssertTrue(controller.status?.contains("Non è un esito di verifica") ?? false)
        XCTAssertNil(SystemBrowserPolicy.entry(URL(string: "http://portal.invalid")))
        XCTAssertNil(SystemBrowserPolicy.entry(URL(string: "https://user:secret@portal.invalid")))
    }
    func testFailedExternalOpeningLeavesExplicitRecoveryStatus() async {
        let controller = SystemBrowserController { _, done in done(false) }
        controller.open(portal: URL(string: "https://portal.invalid"))
        await Task.yield(); await Task.yield()
        XCTAssertFalse(controller.active)
        XCTAssertTrue(controller.status?.contains("non aperto") ?? false)
    }
    func testExternalBrowserSelectionTransformsOnlyConfiguredHTTPSPortal() async throws {
        let entry = URL(string: "https://portal.invalid/dashboard?fixed=1")!
        XCTAssertEqual(SystemBrowserPolicy.externalEntry(entry, browser: .systemDefault), entry)
        XCTAssertEqual(SystemBrowserPolicy.externalEntry(entry, browser: .chrome)?.absoluteString,
                       "googlechromes://portal.invalid/dashboard?fixed=1")
        XCTAssertEqual(SystemBrowserPolicy.externalEntry(entry, browser: .edge)?.absoluteString,
                       "microsoft-edge-https://portal.invalid/dashboard?fixed=1")
        let firefox = try XCTUnwrap(SystemBrowserPolicy.externalEntry(entry, browser: .firefox))
        let components = try XCTUnwrap(URLComponents(url: firefox, resolvingAgainstBaseURL: false))
        XCTAssertEqual(components.scheme, "firefox")
        XCTAssertEqual(components.host, "open-url")
        XCTAssertEqual(components.queryItems?.first(where: { $0.name == "url" })?.value, entry.absoluteString)
        for browser in ExternalBrowser.allCases {
            XCTAssertNil(SystemBrowserPolicy.externalEntry(URL(string: "http://portal.invalid"), browser: browser))
            XCTAssertNil(SystemBrowserPolicy.externalEntry(URL(string: "https://user:secret@portal.invalid"), browser: browser))
        }
        var received: URL?
        let controller = SystemBrowserController { url, done in received = url; done(true) }
        controller.open(portal: entry, browser: .chrome)
        await Task.yield(); await Task.yield()
        XCTAssertEqual(received?.absoluteString, "googlechromes://portal.invalid/dashboard?fixed=1")
        XCTAssertFalse(controller.active)
        XCTAssertTrue(controller.status?.contains("Google Chrome") == true)
        XCTAssertFalse(controller.status?.contains("verificato") == true)
    }

    func testFailedSpecificBrowserDoesNotFallBackToAnotherApplication() async {
        let controller = SystemBrowserController { _, done in done(false) }
        controller.open(portal: URL(string: "https://portal.invalid"), browser: .firefox)
        await Task.yield(); await Task.yield()
        XCTAssertFalse(controller.active)
        XCTAssertTrue(controller.status?.contains("Firefox non aperto") == true)
        XCTAssertTrue(controller.status?.contains("nessun altro browser") == true)
    }

    func testRecoveryDoesNotClassifyProvidersOrRestartThePortal() {
        let state = WebState(); defer { state.dispose() }
        let entry = URL(string: "https://portal.invalid/dashboard")!
        _ = state.prepareHost(url: entry)
        let original = state.view
        state.returnToPortal()
        XCTAssertTrue(state.recoveryVisible)
        XCTAssertTrue(WebNavigationPolicy.allows(URL(string: "https://ui.prod.ageapi.org/face-scan")))
        state.resumePage()
        XCTAssertFalse(state.recoveryVisible)
        XCTAssertEqual(state.initialLoadCount, 0, "Recovery must never load the homepage")
        XCTAssertTrue(state.view === original)
        XCTAssertTrue(state.view!.configuration.websiteDataStore.isPersistent)
    }
    func testNeutralCurtainCoversEntireApplicationScene() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let curtain = PrivacyCurtain()
        curtain.hide(in: scene)
        defer { curtain.reveal(in: scene) }
        let cover = try XCTUnwrap(curtain.curtains[ObjectIdentifier(scene)])
        XCTAssertFalse(cover.isHidden)
        XCTAssertEqual(cover.frame, scene.coordinateSpace.bounds)
        XCTAssertGreaterThan(cover.windowLevel, .normal)
        XCTAssertFalse(cover.isKeyWindow)
        XCTAssertEqual(cover.rootViewController?.view.backgroundColor?.cgColor.alpha, 1)
        let labels = cover.rootViewController?.view.subviews.compactMap { ($0 as? UILabel)?.text }
        XCTAssertEqual(labels, ["phplus"])
        curtain.reveal(in: scene)
        XCTAssertTrue(curtain.curtains.isEmpty)
        // Checks the UIKit covering window; not a capture of the real iOS app switcher.
    }
    func testLockedCurtainBlocksSafariSceneUntilExplicitUnlock() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let curtain = PrivacyCurtain()
        var unlockRequests = 0
        curtain.lock { unlockRequests += 1 }
        defer { curtain.unlock() }
        let cover = try XCTUnwrap(curtain.curtains[ObjectIdentifier(scene)])
        XCTAssertTrue(curtain.requiresUnlock)
        XCTAssertFalse(cover.isHidden)
        XCTAssertTrue(cover.isUserInteractionEnabled)
        cover.frame = .zero // Simulate stale geometry before a scene activation.
        curtain.didActivate(in: scene)
        XCTAssertTrue(cover === curtain.curtains[ObjectIdentifier(scene)])
        XCTAssertFalse(cover.isHidden)
        XCTAssertEqual(cover.frame, scene.coordinateSpace.bounds)
        let button = try XCTUnwrap(cover.rootViewController?.view.subviews.compactMap { $0 as? UIButton }.first)
        XCTAssertFalse(button.isHidden)
        button.sendActions(for: .touchUpInside)
        XCTAssertEqual(unlockRequests, 1)
        curtain.unlock()
        curtain.didActivate(in: scene)
        XCTAssertNil(curtain.curtains[ObjectIdentifier(scene)])
        XCTAssertFalse(curtain.requiresUnlock)
        // UIKit scene coverage and hit handling only; real Face ID and app-switcher pixels need an iPhone.
    }

    func testMediaPrivacySuspendsAndRetainsTheExistingBrowser() {
        let state = WebState()
        let entry = URL(string: "https://portal.invalid/dashboard")!
        let host = state.prepareHost(url: entry)
        let view = state.view
        XCTAssertFalse(view!.configuration.allowsPictureInPictureMediaPlayback)
        XCTAssertFalse(view!.configuration.allowsAirPlayForMediaPlayback)
        MediaPrivacyHub.shared.suspendAll()
        XCTAssertTrue(state.mediaSuspended)
        XCTAssertTrue(state.view === view)
        XCTAssertTrue(state.prepareHost(url: entry) === host)
        XCTAssertEqual(state.creationCount, 1)
        XCTAssertEqual(state.initialLoadCount, 0)
        XCTAssertTrue(state.view!.configuration.websiteDataStore.isPersistent)
        XCTAssertFalse(Bundle.main.object(forInfoDictionaryKey: "NSSupportsLiveActivities") as? Bool ?? false)
        XCTAssertNil(Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes"))
        state.dispose()
        // No real audio playback, camera, Dynamic Island or Live Activity was exercised.
    }
    func testIntegratedSystemBrowserRejectsLockedInsecureAndMissingPresenter() {
        let browser = IntegratedBrowserController()
        browser.open(portal: URL(string:"https://portal.invalid"), authorized:false)
        XCTAssertFalse(browser.active); XCTAssertNil(browser.controller)
        XCTAssertTrue(browser.status?.contains("Sblocca") == true)
        browser.open(portal: URL(string:"http://portal.invalid"), authorized:true)
        XCTAssertFalse(browser.active); XCTAssertNil(browser.controller)
        browser.open(portal: URL(string:"https://user:secret@portal.invalid"), authorized:true)
        XCTAssertFalse(browser.active); XCTAssertNil(browser.controller)
        browser.open(portal: URL(string:"https://portal.invalid"), authorized:true)
        XCTAssertFalse(browser.active); XCTAssertNil(browser.controller)
        XCTAssertFalse(browser.status?.contains("secret") == true)
        browser.suspendCapture(); browser.resumeMediaIfAllowed()
        XCTAssertFalse(browser.active,"No automatic opening on foreground")
    }

    func testRealIntegratedSafariRetainsBackgroundPageAndSeparatesUserClose() async throws {
        for _ in 0..<200 {
            if UIApplication.shared.applicationState == .active { break }
            try await Task.sleep(nanoseconds:100_000_000)
        }
        XCTAssertEqual(UIApplication.shared.applicationState,.active)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap{$0 as? UIWindowScene}.first{$0.activationState == .foregroundActive})
        let state = WebState(); state.entry=URL(string:"https://localhost:8843/dashboard")!
        state.setAuthorization(true)
        let host=state.prepareHost(url:state.entry!)
        let view=try XCTUnwrap(state.view)
        let browser=state.integratedBrowser
        let window=UIWindow(windowScene:scene);window.frame=scene.coordinateSpace.bounds
        let root=UIViewController();window.rootViewController=root
        let anchor=UIHostingController(rootView:Color.clear.background(IntegratedBrowserAnchor(browser:browser).frame(width:0,height:0)))
        root.addChild(anchor);root.view.addSubview(anchor.view);anchor.view.frame=root.view.bounds;anchor.didMove(toParent:root)
        root.view.addSubview(host);host.frame=root.view.bounds
        window.makeKeyAndVisible();host.layoutIfNeeded();anchor.view.layoutIfNeeded()
        let initialHostSize=host.bounds.size,initialViewSize=view.frame.size,initialZoom=view.scrollView.zoomScale
        defer { browser.closeForPrivacy();state.dispose();window.isHidden=true }
        var ready=false
        for _ in 0..<300 {
            if browser.presentationAnchor?.viewIfLoaded?.window != nil,
               (try? await view.evaluateJavaScript("document.readyState==='complete' && !!document.getElementById('fixtureReady')")) as? Bool == true {ready=true;break}
            try await Task.sleep(nanoseconds:100_000_000)
        }
        XCTAssertTrue(ready)
        _ = try await view.evaluateJavaScript("document.cookie='system_keep=ok; Path=/; Secure'; localStorage.setItem('system_keep','ok'); window.sameDocument='kept'; true")
        var dismissalCompletions = 0
        browser.open(
            portal: URL(string: "https://localhost:8843/system-browser-preview"),
            authorized: true,
            onUserDismissed: {
                dismissalCompletions += 1
                XCTAssertNil(root.presentedViewController, "The selector callback must run after UIKit dismissal")
            }
        )
        let safari=try XCTUnwrap(browser.controller)
        XCTAssertTrue(root.presentedViewController === safari)
        XCTAssertNil(safari.parent,"Safari must be modal, never a hidden child")
        XCTAssertEqual(safari.modalPresentationStyle,.fullScreen)
        XCTAssertFalse(safari.configuration.entersReaderIfAvailable)
        XCTAssertFalse(safari.configuration.barCollapsingEnabled)
        XCTAssertTrue(browser.active)
        // Observe our controlled site's server callback, not Safari's private view
        // hierarchy, content, cookies, navigation or media internals.
        let configuration=URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest=2;configuration.timeoutIntervalForResource=3
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        let network=URLSession(configuration:configuration);defer { network.invalidateAndCancel() }
        var played=false
        let deadline=Date().addingTimeInterval(45)
        while Date()<deadline {
            if let (data,_) = try? await network.data(from:URL(string:"https://localhost:8843/system-browser-status")!),
               let value=try? JSONSerialization.jsonObject(with:data) as? [String:Bool],value["played"] == true {played=true;break}
            try await Task.sleep(nanoseconds:200_000_000)
        }
        XCTAssertTrue(played,"The visible real Safari controller must play the controlled MP4")
        for _ in 0..<50 {
            if browser.initialLoadSucceeded != nil { break }
            try await Task.sleep(nanoseconds:100_000_000)
        }
        XCTAssertEqual(browser.initialLoadSucceeded,true)
        let curtain=PrivacyCurtain();curtain.lock {}
        MediaPrivacyHub.shared.suspendAll() // Background path: retain, never dismiss.
        state.setAuthorization(false) // Same production hook used by the Face ID lock.
        XCTAssertTrue(browser.active);XCTAssertTrue(browser.controller === safari)
        XCTAssertTrue(root.presentedViewController === safari)
        curtain.didActivate(in:scene)
        let cover=try XCTUnwrap(curtain.curtains[ObjectIdentifier(scene)])
        XCTAssertFalse(cover.isHidden);XCTAssertTrue(cover.isUserInteractionEnabled)
        XCTAssertEqual(cover.frame,scene.coordinateSpace.bounds)
        XCTAssertEqual(cover.rootViewController?.view.backgroundColor?.cgColor.alpha,1)
        state.setAuthorization(true)
        curtain.unlock();curtain.didActivate(in:scene)
        XCTAssertTrue(browser.active);XCTAssertTrue(browser.controller === safari)
        XCTAssertTrue(root.presentedViewController === safari,"Background/unlock must not dismiss or recreate Safari")
        XCTAssertEqual(dismissalCompletions, 0, "Background and lock must not invoke the Fine selector")
        host.layoutIfNeeded()
        XCTAssertEqual(host.bounds.size,initialHostSize);XCTAssertEqual(view.frame.size,initialViewSize)
        XCTAssertEqual(host.transform,.identity);XCTAssertEqual(view.transform,.identity);XCTAssertEqual(view.scrollView.zoomScale,initialZoom)
        let kept=try await view.evaluateJavaScript("sameDocument==='kept' && document.cookie.includes('system_keep=ok') && localStorage.getItem('system_keep')==='ok'") as? Bool
        XCTAssertEqual(kept,true)
        XCTAssertTrue(state.view === view);XCTAssertEqual(state.creationCount,1);XCTAssertEqual(state.initialLoadCount,1)
        browser.safariViewControllerDidFinish(safari) // Explicit Done is the path that destroys this controller.
        XCTAssertFalse(browser.active);XCTAssertNil(browser.controller)
        for _ in 0..<100 {
            if root.presentedViewController == nil && browser.presentationAnchor?.viewIfLoaded?.window != nil {break}
            try await Task.sleep(nanoseconds:50_000_000)
        }
        XCTAssertNil(root.presentedViewController)
        XCTAssertEqual(dismissalCompletions, 1)
        browser.open(
            portal: URL(string: "https://localhost:8843/system-browser-preview#portal-2"),
            authorized: true,
            onUserDismissed: {
                dismissalCompletions += 1
                XCTAssertNil(root.presentedViewController)
            }
        )
        XCTAssertTrue(browser.active)
        let second=try XCTUnwrap(browser.controller)
        XCTAssertFalse(second === safari,"A voluntary close followed by an explicit opening must create a new controller")
        XCTAssertTrue(root.presentedViewController === second)
        var retained=false
        let persistenceDeadline=Date().addingTimeInterval(20)
        while Date()<persistenceDeadline {
            if let (data,_) = try? await network.data(from:URL(string:"https://localhost:8843/system-browser-session-status")!),
               let value=try? JSONSerialization.jsonObject(with:data) as? [String:Bool],value["retained"] == true {retained=true;break}
            try await Task.sleep(nanoseconds:200_000_000)
        }
        XCTAssertTrue(retained,"A second visible Safari controller must retain the controlled normal-session cookie and localStorage")
        browser.safariViewControllerDidFinish(second) // Standard Done callback.
        XCTAssertFalse(browser.active);XCTAssertNil(browser.controller)
        for _ in 0..<100 {
            if root.presentedViewController == nil && browser.presentationAnchor?.viewIfLoaded?.window != nil && UIApplication.shared.applicationState == .active {break}
            try await Task.sleep(nanoseconds:50_000_000)
        }
        XCTAssertNil(root.presentedViewController,"UIKit must finish dismissal before a fresh user opening")
        XCTAssertEqual(dismissalCompletions, 2)
        browser.open(
            portal: URL(string: "https://localhost:8843/dashboard#portal-3"),
            authorized: true,
            onUserDismissed: {
                dismissalCompletions += 1
                XCTAssertNil(root.presentedViewController)
            }
        )
        XCTAssertTrue(browser.active)
        let third=try XCTUnwrap(browser.controller)
        MediaPrivacyHub.shared.suspendAll() // Background path: same modal, no homepage navigation.
        XCTAssertTrue(browser.active);XCTAssertTrue(browser.controller === third)
        XCTAssertTrue(root.presentedViewController === third)
        browser.resumeMediaIfAllowed();XCTAssertTrue(browser.active);XCTAssertTrue(browser.controller === third)
        browser.closeByUser()
        XCTAssertFalse(browser.active);XCTAssertNil(browser.controller)
        for _ in 0..<100 {
            if root.presentedViewController == nil && dismissalCompletions == 3 { break }
            try await Task.sleep(nanoseconds:50_000_000)
        }
        XCTAssertNil(root.presentedViewController)
        XCTAssertEqual(dismissalCompletions, 3, "Three voluntary closes must complete without overlapping presentations")
        browser.open(
            portal: URL(string: "https://localhost:8843/system-browser-preview"),
            authorized: true,
            onUserDismissed: {
                dismissalCompletions += 1
                XCTAssertNil(root.presentedViewController)
            }
        )
        XCTAssertTrue(browser.active)
        let fourth = try XCTUnwrap(browser.controller)
        XCTAssertTrue(root.presentedViewController === fourth, "Portal 1 must be immediately presentable after Portal 3 Fine")
        XCTAssertFalse(fourth === third)
        browser.safariViewControllerDidFinish(fourth)
        for _ in 0..<100 {
            if root.presentedViewController == nil && dismissalCompletions == 4 { break }
            try await Task.sleep(nanoseconds:50_000_000)
        }
        XCTAssertNil(root.presentedViewController)
        XCTAssertEqual(dismissalCompletions, 4, "1 → Fine → 2 → Fine → 3 → Fine → 1 → Fine must remain ordered")
        host.layoutIfNeeded()
        XCTAssertEqual(host.bounds.size,initialHostSize);XCTAssertEqual(view.frame.size,initialViewSize)
        XCTAssertEqual(host.transform,.identity);XCTAssertEqual(view.transform,.identity);XCTAssertEqual(view.scrollView.zoomScale,initialZoom)
        XCTAssertTrue(state.view === view)
        // Simulator + synthetic HTTPS MP4 only. No service/DRM/physical iPhone proof.
    }

}
