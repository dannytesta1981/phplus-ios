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
    private(set) var sourceEventCount = 0
    private(set) var formatEventCount = 0
    private(set) var mediaSourceEventCount = 0
    private(set) var emeEventCount = 0
    private(set) var httpEventCount = 0

    init(browser: StreamingBrowserMode) { self.browser = browser }

    func start(instrumentation: Bool) {
        events.removeAll()
        totalEventCount = 0
        playerEventCount = 0
        nativeCommandCount = 0
        timeProgressObserved = false
        sourceEventCount = 0
        formatEventCount = 0
        mediaSourceEventCount = 0
        emeEventCount = 0
        httpEventCount = 0
        startedAt = ProcessInfo.processInfo.systemUptime
        instrumentationEnabled = instrumentation
        hasStarted = true
        isActive = true
        record("SESSIONE", "Registrazione avviata. Riprodurre ora il video e attendere il blocco; non attivare altri esperimenti durante la prova")
        record("COPERTURA", instrumentation
            ? "Osservazione JavaScript esplicitamente attiva: eventi media, Promise e API sorgente/supporto/EME sono osservabili soltanto nei frame raggiunti; i wrapper preservano i risultati originali ma richiedono confronto con il percorso senza script"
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
        if let tag {
            if ["sourceSelected", "sourceMediaStream", "sourceEmpty"].contains(tag) { sourceEventCount += 1 }
            if ["formatSiteCheck", "formatCapability", "sourceDeclaredType"].contains(tag) { formatEventCount += 1 }
            if ["sourceObjectCreated", "mseSourceOpen", "mseSourceClosed", "mseSourceEnded", "sourceBufferAdded", "sourceBufferRejected"].contains(tag) { mediaSourceEventCount += 1 }
            if tag.hasPrefix("eme"), !["emeApiAbsent"].contains(tag) { emeEventCount += 1 }
            if tag == "httpResourceObserved" { httpEventCount += 1 }
        }
        if events.count > 500 { events.removeFirst(events.count - 500) }
    }

    func stop() {
        guard isActive else { return }
        record("SESSIONE", "Registrazione terminata esplicitamente; gli eventi acquisiti restano disponibili per revisione ed esportazione")
        isActive = false
    }

    var report: String {
        var lines = [
            "phplus 1.8.1 (17) — test streaming senza indirizzi",
            "Modalità: " + browser.rawValue,
            "Stato registrazione: " + (isActive ? "ATTIVA" : (hasStarted ? "terminata" : "non avviata")),
            "Osservazione JavaScript/player: " + (instrumentationEnabled ? "attivata esplicitamente per questa sessione" : "disattivata"),
            "Eventi cronologici acquisiti: \(totalEventCount); ultimi eventi conservati: \(events.count); eventi player: \(playerEventCount); comandi/interruzioni native: \(nativeCommandCount)",
            "Avanzamento currentTime: " + (timeProgressObserved ? "osservato in almeno un evento timeupdate" : "Non osservabile: nessun evento timeupdate acquisito"),
            "Copertura sorgente: " + (sourceEventCount > 0 ? "\(sourceEventCount) osservazioni; schema e formato solo per classi" : "Non osservabile in questa sessione"),
            "Copertura MIME/codec: " + (formatEventCount > 0 ? "\(formatEventCount) controlli o dichiarazioni classificati" : "Non osservabile in questa sessione"),
            "Copertura MediaSource/ManagedMediaSource: " + (mediaSourceEventCount > 0 ? "\(mediaSourceEventCount) eventi osservati" : "Non osservabile: assenza di eventi, API assente o percorso non raggiunto"),
            "Copertura EME/DRM: " + (emeEventCount > 0 ? "\(emeEventCount) operazioni osservate; nessun dato o licenza acquisito" : "Non osservabile: nessuna operazione acquisita, API assente o frame non raggiunto"),
            "Copertura HTTP risorse: " + (httpEventCount > 0 ? "\(httpEventCount) risposte classificate; Content-Type e rete nativa restano Non osservabili" : "Non osservabile: responseStatus/risorse non disponibili o nessuna risposta acquisita"),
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
                            Text("Disattivata: il Browser pulito resta senza script e gli eventi del player sono Non osservabili. Attivata: osserva temporaneamente eventi media, Promise, selezione sorgente, supporto MIME/codec, MSE/MMS, EME e HTTP disponibile. Alcune API vengono avvolte conservando receiver, argomenti e risultati; non vengono avviati, messi in pausa o ricaricati video. Al termine gli script futuri vengono rimossi; ricarica per eliminare anche gli osservatori dal documento corrente.")
                                .font(.footnote)
                        } else {
                            Text("Per distinguere Promise, eventi player, sorgente, formati, MSE/MMS, EME, HTTP e comandi nativi, il test del Browser phplus attiva temporaneamente la diagnostica JavaScript. Le API osservate conservano i risultati originali; gli esperimenti MMS e User-Agent non vengono modificati.")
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
