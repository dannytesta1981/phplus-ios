import SwiftUI
import WebKit
import AVFoundation

// A deliberately separate WKWebView baseline. It shares the user's persistent
// WebKit data, but none of the phplus player hooks or experimental media policy.
@MainActor final class CleanBrowserState: ObservableObject {
    let portal: Portal
    let websiteDataStore: WKWebsiteDataStore = .default()
    let streamingTest = StreamingTestRecorder(browser: .clean)
    var diagnosticScriptsWanted: Bool {
        streamingTest.isActive && streamingTest.instrumentationEnabled
    }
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

    func recordStreaming(_ category: String, _ detail: String, tag: String? = nil) {
        streamingTest.record(category, detail, tag: tag)
    }

    func startStreamingTest(useJavaScript: Bool) {
        streamingTest.start(instrumentation: useJavaScript)
        refreshDiagnosticScripts()
        recordStreaming("SESSIONE", useJavaScript
            ? "Modalità Browser pulito con diagnostica JavaScript temporanea esplicitamente autorizzata"
            : "Modalità Browser pulito senza script: soltanto eventi nativi osservabili")
        recordStreaming("PROFILO BROWSER", "WKWebView standard; nessuna modifica User-Agent o policy media")
        if useJavaScript { inspectPlayback() }
        else {
            recordStreaming("PLAYER", "Promise play(), eventi DOM, overlay e stati del player Non osservabili senza diagnostica JavaScript")
        }
    }

    func stopStreamingTest() {
        guard streamingTest.isActive else { return }
        streamingTest.stop()
        refreshDiagnosticScripts()
    }

    func refreshDiagnosticScripts() {
        guard let coordinator = retainedCoordinator else { return }
        for webView in coordinator.windows {
            let content = webView.configuration.userContentController
            content.removeScriptMessageHandler(forName: "phplusMedia")
            content.removeAllUserScripts()
            guard diagnosticScriptsWanted else { continue }
            content.add(coordinator, name: "phplusMedia")
            content.addUserScript(WKUserScript(source: MediaDiagnostics.script, injectionTime: .atDocumentStart, forMainFrameOnly: false))
            Task { @MainActor [weak webView] in
                try? await webView?.evaluateJavaScript(MediaDiagnostics.script)
            }
        }
    }

    func inspectPlayback() {
        guard diagnosticScriptsWanted else {
            recordStreaming("PLAYER", "Ispezione JavaScript Non osservabile: attiva esplicitamente la diagnostica nel test guidato")
            return
        }
        guard let webView = view else {
            recordStreaming("WEBKIT", "Non osservabile: WebView non disponibile")
            return
        }
        Task { @MainActor [weak self, weak webView] in
            guard let self, let webView else { return }
            self.recordStreaming("APP MEDIA", "Controllo: app attiva=\(UIApplication.shared.applicationState == .active), sbloccata=\(self.authorized), sospesa da app=\(self.mediaSuspended), finestra visibile=\(webView.window?.isHidden == false)")
            let resources = try? await webView.callAsyncJavaScript("const entries=performance.getEntriesByType('resource').slice(-200); return {observable:entries.some(e=>typeof e.responseStatus==='number' && e.responseStatus>0),unauthorized:entries.filter(e=>e.responseStatus===401 || e.responseStatus===403).length,missing:entries.filter(e=>e.responseStatus===404).length,server:entries.filter(e=>e.responseStatus>=500 && e.responseStatus<=599).length};", arguments: [:], in: nil, contentWorld: .page) as? [String: Any]
            if let resources {
                let unauthorized = max(0, min(resources["unauthorized"] as? Int ?? 0, 200))
                let missing = max(0, min(resources["missing"] as? Int ?? 0, 200))
                let server = max(0, min(resources["server"] as? Int ?? 0, 200))
                self.recordStreaming("RISORSE PAGINA", "Stati HTTP osservabili=\((resources["observable"] as? Bool) == true); 401/403=\(unauthorized); 404=\(missing); 5xx=\(server). Risorse generiche, non necessariamente il video; rete nativa e cross-origin possono restare Non osservabili")
            } else {
                self.recordStreaming("RISORSE PAGINA", "Stati HTTP delle risorse Non osservabili in questo contesto")
            }
            let capabilities = try? await webView.callAsyncJavaScript("return {mediaSource:typeof MediaSource!=='undefined',managedMediaSource:typeof ManagedMediaSource!=='undefined',eme:typeof navigator.requestMediaKeySystemAccess==='function',legacyKeys:typeof WebKitMediaKeys!=='undefined',hls:!!document.createElement('video').canPlayType('application/vnd.apple.mpegurl'),mp4:!!document.createElement('video').canPlayType('video/mp4')};", arguments: [:], in: nil, contentWorld: .page) as? [String: Any]
            if let capabilities {
                let names = ["mediaSource", "managedMediaSource", "eme", "legacyKeys", "hls", "mp4"]
                let flags = names.map { key in key + "=" + ((capabilities[key] as? Bool).map { $0 ? "sì" : "no" } ?? "non osservabile") }.joined(separator: ", ")
                self.recordStreaming("PLAYER", "API/formati dichiarati: " + flags + ". Non verifica codec specifico, licenza FairPlay o accesso al video")
            } else {
                self.recordStreaming("PLAYER", "MediaSource, ManagedMediaSource, HLS ed EME Non osservabili in questo contesto")
            }
            let frames = try? await webView.callAsyncJavaScript("const items=Array.from(document.querySelectorAll('iframe')).slice(0,50);const has=(f,name)=>{try{return (f.getAttribute('allow')||'').toLowerCase().includes(name)}catch(_){return false}};return {count:items.length,autoplay:items.filter(f=>has(f,'autoplay')).length,encrypted:items.filter(f=>has(f,'encrypted-media')).length,fullscreen:items.filter(f=>has(f,'fullscreen')).length,sandboxed:items.filter(f=>f.hasAttribute('sandbox')).length};", arguments: [:], in: nil, contentWorld: .page) as? [String: Any]
            if let frames {
                self.recordStreaming("IFRAME", "Frame incorporati nel documento principale=\(max(0,min(frames["count"] as? Int ?? 0,50))); allow autoplay=\(max(0,min(frames["autoplay"] as? Int ?? 0,50))), encrypted-media=\(max(0,min(frames["encrypted"] as? Int ?? 0,50))), fullscreen=\(max(0,min(frames["fullscreen"] as? Int ?? 0,50))), sandbox=\(max(0,min(frames["sandboxed"] as? Int ?? 0,50))). Origini e attributi grezzi omessi; frame non raggiunti Non osservabili")
            } else {
                self.recordStreaming("IFRAME", "Contesto e Permissions Policy degli iframe Non osservabili")
            }
            let inspectedURL = webView.url
            let cookies = await webView.configuration.websiteDataStore.httpCookieStore.phplusCookieSnapshot()
            if webView.url == inspectedURL {
                let host = inspectedURL?.host?.lowercased() ?? ""
                let relevant = cookies.filter { cookie in
                    let domain = cookie.domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
                    return !host.isEmpty && (host == domain || host.hasSuffix("." + domain))
                }
                self.recordStreaming("SESSIONE SITO", "Cookie visibili per il dominio della pagina=\(relevant.count), persistenti=\(relevant.filter { !$0.isSessionOnly }.count). Nessun nome o valore esportato; i conteggi non dimostrano autenticazione o autorizzazione")
            } else {
                self.recordStreaming("SESSIONE SITO", "Cookie Non osservabili: la pagina è cambiata durante il controllo")
            }
            let result = try? await webView.callAsyncJavaScript("return Array.from(document.querySelectorAll('video,audio')).slice(0,8).map(v=>({ready:v.readyState,network:v.networkState,paused:v.paused,time:Number.isFinite(v.currentTime)?v.currentTime:-1,muted:v.muted,inline:v.localName==='video'?v.playsInline:null,fullscreen:document.fullscreenElement===v || v.webkitDisplayingFullscreen===true,hidden:document.visibilityState==='hidden',error:v.error?.code || 0}));", arguments: [:], in: nil, contentWorld: .page) as? [[String: Any]]
            guard let result else {
                self.recordStreaming("STREAMING", "Nessun dato osservabile: player incorporato, protetto o script non disponibile")
                return
            }
            if result.isEmpty {
                self.recordStreaming("STREAMING", "Nessun player osservabile nel documento principale; iframe e contesti protetti restano Non osservabili")
            }
            for item in result {
                let inline = (item["inline"] as? Bool).map { $0 ? "sì" : "no" } ?? "non applicabile"
                self.recordStreaming("STREAMING", "readyState=\(item["ready"] as? Int ?? -1), networkState=\(item["network"] as? Int ?? -1), pausa=\(item["paused"] as? Bool ?? true), tempo=\(item["time"] as? Double ?? -1), muto=\(item["muted"] as? Bool ?? false), inline=\(inline), fullscreen=\(item["fullscreen"] as? Bool ?? false), documento nascosto=\(item["hidden"] as? Bool ?? false), errore=\(item["error"] as? Int ?? -1). Non determina da solo una causa cookie o DRM")
            }
        }
    }

    func setAuthorization(_ allowed: Bool) {
        authorized = allowed
        if allowed {
            if mediaSuspended {
                recordStreaming("APP MEDIA", "Riproduzione nuovamente consentita dopo sblocco; nessun avvio automatico da phplus")
            }
            mediaSuspended = false
            loadInitialIfNeeded()
        } else {
            retainedCoordinator?.suspendMedia(reason: "Blocco di sicurezza")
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
        // customUserAgent, PiP, AirPlay and player prototypes. Diagnostic scripts
        // and their handler exist only during an explicitly instrumented test.
        let coordinator = retainedCoordinator ?? CleanBrowserView.Coordinator(state: self)
        retainedCoordinator = coordinator
        if diagnosticScriptsWanted {
            configuration.userContentController.add(coordinator, name: "phplusMedia")
            configuration.userContentController.addUserScript(WKUserScript(source: MediaDiagnostics.script, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        }
        let webView = WKWebView(frame: .zero, configuration: configuration)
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
        retainedCoordinator?.suspendMedia(reason: "Passaggio in background")
    }

    func becameActive() {
        guard authorized else { return }
        if mediaSuspended {
            recordStreaming("APP MEDIA", "Ritorno in foreground; riproduzione consentita ma non riavviata automaticamente")
        }
        mediaSuspended = false
    }

    func close() {
        retainedCoordinator?.suspendMedia(reason: "Ritorno esplicito alla scelta dei portali")
        stopStreamingTest()
    }

    func prepareForDataRemoval(resetPage: Bool) {
        if resetPage {
            retainedCoordinator?.cleanup()
            stopStreamingTest()
            retainedCoordinator = nil
            retainedHost = nil
            view = nil
            initialLoadStarted = false
            needsExplicitReload = true
            hasPopup = false
            browserID = UUID()
        } else {
            retainedCoordinator?.suspendMedia(reason: "Preparazione rimozione dati web richiesta dall’utente")
            stopStreamingTest()
            retainedCoordinator?.windows.forEach { $0.stopLoading() }
        }
    }

    func dispose() {
        retainedCoordinator?.cleanup()
        stopStreamingTest()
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

    @MainActor final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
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
            WebSessionRegistry.shared.applyWebInspector(to: webView)
            // UIKit/SwiftUI portal-pop gestures are disabled by the scoped view.
            // WebKit's own back/forward history and site gestures remain intact.
            webView.allowsBackForwardNavigationGestures = true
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
            state.recordStreaming("APP MEDIA", "Chiusura esplicita di una finestra popup; media e acquisizione della finestra interrotti")
            for view in windows[index...] {
                view.stopLoading()
                view.closeAllMediaPresentations { [weak self] in
                    Task { @MainActor in self?.state.recordStreaming("APP MEDIA", "WebKit ha completato closeAllMediaPresentations per il popup") }
                }
                view.pauseAllMediaPlayback { [weak self] in
                    Task { @MainActor in self?.state.recordStreaming("APP MEDIA", "WebKit ha completato pauseAllMediaPlayback per il popup") }
                }
                view.setCameraCaptureState(.none, completionHandler: nil)
                view.setMicrophoneCaptureState(.none, completionHandler: nil)
                view.configuration.userContentController.removeScriptMessageHandler(forName: "phplusMedia")
                view.configuration.userContentController.removeAllUserScripts()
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

        func suspendMedia(reason: String = "Protezione privacy / chiusura sessione") {
            guard !state.mediaSuspended else { return }
            state.recordStreaming("APP MEDIA", "Interruzione richiesta da phplus: " + reason)
            state.mediaSuspended = true
            for view in windows {
                view.closeAllMediaPresentations { [weak self] in
                    Task { @MainActor in self?.state.recordStreaming("APP MEDIA", "WebKit ha completato closeAllMediaPresentations") }
                }
                view.pauseAllMediaPlayback { [weak self] in
                    Task { @MainActor in self?.state.recordStreaming("APP MEDIA", "WebKit ha completato pauseAllMediaPlayback") }
                }
                view.setCameraCaptureState(.none, completionHandler: nil)
                view.setMicrophoneCaptureState(.none, completionHandler: nil)
            }
        }

        func cleanup() {
            suspendMedia(reason: "Chiusura e pulizia della sessione Browser pulito")
            for view in windows {
                view.stopLoading()
                view.closeAllMediaPresentations(completionHandler: nil)
                view.pauseAllMediaPlayback(completionHandler: nil)
                view.setCameraCaptureState(.none, completionHandler: nil)
                view.setMicrophoneCaptureState(.none, completionHandler: nil)
                view.configuration.userContentController.removeScriptMessageHandler(forName: "phplusMedia")
                view.configuration.userContentController.removeAllUserScripts()
                view.navigationDelegate = nil
                view.uiDelegate = nil
                view.removeFromSuperview()
            }
            windows.removeAll()
            state.view = nil
            state.hasPopup = false
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            state.recordStreaming("WEBKIT", "Navigazione provvisoria iniziata; URL omesso")
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            state.errorMessage = nil
            state.recordStreaming("WEBKIT", "Documento caricato; eventi precedenti possono appartenere al documento precedente")
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            report(error)
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            report(error)
        }

        func report(_ error: Error) {
            let code = (error as NSError).code
            state.recordStreaming("WEBKIT", "Caricamento fallito, codice NSError \(code); dominio e URL omessi")
            if code != NSURLErrorCancelled {
                state.errorMessage = "Caricamento non riuscito (codice \(code)). Cookie e sessione WebKit non sono stati rimossi."
            }
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            state.errorMessage = "Il processo WebKit è stato terminato. Usa Ricarica per riprovare."
            state.recordStreaming("WEBKIT", "Processo contenuti WebKit terminato; eventi successivi Non osservabili fino al ricaricamento")
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            decisionHandler(WebNavigationPolicy.allows(navigationAction.request.url) ? .allow : .cancel)
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
            if let response = navigationResponse.response as? HTTPURLResponse, response.statusCode >= 400 {
                state.recordStreaming("RISPOSTA SITO", "HTTP \(response.statusCode); origine e percorso omessi. Il codice non dimostra da solo un limite della WebView")
            }
            decisionHandler(.allow)
        }

        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            guard let host, windows.count < 4, navigationAction.targetFrame == nil else { return nil }
            if let scheme = navigationAction.request.url?.scheme?.lowercased(), !["https", "about"].contains(scheme) { return nil }
            // Keep WebKit's supplied opener/storage configuration. No user-agent
            // or experimental media flags are introduced. Instrumentation is
            // inherited only while the user has explicitly enabled it.
            configuration.websiteDataStore = state.websiteDataStore
            configuration.allowsInlineMediaPlayback = true
            if state.diagnosticScriptsWanted {
                configuration.userContentController.add(self, name: "phplusMedia")
                configuration.userContentController.addUserScript(WKUserScript(source: MediaDiagnostics.script, injectionTime: .atDocumentStart, forMainFrameOnly: false))
            }
            let popup = WKWebView(frame: .zero, configuration: configuration)
            attach(popup, to: host)
            return popup
        }

        func webViewDidClose(_ webView: WKWebView) { close(webView) }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.name == "phplusMedia", state.diagnosticScriptsWanted,
                  let body = message.body as? [String: Any],
                  let code = body["code"] as? String,
                  let detail = MediaDiagnostics.messages[code] else { return }
            let frame = message.frameInfo.isMainFrame ? "principale" : "incorporato"
            let safeDetail = detail.1 + MediaDiagnostics.snapshotDetail(from: body) + MediaDiagnostics.selectionDetail(from: body)
            state.recordStreaming(detail.0, "[\(frame)] " + safeDetail, tag: code)
        }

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
    @State private var streamingTestPresented = false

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
        .background(BrowserNavigationGestureScope().frame(width: 0, height: 0).allowsHitTesting(false).accessibilityHidden(true))
        .navigationTitle(state.streamingTest.isActive ? "● Test attivo · pulito" : "Browser pulito")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Portali") { state.close(); dismiss() }
            }
            ToolbarItem(placement: .principal) {
                VStack(spacing: 1) {
                    Text(state.streamingTest.isActive ? "● Test attivo · pulito" : "Browser pulito").font(.headline)
                    Text(portal.title).font(.caption).foregroundStyle(.secondary)
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Pagina iniziale", systemImage: "house") { state.openEntry() }
                    Button("Ricarica", systemImage: "arrow.clockwise") { state.reload() }
                    Button(state.streamingTest.isActive ? "Test streaming attivo — pulito" : "Avvia test streaming",
                           systemImage: state.streamingTest.isActive ? "record.circle" : "play.circle") {
                        streamingTestPresented = true
                    }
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
        .sheet(isPresented: $streamingTestPresented) {
            StreamingTestView(recorder: state.streamingTest, allowsInstrumentationChoice: true,
                              onStart: { enabled in state.startStreamingTest(useJavaScript: enabled) },
                              onStop: { state.stopStreamingTest() })
        }
        .onAppear { state.setAuthorization(security.unlocked) }
        .onChange(of: security.unlocked) { _, unlocked in
            if !unlocked { streamingTestPresented = false }
            state.setAuthorization(unlocked)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                streamingTestPresented = false
                state.backgrounded()
            } else if phase == .active {
                state.becameActive()
            }
        }
        .onDisappear {
            if UIApplication.shared.applicationState == .active { state.close() }
        }
    }
}
