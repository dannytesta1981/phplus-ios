import SwiftUI
import WebKit

@MainActor final class WebSessionRegistry {
    static let shared = WebSessionRegistry()
    private let sessions = NSHashTable<WebState>.weakObjects()
    private let cleanSessions = NSHashTable<CleanBrowserState>.weakObjects()
    private(set) var webInspectorEnabled = false
    func register(_ state: WebState) { sessions.add(state) }
    func register(_ state: CleanBrowserState) { cleanSessions.add(state) }
    func setWebInspector(_ enabled: Bool) {
        webInspectorEnabled = enabled
        for state in sessions.allObjects {
            state.retainedCoordinator?.windows.forEach { WebInspectorPolicy.apply(to: $0, enabled: enabled) }
        }
        for state in cleanSessions.allObjects {
            state.retainedCoordinator?.windows.forEach { WebInspectorPolicy.apply(to: $0, enabled: enabled) }
        }
    }
    func applyWebInspector(to webView: WKWebView) {
        WebInspectorPolicy.apply(to: webView, enabled: webInspectorEnabled)
    }
    func prepareRemoval(resetPages: Bool) {
        for state in sessions.allObjects where state.websiteDataStore.isPersistent {
            if resetPages { state.resetForDataRemoval() }
            else {
                state.retainedCoordinator?.suspendCapture()
                state.retainedCoordinator?.windows.forEach { $0.stopLoading() }
            }
        }
        for state in cleanSessions.allObjects where state.websiteDataStore.isPersistent {
            state.prepareForDataRemoval(resetPage: resetPages)
        }
    }
}

enum WebsiteDataPolicy {
    static var cacheTypes: Set<String> {
        Set([WKWebsiteDataTypeDiskCache, WKWebsiteDataTypeMemoryCache, WKWebsiteDataTypeOfflineWebApplicationCache, WKWebsiteDataTypeFetchCache])
            .intersection(WKWebsiteDataStore.allWebsiteDataTypes())
    }
    static func relates(host: String?, domain: String) -> Bool {
        guard let host = host?.lowercased(), !domain.isEmpty else { return false }
        let domain = domain.lowercased()
        return host == domain || host.hasSuffix("." + domain)
    }
}

@MainActor final class WebsiteDataController: ObservableObject {
    enum Removal: Equatable { case cache, cookies, site }
    @Published private(set) var records: [WKWebsiteDataRecord] = []
    @Published var selected: Set<String> = []
    @Published private(set) var busy = false
    @Published private(set) var status: String?
    let store: WKWebsiteDataStore
    init(store: WKWebsiteDataStore = .default()) { self.store = store }
    func refresh(hosts: [String?] = []) async {
        records = await withCheckedContinuation { continuation in
            store.fetchDataRecords(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes()) { continuation.resume(returning: $0.sorted { $0.displayName < $1.displayName }) }
        }
        if !hosts.isEmpty {
            selected = Set(records.filter { record in hosts.contains { WebsiteDataPolicy.relates(host: $0, domain: record.displayName) } }.map(\.displayName))
        } else { selected.formIntersection(Set(records.map(\.displayName))) }
    }
    func remove(_ operation: Removal) async {
        guard !busy else { return }
        let chosen = records.filter { selected.contains($0.displayName) }
        guard operation == .cache || !chosen.isEmpty else { return }
        busy = true
        defer { busy = false }
        WebSessionRegistry.shared.prepareRemoval(resetPages: operation != .cache)
        if operation == .cache {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                store.removeData(ofTypes: WebsiteDataPolicy.cacheTypes, modifiedSince: .distantPast) { continuation.resume() }
            }
            status = "Cache web rimossa per tutti i portali. Cookie e dati di accesso non sono stati eliminati. Ricarica esplicitamente la pagina per riprovare."
        } else {
            let types: Set<String> = operation == .cookies ? [WKWebsiteDataTypeCookies] : WKWebsiteDataStore.allWebsiteDataTypes()
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                store.removeData(ofTypes: types, for: chosen) { continuation.resume() }
            }
            status = operation == .cookies ? "Cookie dei domini selezionati eliminati. Può essere necessario accedere di nuovo. Riapri esplicitamente il portale." : "Dati dei domini selezionati azzerati. Può essere necessario ripetere accesso e verifiche. Riapri esplicitamente il portale."
        }
        await refresh()
    }
}

struct WebsiteDataView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var data = WebsiteDataController()
    let entry: URL?
    let current: URL?
    @State private var pending: WebsiteDataController.Removal?
    var body: some View {
        NavigationStack {
            Form {
                Section("Cache e cookie") {
                    Text("Prima prova solo la cache: conserva i login. Eliminare cookie o dati può disconnetterti e far ripetere le verifiche del sito.")
                    Button("Svuota solo cache — tutti i portali") { pending = .cache }.disabled(data.busy)
                }
                Section("Domini da pulire") {
                    Text("Seleziona anche eventuali domini di accesso o streaming collegati. I dati di uno stesso dominio possono essere condivisi fra più portali.").font(.footnote)
                    if data.records.isEmpty { Text("Nessun dato web elencato") }
                    ForEach(data.records, id: \.displayName) { record in
                        Toggle(record.displayName, isOn: Binding(get: { data.selected.contains(record.displayName) }, set: { on in
                            if on { data.selected.insert(record.displayName) } else { data.selected.remove(record.displayName) }
                        }))
                    }
                }
                Section {
                    Button("Elimina cookie dei domini scelti", role: .destructive) { pending = .cookies }.disabled(data.selected.isEmpty || data.busy)
                    Button("Azzera tutti i dati dei domini scelti", role: .destructive) { pending = .site }.disabled(data.selected.isEmpty || data.busy)
                    Text("Cookie e dati: le pagine interne normali vengono chiuse per evitare che ricreino subito i dati. I portali configurati restano memorizzati. I dati dei domini non selezionati non vengono eliminati.").font(.footnote)
                }
                if data.busy { ProgressView("Pulizia in corso…") }
                if let status = data.status { Section("Esito") { Text(status) } }
            }
            .navigationTitle("Dati dei siti")
            .task { await data.refresh(hosts: [entry?.host, current?.host]) }
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Chiudi") { dismiss() } } }
            .confirmationDialog("Conferma pulizia", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }), titleVisibility: .visible) {
                if let operation = pending {
                    Button(operation == .cache ? "Svuota cache" : "Elimina dati selezionati", role: .destructive) { Task { await data.remove(operation) } }
                }
                Button("Annulla", role: .cancel) { pending = nil }
            } message: {
                Text(pending == .cache ? "Interrompe i media attivi e rimuove solo le cache web. I cookie restano." : "Puoi perdere login e verifiche dei domini scelti. Le pagine normali vengono chiuse; la configurazione dei portali rimane.")
            }
        }
    }
}

struct PrivatePortalView: View {
    @EnvironmentObject private var security: SecurityController
    @Environment(\.scenePhase) private var phase
    let portal: Portal
    @StateObject private var state = WebState(websiteDataStore: .nonPersistent(), isPrivate: true)
    var body: some View {
        ZStack {
            NavigationStack { PortalBrowser(portal: portal, state: state) }
                .allowsHitTesting(security.unlocked && phase == .active)
                .accessibilityHidden(!security.unlocked || phase != .active)
            if !security.unlocked || phase != .active {
                Color(uiColor: .systemBackground).ignoresSafeArea()
                VStack(spacing: 16) {
                    Text("phplus").font(.title)
                    if security.busy { ProgressView("Autenticazione…") }
                    if let message = security.errorMessage {
                        Text(message)
                        Button("Riprova Face ID / codice") { security.unlock() }
                    }
                }.padding()
            }
        }
            .onAppear {
                if phase == .active { security.becameActive() }
                state.setAuthorization(security.unlocked)
            }
            .onChange(of: security.unlocked) { _, value in state.setAuthorization(value) }
            .onChange(of: phase) { _, value in
                if value == .background {
                    security.backgrounded(); state.setAuthorization(security.unlocked)
                    state.suspendAndCheckpoint()
                } else if value == .active {
                    security.becameActive(); state.setAuthorization(security.unlocked)
                }
            }
            .onDisappear { state.dispose() }
    }
}
