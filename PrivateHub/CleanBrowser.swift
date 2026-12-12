import SwiftUI
import WebKit
import AVFoundation

// A deliberately separate WKWebView baseline. It shares the user's persistent
// WebKit data, but none of the phplus player hooks or experimental media policy.
@MainActor final class CleanBrowserState: ObservableObject {
    let portal: Portal
    let websiteDataStore: WKWebsiteDataStore = .default()
    @Published var errorMessage: String?
    @Published var hasPopup = false
    @Published var needsExplicitReload = false
    @Published var browserID = UUID()
    weak var view: WKWebView?
    var retainedHost: UIView?
    var retainedCoordinator: CleanBrowserView.Coordinator?
    var authorized = false
    var mediaSuspended = false
    private var initialLoadStarted = false

    init(portal: Portal) {
        self.portal = portal
        WebSessionRegistry.shared.register(self)
    }

    func setAuthorization(_ allowed: Bool) {
        authorized = allowed
        if allowed {
            mediaSuspended = false
            loadInitialIfNeeded()
        } else {
            retainedCoordinator?.suspendMedia()
        }
    }

    func prepareHost() -> UIView {
        if let retainedHost { return retainedHost }
        let host = UIView()
        host.backgroundColor = .systemBackground
        retainedHost = host
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = websiteDataStore
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        configuration.allowsInlineMediaPlayback = true
        // Deliberately untouched: mediaTypesRequiringUserActionForPlayback,
        // customUserAgent, PiP, AirPlay, user scripts and player prototypes.
        let webView = WKWebView(frame: .zero, configuration: configuration)
        let coordinator = retainedCoordinator ?? CleanBrowserView.Coordinator(state: self)
        retainedCoordinator = coordinator
        coordinator.attach(webView, to: host)
        loadInitialIfNeeded()
        return host
    }

    func loadInitialIfNeeded() {
        guard authorized, !needsExplicitReload, !initialLoadStarted,
              let webView = retainedCoordinator?.windows.first,
              let entry = URL(string: portal.url) else { return }
        initialLoadStarted = true
        webView.load(URLRequest(url: entry))
    }

    func openEntry() {
        guard authorized, let entry = URL(string: portal.url), let webView = retainedCoordinator?.windows.first else { return }
        needsExplicitReload = false
        errorMessage = nil
        initialLoadStarted = true
        retainedCoordinator?.closeAllPopups()
        webView.load(URLRequest(url: entry))
    }

    func reload() {
        guard authorized else { return }
        errorMessage = nil
        view?.reload()
    }

    func backgrounded() {
        retainedCoordinator?.suspendMedia()
    }

    func becameActive() {
        guard authorized else { return }
        // Do not call play(): the site/user controls when playback restarts.
        mediaSuspended = false
    }

    func close() {
        retainedCoordinator?.suspendMedia()
    }

    func prepareForDataRemoval(resetPage: Bool) {
        if resetPage {
            retainedCoordinator?.cleanup()
            retainedCoordinator = nil
            retainedHost = nil
            view = nil
            initialLoadStarted = false
            needsExplicitReload = true
            hasPopup = false
            browserID = UUID()
        } else {
            retainedCoordinator?.suspendMedia()
            retainedCoordinator?.windows.forEach { $0.stopLoading() }
        }
    }

    func dispose() {
        retainedCoordinator?.cleanup()
        retainedCoordinator = nil
        retainedHost = nil
        view = nil
    }
}

struct CleanBrowserView: UIViewRepresentable {
    @ObservedObject var state: CleanBrowserState

    func makeUIView(context: Context) -> UIView { state.prepareHost() }
    func updateUIView(_ uiView: UIView, context: Context) {}
    static func dismantleUIView(_ uiView: UIView, coordinator: Coordinator) {}
    func makeCoordinator() -> Coordinator {
        if let retained = state.retainedCoordinator { return retained }
        let value = Coordinator(state: state)
        state.retainedCoordinator = value
        return value
    }

    @MainActor final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        let state: CleanBrowserState
        weak var host: UIView?
        var windows: [WKWebView] = []

        init(state: CleanBrowserState) {
            self.state = state
            super.init()
        }

        func attach(_ webView: WKWebView, to host: UIView) {
            self.host = host
            webView.translatesAutoresizingMaskIntoConstraints = false
            webView.navigationDelegate = self
            webView.uiDelegate = self
            webView.allowsBackForwardNavigationGestures = false
            host.addSubview(webView)
            NSLayoutConstraint.activate([
                webView.leadingAnchor.constraint(equalTo: host.leadingAnchor),
                webView.trailingAnchor.constraint(equalTo: host.trailingAnchor),
                webView.topAnchor.constraint(equalTo: host.topAnchor),
                webView.bottomAnchor.constraint(equalTo: host.bottomAnchor)
            ])
            windows.append(webView)
            state.view = webView
            state.hasPopup = windows.count > 1
        }

        func close(_ webView: WKWebView) {
            guard let index = windows.firstIndex(where: { $0 === webView }), index > 0 else { return }
            for view in windows[index...] {
                view.stopLoading()
                view.closeAllMediaPresentations(completionHandler: nil)
                view.pauseAllMediaPlayback(completionHandler: nil)
                view.setCameraCaptureState(.none, completionHandler: nil)
                view.setMicrophoneCaptureState(.none, completionHandler: nil)
                view.removeFromSuperview()
                view.navigationDelegate = nil
                view.uiDelegate = nil
            }
            windows.removeSubrange(index...)
            state.view = windows.last
            state.hasPopup = !windows.dropFirst().isEmpty
        }

        func closeAllPopups() {
            if windows.count > 1 { close(windows[1]) }
        }

        func suspendMedia() {
            guard !state.mediaSuspended else { return }
            state.mediaSuspended = true
            for view in windows {
                view.closeAllMediaPresentations(completionHandler: nil)
                view.pauseAllMediaPlayback(completionHandler: nil)
                view.setCameraCaptureState(.none, completionHandler: nil)
                view.setMicrophoneCaptureState(.none, completionHandler: nil)
            }
        }

        func cleanup() {
            suspendMedia()
            for view in windows {
                view.stopLoading()
                view.closeAllMediaPresentations(completionHandler: nil)
                view.pauseAllMediaPlayback(completionHandler: nil)
                view.setCameraCaptureState(.none, completionHandler: nil)
                view.setMicrophoneCaptureState(.none, completionHandler: nil)
                view.navigationDelegate = nil
                view.uiDelegate = nil
                view.removeFromSuperview()
            }
            windows.removeAll()
            state.view = nil
            state.hasPopup = false
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            state.errorMessage = nil
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            report(error)
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            report(error)
        }

        func report(_ error: Error) {
            let code = (error as NSError).code
            if code != NSURLErrorCancelled {
                state.errorMessage = "Caricamento non riuscito (codice \(code)). Cookie e sessione WebKit non sono stati rimossi."
            }
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            state.errorMessage = "Il processo WebKit è stato terminato. Usa Ricarica per riprovare."
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            decisionHandler(WebNavigationPolicy.allows(navigationAction.request.url) ? .allow : .cancel)
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
            decisionHandler(.allow)
        }

        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            guard let host, windows.count < 4, navigationAction.targetFrame == nil else { return nil }
            if let scheme = navigationAction.request.url?.scheme?.lowercased(), !["https", "about"].contains(scheme) { return nil }
            // Keep WebKit's supplied opener/storage configuration. No phplus
            // scripts, user-agent or experimental media flags are introduced.
            configuration.websiteDataStore = state.websiteDataStore
            configuration.allowsInlineMediaPlayback = true
            let popup = WKWebView(frame: .zero, configuration: configuration)
            attach(popup, to: host)
            return popup
        }

        func webViewDidClose(_ webView: WKWebView) { close(webView) }

        func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType, decisionHandler: @escaping (WKPermissionDecision) -> Void) {
            let active = state.authorized && !state.mediaSuspended && UIApplication.shared.applicationState == .active
            guard CapturePolicy.allows(requestScheme: origin.protocol, requestHost: origin.host, requestPort: origin.port, frameScheme: frame.securityOrigin.protocol, frameHost: frame.securityOrigin.host, framePort: frame.securityOrigin.port, pageScheme: webView.url?.scheme, active: active),
                  windows.last === webView, webView.window?.isHidden == false else {
                decisionHandler(.deny)
                return
            }
            let camera: Bool
            let microphone: Bool
            switch type {
            case .camera: camera = true; microphone = false
            case .microphone: camera = false; microphone = true
            case .cameraAndMicrophone: camera = true; microphone = true
            @unknown default:
                decisionHandler(.deny)
                return
            }
            let statuses = (camera ? [AVCaptureDevice.authorizationStatus(for: .video)] : []) + (microphone ? [AVCaptureDevice.authorizationStatus(for: .audio)] : [])
            guard CaptureConsentPolicy.decision(statuses) == .prompt else {
                decisionHandler(.deny)
                return
            }
            // WebKit owns the trusted origin-specific prompt and iOS consent.
            decisionHandler(.prompt)
        }
    }
}

struct CleanPortalView: View {
    @EnvironmentObject private var security: SecurityController
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dismiss) private var dismiss
    let portal: Portal
    @ObservedObject var state: CleanBrowserState

    var body: some View {
            ZStack {
                VStack(spacing: 0) {
                    if let message = state.errorMessage {
                        Text(message).font(.footnote).padding(8)
                    }
                    ZStack {
                        CleanBrowserView(state: state).id(state.browserID)
                        if state.needsExplicitReload {
                            VStack(spacing: 16) {
                                Text("Dati web aggiornati")
                                Button("Apri pagina iniziale") { state.openEntry() }.buttonStyle(.borderedProminent)
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(Color(uiColor: .systemBackground))
                        }
                    }
                }
                .allowsHitTesting(security.unlocked && scenePhase == .active)
                if !security.unlocked || scenePhase != .active {
                    Color(uiColor: .systemBackground).ignoresSafeArea()
                    VStack(spacing: 16) {
                        Image(systemName: "lock.shield").font(.largeTitle)
                        Text("phplus").font(.title.bold())
                    }
                }
            }
            .navigationTitle("Browser pulito")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Chiudi") { state.close(); dismiss() }
                }
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 1) {
                        Text("Browser pulito").font(.headline)
                        Text(portal.title).font(.caption).foregroundStyle(.secondary)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("Pagina iniziale", systemImage: "house") { state.openEntry() }
                        Button("Ricarica", systemImage: "arrow.clockwise") { state.reload() }
                        if state.hasPopup {
                            Button("Chiudi finestra del sito", systemImage: "xmark") { state.retainedCoordinator?.closeAllPopups() }
                        }
                    } label: { Image(systemName: "ellipsis.circle") }
                }
                ToolbarItemGroup(placement: .bottomBar) {
                    Button { state.view?.goBack() } label: { Image(systemName: "chevron.left") }
                        .disabled(state.view?.canGoBack != true)
                    Button { state.view?.goForward() } label: { Image(systemName: "chevron.right") }
                        .disabled(state.view?.canGoForward != true)
                }
            }
        .onAppear { state.setAuthorization(security.unlocked) }
        .onChange(of: security.unlocked) { _, unlocked in state.setAuthorization(unlocked) }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { state.backgrounded() }
            else if phase == .active { state.becameActive() }
        }
        .onDisappear {
            if UIApplication.shared.applicationState == .active { state.close() }
        }
    }
}
