import SwiftUI
import SafariServices

enum ExternalBrowser: String, Codable, CaseIterable, Identifiable {
    case systemDefault
    case chrome
    case firefox
    case edge

    var id: String { rawValue }
    var title: String {
        switch self {
        case .systemDefault: "Predefinito di iOS"
        case .chrome: "Google Chrome"
        case .firefox: "Firefox"
        case .edge: "Microsoft Edge"
        }
    }
}

// The configured portal, never a captured verification URL, is handed to the
// user's chosen browser. No callback, cookie or verification result is read.
enum SystemBrowserPolicy {
    static func entry(_ url: URL?) -> URL? {
        guard let url = url, let c = URLComponents(url: url, resolvingAgainstBaseURL: false), c.scheme?.lowercased() == "https", let host = c.host, !host.isEmpty, c.user == nil, c.password == nil else { return nil }
        return url
    }

    static func externalEntry(_ url: URL?, browser: ExternalBrowser) -> URL? {
        guard let entry = entry(url) else { return nil }
        switch browser {
        case .systemDefault:
            return entry
        case .chrome, .edge:
            guard var components = URLComponents(url: entry, resolvingAgainstBaseURL: false) else { return nil }
            components.scheme = browser == .chrome ? "googlechromes" : "microsoft-edge-https"
            return components.url
        case .firefox:
            var components = URLComponents()
            components.scheme = "firefox"
            components.host = "open-url"
            components.queryItems = [URLQueryItem(name: "url", value: entry.absoluteString)]
            return components.url
        }
    }
}

@MainActor final class SystemBrowserController: ObservableObject {
    typealias Opener = (URL, @escaping (Bool) -> Void) -> Void
    @Published private(set) var active = false
    @Published private(set) var status: String?
    private let opener: Opener
    init(opener: Opener? = nil) {
        self.opener = opener ?? { url, completion in UIApplication.shared.open(url, options: [:], completionHandler: completion) }
    }
    func open(portal: URL?) {
        open(portal: portal, browser: .systemDefault)
    }
    func open(portal: URL?, browser: ExternalBrowser, completion: ((Bool) -> Void)? = nil) {
        guard !active else { completion?(false); return }
        guard let url = SystemBrowserPolicy.externalEntry(portal, browser: browser) else {
            status = "Ingresso HTTPS non valido. Nessun browser aperto."
            completion?(false)
            return
        }
        active = true
        opener(url) { [weak self] opened in
            Task { @MainActor in
                self?.active = false
                self?.status = opened
                    ? "Richiesta di apertura accettata da iOS per \(browser.title). Non è un esito di verifica o riproduzione. Continua nel browser esterno; nessun cookie o token è stato trasferito da phplus."
                    : "\(browser.title) non aperto. Verifica che sia installato e che supporti l’apertura richiesta; nessun altro browser viene avviato come fallback."
                completion?(opened)
            }
        }
    }
    // External tabs belong to the browser: phplus cannot close or privatize them.
    func close() {}
    func backgrounded() {}
}

struct AgeKeyBrowserHelp: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var browser: SystemBrowserController
    let entry: URL?
    let start: () -> Void
    @State private var copied = false
    @State private var confirmNormal = false
    var body: some View {
        NavigationStack {
            Form {
                Section("Safari in modalità privata") {
                    Text("iOS non consente a phplus di forzare l’apertura di un link in una scheda privata esterna. Per evitare un’apertura normale involontaria, copia l’indirizzo, apri Safari, scegli il gruppo Privata e incollalo lì.")
                    Button("Copia indirizzo per Safari privato") {
                        guard let url = SystemBrowserPolicy.entry(entry) else { return }
                        UIPasteboard.general.setItems([[UIPasteboard.typeAutomatic: url.absoluteString]], options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(120)])
                        copied = true
                    }
                    if copied { Text("Indirizzo copiato, solo su questo dispositivo, per 2 minuti.").font(.footnote) }
                    Text("La voce ‘Sessione privata in phplus’ nel menu usa dati temporanei separati. È un browser interno: alcuni servizi o AgeKey possono richiedere Safari.").font(.footnote)
                }
                Section("Apertura esterna opzionale") {
                    Button("Apri esternamente — modalità non garantita") { confirmNormal = true }.disabled(browser.active)
                    Text("Questo comando può aprire una scheda normale. La modalità privata, i cookie, la cronologia e le anteprime esterne dipendono dal browser e non sono protetti dal Face ID di phplus.").font(.footnote)
                    Text("Il browser esterno usa una sessione separata: login e verifiche non vengono trasferiti alla WebView.").font(.footnote)
                    if let status = browser.status { Text(status).font(.footnote) }
                }
            }
            .navigationTitle("Browser e privacy")
            .confirmationDialog("Aprire esternamente senza garanzia di modalità privata?", isPresented: $confirmNormal, titleVisibility: .visible) {
                Button("Apri comunque nel browser esterno") { dismiss(); start() }
                Button("Annulla", role: .cancel) {}
            }
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Chiudi") { dismiss() } } }
        }
    }
}

// A real system browser, presented modally. Its web content and data store remain
// opaque: no injection, current-URL capture, cookie copying or private API.
@MainActor final class IntegratedBrowserController: NSObject, ObservableObject, SFSafariViewControllerDelegate, PrivacyMediaParticipant {
    @Published private(set) var active = false
    @Published private(set) var status: String?
    @Published private(set) var initialLoadSucceeded: Bool?
    private(set) var controller: SFSafariViewController?
    private var userDismissalHandler: (() -> Void)?
    weak var presentationAnchor: UIViewController?
    override init() {
        super.init()
        MediaPrivacyHub.shared.register(self)
    }
    func open(portal: URL?, authorized: Bool, onUserDismissed: (() -> Void)? = nil) {
        guard authorized, UIApplication.shared.applicationState == .active else {
            status = "Sblocca phplus prima di aprire il browser di sistema."; return
        }
        guard !active, controller == nil,
              let url = SystemBrowserPolicy.entry(portal) else {
            status = "Browser non aperto: ingresso HTTPS non valido o browser già presente."; return
        }
        guard let window = presentationAnchor?.viewIfLoaded?.window, !window.isHidden,
              let presenter = window.rootViewController,
              presenter.presentedViewController == nil, !presenter.isBeingDismissed else {
            status = "Browser non aperto: chiudi le altre schermate e riprova dal portale."; return
        }
        let configuration = SFSafariViewController.Configuration()
        configuration.entersReaderIfAvailable = false
        configuration.barCollapsingEnabled = false
        let safari = SFSafariViewController(url: url, configuration: configuration)
        safari.delegate = self
        safari.dismissButtonStyle = .close
        safari.modalPresentationStyle = .fullScreen
        // Pause the old WebViews before the system browser is assigned/presented.
        MediaPrivacyHub.shared.suspendAll()
        initialLoadSucceeded = nil
        controller = safari; active = true
        userDismissalHandler = onUserDismissed
        status = "Browser di sistema aperto. Non è un esito di riproduzione o verifica."
        presenter.present(safari, animated: false)
        if safari.presentingViewController == nil {
            closeForPrivacy()
            status = "Browser non presentato da iOS. Il portale originale è conservato."
            MediaPrivacyHub.shared.resumeVisible()
        }
    }
    func closeForPrivacy() { close(resumeOriginal: false) }
    func closeByUser() { close(resumeOriginal: true) }
    private func close(resumeOriginal: Bool) {
        guard let safari = controller else { return }
        controller = nil; active = false
        let dismissedByUser = resumeOriginal ? userDismissalHandler : nil
        userDismissalHandler = nil
        safari.delegate = nil
        status = resumeOriginal
            ? "Browser di sistema chiuso; portale originale conservato."
            : "Browser di sistema chiuso per privacy. Dopo lo sblocco puoi riaprirlo dall’ingresso del portale; la sua ultima pagina non è accessibile a phplus."
        safari.dismiss(animated: false) {
            if resumeOriginal && UIApplication.shared.applicationState == .active { MediaPrivacyHub.shared.resumeVisible() }
            // The quick selector appears only after UIKit has finished dismissal.
            dismissedByUser?()
        }
    }
    func suspendCapture() {
        // Background is not Safari dismissal. Keep the same visible modal and its
        // opaque web session; the scene-level UIKit curtain blocks access until unlock.
    }
    func resumeMediaIfAllowed() {} // Never reopen Safari or navigate to the homepage.
    func safariViewControllerDidFinish(_ controller: SFSafariViewController) {
        guard self.controller === controller else { return }
        closeByUser()
    }
    func safariViewController(_ controller: SFSafariViewController, didCompleteInitialLoad didLoadSuccessfully: Bool) {
        guard self.controller === controller else { return }
        initialLoadSucceeded = didLoadSuccessfully
        status = didLoadSuccessfully
            ? "Ingresso caricato nel browser di sistema. Video e verifiche dipendono dal servizio."
            : "Ingresso non caricato: usa i controlli del browser o Chiudi per tornare al portale."
    }
}

// Only this empty anchor is a child. SFSafariViewController is always presented
// as a visible full-screen modal, never embedded in the SwiftUI view hierarchy.
struct IntegratedBrowserAnchor: UIViewControllerRepresentable {
    let browser: IntegratedBrowserController
    func makeUIViewController(context: Context) -> IntegratedBrowserAnchorController {
        let controller = IntegratedBrowserAnchorController(); controller.browser = browser; return controller
    }
    func updateUIViewController(_ controller: IntegratedBrowserAnchorController, context: Context) { controller.browser = browser; controller.bind() }
    static func dismantleUIViewController(_ controller: IntegratedBrowserAnchorController, coordinator: ()) {
        if controller.browser?.presentationAnchor === controller { controller.browser?.presentationAnchor = nil }
    }
}
@MainActor final class IntegratedBrowserAnchorController: UIViewController {
    weak var browser: IntegratedBrowserController?
    override func loadView() { view = UIView(); view.backgroundColor = .clear; view.isUserInteractionEnabled = false; view.accessibilityElementsHidden = true }
    override func viewDidAppear(_ animated: Bool) { super.viewDidAppear(animated); bind() }
    override func viewDidLayoutSubviews() { super.viewDidLayoutSubviews(); bind() }
    func bind() { if viewIfLoaded?.window != nil { browser?.presentationAnchor = self } }
}

struct IntegratedBrowserHelp: View {
    @Environment(\.dismiss) private var dismiss
    let start: () -> Void
    var body: some View {
        NavigationStack {
            Form {
                Section("Browser di sistema dentro phplus") {
                    Text("Apre il portale con l’interfaccia Safari di iOS, separata dalla WebView di phplus. Nessuno script o adattamento del player viene inserito da phplus. Usa Chiudi nel browser per tornare al selettore rapido dei portali.")
                    Text("Potrebbe essere necessario un nuovo login. Cookie e verifiche della WebView non vengono trasferiti; la riuscita dello streaming o di AgeKey non è garantita dall’apertura del browser.")
                }
                Section("Privacy e Face ID") {
                    Text("È Safari standard, non navigazione incognito. iOS gestisce i suoi dati, separati dalla WebView; i comandi cache e cookie di phplus non li cancellano.")
                    Text("Durante i normali passaggi in background la stessa istanza di Safari resta presentata finché il processo è attivo. Una finestra UIKit opaca copre l’intera scena e resta interattiva fino allo sblocco Face ID/codice; la protezione effettiva dell’anteprima nello switcher richiede verifica su iPhone.")
                    Text("Chiudi nel browser termina volontariamente il controller. Dopo la terminazione del processo phplus crea una nuova istanza soltanto quando riapri il portale: login e cookie possono sopravvivere se conservati da iOS e dal servizio, ma la pagina precedente non viene letta o ripristinata da phplus.")
                    Text("Il pulsante Safari fornito da iOS può aprire il browser esterno in modalità normale: le sue schede non sono protette dal Face ID di phplus e phplus non può imporre l’incognito.")
                    Text("Controlli multimediali, PiP e AirPlay appartengono a iOS. La loro assenza nella Dynamic Island o fuori dall’app non è garantita. La sessione privata di phplus rimane disponibile nella WebView.")
                }
                Section {
                    Button("Apri portale nel browser di sistema") { start(); dismiss() }
                }
            }
            .navigationTitle("Browser di sistema")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Annulla") { dismiss() } } }
        }
    }
}
