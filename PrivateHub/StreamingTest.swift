import SwiftUI
import UniformTypeIdentifiers
import UIKit

enum StreamingBrowserMode: String {
    case phplus = "Browser phplus"
    case clean = "Browser pulito"
}

struct StreamingTestEvent {
    let elapsed: TimeInterval
    let category: String
    let detail: String
    let tag: String?
}

@MainActor final class StreamingTestRecorder: ObservableObject {
    let browser: StreamingBrowserMode
    @Published private(set) var events: [StreamingTestEvent] = []
    @Published private(set) var isActive = false
    @Published private(set) var hasStarted = false
    @Published private(set) var instrumentationEnabled = false
    private var startedAt: TimeInterval = 0
    private var totalEventCount = 0
    private(set) var playerEventCount = 0
    private var nativeCommandCount = 0
    private var timeProgressObserved = false

    init(browser: StreamingBrowserMode) { self.browser = browser }

    func start(instrumentation: Bool) {
        events.removeAll()
        totalEventCount = 0
        playerEventCount = 0
        nativeCommandCount = 0
        timeProgressObserved = false
        startedAt = ProcessInfo.processInfo.systemUptime
        instrumentationEnabled = instrumentation
        hasStarted = true
        isActive = true
        record("SESSIONE", "Registrazione avviata. Riprodurre ora il video e attendere il blocco; non attivare altri esperimenti durante la prova")
        record("COPERTURA", instrumentation
            ? "Osservazione JavaScript esplicitamente attiva: eventi media e Promise osservabili soltanto nei frame raggiunti dallo script"
            : "Osservazione JavaScript disattivata: eventi DOM, Promise e stati del player Non osservabili; restano gli eventi nativi")
    }

    func record(_ category: String, _ detail: String, tag: String? = nil) {
        guard isActive else { return }
        let elapsed = max(0, ProcessInfo.processInfo.systemUptime - startedAt)
        events.append(StreamingTestEvent(elapsed: elapsed, category: category, detail: detail, tag: tag))
        totalEventCount += 1
        if tag?.hasPrefix("playback") == true { playerEventCount += 1 }
        if category == "APP MEDIA" { nativeCommandCount += 1 }
        if tag == "playbackTimeProgress" { timeProgressObserved = true }
        if events.count > 500 { events.removeFirst(events.count - 500) }
    }

    func stop() {
        guard isActive else { return }
        record("SESSIONE", "Registrazione terminata esplicitamente; gli eventi acquisiti restano disponibili per revisione ed esportazione")
        isActive = false
    }

    var report: String {
        var lines = [
            "phplus 1.8 (16) — test streaming senza indirizzi",
            "Modalità: " + browser.rawValue,
            "Stato registrazione: " + (isActive ? "ATTIVA" : (hasStarted ? "terminata" : "non avviata")),
            "Osservazione JavaScript/player: " + (instrumentationEnabled ? "attivata esplicitamente per questa sessione" : "disattivata"),
            "Eventi cronologici acquisiti: \(totalEventCount); ultimi eventi conservati: \(events.count); eventi player: \(playerEventCount); comandi/interruzioni native: \(nativeCommandCount)",
            "Avanzamento currentTime: " + (timeProgressObserved ? "osservato in almeno un evento timeupdate" : "Non osservabile: nessun evento timeupdate acquisito"),
            "Nessun URL, origine, cookie, credenziale, token, contenuto video, sorgente o chiave DRM viene esportato.",
            "I dati assenti non vengono dedotti. Un iframe o un contesto non raggiunto dallo script resta Non osservabile."
        ]
        if !hasStarted {
            lines.append("Esito: rapporto non avviato; nessuna diagnosi disponibile.")
        } else if playerEventCount == 0 {
            lines.append("Esito: RAPPORTO INCOMPLETO. Nessun evento player acquisito; Promise, overlay e sequenza di riproduzione Non osservabili. Non dichiarare il test completo.")
        } else {
            lines.append("Esito: eventi player acquisiti. La sequenza seguente descrive soltanto ciò che è stato osservato, non una causa dimostrata.")
        }
        if !instrumentationEnabled {
            lines.append("Copertura JavaScript: Non osservabile per scelta dell’utente. Il Browser pulito non è stato modificato con script.")
        }
        lines.append(contentsOf: ["", "CRONOLOGIA"])
        if events.isEmpty {
            lines.append("Non osservabile: nessun evento registrato.")
        } else {
            for (index, event) in events.enumerated() {
                lines.append(String(format: "%03d [+%.2fs] [%@] %@", index + 1, event.elapsed, event.category, event.detail))
            }
        }
        return lines.joined(separator: "\n")
    }
}

struct StreamingTextDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.plainText] }
    var text: String
    init(text: String = "") { self.text = text }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents,
              let value = String(data: data, encoding: .utf8) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        text = value
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}

struct StreamingTestView: View {
    @ObservedObject var recorder: StreamingTestRecorder
    let allowsInstrumentationChoice: Bool
    let onStart: (Bool) -> Void
    let onStop: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var useInstrumentation = false
    @State private var exportPresented = false
    @State private var exportDocument = StreamingTextDocument()
    @State private var exportError: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Sessione guidata") {
                    Label(recorder.browser.rawValue, systemImage: "globe")
                    Label(recorder.isActive ? "Registrazione attiva" : "Registrazione non attiva",
                          systemImage: recorder.isActive ? "record.circle" : "circle")
                        .foregroundStyle(recorder.isActive ? .red : .secondary)
                    Text("1. Avvia il test prima del video. 2. Chiudi questo pannello. 3. Premi Play nel sito e attendi il blocco. 4. Riapri il menu e termina la registrazione. 5. Rivedi ed esporta il TXT.")
                        .font(.footnote)
                }
                if !recorder.isActive {
                    Section("Osservazione player") {
                        if allowsInstrumentationChoice {
                            Toggle("Attiva temporaneamente diagnostica JavaScript", isOn: $useInstrumentation)
                            Text("Disattivata: il Browser pulito resta senza script e gli eventi del player sono Non osservabili. Attivata: osserva temporaneamente eventi media, stati e Promise play(); non avvia, mette in pausa o ricarica il video. Al termine gli script futuri vengono rimossi; ricarica per eliminare anche gli osservatori dal documento corrente.")
                                .font(.footnote)
                        } else {
                            Text("Per distinguere Promise, eventi player e comandi nativi, il test del Browser phplus attiva temporaneamente la diagnostica JavaScript. Gli esperimenti MMS e User-Agent non vengono modificati.")
                                .font(.footnote)
                        }
                        Button("Avvia test streaming") {
                            onStart(allowsInstrumentationChoice ? useInstrumentation : true)
                        }
                    }
                } else {
                    Section {
                        Text("● Registrazione attiva — \(recorder.browser.rawValue)")
                            .foregroundStyle(.red)
                        Button("Termina registrazione") { onStop() }
                    }
                }
                if recorder.hasStarted {
                    Section("Revisione prima dell’esportazione") {
                        Text(recorder.playerEventSummary)
                            .font(.footnote)
                        ScrollView {
                            Text(recorder.report)
                                .font(.caption.monospaced())
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                        }
                        .frame(minHeight: 180, maxHeight: 320)
                        Button("Esporta rapporto TXT") {
                            exportDocument = StreamingTextDocument(text: recorder.report)
                            exportPresented = true
                        }
                        if let exportError { Text(exportError).font(.footnote) }
                    }
                }
            }
            .navigationTitle("Test streaming")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Chiudi") { dismiss() } } }
            .fileExporter(isPresented: $exportPresented, document: exportDocument,
                          contentType: .plainText, defaultFilename: "phplus-streaming-test") { result in
                switch result {
                case .success: exportError = nil
                case .failure(let error): exportError = "Esportazione non completata (codice \((error as NSError).code)). Nessun dato è stato inviato automaticamente."
                }
            }
        }
    }
}

extension StreamingTestRecorder {
    var playerEventSummary: String {
        if playerEventCount == 0 { return "Rapporto incompleto: eventi player Non osservabili." }
        return "Eventi player acquisiti: \(playerEventCount). Verifica la cronologia prima di trarre conclusioni."
    }
}
