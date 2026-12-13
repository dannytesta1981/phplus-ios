import Foundation
import CoreFoundation
import WebKit

// Public WebKit playback setting, applied before creating root and popup views.
// This grants no camera consent, DRM entitlement, codec or server authorization.
@MainActor enum WebInspectorPolicy {
    // Session-scoped consent lives in WebSessionRegistry and defaults to false.
    // This public WebKit switch does not alter page content or grant permissions.
    static func apply(to webView: WKWebView, enabled: Bool) {
        webView.isInspectable = enabled
    }
}

enum MediaPlaybackCompatibility {
    static func apply(to configuration: WKWebViewConfiguration) {
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
    }
}

// Optional experiment using public customUserAgent; never pretends to add
// Safari capabilities, passkeys, DRM rights or verification acceptance.
enum VideoBrowserProfile {
    static func alternative(defaultAgent: String, systemVersion: String) -> String? {
        let pattern = #"^(Mozilla/5\.0 \(iPhone; CPU iPhone OS [0-9_]{1,16} like Mac OS X\) AppleWebKit/([0-9.]{1,16}) \(KHTML, like Gecko\)) Mobile/([A-Za-z0-9]{1,16})$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: defaultAgent, range: NSRange(defaultAgent.startIndex..., in: defaultAgent)),
              let base = Range(match.range(at: 1), in: defaultAgent),
              let webkit = Range(match.range(at: 2), in: defaultAgent),
              let mobile = Range(match.range(at: 3), in: defaultAgent),
              systemVersion.range(of: #"^[0-9]{1,2}(\.[0-9]{1,2}){0,2}$"#, options: .regularExpression) != nil else { return nil }
        let version = systemVersion.split(separator: ".").prefix(2).joined(separator: ".")
        return "\(defaultAgent[base]) Version/\(version) Mobile/\(defaultAgent[mobile]) Safari/\(defaultAgent[webkit])"
    }
}

// Explicit, document-scoped recovery. No constructor aliases, network hooks,
// source changes, media key access or play/load calls. Camera streams are skipped.
enum LocalVideoCompatibility {
    static let script = """
    return (() => {
      if (typeof ManagedMediaSource !== 'function') return {available:false,changed:0};
      const marker=Symbol.for('phplus.local-video-compatibility');
      if (window[marker]) return {available:true,changed:window[marker]()};
      const attempts=new WeakMap();
      let restored=0, limited=0;
      const apply=video => {
        if (!video || video.localName!=='video' || !('disableRemotePlayback' in video)) return 0;
        try {
          if (typeof MediaStream==='function' && video.srcObject instanceof MediaStream) return 0;
          if (video.disableRemotePlayback===true) return 0;
          let state=attempts.get(video);
          if (!state) { state={writes:0,repairs:0,limited:false}; attempts.set(video,state); }
          if (state.writes>0) {
            if (state.repairs>=3) {
              if (!state.limited) { state.limited=true; limited++; }
              return 0;
            }
            state.repairs++; restored++;
          }
          state.writes++;
          video.disableRemotePlayback=true;
          return video.disableRemotePlayback===true ? 1 : 0;
        } catch (_) { return 0; }
      };
      const scan=node => {
        let count=apply(node);
        if (node && typeof node.querySelectorAll==='function') {
          for (const video of node.querySelectorAll('video')) count+=apply(video);
        }
        return count;
      };
      const refresh=()=>scan(document);
      refresh.snapshot=()=>({active:true,restored,limited});
      Object.defineProperty(window,marker,{value:refresh,configurable:true});
      const observer=new MutationObserver(records=> {
        for (const record of records) {
          if (record.type==='attributes') apply(record.target);
          else for (const node of record.addedNodes) scan(node);
        }
      });
      observer.observe(document,{subtree:true,childList:true,attributes:true,attributeFilter:['disableremoteplayback']});
      document.addEventListener('loadstart',event=>apply(event.target),true);
      return {available:true,changed:refresh()};
    })();
    """
}

enum MediaDiagnostics {
    static let script: String = {
        guard let url = Bundle.main.url(forResource: "media-diagnostics", withExtension: "js"), let script = try? String(contentsOf: url, encoding: .utf8) else { return "" }
        return script
    }()
    // Only these fixed codes enter the local log. Never accept site-supplied text,
    // constraints, device IDs, URLs, error messages or captured media.
    static let messages: [String: (String, String)] = [
        "mediaDetailEmpty": ("PLAYER DETTAGLIO", "WebKit non fornisce un messaggio tecnico aggiuntivo"),
        "mediaDetailOmitted": ("PLAYER DETTAGLIO", "Messaggio tecnico presente ma non riconosciuto: testo omesso per privacy"),
        "mediaUnsupportedType": ("PLAYER DETTAGLIO", "WebKit segnala Unsupported source type; non identifica da solo il formato o il server"),
        "mediaAV11850": ("PLAYER DETTAGLIO", "Codice riconosciuto AVFoundation -11850: configurazione risposta server da verificare"),
        "mediaAV11848": ("PLAYER DETTAGLIO", "Codice riconosciuto AVFoundation -11848: risorsa non compatibile"),
        "mediaAV11835": ("PLAYER DETTAGLIO", "Codice riconosciuto AVFoundation -11835: autorizzazione contenuto da verificare"),
        "mediaAV11833": ("PLAYER DETTAGLIO", "Codice riconosciuto AVFoundation -11833: decoder non trovato"),
        "mediaAV11831": ("PLAYER DETTAGLIO", "Codice riconosciuto AVFoundation -11831: contenuto protetto"),
        "mediaAV11829": ("PLAYER DETTAGLIO", "Codice riconosciuto AVFoundation -11829: parsing fallito"),
        "mediaAV11828": ("PLAYER DETTAGLIO", "Codice riconosciuto AVFoundation -11828: formato non riconosciuto"),
        "mediaAV11821": ("PLAYER DETTAGLIO", "Codice riconosciuto AVFoundation -11821: decodifica fallita"),
        "mediaURL1009": ("PLAYER DETTAGLIO", "Codice riconosciuto NSURLError -1009: connessione non disponibile"),
        "mediaURL1001": ("PLAYER DETTAGLIO", "Codice riconosciuto NSURLError -1001: timeout"),
        "mediaURL1200": ("PLAYER DETTAGLIO", "Codice riconosciuto NSURLError -1200: connessione sicura fallita"),
        "playerCSPMedia": ("PLAYER DETTAGLIO", "Violazione CSP media-src osservata nel documento; nessuna policy modificata"),
        "playerCSPConnect": ("PLAYER DETTAGLIO", "Violazione CSP connect-src osservata nel documento; può riguardare altre risorse"),
        "jsTypeError": ("ERRORE JAVASCRIPT", "Categoria TypeError, messaggio e contenuto omessi"),
        "jsReferenceError": ("ERRORE JAVASCRIPT", "Categoria ReferenceError, messaggio e contenuto omessi"),
        "jsSyntaxError": ("ERRORE JAVASCRIPT", "Categoria SyntaxError, messaggio e contenuto omessi"),
        "jsRangeError": ("ERRORE JAVASCRIPT", "Categoria RangeError, messaggio e contenuto omessi"),
        "playbackLoadStart": ("PLAYER INIZIALIZZAZIONE", "Evento loadstart del media"),
        "playbackCanPlay": ("PLAYER INIZIALIZZAZIONE", "Evento canplay: il browser ritiene di poter iniziare"),
        "playbackPlayCall": ("PLAYER PROMISE", "HTMLMediaElement.play() invocato dal sito"),
        "playbackPlayResolved": ("PLAYER PROMISE", "Promise di play() risolta"),
        "playbackPlayRejected": ("PLAYER PROMISE", "Promise di play() rifiutata"),
        "playbackPlayAbort": ("PLAYER PROMISE", "Promise di play() rifiutata con AbortError: avvio interrotto prima del completamento"),
        "playbackPlayGesture": ("PLAYER PROMISE", "play() chiamato con attivazione utente attiva"),
        "playbackPlayNoGesture": ("PLAYER PROMISE", "play() chiamato senza attivazione utente attiva"),
        "playbackOverlay": ("PLAYER OVERLAY", "Al centro del video è presente un altro elemento HTML: possibile overlay nel medesimo frame"),
        "playbackNoOverlay": ("PLAYER OVERLAY", "Nessun overlay HTML rilevato al centro del video nel medesimo frame"),
        "playbackFullscreenEnter": ("PLAYER FULLSCREEN", "Il documento è entrato in fullscreen"),
        "playbackFullscreenExit": ("PLAYER FULLSCREEN", "Il documento è uscito dal fullscreen"),
        "playbackWebkitFullscreenEnter": ("PLAYER FULLSCREEN", "Il video segnala presentazione fullscreen WebKit"),
        "playbackWebkitFullscreenExit": ("PLAYER FULLSCREEN", "Il video segnala rientro dalla presentazione fullscreen WebKit"),
        "playbackPlaying": ("STREAMING", "Riproduzione avviata"),
        "playbackWaiting": ("STREAMING", "Player in attesa di dati: non dimostra un problema cookie"),
        "playbackStalled": ("STREAMING", "Trasferimento media in stallo: controlla rete, sito e sessione"),
        "playbackAborted": ("STREAMING", "Caricamento media interrotto"),
        "playbackNetwork": ("STREAMING", "Errore di rete del player"),
        "playbackDecode": ("STREAMING", "Errore di decodifica media"),
        "playbackUnsupported": ("STREAMING", "MEDIA_ERR_SRC_NOT_SUPPORTED (4): sorgente non utilizzabile. Non dimostra un blocco del sito; possibili formato, risposta del server, player o DRM"),
        "playbackPlay": ("STREAMING", "Avvio richiesto dal player"),
        "playbackPause": ("STREAMING", "Player in pausa; confronta gli eventi APP MEDIA per verificare un intervento di phplus"),
        "playbackMetadata": ("STREAMING", "Metadati del media caricati"),
        "playbackEmptied": ("STREAMING", "Sorgente del player azzerata o sostituita"),
        "playbackTimeProgress": ("STREAMING", "Avanzamento currentTime osservato"),
        "playbackDuration": ("PLAYER STATO", "Durata del media cambiata o divenuta disponibile"),
        "playbackSeeking": ("PLAYER STATO", "Ricerca/seeking nel media iniziata"),
        "playbackSeeked": ("PLAYER STATO", "Ricerca/seeking nel media completata"),
        "playbackRateChange": ("PLAYER STATO", "Velocità di riproduzione cambiata"),
        "playbackSuspended": ("STREAMING", "Evento suspend del caricamento media; non equivale a una pausa nativa phplus"),
        "diagnosticInstalled": ("DIAGNOSTICA", "Osservatori JavaScript installati in questo frame; non dimostra che il player sia nello stesso contesto"),
        "policyAutoplayAllowed": ("POLICY PLAYER", "Permissions Policy consente autoplay in questo frame; il gesto utente può comunque essere richiesto"),
        "policyAutoplayDenied": ("POLICY PLAYER", "Permissions Policy del documento limita autoplay in questo frame"),
        "policyEncryptedAllowed": ("POLICY PLAYER", "Permissions Policy consente encrypted-media; non verifica licenze o FairPlay"),
        "policyEncryptedDenied": ("POLICY PLAYER", "Permissions Policy del documento limita encrypted-media"),
        "policyFullscreenAllowed": ("POLICY PLAYER", "Permissions Policy consente fullscreen in questo frame"),
        "policyFullscreenDenied": ("POLICY PLAYER", "Permissions Policy del documento limita fullscreen"),
        "playbackEncrypted": ("PLAYER", "Il player segnala contenuto cifrato; nessun dato o chiave intercettato"),
        "playbackWaitingForKey": ("PLAYER", "Il player segnala attesa della chiave DRM; nessun tentativo di aggiramento"),
        "playbackGestureDenied": ("PLAYER", "Promise rifiutata con NotAllowedError: possibile gesto utente, policy o consenso. Non attribuisce la causa al solo video"),
        "playbackPromiseUnsupported": ("PLAYER", "Promise rifiutata con NotSupportedError: possibile sorgente o API non supportata"),
        "playbackUnknown": ("STREAMING", "Errore player non classificato"),
        "secure": ("CONTESTO", "Contesto sicuro disponibile"),
        "insecure": ("LIMITAZIONE SITO", "Contesto non sicuro: acquisizione non disponibile"),
        "available": ("API", "navigator.mediaDevices.getUserMedia disponibile"),
        "unavailable": ("API NON DISPONIBILE", "getUserMedia assente in questo frame"),
        "policyCameraDenied": ("LIMITAZIONE SITO", "Permissions Policy del documento blocca la fotocamera; phplus non può forzarla"),
        "policyMicDenied": ("LIMITAZIONE SITO", "Permissions Policy del documento blocca il microfono"),
        "policyCameraAllowed": ("POLICY", "Policy del documento consente fotocamera; il consenso utente resta necessario"),
        "policyUnknown": ("POLICY", "API di ispezione Permissions Policy non disponibile"),
        "request": ("ACQUISIZIONE", "getUserMedia invocato dal sito"),
        "success": ("ACQUISIZIONE", "getUserMedia ha restituito uno stream; non prova l'esito della verifica d'identità"),
        "NotAllowedError": ("PERMESSO NEGATO", "getUserMedia rifiutato: consenso utente, impostazioni iOS o policy del sito; confronta gli altri eventi"),
        "SecurityError": ("LIMITAZIONE SITO", "API di acquisizione disabilitata dal contesto o da WebKit"),
        "NotFoundError": ("DISPOSITIVO", "Nessuna sorgente compatibile disponibile"),
        "NotReadableError": ("DISPOSITIVO", "Fotocamera/microfono non utilizzabile o occupato"),
        "OverconstrainedError": ("VINCOLI SITO", "Requisiti di acquisizione non soddisfatti dal dispositivo"),
        "AbortError": ("ACQUISIZIONE", "Acquisizione interrotta"),
        "TypeError": ("ERRORE JAVASCRIPT", "Richiesta multimediale non valida o contesto non supportato"),
        "otherMediaError": ("ACQUISIZIONE", "Errore multimediale non classificato"),
        "jsError": ("ERRORE JAVASCRIPT", "Errore runtime del sito (messaggio e contenuto omessi)"),
        "promiseError": ("ERRORE JAVASCRIPT", "Promise non gestita nel sito (contenuto omesso)"),
        "instrumentationUnavailable": ("DIAGNOSTICA", "Impossibile osservare getUserMedia; funzionalità originale conservata"),
        "formatSiteCheck": ("FORMATO / CODEC", "Il sito ha verificato il supporto di un tipo multimediale"),
        "formatCapability": ("FORMATO / CODEC", "Controllo locale con tipo campione fisso; non seleziona né richiede uno stream"),
        "formatCheckUnavailable": ("FORMATO / CODEC", "Risultato del controllo Non osservabile"),
        "sourceDeclaredType": ("SORGENTE", "MIME/codec dichiarato da un elemento source; non è il Content-Type della risposta"),
        "sourceSelected": ("SORGENTE", "Schema e formato dedotto dal solo suffisso della sorgente; indirizzo omesso"),
        "sourceMediaStream": ("SORGENTE", "Il player usa un MediaStream; nessuna pista o contenuto acquisito"),
        "sourceEmpty": ("SORGENTE", "Nessuna sorgente corrente osservabile nell'elemento"),
        "sourceUnobservable": ("SORGENTE", "Sorgente Non osservabile in questo contesto"),
        "sourceObjectCreated": ("MSE / MMS", "URL di oggetto MediaSource/ManagedMediaSource creato localmente; valore e indirizzo omessi"),
        "sourceBlobCreated": ("SORGENTE", "URL di oggetto Blob creato localmente; valore e indirizzo omessi"),
        "mseSourceOpen": ("MSE / MMS", "Evento sourceopen: il media ha aperto l'oggetto sorgente"),
        "mseSourceClosed": ("MSE / MMS", "Evento sourceclose dell'oggetto sorgente"),
        "mseSourceEnded": ("MSE / MMS", "Evento sourceended dell'oggetto sorgente"),
        "sourceBufferAdded": ("MSE / MMS", "addSourceBuffer completato; nessun dato multimediale letto"),
        "sourceBufferRejected": ("MSE / MMS", "addSourceBuffer ha sollevato un errore; testo omesso"),
        "mseApiAbsent": ("MSE / MMS", "MediaSource assente in questo frame"),
        "mmsApiAbsent": ("MSE / MMS", "ManagedMediaSource assente in questo frame"),
        "emeApiAbsent": ("DRM / EME", "requestMediaKeySystemAccess assente; richieste e licenze Non osservabili"),
        "emeAccessRequested": ("DRM / EME", "Il sito ha richiesto accesso a un key system; configurazione ridotta a enum"),
        "emeAccessResolved": ("DRM / EME", "Richiesta di accesso al key system risolta; non prova disponibilità di una licenza"),
        "emeAccessRejected": ("DRM / EME", "Richiesta di accesso al key system rifiutata"),
        "emeSetKeysRequested": ("DRM / EME", "Il sito ha invocato setMediaKeys; nessun oggetto chiave letto"),
        "emeSetKeysResolved": ("DRM / EME", "setMediaKeys completato; non prova la validità della licenza"),
        "emeSetKeysRejected": ("DRM / EME", "setMediaKeys rifiutato"),
        "emeGenerateRequested": ("DRM / EME", "generateRequest invocato; initData e contenuto non letti"),
        "emeGenerateResolved": ("DRM / EME", "generateRequest completato"),
        "emeGenerateRejected": ("DRM / EME", "generateRequest rifiutato; nessun dato DRM esportato"),
        "emeUpdateRequested": ("DRM / EME", "Aggiornamento sessione EME invocato; licenza o chiavi non lette"),
        "emeUpdateResolved": ("DRM / EME", "Aggiornamento sessione EME completato"),
        "emeUpdateRejected": ("DRM / EME", "Aggiornamento sessione EME rifiutato"),
        "httpResourceObserved": ("HTTP RISORSA", "PerformanceResourceTiming espone una classe HTTP; non necessariamente la risposta media"),
        "httpStatusUnobservable": ("HTTP RISORSA", "responseStatus assente o non valido: stato HTTP Non osservabile"),
        "httpTimingUnobservable": ("HTTP RISORSA", "Performance Observer per le risorse non disponibile"),
        "sourceInstrumentationPartial": ("DIAGNOSTICA", "Almeno una API non è strumentabile; il suo comportamento originale resta invariato"),
        "sourceDiagnosticLimit": ("DIAGNOSTICA", "Limite eventi per una categoria raggiunto; eventi successivi Non osservabili")
    ]

    // Accept only a fixed numeric/boolean schema from JavaScript. Site-provided
    // strings never enter the report, even if a compromised page forges a message.
    static func snapshotDetail(from body: [String: Any]) -> String {
        guard let snapshot = body["snapshot"] as? [String: Any] else { return "" }
        func integer(_ key: String, range: ClosedRange<Int>) -> Int? {
            guard let value = (snapshot[key] as? NSNumber)?.intValue else { return nil }
            return range.contains(value) ? value : nil
        }
        func boolean(_ key: String) -> Bool? {
            guard let raw = snapshot[key], CFGetTypeID(raw as CFTypeRef) == CFBooleanGetTypeID(),
                  let value = raw as? Bool else { return nil }
            return value
        }
        var parts: [String] = []
        if let ready = integer("ready", range: 0...4) { parts.append("readyState=\(ready)") }
        if let network = integer("network", range: 0...3) { parts.append("networkState=\(network)") }
        if let error = integer("error", range: 0...4) { parts.append("errore=\(error)") }
        if let time = (snapshot["time"] as? NSNumber)?.doubleValue, time.isFinite, time >= 0, time <= 86_400 {
            parts.append(String(format: "currentTime=%.2fs", time))
        }
        for (key, label) in [("paused", "pausa"), ("muted", "muto"), ("ended", "terminato"), ("inline", "inline"), ("fullscreen", "fullscreen"), ("hidden", "documento nascosto")] {
            if let value = boolean(key) { parts.append(label + "=" + (value ? "sì" : "no")) }
        }
        return parts.isEmpty ? "" : "; stato " + parts.joined(separator: ", ")
    }

    private static func integer(_ dictionary: [String: Any], _ key: String, _ range: ClosedRange<Int>) -> Int? {
        guard let raw = dictionary[key], CFGetTypeID(raw as CFTypeRef) != CFBooleanGetTypeID(),
              let number = raw as? NSNumber else { return nil }
        let value = number.intValue
        guard number.doubleValue == Double(value), range.contains(value) else { return nil }
        return value
    }

    private static func containerLabel(_ value: Int) -> String {
        ["non dichiarato", "MP4", "HLS", "DASH", "WebM", "MPEG-TS", "Ogg", "altro"][value]
    }

    private static func codecLabels(_ mask: Int, video: Bool) -> String {
        let labels = video
            ? [(1, "H.264"), (2, "HEVC"), (4, "VP8"), (8, "VP9"), (16, "AV1"), (32, "altro video")]
            : [(1, "AAC"), (2, "MP3"), (4, "Opus"), (8, "Vorbis"), (16, "AC-3"), (32, "E-AC-3"), (64, "FLAC"), (128, "altro audio")]
        let selected = labels.filter { mask & $0.0 != 0 }.map { $0.1 }
        return selected.isEmpty ? "nessun codec \(video ? "video" : "audio") riconosciuto" : selected.joined(separator: "+")
    }

    // A compromised page can forge dictionaries, but only fixed numeric enums
    // survive here. Raw MIME, addresses, key-system names and errors are ignored.
    static func selectionDetail(from body: [String: Any]) -> String {
        var parts: [String] = []
        if let type = body["type"] as? [String: Any],
           let api = integer(type, "api", 0...5), let container = integer(type, "container", 0...7),
           let video = integer(type, "video", 0...63), let audio = integer(type, "audio", 0...255),
           let result = integer(type, "result", 0...3) {
            let apiLabel = ["dichiarazione", "canPlayType", "MediaSource.isTypeSupported", "ManagedMediaSource.isTypeSupported", "MediaSource.addSourceBuffer", "ManagedMediaSource.addSourceBuffer"][api]
            let resultLabel: String
            if api == 1 { resultLabel = ["non applicabile", "nessun supporto", "maybe", "probably"][result] }
            else { resultLabel = ["non applicabile", "falso/errore", "vero/successo", "non usato"][result] }
            parts.append("formato \(containerLabel(container)); \(codecLabels(video, video: true)); \(codecLabels(audio, video: false)); API=\(apiLabel); risultato=\(resultLabel)")
        }
        if let source = body["source"] as? [String: Any],
           let scheme = integer(source, "scheme", 1...11), let container = integer(source, "container", 0...7) {
            let labels = ["", "vuota", "HTTPS", "HTTP", "blob", "data", "MediaStream", "filesystem", "altro schema", "oggetto MediaSource", "oggetto ManagedMediaSource", "Blob"]
            parts.append("sorgente=\(labels[scheme]); contenitore=\(containerLabel(container))")
        }
        if let eme = body["eme"] as? [String: Any],
           let system = integer(eme, "system", 0...4), let error = integer(eme, "error", 0...7),
           let persistent = integer(eme, "persistent", 0...2), let keys = integer(eme, "keys", 0...2) {
            let systems = ["non specificato", "FairPlay", "Widevine", "ClearKey", "altro"]
            let errors = ["nessuno", "NotSupportedError", "NotAllowedError", "AbortError", "TypeError", "InvalidStateError", "QuotaExceededError", "altro errore"]
            parts.append("key system=\(systems[system]); errore=\(errors[error]); sessione persistente=\(["non osservabile", "no", "richiesta"][persistent]); chiavi=\(["non applicabile", "rimozione", "oggetto presente"][keys])")
        }
        if let http = body["http"] as? [String: Any],
           let status = integer(http, "class", 1...8), let initiator = integer(http, "initiator", 1...6),
           let container = integer(http, "container", 0...7), let at = integer(http, "at", 0...86_400_000) {
            let statuses = ["", "2xx", "3xx", "401", "403", "404", "altro 4xx", "5xx", "altra classe"]
            let initiators = ["", "video", "audio", "fetch", "XMLHttpRequest", "script", "altro"]
            parts.append("HTTP=\(statuses[status]); iniziatore=\(initiators[initiator]); formato da suffisso=\(containerLabel(container)); navigazione+\(at)ms. Header Content-Type e rete nativa Non osservabili")
        }
        return parts.isEmpty ? "" : "; " + parts.joined(separator: "; ")
    }
}
