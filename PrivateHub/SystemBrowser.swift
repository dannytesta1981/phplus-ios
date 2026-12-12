import SwiftUI

// The configured portal, never a captured verification URL, is handed to the
// user's actual default browser. No callback, cookie or verification result is read.
enum SystemBrowserPolicy {
    static func entry(_ url: URL?) -> URL? {
        guard let url = url, let c = URLComponents(url: url, resolvingAgainstBaseURL: false), c.scheme?.lowercased() == "https", let host = c.host, !host.isEmpty, c.user == nil, c.password == nil else { return nil }
        return url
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
        guard !active else { return }
        guard let url = SystemBrowserPolicy.entry(portal) else {
            status = "Ingresso HTTPS non valido. Nessun browser aperto."; return
        }
        active = true
        opener(url) { [weak self] opened in
            Task { @MainActor in
                self?.active = false
                self?.status = opened ? "Richiesta di apertura accettata da iOS. Non è un esito di verifica. Continua nel browser esterno; la WebView conserva la propria sessione separata." : "Browser esterno non aperto. La pagina in phplus è conservata; puoi riprovare o usare Face Scan."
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
