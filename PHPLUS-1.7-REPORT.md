# phplus 1.7 (15) — Rapporto di reengineering, verifiche e limiti

Data di preparazione: 13 dicembre 2026. Base: `origin/main` `b6f1966`, app 1.6 build 14 e artefatti forniti dall’utente. L’audit preventivo, con riferimenti alle funzioni esaminate, è in `PHPLUS-1.7-AUDIT.md`.

## 1. Stato reale del risultato

La 1.7 introduce il **Browser pulito** come esperimento separato e corregge i difetti di configurazione/layout accertati nel codice. Non dichiara risolto il P0 sul servizio reale: il video interessato non è stato accessibile durante la preparazione e non è disponibile un nuovo riscontro da iPhone. Anche il P1 richiede conferma visiva sul dispositivo, perché non sono state fornite schermate o misure del rimpicciolimento.

In questa sessione Linux non sono disponibili Xcode, `xcodebuild`, `xcodegen` o un simulatore iOS. Sono stati eseguiti i controlli locali elencati sotto; compilazione, typecheck completo, test WebKit su simulatore e produzione dell’IPA restano affidati alla GitHub Action macOS. Un test predisposto non viene contato come eseguito.

Le modifiche sono registrate in un commit Git locale. Il primo tentativo di push è fallito con un errore TLS; il secondo, senza prompt interattivo, ha confermato l’assenza di credenziali GitHub. `origin/main` è quindi rimasto a `b6f1966`: la GitHub Action non è stata avviata e nessuna IPA 1.7 è stata generata in questa sessione.

## 2. Cause accertate e limiti delle prove

### P0 — Riproduzione

Il riscontro sulla 1.6 dimostra che il guard `BrowserHost.onWindowChange` basato su `fullscreenState` non era sufficiente. Quel guard corregge una sospensione errata durante il fullscreen, ma non identifica l’evento che ancora impedisce l’avvio sul servizio reale.

Non è quindi attribuita una causa a rete, buffering, DRM, overlay o `play()` senza eventi del player reale. La 1.7 confronta due contenitori con lo stesso store persistente:

- **Browser phplus**: policy multimediali e strumenti esistenti;
- **Browser pulito**: baseline WebKit senza hook, script diagnostici o profili User-Agent.

Se soltanto il Browser pulito funziona, la differenza fra i due percorsi delimita il perimetro della causa; le personalizzazioni andranno reintrodotte una alla volta. Se entrambi falliscono, il risultato non dimostra un limite generale di WKWebView e non autorizza una nuova causa ipotetica.

### P1 — Layout e presentazioni

Nel codice non risultano `scaleEffect`, gesture di ingrandimento o impostazioni applicative di `scrollView.zoomScale`. Sono invece presenti due personalizzazioni da rimuovere: il vincolo inferiore diretto a `keyboardLayoutGuide` e `contentInsetAdjustmentBehavior = .never`. Il corpo del Browser phplus conteneva inoltre un pulsante Safari centrale e testi di stato già disponibili dal menu.

Queste evidenze giustificano la semplificazione del layout, non dimostrano una trasformazione di scala. I test aggiunti misurano geometrie e zoom prima/dopo le presentazioni per impedire regressioni.

### Incoerenza iPhone/iPad dell’IPA 1.6

L’IPA ricevuto dichiarava `UIDeviceFamily` `[1,2]`. La revisione del progetto ha individuato l’override `TARGETED_DEVICE_FAMILY = "1,2"` nei target generati, nonostante il valore `1` nella configurazione base. La 1.7 imposta esplicitamente `1` anche nel target applicativo e verifica il valore finale nell’`Info.plist` dell’IPA.

## 3. Modifiche implementate

### `PrivateHub/CleanBrowser.swift`

Nuovo percorso separato con `CleanBrowserState`, `CleanBrowserView.Coordinator` e `CleanPortalView`:

- `prepareHost()` crea una `WKWebViewConfiguration()` con `WKWebsiteDataStore.default()`, JavaScript dei contenuti abilitato e `allowsInlineMediaPlayback = true`;
- lascia ai default WebKit `mediaTypesRequiringUserActionForPlayback`, User-Agent, PiP e AirPlay;
- non installa user script, non modifica `HTMLMediaElement`, sorgenti, MSE/EME/HLS, DRM o controlli del player;
- usa vincoli Auto Layout standard ai quattro edge del contenitore, senza inset o zoom forzati;
- non contiene `didMoveToWindow` e non sospende i media per distacchi della gerarchia mentre l’app è attiva;
- `backgrounded()`, blocco, chiusura esplicita, pulizia dati e cleanup conservano gli arresti privacy necessari;
- `becameActive()` riabilita soltanto lo stato applicativo e non chiama autonomamente `play()`;
- `createWebViewWith` usa la configurazione fornita da WebKit e lo stesso data store, senza introdurre script o profili;
- `requestMediaCapturePermissionFor` mantiene controlli di origine, frame, visibilità e consenso iOS; usa `.prompt` oppure `.deny`, mai `.grant` automatico;
- `prepareForDataRemoval(resetPage:)` chiude le pagine quando necessario per evitare la ricreazione immediata dei dati rimossi.

### `PrivateHub/PrivateHubApp.swift`

- `PortalStore` mantiene sessioni pulite distinte per portale e propaga loro autorizzazione e background;
- soltanto la modalità selezionata riceve l’autorizzazione a riprendere i media dopo sblocco/foreground: la pagina inattiva resta conservata ma non riparte invisibilmente;
- la preferenza `phplus.browser.clean.enabled` è disabilitata per default;
- **Impostazioni → Confronto browser → Usa Browser pulito** seleziona il nuovo percorso senza eliminare dati;
- il cambio URL di un portale elimina correttamente entrambe le sessioni associate;
- rimossi dal corpo centrale il pulsante Safari e i testi di stato ridondanti; le funzioni Safari restano nel menu del Browser phplus;
- il layout phplus usa `host.bottomAnchor` e non imposta più `contentInsetAdjustmentBehavior = .never`;
- il rapporto e il titolo della diagnostica riportano versione 1.7 build 15.

### `PrivateHub/WebsiteData.swift`

`WebSessionRegistry` registra anche le sessioni pulite. Cache, cookie e rimozione dati applicano quindi le stesse regole di chiusura/preparazione a entrambi i browser, senza aggirare le conferme esistenti.

### Test e progetto

- `Tests/iOS/CleanBrowserTests.swift`: cinque test WebKit predisposti per baseline, video sintetico, popup/layout, background e permessi;
- `Tests/iOS/AgeKeyPrivacyTests.swift`: misure di frame, transform e zoom prima/dopo Safari e ritorno dal background;
- `Tests/clean-browser.test.cjs`: controlli statici dei confini del Browser pulito, membership dei file nel progetto e target iPhone;
- `project.yml` e `phplus.xcodeproj/project.pbxproj`: versione 1.7 build 15, nuovi sorgenti registrati e `TARGETED_DEVICE_FAMILY = 1`;
- `.github/workflows/build.yml`: nuovo test, artifact 1.7 e verifica esplicita che l’IPA non dichiari una seconda device family.

## 4. Verifiche eseguite e superate in locale

- `node Tests/clean-browser.test.cjs`;
- `node Tests/media-diagnostics.test.cjs`;
- `node Tests/media-privacy.test.cjs`;
- `node Tests/streaming.test.cjs`;
- `node Tests/local-video.test.cjs`;
- `node --check PrivateHub/media-diagnostics.js`;
- parsing sintattico tree-sitter di tutti i 17 file Swift in `PrivateHub` e `Tests/iOS`;
- parsing YAML di `project.yml` e `.github/workflows/build.yml`;
- `git diff --check`;
- scansione delle modifiche per pattern di credenziali, token e URL sensibili.

Il parsing Swift verifica la sintassi, non sostituisce il typecheck di Xcode. I test Node verificano politiche e confini del codice, non la riproduzione su un iPhone.

## 5. Test iOS predisposti, non eseguiti in questa sessione

1. Store persistente condiviso per identità con il Browser phplus, policy media uguali ai default WebKit, assenza di script/UA e nessuna pausa al distacco attivo.
2. Riproduzione di un MP4 sintetico muted senza strumentazione. Non è una prova sul servizio reale.
3. Popup reale con store condiviso e configurazione baseline; frame, bounds, transform e coordinator stabili dopo resize e detach/reattach.
4. Conservazione di pagina, variabile JavaScript e localStorage nel background; nessun `play()` forzato al ritorno.
5. Permessi camera coerenti con la policy di consenso, mai grant automatico; deny dopo blocco.
6. Regressione geometrica Safari/dismiss/background nel test esistente.
7. Tutti i precedenti test di navigazione, dati selettivi, Face Scan, fullscreen, persistenza e privacy.

La fixture popup abilita `javaScriptCanOpenWindowsAutomatically` soltanto nel test per sostituire il tap; la configurazione di produzione del Browser pulito non viene modificata. Il collector dei frame capture viene installato prima del caricamento iniziale per evitare una race della fixture.

## 6. Procedura di confronto sul tuo iPhone

1. Installa la 1.7 come aggiornamento, senza disinstallare e senza azzerare dati.
2. Nel Browser phplus lascia disattivati gli esperimenti MMS/`disableRemotePlayback` e User-Agent alternativo. Ripeti lo stesso tentativo video.
3. Se servono eventi Promise, attiva temporaneamente **Impostazioni → Diagnostica video**, ricarica e ripeti; copia localmente il rapporto e disattiva la registrazione.
4. Torna all’elenco e attiva **Usa Browser pulito**.
5. Apri lo stesso portale e ripeti lo stesso gesto sullo stesso video. Cookie e dati WebKit persistenti sono condivisi, quindi non cancellare dati fra le due prove.
6. Verifica anche popup, fullscreen, fotocamera, ritorno dal background e dimensioni della pagina dopo Safari/dismiss.
7. Disattiva l’opzione per tornare al Browser phplus; il passaggio non trasferisce cookie da o verso Safari di sistema.

Esiti da riportare: funzionamento/fallimento in ciascuna modalità, eventuale rapporto streaming redatto, e per il P1 una schermata prima/dopo priva di dati personali. Il rapporto non deve contenere URL completi, cookie, password, token o contenuti del servizio.

## 7. Build e verifica pipeline

Il push sul branch `main` avvia **Build phplus IPA**. La Action deve completare nell’ordine:

- generazione del progetto con XcodeGen;
- controlli Swift/Node;
- build e test su simulatore iPhone;
- build Release device `arm64` senza firma;
- verifica di versione 1.7, build 15, bundle `com.phplus.app`, ARM64, piattaforma iOS e sola `UIDeviceFamily = 1`;
- creazione di `phplus-1.7-unsigned.ipa`, `phplus-1.7-source.zip`, `SHA256SUMS.txt` e log.

L’assenza di credenziali GitHub o un errore della Action non equivale a un risultato vuoto né a una build riuscita. Nessuna IPA 1.7 va considerata disponibile finché l’artifact non è stato effettivamente generato e verificato.

## 8. Istruzioni Feather dopo la build reale

1. Scarica `phplus-1.7-unsigned.ipa` e `SHA256SUMS.txt` dall’artifact GitHub Actions `phplus-1.7`.
2. Verifica lo SHA-256 pubblicato prima della firma.
3. Apri l’IPA in Feather e usa la normale procedura di firma/installazione.
4. Installa sopra phplus esistente mantenendo bundle ID `com.phplus.app`; non disinstallare prima.
5. Verifica subito tre portali, login, Face ID/codice e fotocamera, poi esegui il confronto video.
6. Se una precedente installazione usa un’identità diversa, non cancellarla prima di aver verificato i dati: certificato e profilo restano gestiti dall’utente e da Feather.

L’IPA previsto è non firmato, per iPhone ARM64 con iOS 17+. Non aggiunge modalità background audio/video, proxy remoti, telemetria obbligatoria o meccanismi per aggirare DRM, verifiche di età o controlli di accesso.

## 9. Privacy e sicurezza conservate

- Nessun URL privato, cookie, password, token o dato di navigazione aggiunto a sorgenti, log o documenti.
- Nessun invio automatico di informazioni a server esterni.
- Diagnostica video opzionale e disabilitata per default; esportazione locale dopo azione dell’utente.
- Browser pulito senza diagnostica iniettata anche quando la diagnostica phplus è attiva.
- Schermata privacy, blocco, arresti in background/chiusura e prompt camera/microfono conservati.
- Nessuna estrazione di stream, sorgente protetta, chiave o contenuto DRM.
