# phplus — Audit tecnico pre-intervento 1.7

Data: 13 dicembre 2026. Base verificata: repository remoto `b6f1966`, app 1.6 build 14; sorgente ZIP e IPA forniti dall’utente.

## 1. Integrità degli artefatti ricevuti

- Lo ZIP fornito coincide byte per byte con il pacchetto sorgente 1.6 preparato nella sessione precedente.
- `PrivateHub/PrivateHubApp.swift` dello ZIP coincide con il file del repository remoto importato.
- `media-diagnostics.js` dentro l’IPA coincide con il file dello ZIP.
- L’IPA dichiara versione 1.6, build 14, bundle `com.phplus.app`, `MinimumOSVersion` 17.0 e nessun `UIBackgroundModes`.
- Il binario ha intestazione Mach-O 64 bit little-endian (`cffaedfe`). La verifica ARM64 completa resta affidata a `lipo -archs` nella pipeline macOS.
- L’IPA dichiara `UIDeviceFamily` [1,2], mentre la configurazione sorgente dell’app richiede iPhone (`TARGETED_DEVICE_FAMILY = 1`). La pipeline dovrà verificare esplicitamente questo valore nell’Info.plist finale, senza assumere che ZIP e IPA siano stati prodotti con identiche impostazioni effettive.

## 2. P0 — Stato delle prove sullo streaming

Il riscontro dell’utente su iPhone stabilisce che la correzione 1.6 a `BrowserHost.didMoveToWindow()` non ha risolto il problema. Quella modifica elimina una sospensione errata durante il fullscreen, ma non dimostra che tale sospensione fosse la causa principale del P0.

Non è disponibile un rapporto 1.6 esportato durante il nuovo tentativo. Di conseguenza non è ancora provato se l’ultimo blocco sia una rejection di `play()`, una pausa nativa, un errore sorgente, una scelta del sito o una limitazione del contesto WKWebView.

## 3. Interazioni multimediali individuate

### `PrivateHub/MediaDiagnostics.swift`

- `MediaPlaybackCompatibility.apply(to:)`: imposta `allowsInlineMediaPlayback = true` e `mediaTypesRequiringUserActionForPlayback = []`. La seconda impostazione consente avvio senza gesto ed è una personalizzazione rispetto alla baseline da verificare, non una spiegazione dimostrata del blocco.
- `LocalVideoCompatibility.script`: modifica `disableRemotePlayback` soltanto dopo comando esplicito. Non è attiva per default.
- `VideoBrowserProfile.alternative`: costruisce un User-Agent alternativo soltanto dopo comando esplicito e reload. Non è attivo per default.

### `PrivateHub/PrivateHubApp.swift`

- `WebState.prepareHost(url:)`: crea la WebView, imposta store persistente, layout con `keyboardLayoutGuide`, content inset `.never`, PiP/AirPlay disabilitati e script diagnostico solo se attivato.
- `WebState.setVideoDiagnostics(_:)`: aggiunge/rimuove user script e valuta lo script nel documento corrente quando richiesto.
- `BrowserView.Coordinator.suspendCapture(reason:)`: chiama chiusura presentazioni, pausa media e arresto capture. È usato anche per chiusura, recupero, blocco, background e apertura del browser di sistema.
- `BrowserHost.onWindowChange`: dalla 1.6 evita la sospensione se `fullscreenState != .notInFullscreen`. Il test reale conferma che questa protezione non risolve il P0.
- `BrowserView.Coordinator.createWebViewWith`: riapplica la configurazione multimediale e disabilita PiP/AirPlay nei popup.
- `WebState.inspectPlayback()`: esegue JavaScript solo su richiesta con diagnostica attiva.

### `PrivateHub/MediaPrivacy.swift`

- `MediaPrivacyHub.suspendAll()` interrompe i partecipanti e disattiva `AVAudioSession` tramite `clearOwnSystemMedia()`.
- Il percorso è collegato al background e all’apertura del browser di sistema, non a ogni `play()` durante l’attività.
- `PrivacyCurtain` usa una finestra opaca scura a livello alert; non coincide con un lieve oscuramento del solo player.

### `PrivateHub/media-diagnostics.js`

- Se attivato, osserva eventi media, errori JS, fullscreen e overlay.
- La strumentazione di `play()` conserva la Promise ma sostituisce temporaneamente il metodo sul prototipo per osservarla. È utile alla diagnosi, tuttavia non deve essere presente nel Browser pulito di confronto.

## 4. P1 — Layout e presentazioni

Evidenze nel codice:

- Non sono presenti `scaleEffect`, trasformazioni di scala, `magnificationGesture` o impostazioni di `scrollView.zoomScale` applicate da phplus.
- `PortalBrowser.body` mostra un pulsante centrale “Browser di sistema (Safari)” e relativi testi di stato oltre al menu. Questi elementi riducono lo spazio verticale della pagina e sono ridondanti.
- `BrowserView.Coordinator.attach(_:to:)` imposta `contentInsetAdjustmentBehavior = .never` e ancora la WebView a `keyboardLayoutGuide.topAnchor`: è una personalizzazione da confrontare con vincoli standard agli edge del contenitore.
- Il passaggio a Safari di sistema usa `SFSafariViewController` modale full-screen e una sequenza sheet/dismiss/Task.yield prima della presentazione. Il contenuto Safari è opaco e non può modificare direttamente il layout SwiftUI.
- `MediaPlaybackCompatibility` e il profilo UA opzionale possono cambiare il comportamento della pagina, ma non spiegano automaticamente una riduzione dell’interfaccia nativa.

Senza una schermata o misure prima/dopo non è corretto dichiarare individuata una trasformazione di scala. Le correzioni giustificate sono: rimuovere i controlli centrali ridondanti, semplificare i vincoli e aggiungere test geometrici dopo sheet, Safari, fullscreen e ritorno dal background.

## 5. Esperimento “Browser pulito”

La nuova modalità deve essere separata e selezionabile, non una modifica silenziosa del percorso attuale.

Baseline prevista:

- `WKWebViewConfiguration()` con `WKWebsiteDataStore.default()`;
- `allowsInlineMediaPlayback = true`; altre policy media lasciate ai default WebKit;
- nessun user script, nessuna modifica `HTMLMediaElement`, nessun UA personalizzato;
- nessuna modifica a PiP, AirPlay, sorgenti, MSE/EME/HLS o DRM;
- nessuna pausa/chiusura media per distacco o evento durante l’attività;
- arresto soltanto per background, blocco o chiusura esplicita;
- popup con la configurazione fornita da WebKit e stesso data store;
- permessi camera/microfono con prompt WebKit e controlli di contesto, senza grant automatico;
- layout ancorato agli edge del contenitore, senza inset personalizzati o zoom forzato.

Interpretazione:

- Se il Browser pulito riproduce e phplus no, la differenza fra le due configurazioni diventa il perimetro della causa e le personalizzazioni vanno reintrodotte una alla volta.
- Se entrambi falliscono, il risultato non dimostra un limite generale di WKWebView: serviranno eventi `play()`/media del servizio o una pagina di test che riproduca fedelmente la stessa inizializzazione.
- Se anche Safari di sistema fallisce dopo un nuovo login, il confronto va riesaminato perché cookie/sessione non vengono trasferiti.

## 6. Motori e contenitori alternativi

`SFSafariViewController` è già disponibile come confronto con servizi Safari, ma ha dati separati e non consente a phplus di leggere/trasferire cookie o pagina corrente. Non è una soluzione con sessione condivisa.

Non è giustificato introdurre ora un motore alternativo: prima serve il risultato del Browser pulito. Un diverso nome del contenitore non cambierebbe il motore WebKit; entitlement, distribuzione Feather, licenze e firma andrebbero verificati prima di qualsiasi proposta concreta.

## 7. Criteri di accettazione

- Nessuna dichiarazione di P0 risolto senza riproduzione sul servizio reale.
- Browser pulito attivabile dalle Impostazioni e chiaramente distinto dal Browser phplus.
- Store persistente e stessa sessione durante background; nessuna cancellazione dati al cambio modalità.
- Dimensioni e frame stabili dopo presentazioni/dismiss; nessun controllo centrale ridondante.
- Test per assenza di script/UA nel Browser pulito, popup, policy media, permessi e privacy.
- IPA ARM64 solo dopo build macOS riuscita; nessuna sequenza di IPA speculative.
