import SwiftUI
import LocalAuthentication
import WebKit
import AVFoundation

@main
struct phplusApp: App {
    @UIApplicationDelegateAdaptor(PrivacyDelegate.self) private var privacy
    @StateObject private var security = SecurityController()
    var body: some Scene {
        WindowGroup {
            RootView(curtain: privacy.curtain).environmentObject(security)
        }
    }
}

@MainActor final class PrivacyDelegate: NSObject, UIApplicationDelegate {
    let curtain = PrivacyCurtain()
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        NotificationCenter.default.addObserver(self, selector: #selector(hideContent(_:)), name: UIScene.willDeactivateNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(showContent(_:)), name: UIScene.didActivateNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(backgrounded), name: UIApplication.didEnterBackgroundNotification, object: nil)
        return true
    }
    @objc private func hideContent(_ notification: Notification) {
        if let scene = notification.object as? UIWindowScene { curtain.hide(in: scene) }
    }
    @objc private func showContent(_ notification: Notification) {
        if let scene = notification.object as? UIWindowScene { curtain.didActivate(in: scene) }
        MediaPrivacyHub.shared.resumeVisible()
    }
    @objc private func backgrounded() { MediaPrivacyHub.shared.suspendAll() }
}

enum PortalOpeningMode: String, Codable, CaseIterable, Identifiable {
    case phplus
    case safariIntegrated
    case external

    var id: String { rawValue }
    var title: String {
        switch self {
        case .phplus: "Browser phplus"
        case .safariIntegrated: "Safari integrato"
        case .external: "Browser esterno"
        }
    }
}

struct Portal: Codable, Identifiable, Equatable, Hashable {
    var id: Int
    var title: String
    var url: String
    var openingMode: PortalOpeningMode
    var externalBrowser: ExternalBrowser

    init(id: Int, title: String, url: String, openingMode: PortalOpeningMode = .phplus, externalBrowser: ExternalBrowser = .systemDefault) {
        self.id = id
        self.title = title
        self.url = url
        self.openingMode = openingMode
        self.externalBrowser = externalBrowser
    }

    private enum CodingKeys: String, CodingKey { case id, title, url, openingMode, externalBrowser }
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(Int.self, forKey: .id)
        title = try values.decode(String.self, forKey: .title)
        url = try values.decode(String.self, forKey: .url)
        // 1.x files contain only id/title/url. Their behavior and data stay unchanged.
        openingMode = try values.decodeIfPresent(PortalOpeningMode.self, forKey: .openingMode) ?? .phplus
        externalBrowser = try values.decodeIfPresent(ExternalBrowser.self, forKey: .externalBrowser) ?? .systemDefault
    }
}

@MainActor final class PortalStore: ObservableObject {
    @Published private(set) var portals: [Portal] = []
    @Published var storageError: String?
    private var sessions: [Int: WebState] = [:]
    private var cleanSessions: [Int: CleanBrowserState] = [:]
    private let files: ProtectedFiles
    private let defaults: UserDefaults
    @Published private(set) var videoDiagnosticsEnabled: Bool
    @Published private(set) var cleanBrowserEnabled: Bool
    private var resume = ResumeState()
    private var writable = true
    private var authorized = false
    private var coldPortalID: Int?
    init(files: ProtectedFiles = .application, defaults: UserDefaults = .standard) {
        self.files = files
        self.defaults = defaults
        self.videoDiagnosticsEnabled = defaults.object(forKey: WebState.videoDiagnosticsDefaultsKey) as? Bool ?? false
        self.cleanBrowserEnabled = defaults.object(forKey: "phplus.browser.clean.enabled") as? Bool ?? false
        do {
            if let saved = try files.read("portals.json", as: [Portal].self) { portals = saved; defaults.removeObject(forKey: "privatehub.portals.v1") }
            else if let legacy = defaults.data(forKey: "privatehub.portals.v1"), let saved = try? JSONDecoder().decode([Portal].self, from: legacy) {
                portals = saved
                try files.write(saved, name: "portals.json")
                defaults.removeObject(forKey: "privatehub.portals.v1")
            } else { portals = (1...3).map { Portal(id: $0, title: "Portale \($0)", url: "") } }
            resume = try files.read("resume.json", as: ResumeState.self) ?? ResumeState()
            coldPortalID = resume.activePortal
        } catch {
            writable = false
            storageError = "Dati locali non accessibili. Chiudi e riapri dopo aver sbloccato iPhone; i file esistenti non saranno sovrascritti."
        }
    }
    func update(_ portal: Portal) {
        guard writable, let index = portals.firstIndex(where: { $0.id == portal.id }) else { return }
        var updated = portals; updated[index] = portal
        do {
            try files.write(updated, name: "portals.json")
            if portals[index].url != portal.url {
                sessions.removeValue(forKey: portal.id)?.dispose()
                cleanSessions.removeValue(forKey: portal.id)?.dispose()
                resume.pages.removeValue(forKey: portal.id)
                resume.evidence.removeValue(forKey: portal.id)
            }
            portals = updated; persistResume()
        } catch { storageError = "Impossibile salvare le impostazioni del portale." }
    }
    var restoredPortal: Portal? { portals.first { $0.id == resume.activePortal && !$0.url.isEmpty } }
    func activate(_ id: Int?) { resume.activePortal = id; persistResume() }
    func session(for portal: Portal) -> WebState {
        if let existing = sessions[portal.id] { return existing }
        let state = WebState(videoDiagnosticsEnabled: videoDiagnosticsEnabled)
        state.entry = URL(string: portal.url)
        state.authorized = authorized && !cleanBrowserEnabled
        state.coldRestoration = coldPortalID == portal.id
        if state.coldRestoration { coldPortalID = nil }
        if let entry = state.entry, let saved = resume.pages[portal.id], let url = URL(string: saved) {
            state.restoredURL = RestorationPolicy.restorable(url, entry: entry)
        }
        state.previousEvidence = resume.evidence[portal.id]
        state.onCheckpoint = { [weak self] url, evidence in
            guard let self = self else { return }
            if let url = url { self.resume.pages[portal.id] = url.absoluteString }
            else { self.resume.pages.removeValue(forKey: portal.id) }
            if let evidence = evidence { self.resume.evidence[portal.id] = evidence }
            self.persistResume()
        }
        sessions[portal.id] = state
        return state
    }
    func cleanSession(for portal: Portal) -> CleanBrowserState {
        if let existing = cleanSessions[portal.id] { return existing }
        let state = CleanBrowserState(portal: portal)
        state.authorized = authorized && cleanBrowserEnabled
        cleanSessions[portal.id] = state
        return state
    }
    func setAuthorization(_ allowed: Bool) {
        authorized = allowed
        // Only the selected browser may resume media. The inactive retained page
        // stays alive, but cannot restart invisibly after unlock/foregrounding.
        for state in sessions.values { state.setAuthorization(allowed && !cleanBrowserEnabled) }
        for state in cleanSessions.values { state.setAuthorization(allowed && cleanBrowserEnabled) }
    }
    func backgrounded() {
        for state in sessions.values { state.systemBrowser.backgrounded(); state.suspendAndCheckpoint() }
        for state in cleanSessions.values { state.backgrounded() }
    }
    func setCleanBrowser(_ enabled: Bool) {
        cleanBrowserEnabled = enabled
        defaults.set(enabled, forKey: "phplus.browser.clean.enabled")
        setAuthorization(authorized)
    }
    var webInspectorEnabled: Bool { WebSessionRegistry.shared.webInspectorEnabled }
    func setWebInspector(_ enabled: Bool) { WebSessionRegistry.shared.setWebInspector(enabled) }
    func setVideoDiagnostics(_ enabled: Bool) {
        videoDiagnosticsEnabled = enabled
        defaults.set(enabled, forKey: WebState.videoDiagnosticsDefaultsKey)
        for state in sessions.values { state.setVideoDiagnostics(enabled) }
    }
    private func persistResume() {
        guard writable else { return }
        do { try files.write(resume, name: "resume.json") }
        catch { storageError = "Impossibile salvare il punto di ripresa. I dati web restano gestiti da WebKit." }
    }
}

struct RootView: View {
    let curtain: PrivacyCurtain
    @EnvironmentObject private var security: SecurityController
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var store = PortalStore()
    @StateObject private var integratedBrowser = IntegratedBrowserController()
    @StateObject private var externalBrowser = SystemBrowserController()
    @State private var selected: Portal?
    @State private var editing: Portal?
    @State private var settings = false
    @State private var restored = false
    @State private var quickSwitching = false
    @State private var openingError: String?
    var body: some View {
        ZStack {
            NavigationStack {
                List {
                    if quickSwitching {
                        Section {
                            ForEach(store.portals) { portal in
                                Button { openIntegrated(portal) } label: {
                                    Label(portal.title, systemImage: "safari")
                                        .font(.title3)
                                        .foregroundStyle(.primary)
                                        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                                }
                                .buttonStyle(.borderless)
                                .disabled(portal.url.isEmpty)
                                .accessibilityIdentifier("quickPortal_\(portal.id)")
                            }
                        }
                    } else {
                        Section("Portali") {
                            ForEach(store.portals) { portal in
                                HStack {
                                    Button { open(portal) } label: {
                                        Label(portal.title, systemImage: "globe").foregroundStyle(.primary).frame(maxWidth: .infinity, alignment: .leading)
                                    }.buttonStyle(.borderless)
                                        .accessibilityHint("Apertura: \(portal.openingMode.title)")
                                    Button { editing = portal } label: { Image(systemName: "pencil").foregroundStyle(.secondary) }
                                        .buttonStyle(.borderless).accessibilityLabel("Modifica \(portal.title)")
                                }
                            }
                        }
                        Section {
                            Button("Impostazioni", systemImage: "gearshape") { settings = true }
                            if security.enabled { Button("Blocca ora", systemImage: "lock.fill") { security.lock() } }
                        }
                    }
                    if let message = store.storageError { Section { Text(message).foregroundStyle(.red) } }
                }
                .navigationTitle(quickSwitching ? "Cambia portale" : "phplus")
                .toolbar {
                    if quickSwitching {
                        ToolbarItem(placement: .topBarLeading) {
                            Button("Home") { quickSwitching = false }
                        }
                    }
                }
                .sheet(item: $editing) { portal in PortalEditor(portal: portal) { store.update($0) } }
                .sheet(isPresented: $settings) {
                    SecuritySettings(
                        videoDiagnosticsEnabled: store.videoDiagnosticsEnabled,
                        cleanBrowserEnabled: store.cleanBrowserEnabled,
                        webInspectorEnabled: store.webInspectorEnabled,
                        onVideoDiagnosticsChange: { store.setVideoDiagnostics($0) },
                        onCleanBrowserChange: { store.setCleanBrowser($0) },
                        onWebInspectorChange: { store.setWebInspector($0) }
                    ).environmentObject(security)
                }
                .navigationDestination(item: $selected) { portal in
                    if store.cleanBrowserEnabled {
                        CleanPortalView(portal: portal, state: store.cleanSession(for: portal)).environmentObject(security)
                    } else {
                        PortalBrowser(portal: portal, state: store.session(for: portal), onIntegratedDismissed: showQuickSwitcher)
                    }
                }
                .background(IntegratedBrowserAnchor(browser: integratedBrowser).frame(width: 0, height: 0).allowsHitTesting(false))
            }
            .allowsHitTesting(security.unlocked && scenePhase == .active)
            .accessibilityHidden(!security.unlocked || scenePhase != .active)
            if !security.unlocked {
                Color(uiColor: .systemBackground).ignoresSafeArea()
                VStack(spacing: 20) {
                    Image(systemName: "lock.shield").font(.system(size: 55))
                    Text("phplus").font(.title.bold())
                    if security.busy { ProgressView("Autenticazione in corso…") }
                    if let message = security.errorMessage {
                        Text(message).font(.footnote).multilineTextAlignment(.center)
                        Button("Riprova Face ID / codice iPhone") { security.unlock() }.buttonStyle(.borderedProminent)
                    }
                }.padding()
            }
        }
        .overlay { if scenePhase != .active { Color(uiColor: .systemBackground).ignoresSafeArea() } }
        .alert("Apertura portale", isPresented: Binding(get: { openingError != nil }, set: { if !$0 { openingError = nil } })) {
            Button("OK") { openingError = nil }
        } message: { Text(openingError ?? "") }
        .task {
            if !restored {
                let candidate = store.restoredPortal
                // External apps and Safari are never reopened without a new user action.
                selected = candidate?.openingMode == .phplus ? candidate : nil
                restored = true
            }
            store.setAuthorization(security.unlocked)
            synchronizePrivacy()
            if scenePhase == .active { security.becameActive() }
        }
        .onChange(of: security.unlocked) { _, unlocked in
            synchronizePrivacy()
            store.setAuthorization(unlocked)
        }
        .onChange(of: selected) { _, portal in store.activate(portal?.id) }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                // Keep the selected portal and the same WKWebView hierarchy alive.
                // Dismiss sheets so no configuration screen bypasses the lock overlay.
                editing = nil; settings = false
                security.backgrounded(); synchronizePrivacy(); store.setAuthorization(security.unlocked); store.backgrounded()
            } else if phase == .active { security.becameActive(); store.setAuthorization(security.unlocked) }
        }
    }

    private func synchronizePrivacy() {
        if security.unlocked { curtain.unlock() }
        else { curtain.lock { [weak security] in security?.unlock() } }
    }

    private func open(_ portal: Portal) {
        guard !portal.url.isEmpty else { editing = portal; return }
        openingError = nil
        switch portal.openingMode {
        case .phplus:
            selected = portal
        case .safariIntegrated:
            openIntegrated(portal)
        case .external:
            selected = nil; store.activate(nil)
            externalBrowser.open(portal: URL(string: portal.url), browser: portal.externalBrowser) { opened in
                if !opened { openingError = externalBrowser.status }
            }
        }
    }

    private func showQuickSwitcher() {
        selected = nil; editing = nil; settings = false
        store.activate(nil)
        quickSwitching = true
    }

    private func openIntegrated(_ portal: Portal) {
        guard !portal.url.isEmpty else { return }
        selected = nil; store.activate(nil); openingError = nil
        integratedBrowser.open(
            portal: URL(string: portal.url),
            authorized: security.unlocked,
            onUserDismissed: showQuickSwitcher
        )
        if !integratedBrowser.active { openingError = integratedBrowser.status }
    }
}

struct SecuritySettings: View {
    @EnvironmentObject private var security: SecurityController
    @Environment(\.dismiss) private var dismiss
    @State private var videoDiagnosticsEnabled: Bool
    @State private var cleanBrowserEnabled: Bool
    @State private var webInspectorEnabled: Bool
    @State private var inspectorConsent = false
    private let onVideoDiagnosticsChange: (Bool) -> Void
    private let onCleanBrowserChange: (Bool) -> Void
    private let onWebInspectorChange: (Bool) -> Void
    init(videoDiagnosticsEnabled: Bool, cleanBrowserEnabled: Bool, webInspectorEnabled: Bool, onVideoDiagnosticsChange: @escaping (Bool) -> Void, onCleanBrowserChange: @escaping (Bool) -> Void, onWebInspectorChange: @escaping (Bool) -> Void) {
        _videoDiagnosticsEnabled = State(initialValue: videoDiagnosticsEnabled)
        _cleanBrowserEnabled = State(initialValue: cleanBrowserEnabled)
        _webInspectorEnabled = State(initialValue: webInspectorEnabled)
        self.onVideoDiagnosticsChange = onVideoDiagnosticsChange
        self.onCleanBrowserChange = onCleanBrowserChange
        self.onWebInspectorChange = onWebInspectorChange
    }
    var body: some View {
        NavigationStack {
            Form {
                Section("Sicurezza") {
                    Toggle("Blocco Face ID / codice iPhone", isOn: Binding(get: { security.enabled }, set: { security.setEnabled($0) })).disabled(security.busy)
                    Text("Attivo per impostazione predefinita. Lo sblocco parte automaticamente all’avvio e dopo il background. Ogni modifica richiede Face ID o il codice iPhone.").font(.footnote)
                    if security.busy { ProgressView("Conferma la modifica con iOS…") }
                    if let message = security.errorMessage { Text(message).foregroundStyle(.secondary) }
                }
                Section("Confronto browser") {
                    Toggle("Usa Browser pulito", isOn: $cleanBrowserEnabled)
                    Text("Sperimentale. All’apertura di un portale usa una WKWebView standard separata: nessuno script o User-Agent modificato, nessun controllo invasivo del player e nessuna sospensione automatica per distacco o layout mentre l’app è attiva. Cookie e dati WebKit persistenti sono condivisi con il Browser phplus. Disattiva l’opzione per tornare al percorso attuale; la scelta non cancella dati.")
                        .font(.footnote)
                }
                Section("Diagnostica video") {
                    Toggle("Registra eventi tecnici", isOn: $videoDiagnosticsEnabled)
                    Text("Disabilitata per impostazione predefinita. Dopo averla attivata, ricarica la pagina del portale e ripeti l’apertura del video. Il rapporto locale contiene eventi player, Promise, selezione sorgente, supporto MIME/codec, MSE/MMS, EME, HTTP osservabile e interruzioni di phplus, senza URL, cookie, chiavi o contenuti multimediali.")
                        .font(.footnote)
                    if videoDiagnosticsEnabled {
                        Text("Apri il portale → menu ⋯ → Controlla streaming per copiare il rapporto. Disattiva la diagnostica al termine; la registrazione si ferma subito e gli script non verranno inseriti nei prossimi documenti.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Section("Web Inspector") {
                    Toggle("Consenti ispezione locale", isOn: Binding(get: { webInspectorEnabled }, set: { enabled in
                        if enabled { inspectorConsent = true }
                        else { webInspectorEnabled = false; onWebInspectorChange(false) }
                    }))
                    Text("Disattivato all’avvio e non salvato tra un avvio e l’altro. Solo dopo conferma consente a Safari su un Mac autorizzato di ispezionare le WKWebView, inclusi contenuti e sessioni visibili. Non installa script, non cambia il player e non invia dati da phplus. Disattivalo al termine.")
                        .font(.footnote)
                }
            }
            .confirmationDialog("Attivare Web Inspector?", isPresented: $inspectorConsent, titleVisibility: .visible) {
                Button("Attiva per questo avvio") { webInspectorEnabled = true; onWebInspectorChange(true) }
                Button("Annulla", role: .cancel) {}
            } message: {
                Text("L’ispezione da un Mac autorizzato può mostrare pagine, richieste e dati della sessione. Attivala solo per la diagnosi e disattivala al termine.")
            }
            .onChange(of: videoDiagnosticsEnabled) { _, enabled in onVideoDiagnosticsChange(enabled) }
            .onChange(of: cleanBrowserEnabled) { _, enabled in onCleanBrowserChange(enabled) }
            .navigationTitle("Impostazioni")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Chiudi") { dismiss() } } }
        }
    }
}

struct PortalEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var portal: Portal
    var save: (Portal) -> Void
    @State private var invalid = false
    var body: some View {
        NavigationStack {
            Form {
                TextField("Nome", text: $portal.title)
                TextField("Indirizzo HTTPS", text: $portal.url)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .keyboardType(.URL)
                if invalid { Text("Inserisci un indirizzo HTTPS valido.").foregroundStyle(.red) }
                Section("Modalità di apertura") {
                    Picker("Apri con", selection: $portal.openingMode) {
                        ForEach(PortalOpeningMode.allCases) { mode in Text(mode.title).tag(mode) }
                    }
                    if portal.openingMode == .external {
                        Picker("Browser", selection: $portal.externalBrowser) {
                            ForEach(ExternalBrowser.allCases) { browser in Text(browser.title).tag(browser) }
                        }
                        Text("Il browser scelto deve essere installato e supportare il proprio schema pubblico. La scelta vale solo per questo portale e non cambia il browser predefinito di iOS. Login, cronologia e anteprime esterne non sono protetti dal Face ID di phplus.")
                            .font(.footnote).foregroundStyle(.secondary)
                    } else if portal.openingMode == .safariIntegrated {
                        Text("Apre Safari integrato in una sessione normale, separata dalla WKWebView. Cookie e credenziali non vengono copiati; la persistenza dipende da iOS e dal servizio. In background la stessa istanza resta presentata finché il processo è attivo, protetta dalla copertura fino allo sblocco. Dopo la terminazione del processo serve una nuova apertura esplicita.")
                            .font(.footnote).foregroundStyle(.secondary)
                    } else {
                        Text("Usa la WKWebView persistente attuale, con login e dati WebKit conservati. Il Browser pulito globale resta disponibile nelle Impostazioni.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Text("L'accesso avviene sul sito originale. Le sessioni sono conservate sul dispositivo, ma il sito può richiedere nuove verifiche.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .navigationTitle("Configura portale")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annulla") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Salva") {
                        let input = portal.url.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard input.isEmpty || (URLComponents(string: input)?.scheme?.lowercased() == "https" && URLComponents(string: input)?.host != nil) else { invalid = true; return }
                        portal.url = input
                        portal.title = portal.title.trimmingCharacters(in: .whitespacesAndNewlines)
                        if portal.title.isEmpty { portal.title = "Portale \(portal.id)" }
                        save(portal); dismiss()
                    }
                }
            }
        }
    }
}


@MainActor final class WebState: ObservableObject {
    static let videoDiagnosticsDefaultsKey = "phplus.videoDiagnostics.enabled"
    weak var view: WKWebView?
    let websiteDataStore: WKWebsiteDataStore
    let isPrivate: Bool
    private(set) var videoDiagnosticsEnabled: Bool
    let streamingTest = StreamingTestRecorder(browser: .phplus)
    var diagnosticScriptsWanted: Bool {
        videoDiagnosticsEnabled || (streamingTest.isActive && streamingTest.instrumentationEnabled)
    }
    @Published var browserID = UUID()
    @Published var pageWasReset = false
    init(websiteDataStore: WKWebsiteDataStore = .default(), isPrivate: Bool = false, videoDiagnosticsEnabled: Bool = false) {
        self.websiteDataStore = websiteDataStore
        self.isPrivate = isPrivate
        self.videoDiagnosticsEnabled = videoDiagnosticsEnabled
        WebSessionRegistry.shared.register(self)
    }
    func setVideoDiagnostics(_ enabled: Bool) {
        videoDiagnosticsEnabled = enabled
        if !enabled { streamingEvents.removeAll() }
        refreshDiagnosticScripts()
    }
    func refreshDiagnosticScripts() {
        guard let coordinator = retainedCoordinator else { return }
        for view in coordinator.windows {
            let scripts = view.configuration.userContentController
            scripts.removeAllUserScripts()
            guard diagnosticScriptsWanted else { continue }
            scripts.addUserScript(WKUserScript(source: MediaDiagnostics.script, injectionTime: .atDocumentStart, forMainFrameOnly: false))
            Task { @MainActor in try? await view.evaluateJavaScript(MediaDiagnostics.script) }
        }
    }
    func startStreamingTest() {
        streamingTest.start(instrumentation: true)
        refreshDiagnosticScripts()
        recordStreaming("SESSIONE", "Modalità Browser phplus; diagnostica JavaScript attiva per il test guidato")
        recordStreaming("PROFILO BROWSER", alternativeVideoProfile ? "Profilo alternativo già attivo: registrato, non modificato" : "Profilo standard; nessuna modifica User-Agent")
        inspectPlayback()
    }
    func stopStreamingTest() {
        guard streamingTest.isActive else { return }
        streamingTest.stop()
        refreshDiagnosticScripts()
    }
    func resetForDataRemoval() {
        alternativeVideoProfile = false
        retainedCoordinator?.cleanup()
        stopStreamingTest()
        retainedCoordinator = nil; retainedHost = nil; view = nil
        restoredURL = nil
        navigationMethods.removeAll(); restoreCandidates.removeAll()
        initialLoadCount = 1 // Explicit Home only; do not replay POST/authentication URLs.
        previousEvidence = nil
        pageWasReset = true; recoveryVisible = true
        browserID = UUID()
    }
    func reloadIgnoringCache() {
        guard authorized, let view = view else { return }
        guard navigationMethods[ObjectIdentifier(view)] == "GET" else {
            error = "Ricarica senza cache non eseguita: operazione non GET. Usa il sito o Pagina iniziale."; return
        }
        retainedCoordinator?.cancelPendingDialog(); view.stopLoading(); resumePage(); view.reloadFromOrigin()
    }
    @Published private(set) var lastPlaybackCompatibilityAction: String?
    @Published var playbackCompatibilityStatus: String?
    func enableLocalVideoCompatibility() async {
        guard authorized, !recoveryVisible, UIApplication.shared.applicationState == .active,
              let view = view, view.window?.isHidden == false else { return }
        do {
            let result = try await view.callAsyncJavaScript(LocalVideoCompatibility.script, arguments: [:], in: nil, contentWorld: .page) as? [String: Any]
            let available = (result?["available"] as? Bool) == true
            let count = max(0, min(result?["changed"] as? Int ?? 0, 1000))
            playbackCompatibilityStatus = available
                ? "Compatibilità video applicata alla pagina principale (\(count) elementi aggiornati). Premi Play nel sito. In questo documento phplus tenta fino a 3 ripristini per video se il sito la rimuove. Una nuova pagina richiede di riattivarla. Il supporto allo stream resta da verificare."
                : "ManagedMediaSource non disponibile in questa pagina; nessuna modifica applicata."
            lastPlaybackCompatibilityAction = available ? "Applicata a \(count) video nel documento allora aperto" : "MMS non disponibile; nessuna modifica applicata"
            recordStreaming("PLAYER", available
                ? "Recupero esplicito: disableRemotePlayback attivo per i video della pagina principale (\(count) aggiornati); stream fotocamera esclusi. Nessun reload/play/load da phplus"
                : "Recupero esplicito non applicato: ManagedMediaSource non disponibile")
        } catch {
            lastPlaybackCompatibilityAction = "Comando non applicato: script non disponibile"
            playbackCompatibilityStatus = "Compatibilità non applicata: pagina o script non disponibile. Sessione conservata."
            recordStreaming("PLAYER", "Recupero esplicito non applicato: script non disponibile")
        }
    }
    @Published private(set) var alternativeVideoProfile = false
    private var videoProfileBusy = false
    func setAlternativeVideoProfile(_ enabled: Bool) async {
        guard !videoProfileBusy, authorized, !recoveryVisible, !hasPopup,
              UIApplication.shared.applicationState == .active,
              let view = view, !view.isLoading, view.url?.scheme?.lowercased() == "https", view.window?.isHidden == false,
              navigationMethods[ObjectIdentifier(view)] == "GET" else {
            error = "Profilo non cambiato: usa la pagina principale del portale, attiva e sbloccata, dopo una navigazione GET."; return
        }
        videoProfileBusy = true; defer { videoProfileBusy = false }
        let previousURL = view.url
        if enabled {
            guard !alternativeVideoProfile,
                  let original = try? await view.evaluateJavaScript("navigator.userAgent") as? String,
                  let agent = VideoBrowserProfile.alternative(defaultAgent: original, systemVersion: UIDevice.current.systemVersion) else {
                error = "Profilo alternativo non disponibile per questa configurazione. Nessuna modifica applicata."; return
            }
            guard authorized, !recoveryVisible, !hasPopup, self.view === view,
                  view.url == previousURL, !view.isLoading, view.window?.isHidden == false,
                  UIApplication.shared.applicationState == .active,
                  navigationMethods[ObjectIdentifier(view)] == "GET" else { return }
            view.customUserAgent = agent
        } else { view.customUserAgent = nil }
        alternativeVideoProfile = enabled
        error = nil
        recordStreaming("PROFILO BROWSER", enabled
            ? "Alternativo attivato esplicitamente; stessa WebView e dati. Non aggiunge API, codec, DRM o supporto AgeKey"
            : "Standard ripristinato esplicitamente; stessa WebView e dati")
        retainedCoordinator?.cancelPendingDialog()
        view.reload() // Explicit UI-confirmed GET reload, never a homepage redirect.
    }
    func inspectPlayback() {
        guard diagnosticScriptsWanted else {
            playbackCompatibilityStatus = "Osservazione player non attiva. Avvia Test streaming dal menu oppure attiva la diagnostica nelle Impostazioni."
            return
        }
        guard let view = view else {
            recordStreaming("WEBKIT", "Non osservabile: WebView non disponibile")
            return
        }
        Task { @MainActor [weak self] in
            self?.recordStreaming("APP MEDIA", "Controllo: app attiva=\(UIApplication.shared.applicationState == .active), sbloccata=\(self?.authorized == true), sospesa da app=\(self?.mediaSuspended == true), finestra visibile=\(view.window?.isHidden == false)")
            let compatibility = try? await view.callAsyncJavaScript("const helper=window[Symbol.for('phplus.local-video-compatibility')]; return typeof helper?.snapshot==='function' ? helper.snapshot() : {active:false,restored:0,limited:0};", arguments: [:], in: nil, contentWorld: .page) as? [String: Any]
            let active = (compatibility?["active"] as? Bool) == true
            let restored = max(0,min(compatibility?["restored"] as? Int ?? 0,10000))
            let limited = max(0,min(compatibility?["limited"] as? Int ?? 0,10000))
            self?.recordStreaming("PLAYER", "Compatibilità nel documento corrente=\(active); impostazioni ripristinate=\(restored); video con limite conflitti raggiunto=\(limited). Se il documento cambia occorre riattivarla")
            self?.recordStreaming("PROFILO BROWSER", self?.alternativeVideoProfile == true ? "Alternativo attivo per il portale in questo processo" : "Standard attivo")
            let resources = try? await view.callAsyncJavaScript("const entries=performance.getEntriesByType('resource').slice(-200); return {observable:entries.some(e=>typeof e.responseStatus==='number' && e.responseStatus>0),unauthorized:entries.filter(e=>e.responseStatus===401 || e.responseStatus===403).length,missing:entries.filter(e=>e.responseStatus===404).length,server:entries.filter(e=>e.responseStatus>=500 && e.responseStatus<=599).length};", arguments: [:], in: nil, contentWorld: .page) as? [String: Any]
            if let resources = resources {
                let a = max(0,min(resources["unauthorized"] as? Int ?? 0,200))
                let m = max(0,min(resources["missing"] as? Int ?? 0,200))
                let b = max(0,min(resources["server"] as? Int ?? 0,200))
                self?.recordStreaming("RISORSE PAGINA", "Stati HTTP osservabili=\((resources["observable"] as? Bool) == true); 401/403=\(a); 404=\(m); 5xx=\(b). Risorse generiche, non necessariamente il video; cross-origin e rete nativa possono non essere osservabili")
            } else {
                self?.recordStreaming("RISORSE PAGINA", "Stati HTTP delle risorse Non osservabili in questo contesto")
            }
            let capabilities = try? await view.callAsyncJavaScript("return {mediaSource:typeof MediaSource!=='undefined',managedMediaSource:typeof ManagedMediaSource!=='undefined',eme:typeof navigator.requestMediaKeySystemAccess==='function',legacyKeys:typeof WebKitMediaKeys!=='undefined',hls:!!document.createElement('video').canPlayType('application/vnd.apple.mpegurl'),mp4:!!document.createElement('video').canPlayType('video/mp4')};", arguments: [:], in: nil, contentWorld: .page) as? [String: Any]
            if let capabilities = capabilities {
                let names = ["mediaSource", "managedMediaSource", "eme", "legacyKeys", "hls", "mp4"]
                // Export only fixed labels and boolean values, never a site-provided string.
                let flags = names.map { key in key + "=" + ((capabilities[key] as? Bool).map { $0 ? "sì" : "no" } ?? "non osservabile") }.joined(separator: ", ")
                self?.recordStreaming("PLAYER", "API/formati dichiarati: " + flags + ". Non verifica codec specifico, licenza DRM o accesso al video")
            } else {
                self?.recordStreaming("PLAYER", "MediaSource, ManagedMediaSource, HLS ed EME Non osservabili in questo contesto")
            }
            let frames = try? await view.callAsyncJavaScript("const items=Array.from(document.querySelectorAll('iframe')).slice(0,50);const has=(f,name)=>{try{return (f.getAttribute('allow')||'').toLowerCase().includes(name)}catch(_){return false}};return {count:items.length,autoplay:items.filter(f=>has(f,'autoplay')).length,encrypted:items.filter(f=>has(f,'encrypted-media')).length,fullscreen:items.filter(f=>has(f,'fullscreen')).length,sandboxed:items.filter(f=>f.hasAttribute('sandbox')).length};", arguments: [:], in: nil, contentWorld: .page) as? [String: Any]
            if let frames = frames {
                self?.recordStreaming("IFRAME", "Frame incorporati nel documento principale=\(max(0,min(frames["count"] as? Int ?? 0,50))); allow autoplay=\(max(0,min(frames["autoplay"] as? Int ?? 0,50))), encrypted-media=\(max(0,min(frames["encrypted"] as? Int ?? 0,50))), fullscreen=\(max(0,min(frames["fullscreen"] as? Int ?? 0,50))), sandbox=\(max(0,min(frames["sandboxed"] as? Int ?? 0,50))). Origini e attributi grezzi omessi; un frame cross-origin non raggiunto resta Non osservabile")
            } else {
                self?.recordStreaming("IFRAME", "Contesto e Permissions Policy degli iframe Non osservabili")
            }
            let inspectedURL = view.url
            let cookies = await view.configuration.websiteDataStore.httpCookieStore.phplusCookieSnapshot()
            if view.url == inspectedURL {
                let host = inspectedURL?.host?.lowercased() ?? ""
                let relevant = cookies.filter { cookie in
                    let domain = cookie.domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
                    return !host.isEmpty && (host == domain || host.hasSuffix("." + domain))
                }
                self?.recordStreaming("SESSIONE SITO", "Cookie visibili per il dominio della pagina=\(relevant.count), persistenti=\(relevant.filter { !$0.isSessionOnly }.count). Nessun nome o valore esportato; i conteggi non dimostrano autenticazione o autorizzazione del servizio")
            } else {
                self?.recordStreaming("SESSIONE SITO", "Cookie Non osservabili: la pagina è cambiata durante il controllo")
            }
            let result = try? await view.callAsyncJavaScript("return Array.from(document.querySelectorAll('video,audio')).slice(0,8).map(v=>({ready:v.readyState,network:v.networkState,paused:v.paused,time:Number.isFinite(v.currentTime)?v.currentTime:-1,muted:v.muted,inline:v.localName==='video'?v.playsInline:null,fullscreen:document.fullscreenElement===v || v.webkitDisplayingFullscreen===true,hidden:document.visibilityState==='hidden',remoteDisabled:v.disableRemotePlayback===true,error:v.error?.code || 0}));", arguments: [:], in: nil, contentWorld: .page) as? [[String: Any]]
            guard let result = result else { self?.recordStreaming("STREAMING", "Nessun dato osservabile: video incorporato, player protetto o script non disponibile"); return }
            if result.isEmpty { self?.recordStreaming("STREAMING", "Nessun player osservabile nel documento principale; può essere in un iframe o protetto") }
            for item in result {
                let inline = (item["inline"] as? Bool).map { $0 ? "sì" : "no" } ?? "non applicabile"
                self?.recordStreaming("STREAMING", "readyState=\(item["ready"] as? Int ?? -1), networkState=\(item["network"] as? Int ?? -1), pausa=\(item["paused"] as? Bool ?? true), tempo=\(item["time"] as? Double ?? -1), muto=\(item["muted"] as? Bool ?? false), inline=\(inline), fullscreen=\(item["fullscreen"] as? Bool ?? false), documento nascosto=\(item["hidden"] as? Bool ?? false), riproduzione remota disabilitata=\(item["remoteDisabled"] as? Bool ?? false), errore=\(item["error"] as? Int ?? -1). Non determina da solo una causa cookie o DRM")
            }
        }
    }
    @Published var streamingEvents: [String] = []
    private let diagnosticStart = ProcessInfo.processInfo.systemUptime
    func recordStreaming(_ category: String, _ detail: String, tag: String? = nil) {
        streamingTest.record(category, detail, tag: tag)
        guard videoDiagnosticsEnabled else { return }
        let seconds = ProcessInfo.processInfo.systemUptime - diagnosticStart
        let event = String(format: "[+%.2fs]", seconds) + " [" + category + "] " + detail
        streamingEvents.append(event)
        if streamingEvents.count > 120 { streamingEvents.removeFirst(streamingEvents.count - 120) }
        record(category, detail)
    }
    func clearDiagnostics() {
        events.removeAll(); streamingEvents.removeAll(); lastPlaybackCompatibilityAction = nil
    }
    var streamingReport: String {
        "phplus 2.0.2 (20) — rapporto streaming senza indirizzi\n" +
        "iOS " + UIDevice.current.systemVersion + "\n" +
        "Sessione " + (isPrivate ? "temporanea" : "persistente") +
        "; app attiva=\(UIApplication.shared.applicationState == .active); sbloccata=\(authorized); sospesa da app=\(mediaSuspended)\n" +
        "Ultimo comando esplicito: " + (lastPlaybackCompatibilityAction ?? "non registrato in questa sessione") + "\n" +
        "Nessun URL, origine, cookie, token o dato del contenuto. I segnali del sito non sono una prova definitiva.\n" +
        streamingEvents.joined(separator: "\n")
    }
    @Published var error: String?
    @Published var events: [String] = []
    @Published var hasPopup = false
    @Published var recoveryVisible = false
    let systemBrowser = SystemBrowserController()
    let integratedBrowser = IntegratedBrowserController()
    var mediaSuspended = false
    var closePopup: (() -> Void)?
    var entry: URL?
    var restoredURL: URL?
    var previousEvidence: StorageEvidence?
    var onCheckpoint: ((URL?, StorageEvidence?) -> Void)?
    var retainedHost: UIView?
    var retainedCoordinator: BrowserView.Coordinator?
    var navigationMethods: [ObjectIdentifier: String] = [:]
    var restoreCandidates: [ObjectIdentifier: URL] = [:]
    var authorized = false
    var coldRestoration = false
    private(set) var initialLoadCount = 0
    private(set) var creationCount = 0
    func setAuthorization(_ allowed: Bool) {
        authorized = allowed
        if allowed { loadInitialIfNeeded(); retainedCoordinator?.resumeMediaIfAllowed() }
        else { retainedCoordinator?.suspendCapture(reason: "Blocco di sicurezza") }
    }
    func loadInitialIfNeeded() {
        guard authorized, initialLoadCount == 0, let view = retainedCoordinator?.windows.first, let url = restoredURL ?? entry else { return }
        if coldRestoration && restoredURL == nil && RestorationPolicy.restorable(url, entry: url) == nil {
            Task { @MainActor [weak self] in self?.error = "Ripresa automatica non consentita per questa pagina. Usa Pagina iniziale per aprirla esplicitamente." }
            return
        }
        initialLoadCount += 1
        view.load(URLRequest(url: url))
    }
    func openEntry() {
        guard authorized else { return }
        recoveryVisible = false; pageWasReset = false
        let coordinator = coordinator()
        coordinator.stopForRecovery()
        guard let entry = entry, let view = coordinator.windows.first else { return }
        initialLoadCount = max(initialLoadCount, 1)
        error = nil
        coordinator.resumeMediaIfAllowed()
        view.load(URLRequest(url: entry))
    }
    func resumePage() {
        recoveryVisible = false; error = nil
        retainedCoordinator?.resumeMediaIfAllowed()
    }
    func reloadPage() {
        guard authorized else { return }
        retainedCoordinator?.cancelPendingDialog()
        view?.stopLoading(); resumePage(); view?.reload()
    }
    func navigateForward() {
        guard authorized, let view = view, view.canGoForward else { return }
        retainedCoordinator?.cancelPendingDialog()
        view.stopLoading(); resumePage(); view.goForward()
    }
    func returnToPortal() { coordinator().returnToPortal() }
    func navigateBack() { coordinator().navigateBack() }

    func coordinator() -> BrowserView.Coordinator {
        if let value = retainedCoordinator { return value }
        let value = BrowserView.Coordinator(state: self)
        retainedCoordinator = value
        return value
    }
    func prepareHost(url: URL) -> UIView {
        if let host = retainedHost { return host }
        if entry == nil { entry = url }
        let host = BrowserHost(); retainedHost = host
        host.onWindowChange = { [weak self, weak host] visible in
            if visible { self?.retainedCoordinator?.resumeMediaIfAllowed() }
            else {
                // Ignore detach/reattach within one SwiftUI update. Real background
                // and explicit Close/lock still stop capture synchronously.
                Task { @MainActor [weak self, weak host] in
                    guard host?.window == nil else { return }
                    guard let coordinator = self?.retainedCoordinator else { return }
                    let states = coordinator.windows.map { $0.fullscreenState.rawValue }
                    self?.recordStreaming("WEBKIT FULLSCREEN", "Contenitore scollegato dalla finestra; stati fullscreen WebKit=\(states)")
                    // WebKit can move the view hierarchy while opening/closing the
                    // native player. That transition is not an app-background or
                    // portal-close event and must not pause/close the new player.
                    guard !coordinator.isMediaPresentationTransitioning else {
                        self?.recordStreaming("APP MEDIA", "Nessuna sospensione: transizione/presentazione fullscreen WebKit in corso")
                        return
                    }
                    coordinator.suspendCapture(reason: "WebView scollegata dalla finestra senza presentazione fullscreen")
                }
            }
        }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = websiteDataStore
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        MediaPlaybackCompatibility.apply(to: configuration)
        configuration.allowsPictureInPictureMediaPlayback = false
        configuration.allowsAirPlayForMediaPlayback = false
        if diagnosticScriptsWanted {
            configuration.userContentController.addUserScript(WKUserScript(source: MediaDiagnostics.script, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        }
        configuration.userContentController.add(coordinator(), name: "phplusMedia")
        let webView = WKWebView(frame: host.bounds, configuration: configuration)
        didCreate(); coordinator().attach(webView, to: host)
        loadInitialIfNeeded()
        Task { @MainActor [weak self] in self?.captureStatus() }
        return host
    }
    func didCreate() { creationCount += 1 }
    func suspendAndCheckpoint() {
        retainedCoordinator?.suspendCapture(reason: "Passaggio in background")
        checkpoint()
    }
    func dispose() {
        onCheckpoint = nil
        systemBrowser.close()
        integratedBrowser.closeForPrivacy()
        retainedCoordinator?.cleanup()
        stopStreamingTest()
        retainedCoordinator = nil; retainedHost = nil
    }
    func checkpoint() {
        guard let view = view else { return }
        retainedCoordinator?.updateRestoreCandidate(view)
        let safe = restoreCandidates[ObjectIdentifier(view)]
        // Persist the navigation decision immediately; the cookie inspection below
        // is asynchronous observation, NOT a public WebKit disk-flush API.
        onCheckpoint?(safe, nil)
        let task = BackgroundCheckpoint()
        task.start()
        Task { @MainActor [weak self, weak view] in
            defer { task.finish() }
            guard let self = self, let view = view else { return }
            let inspectedURL = view.url
            let cookies = await view.configuration.websiteDataStore.httpCookieStore.phplusCookieSnapshot()
            guard view.url == inspectedURL else { return }
            let host = inspectedURL?.host?.lowercased() ?? ""
            let relevant = cookies.filter { cookie in let domain = cookie.domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".")); return host == domain || host.hasSuffix("." + domain) }
            let counts = try? await view.callAsyncJavaScript("let local = null; let databases = null; try { local = localStorage.length; } catch (_) {} try { if (indexedDB.databases) databases = (await indexedDB.databases()).length; } catch (_) {} return {local, databases};", arguments: [:], in: nil, contentWorld: .defaultClient) as? [String: Any]
            guard view.url == inspectedURL else { return }
            let evidence = StorageEvidence(origin: host, cookies: relevant.count, persistentCookies: relevant.filter { !$0.isSessionOnly }.count, localKeys: counts?["local"] as? Int, databases: counts?["databases"] as? Int)
            self.record("DATI WEB", "Store persistente; cookie visibili: \(evidence.cookies), persistenti: \(evidence.persistentCookies); localStorage: \(evidence.localKeys.map(String.init) ?? "non osservabile"), IndexedDB: \(evidence.databases.map(String.init) ?? "non osservabile"). Nessun valore copiato")
            if let old = self.previousEvidence, old.origin == evidence.origin {
                if old.cookies > evidence.cookies || (old.localKeys ?? 0) > (evidence.localKeys ?? 0) || (old.databases ?? 0) > (evidence.databases ?? 0) {
                    self.record("CONFRONTO DATI", "Quantità locali diminuite: possibile scadenza, modifica del sito o perdita locale; causa non determinabile dai soli conteggi")
                } else { self.record("CONFRONTO DATI", "Conteggi presenti: non provano che la verifica sia ancora valida. Una nuova richiesta può dipendere dal servizio o da stato effimero") }
            }
            self.previousEvidence = evidence
            // Do not let an older asynchronous completion overwrite a newer URL.
            self.onCheckpoint?(self.view.flatMap { self.restoreCandidates[ObjectIdentifier($0)] }, evidence)
        }
    }
    func record(_ category: String, _ detail: String) {
        events.append("[\(category)] \(detail)")
        if events.count > 80 { events.removeFirst(events.count - 80) }
    }
    func inspectPasskeyAvailability() {
        guard let view = view else { return }
        Task { @MainActor [weak self] in
            let result = try? await view.callAsyncJavaScript("const api = typeof PublicKeyCredential !== 'undefined'; let platform = null; try { if (api && PublicKeyCredential.isUserVerifyingPlatformAuthenticatorAvailable) platform = await PublicKeyCredential.isUserVerifyingPlatformAuthenticatorAvailable(); } catch (_) {} return {api, platform};", arguments: [:], in: nil, contentWorld: .page) as? [String: Any]
            self?.record("PASSKEY", "API WebAuthn: \((result?["api"] as? Bool) == true ? "presente" : "non osservabile"); disponibilità piattaforma: \((result?["platform"] as? Bool).map { $0 ? "sì" : "no" } ?? "non osservabile"). Non verifica AgeKey, dominio associato o credenziali salvate. Usa il browser di sistema per domini esterni")
        }
    }
    func captureStatus() {
        func label(_ status: AVAuthorizationStatus) -> String {
            switch status {
            case .authorized: return "autorizzato"
            case .denied: return "negato: abilita in Impostazioni iOS"
            case .restricted: return "limitato da iOS"
            case .notDetermined: return "da richiedere al primo utilizzo"
            @unknown default: return "sconosciuto"
            }
        }
        record("iOS", "Fotocamera: \(label(AVCaptureDevice.authorizationStatus(for: .video))); microfono: \(label(AVCaptureDevice.authorizationStatus(for: .audio)))")
    }
}

struct PortalBrowser: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var security: SecurityController
    let portal: Portal
    @ObservedObject var state: WebState
    @ObservedObject private var browser: SystemBrowserController
    @ObservedObject private var integrated: IntegratedBrowserController
    let onIntegratedDismissed: () -> Void
    init(portal: Portal, state: WebState, onIntegratedDismissed: @escaping () -> Void = {}) {
        self.portal = portal
        self.onIntegratedDismissed = onIntegratedDismissed
        self._state = ObservedObject(wrappedValue: state)
        self._browser = ObservedObject(wrappedValue: state.systemBrowser)
        self._integrated = ObservedObject(wrappedValue: state.integratedBrowser)
    }
    @State private var startSystemBrowser = false
    @State private var diagnostics = false
    @State private var streamingTestPresented = false
    @State private var ageKey = false
    @State private var websiteData = false
    @State private var privateBrowser = false
    @State private var privateSessionID = UUID()
    @State private var confirmVideoProfile = false
    @State private var integratedHelp = false
    @State private var startIntegrated = false
    var body: some View {
        VStack(spacing: 0) {
            if state.isPrivate { Text("Privata in phplus — i dati durano fino alla chiusura").font(.caption).padding(5) }
            HStack {
                Button("Torna al portale") { state.returnToPortal() }.accessibilityIdentifier("returnToPortal")
                Spacer()
                Button { state.view?.endEditing(true) } label: { Image(systemName: "keyboard.chevron.compact.down") }.accessibilityLabel("Nascondi tastiera")
                Button("Portali") { state.retainedCoordinator?.suspendCapture(reason: "Ritorno esplicito alla scelta dei portali"); state.stopStreamingTest(); dismiss() }
            }.padding(10)
            if let status = state.playbackCompatibilityStatus {
                HStack {
                    Text(status).font(.footnote)
                    Button("Chiudi avviso") { state.playbackCompatibilityStatus = nil }
                }.padding(8)
            }
            if let message = state.error { Text(message).font(.footnote).padding().accessibilityIdentifier("webError") }
            ZStack {
                if let url = URL(string: portal.url) { BrowserView(url: url, state: state).id(state.browserID) }
                if state.recoveryVisible {
                    VStack(spacing: 18) {
                        Text("Recupero del portale").font(.headline)
                        Text(state.pageWasReset ? "I dati sono stati aggiornati. Riapri esplicitamente la pagina iniziale per continuare." : "La pagina e i cookie sono conservati. Non è stata avviata una nuova verifica né ricaricata la pagina iniziale.")
                        if !state.pageWasReset { Button("Riprendi pagina conservata") { state.resumePage() } }
                        if state.coordinator().canReturnThroughHistory {
                            Button("Pagina precedente del portale") { state.coordinator().returnThroughHistory() }
                        }
                        Button("Riapri pagina iniziale") { state.openEntry() }
                        Button("Apri portale nel browser esterno") { ageKey = true }
                        Text("Se il sito continua a richiedere la verifica, usa i suoi comandi per scegliere Face Scan. La riapertura può riproporre la stessa richiesta del servizio.").font(.footnote)
                    }.padding().frame(maxWidth: .infinity, maxHeight: .infinity).background(Color(uiColor: .systemBackground))
                }
            }
        }
        .onChange(of: scenePhase) { _, phase in if phase == .background { diagnostics = false; streamingTestPresented = false; websiteData = false; startSystemBrowser = false; ageKey = false; confirmVideoProfile = false; integratedHelp = false; startIntegrated = false } }
        .onChange(of: security.unlocked) { _, unlocked in if !unlocked { diagnostics = false; streamingTestPresented = false; websiteData = false; startSystemBrowser = false; ageKey = false; confirmVideoProfile = false; integratedHelp = false; startIntegrated = false } }
        .background(BrowserNavigationGestureScope().frame(width: 0, height: 0).allowsHitTesting(false).accessibilityHidden(true))
        .background(IntegratedBrowserAnchor(browser: integrated).frame(width: 0, height: 0).allowsHitTesting(false))
        .navigationTitle(state.streamingTest.isActive ? "● Test attivo · phplus" : (state.isPrivate ? "Privata · " + portal.title : portal.title))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if !state.isPrivate {
                        Button("Browser di sistema (Safari)", systemImage: "safari") { integratedHelp = true }
                        Button("Dati siti: cache e cookie", systemImage: "externaldrive") { websiteData = true }
                        Button("Apri sessione privata in phplus", systemImage: "eye.slash") { privateSessionID = UUID(); privateBrowser = true }
                    }
                    Button("Ricarica senza cache", systemImage: "arrow.clockwise.circle") { state.reloadIgnoringCache() }
                    Button("Nascondi tastiera", systemImage: "keyboard.chevron.compact.down") { state.view?.endEditing(true) }
                    Button("Compatibilità video iPhone (questa pagina)", systemImage: "play.circle") {
                        Task { await state.enableLocalVideoCompatibility() }
                    }
                    Button(state.alternativeVideoProfile ? "Ripristina profilo browser standard" : "Prova profilo browser alternativo", systemImage: "globe") { confirmVideoProfile = true }.disabled(state.hasPopup)
                    Button(state.streamingTest.isActive ? "Test streaming attivo — phplus" : "Avvia test streaming", systemImage: state.streamingTest.isActive ? "record.circle" : "play.circle") { streamingTestPresented = true }
                    Button("Controlla streaming", systemImage: "play.rectangle") { state.inspectPlayback(); diagnostics = true }
                    Button("Diagnostica", systemImage: "stethoscope") { state.captureStatus(); state.inspectPasskeyAvailability(); diagnostics = true }
                    Button("Browser esterno / Safari privato", systemImage: "safari") { ageKey = true }
                    if state.hasPopup { Button("Chiudi finestra del sito", systemImage: "xmark") { state.closePopup?() } }
                } label: { Image(systemName: "ellipsis.circle") }
            }
            ToolbarItemGroup(placement: .bottomBar) {
                Button { state.navigateBack() } label: { Image(systemName: "chevron.left") }.accessibilityLabel("Indietro")
                Button { state.navigateForward() } label: { Image(systemName: "chevron.right") }.accessibilityLabel("Avanti")
                Spacer()
                Button { state.openEntry() } label: { Image(systemName: "house") }.accessibilityLabel("Pagina iniziale")
                Button { state.reloadPage() } label: { Image(systemName: "arrow.clockwise") }.accessibilityLabel("Ricarica")
            }
        }
        .confirmationDialog("Ricaricare la pagina con il profilo browser \(state.alternativeVideoProfile ? "standard" : "alternativo")?", isPresented: $confirmVideoProfile, titleVisibility: .visible) {
            Button("Cambia profilo e ricarica") { Task { await state.setAlternativeVideoProfile(!state.alternativeVideoProfile) } }
            Button("Annulla", role: .cancel) {}
        } message: {
            Text("Prova sperimentale per i siti che scelgono il player in base al browser dichiarato. phplus resta una WKWebView: non aggiunge codec, DRM o supporto AgeKey. Conserva cookie e sessioni, ma ricarica la pagina e può interrompere un’operazione. Non attivarla durante pagamenti o verifiche. Si può ripristinare il profilo standard dal menu; non viene salvata dopo la chiusura del processo.")
        }
        .sheet(isPresented: $integratedHelp, onDismiss: {
            guard startIntegrated else { return }
            startIntegrated = false
            Task { @MainActor in
                // Let SwiftUI finish removing the help sheet before UIKit presents.
                await Task.yield()
                integrated.open(
                    portal: state.entry,
                    authorized: security.unlocked && state.authorized && !state.isPrivate,
                    onUserDismissed: onIntegratedDismissed
                )
            }
        }) { IntegratedBrowserHelp { startIntegrated = true } }
        .sheet(isPresented: $websiteData) { WebsiteDataView(entry: state.entry, current: state.view?.url) }
        .fullScreenCover(isPresented: $privateBrowser) { PrivatePortalView(portal: portal).id(privateSessionID).environmentObject(security) }
        .sheet(isPresented: $ageKey, onDismiss: {
            guard startSystemBrowser else { return }
            startSystemBrowser = false
            guard security.unlocked, state.authorized, UIApplication.shared.applicationState == .active else { return }
            state.retainedCoordinator?.suspendCapture(reason: "Apertura browser esterno")
            browser.open(portal: state.entry)
            state.record("AGEKEY", "Apertura esplicita dell’ingresso del portale nel browser esterno richiesta. Nessun esito o sessione trasferito")
        }) {
            AgeKeyBrowserHelp(browser: browser, entry: state.entry) { startSystemBrowser = true }
        }
        .onChange(of: browser.active) { _, active in if !active { state.retainedCoordinator?.resumeMediaIfAllowed() } }
        .sheet(isPresented: $streamingTestPresented) {
            StreamingTestView(recorder: state.streamingTest, allowsInstrumentationChoice: false,
                              onStart: { _ in state.startStreamingTest() },
                              onStop: { state.stopStreamingTest() })
        }
        .sheet(isPresented: $diagnostics) {
            NavigationStack {
                List {
                    Section { Text("Solo eventi tecnici locali. Nessuna foto, credenziale, percorso URL o testo delle pagine viene registrato. Le origini dei siti sono visibili solo qui. I segnali JavaScript sono indicativi: il sito può alterarli.") }
                    Section("Rapporto streaming senza indirizzi") {
                        Button("Copia rapporto streaming") {
                            UIPasteboard.general.setItems([[UIPasteboard.typeAutomatic: state.streamingReport]], options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(120)])
                        }
                        Text("Copia solo eventi video e interruzioni dell’app, senza domini, URL o dati del sito. La copia scade dopo due minuti.").font(.caption)
                    }
                    Section("Eventi recenti") {
                        ForEach(Array(state.events.enumerated()), id: \.offset) { _, event in Text(event).font(.caption.monospaced()).textSelection(.enabled) }
                    }
                    Section {
                        Button("Aggiorna stato iOS") { state.captureStatus() }
                        Button("Impostazioni di phplus") { if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) } }
                        Button("Cancella diagnostica") { state.clearDiagnostics() }
                    }
                }
                .navigationTitle("Diagnostica video 2.0.2")
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Chiudi") { diagnostics = false } } }
            }
        }

    }
}

@MainActor final class BrowserHost: UIView {
    var onWindowChange: ((Bool) -> Void)?
    override func didMoveToWindow() {
        super.didMoveToWindow()
        onWindowChange?(window != nil)
    }
}

struct BrowserView: UIViewRepresentable {
    let url: URL
    @ObservedObject var state: WebState
    func makeUIView(context: Context) -> UIView { state.prepareHost(url: url) }
    func updateUIView(_ uiView: UIView, context: Context) {}
    // Actual attachment changes are observed by BrowserHost. SwiftUI may dismantle
    // a representation while the retained host is still visible (e.g. a sheet).
    static func dismantleUIView(_ uiView: UIView, coordinator: Coordinator) {}
    func makeCoordinator() -> Coordinator { state.coordinator() }

    @MainActor final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler, PrivacyMediaParticipant {
        let state: WebState
        weak var host: UIView?
        var windows: [WKWebView] = []
        var isMediaPresentationTransitioning: Bool {
            windows.contains { $0.fullscreenState != .notInFullscreen }
        }
        var portalItem: WKBackForwardListItem?
        private var cancelDialog: (() -> Void)?
        private weak var dialog: UIAlertController?
        func cancelPendingDialog() {
            dialog?.dismiss(animated: false)
            cancelDialog?()
            cancelDialog = nil; dialog = nil
        }
        init(state: WebState) { self.state = state; super.init(); MediaPrivacyHub.shared.register(self) }
        func attach(_ webView: WKWebView, to host: UIView) {
            self.host = host
            webView.translatesAutoresizingMaskIntoConstraints = false
            webView.navigationDelegate = self
            webView.uiDelegate = self
            WebSessionRegistry.shared.applyWebInspector(to: webView)
            // Only UIKit/SwiftUI portal-pop gestures are disabled by the scope.
            // WebKit keeps its standard edge-history navigation; non-edge horizontal
            // gestures remain available to sliders, galleries and carousels.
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
            if state.hasPopup != (windows.count > 1) { state.hasPopup = windows.count > 1 }
            state.closePopup = { [weak self] in if let view = self?.windows.last { self?.close(view) } }
        }
        func close(_ webView: WKWebView) {
            guard let index = windows.firstIndex(where: { $0 === webView }), index > 0 else { return }
            state.recordStreaming("APP MEDIA", "Chiusura esplicita di una finestra popup; media e acquisizione della finestra interrotti")
            // Descendants belong to the popup too.
            for view in windows[index...] {
                view.setCameraCaptureState(.none, completionHandler: nil)
                view.setMicrophoneCaptureState(.none, completionHandler: nil)
                view.stopLoading()
                view.closeAllMediaPresentations { [weak self] in
                    Task { @MainActor in self?.state.recordStreaming("APP MEDIA", "WebKit ha completato closeAllMediaPresentations per il popup") }
                }
                view.pauseAllMediaPlayback { [weak self] in
                    Task { @MainActor in self?.state.recordStreaming("APP MEDIA", "WebKit ha completato pauseAllMediaPlayback per il popup") }
                }
                view.removeFromSuperview()
                view.navigationDelegate = nil
                view.uiDelegate = nil
            }
            windows.removeSubrange(index...)
            state.view = windows.last
            if state.hasPopup != (windows.count > 1) { state.hasPopup = windows.count > 1 }
            state.record("POPUP", "Finestra chiusa; sessione del sito conservata")
        }
        // Recovery never clears storage or replaces the retained root WebView.
        func stopForRecovery() {
            cancelPendingDialog()
            for view in windows { view.stopLoading() }
            if windows.count > 1 { close(windows[1]) }
            suspendCapture(reason: "Recupero della navigazione richiesto")
        }
        func returnToPortal() {
            let hadPopup = windows.count > 1
            stopForRecovery()
            state.error = nil
            // Closing a child exposes its retained parent without issuing a load.
            // A same-view or iframe flow cannot safely be reset by host heuristics.
            // Offer explicit choices instead of another redirect/load/back cycle.
            state.recoveryVisible = !hadPopup
            if hadPopup { resumeMediaIfAllowed() }
            state.record("RECUPERO", "Pagina conservata; nessun dominio bloccato e nessuna riapertura automatica")
        }
        var canReturnThroughHistory: Bool {
            guard let root = windows.first, let item = portalItem else { return false }
            return root.backForwardList.backList.contains { $0 === item }
        }
        func returnThroughHistory() {
            guard state.authorized, canReturnThroughHistory, let root = windows.first, let item = portalItem else { return }
            stopForRecovery()
            state.resumePage()
            root.go(to: item) // One explicit user action; any legitimate redirect is allowed.
        }
        func navigateBack() {
            cancelPendingDialog()
            guard let current = windows.last else { returnToPortal(); return }
            current.stopLoading()
            if current.canGoBack {
                state.resumePage()
                current.goBack() // Allows the provider's preceding method page when in history.
            } else { returnToPortal() }
        }
        func resumeMediaIfAllowed() {
            guard state.authorized, !state.recoveryVisible, UIApplication.shared.applicationState == .active, host?.window?.isHidden == false else { return }
            if state.mediaSuspended { state.recordStreaming("APP MEDIA", "Riproduzione nuovamente consentita; nessun avvio automatico da phplus") }
            state.mediaSuspended = false
            // Do not force-play the site's previous stream or obtain a new stream.
            // No persistent WebKit suspension is used; the page may request capture.
        }
        func suspendCapture() { suspendCapture(reason: "Protezione privacy / chiusura sessione") }
        func suspendCapture(reason: String) {
            guard !state.mediaSuspended else { return }
            state.recordStreaming("APP MEDIA", "Interruzione richiesta da phplus: " + reason)
            state.mediaSuspended = true
            cancelPendingDialog()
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
            MediaPrivacyHub.shared.clearOwnSystemMedia()
        }
        func cleanup() {
            (host as? BrowserHost)?.onWindowChange = nil
            suspendCapture()
            for view in windows {
                view.stopLoading()
                view.closeAllMediaPresentations(completionHandler: nil)
                view.pauseAllMediaPlayback(completionHandler: nil)
                view.setCameraCaptureState(.none, completionHandler: nil)
                view.setMicrophoneCaptureState(.none, completionHandler: nil)
                view.configuration.userContentController.removeScriptMessageHandler(forName: "phplusMedia")
                view.navigationDelegate = nil; view.uiDelegate = nil
            }
            windows.removeAll()
            state.closePopup = nil
            state.view = nil
        }
        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) { state.error = nil; state.restoreCandidates.removeValue(forKey: ObjectIdentifier(webView)); state.onCheckpoint?(nil, nil); state.record("NAVIGAZIONE", "Caricamento iniziato"); state.recordStreaming("WEBKIT", "Navigazione provvisoria iniziata; URL omesso") }
        func webView(_ webView: WKWebView, didReceiveServerRedirectForProvisionalNavigation navigation: WKNavigation!) { state.record("REDIRECT", "Reindirizzamento del sito; archivio cookie persistente invariato") }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            state.playbackCompatibilityStatus = nil
            state.record("NAVIGAZIONE", "Documento caricato")
            state.recordStreaming("WEBKIT", "Documento caricato; eventi precedenti a questo caricamento possono appartenere al documento precedente")
            updateRestoreCandidate(webView)
            if webView === windows.first, let entry = state.entry,
               RestorationPolicy.restorable(webView.url, entry: entry, method: state.navigationMethods[ObjectIdentifier(webView)] ?? "GET") != nil {
                portalItem = webView.backForwardList.currentItem
            }
            state.checkpoint()
        }
        func updateRestoreCandidate(_ webView: WKWebView) {
            let key = ObjectIdentifier(webView)
            if let entry = state.entry, let safe = RestorationPolicy.restorable(webView.url, entry: entry, method: state.navigationMethods[key] ?? "GET") {
                state.restoreCandidates[key] = safe
                state.record("RIPRESA", "Pagina GET ammessa per il riavvio completo")
            } else {
                state.restoreCandidates.removeValue(forKey: key)
                state.record("RIPRESA", "Pagina esclusa dal riavvio automatico: percorso non ammesso, query, fragment, origine o operazione sensibile. In memoria resta intatta")
            }
        }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { report(error) }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { report(error) }
        func report(_ error: Error) {
            let code = (error as NSError).code
            if code != NSURLErrorCancelled {
                state.error = "Caricamento non riuscito. Consulta Diagnostica dal menu."
                state.record("RETE", "Caricamento fallito, codice \(code)")
                state.recordStreaming("WEBKIT", "Caricamento fallito, codice NSError \(code); dominio e URL omessi")
            }
        }
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { state.error = "Pagina interrotta. Premi Ricarica per riprovare."; state.record("WEBKIT", "Processo della pagina terminato"); state.recordStreaming("WEBKIT", "Processo contenuti WebKit terminato; eventi successivi Non osservabili fino al ricaricamento") }
        func presenter(for webView: WKWebView) -> UIViewController? {
            guard state.authorized, !state.recoveryVisible, UIApplication.shared.applicationState == .active, let root = webView.window?.rootViewController else { return nil }
            var top = root
            while let next = top.presentedViewController { top = next }
            return top.presentedViewController == nil && !top.isBeingDismissed ? top : nil
        }
        func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
            guard let top = presenter(for: webView) else { completionHandler(); return }
            let alert = UIAlertController(title: "Messaggio del sito", message: message, preferredStyle: .alert)
            var resolved = false
            let finish: () -> Void = { [weak self] in
                guard !resolved else { return }; resolved = true
                self?.cancelDialog = nil; self?.dialog = nil; completionHandler()
            }
            dialog = alert; cancelDialog = finish
            alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in finish() })
            alert.addAction(UIAlertAction(title: "Torna al portale", style: .destructive) { [weak self] _ in self?.returnToPortal() })
            top.present(alert, animated: true)
        }
        func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
            guard let top = presenter(for: webView) else { completionHandler(false); return }
            let alert = UIAlertController(title: "Conferma del sito", message: message, preferredStyle: .alert)
            var resolved = false
            let finish: (Bool) -> Void = { [weak self] result in
                guard !resolved else { return }; resolved = true
                self?.cancelDialog = nil; self?.dialog = nil; completionHandler(result)
            }
            dialog = alert; cancelDialog = { finish(false) }
            alert.addAction(UIAlertAction(title: "Annulla", style: .cancel) { _ in finish(false) })
            alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in finish(true) })
            alert.addAction(UIAlertAction(title: "Torna al portale", style: .destructive) { [weak self] _ in self?.returnToPortal() })
            top.present(alert, animated: true)
        }
        func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
            guard let top = presenter(for: webView) else { completionHandler(nil); return }
            let alert = UIAlertController(title: "Richiesta del sito", message: prompt, preferredStyle: .alert)
            var resolved = false
            let finish: (String?) -> Void = { [weak self] result in
                guard !resolved else { return }; resolved = true
                self?.cancelDialog = nil; self?.dialog = nil; completionHandler(result)
            }
            dialog = alert; cancelDialog = { finish(nil) }
            alert.addTextField { $0.text = defaultText }
            alert.addAction(UIAlertAction(title: "Annulla", style: .cancel) { _ in finish(nil) })
            alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in finish(alert.textFields?.first?.text) })
            alert.addAction(UIAlertAction(title: "Torna al portale", style: .destructive) { [weak self] _ in self?.returnToPortal() })
            top.present(alert, animated: true)
        }
        func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType, decisionHandler: @escaping (WKPermissionDecision) -> Void) {
            guard CapturePolicy.allows(requestScheme: origin.protocol, requestHost: origin.host, requestPort: origin.port, frameScheme: frame.securityOrigin.protocol, frameHost: frame.securityOrigin.host, framePort: frame.securityOrigin.port, pageScheme: webView.url?.scheme, active: state.authorized && !state.recoveryVisible && UIApplication.shared.applicationState == .active), windows.last === webView, webView.window?.isHidden == false else {
                state.record("PERMESSO NEGATO", "Contesto: sbloccato=\(state.authorized), recupero=\(state.recoveryVisible), app attiva=\(UIApplication.shared.applicationState == .active), finestra presente=\(webView.window != nil), visibile=\(webView.window?.isHidden == false), primo piano=\(windows.last === webView), pagina HTTPS=\(webView.url?.scheme?.lowercased() == "https"), origine/frame=\(origin.protocol == frame.securityOrigin.protocol && origin.host == frame.securityOrigin.host && origin.port == frame.securityOrigin.port)")
                decisionHandler(.deny); return
            }
            let camera: Bool
            let microphone: Bool
            switch type {
            case .camera: camera = true; microphone = false
            case .microphone: camera = false; microphone = true
            case .cameraAndMicrophone: camera = true; microphone = true
            @unknown default: state.record("PERMESSO NEGATO", "Tipo di acquisizione non supportato"); decisionHandler(.deny); return
            }
            let statuses = (camera ? [AVCaptureDevice.authorizationStatus(for: .video)] : []) + (microphone ? [AVCaptureDevice.authorizationStatus(for: .audio)] : [])
            guard CaptureConsentPolicy.decision(statuses) == .prompt else {
                state.record("PERMESSO NEGATO", "Fotocamera o microfono negato/limitato in iOS; controlla Impostazioni di phplus")
                decisionHandler(.deny); return
            }
            // Never auto-grant. WebKit presents its trusted, origin-specific user prompt
            // and obtains any first-use iOS capture consent using the compiled usage keys.
            state.record("CONSENSO SITO", "\(origin.host): richiesta \(camera ? "fotocamera" : "")\(microphone ? " microfono" : ""); \(frame.isMainFrame ? "pagina principale" : "pagina incorporata"). Decisione affidata al prompt WebKit")
            decisionHandler(.prompt)
        }
        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard WebNavigationPolicy.allows(navigationAction.request.url) else {
                state.record("LIMITAZIONE", "Protocollo non supportato; nessuna regola AgeKey applicata")
                decisionHandler(.cancel); return
            }
            if navigationAction.targetFrame?.isMainFrame == true {
                let key = ObjectIdentifier(webView)
                state.navigationMethods[key] = navigationAction.request.httpMethod ?? "GET"
                state.restoreCandidates.removeValue(forKey: key)
                state.onCheckpoint?(nil, nil)
            }
            decisionHandler(.allow)
        }
        func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
            if let response = navigationResponse.response as? HTTPURLResponse, response.statusCode >= 400 {
                state.record("RISPOSTA SITO", "HTTP \(response.statusCode). Possibile rifiuto del servizio; non dimostra da solo un limite della WebView")
                state.recordStreaming("RISPOSTA SITO", "HTTP \(response.statusCode); origine e percorso omessi. Il codice non dimostra da solo un limite della WebView")
            }
            decisionHandler(.allow)
        }
        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            guard let host = host, windows.count < 4, navigationAction.targetFrame == nil else { state.record("POPUP", "Finestra non aperta: limite massimo raggiunto"); return nil }
            if let scheme = navigationAction.request.url?.scheme?.lowercased(), !["https", "about"].contains(scheme) { state.record("POPUP", "Protocollo popup non consentito"); return nil }
            // Use WebKit's supplied configuration: keeps opener semantics and shared storage.
            MediaPlaybackCompatibility.apply(to: configuration)
            configuration.allowsPictureInPictureMediaPlayback = false
            configuration.allowsAirPlayForMediaPlayback = false
            configuration.userContentController.add(self, name: "phplusMedia")
            if state.diagnosticScriptsWanted {
                configuration.userContentController.addUserScript(WKUserScript(source: MediaDiagnostics.script, injectionTime: .atDocumentStart, forMainFrameOnly: false))
            }
            let popup = WKWebView(frame: host.bounds, configuration: configuration)
            state.navigationMethods[ObjectIdentifier(popup)] = navigationAction.request.httpMethod ?? "GET"
            attach(popup, to: host)
            state.record("POPUP", "Finestra aperta con configurazione WebKit; chiusura disponibile nel menu")
            return popup
        }
        func webViewDidClose(_ webView: WKWebView) { close(webView) }
        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.name == "phplusMedia", state.diagnosticScriptsWanted,
                  let body = message.body as? [String: Any], let code = body["code"] as? String,
                  let detail = MediaDiagnostics.messages[code] else { return }
            let frame = message.frameInfo.isMainFrame ? "principale" : "incorporato"
            let safeDetail = detail.1 + MediaDiagnostics.snapshotDetail(from: body) + MediaDiagnostics.selectionDetail(from: body)
            state.recordStreaming(detail.0, "[\(frame)] " + safeDetail, tag: code)
        }
    }
}
