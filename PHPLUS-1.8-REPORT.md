# phplus 1.8 (16) — Rapporto di correzione, diagnostica e limiti

Data di preparazione: 13 dicembre 2026. Base allineata al `main` pubblico `9459fc4` (1.7 build 15 con le due correzioni remote successive). Il commit locale 1.8 è il commit da cui è stato generato questo pacchetto; il relativo hash è riportato nella consegna esterna ed è verificabile con `git log -1` nella copia di lavoro.

## Esito sintetico

- La causa codificata dello **swipe che chiude il portale** è stata corretta in entrambe le modalità: la 1.7 lasciava attivo `interactivePopGestureRecognizer`; inoltre il Browser pulito non applicava lo scope per il full-content pop e disabilitava invece la cronologia gesture di WebKit.
- Il **rapporto 1.7 privo di eventi** aveva una causa applicativa concreta: `recordStreaming()` dipendeva da `videoDiagnosticsEnabled`. La 1.8 aggiunge una sessione guidata indipendente, avviata prima del video, con registrazione visibile, timeline, revisione ed esportazione TXT.
- La causa del **blocco video reale non è identificata**. Il riscontro iOS 27.3 dice che entrambe le modalità falliscono mentre quattro browser diversi funzionano. Non è stata aggiunta una nuova modifica speculativa a player, codec, DRM, User-Agent, cookie o rete.
- **Lo streaming non è dichiarato risolto.** Servono gli eventi acquisiti con questa 1.8 sul servizio reale.
- Non è stata compilata alcuna IPA 1.8 in questo ambiente. Il push non è disponibile per assenza di credenziali; nessuna GitHub Action 1.8 è stata avviata da questa sessione.

## P0 — Swipe e cronologia

`BrowserNavigationGestureScope` ora disabilita, soltanto mentre il portale è visibile:

1. `interactiveContentPopGestureRecognizer` su iOS 26 e successivi;
2. `interactivePopGestureRecognizer`, il pop dal bordo rimasto attivo nella 1.7.

Per ciascun recognizer vengono conservati il riferimento e lo stato `isEnabled` originale. Uscita, scomparsa e dismantling ripristinano entrambi. Comparsa e layout riapplicano il blocco se UIKit/SwiftUI riabilita un recognizer. Non vengono cambiati delegati, pan della scroll view, recognizer della WebView o recognizer installati dai siti.

In `PrivateHubApp.swift` e `CleanBrowser.swift`:

- `allowsBackForwardNavigationGestures = true` conserva la cronologia edge standard di WebKit;
- gli swipe non-edge restano disponibili per slider, gallerie e caroselli;
- il comando esplicito **Portali** sostituisce il precedente **Chiudi** nel Browser pulito ed è il percorso intenzionale di ritorno anche nel Browser phplus;
- Indietro/Avanti continuano a operare sulla cronologia WebKit, non sulla selezione portali.

Sono presenti fixture per due navigazioni successive, back/forward reale WebKit, iframe con Permissions Policy e slider orizzontale con eventi pointer sintetici. Il test UIKit verifica disabilitazione e ripristino di entrambi i pop e la possibilità di pop esplicito. Nessun test DOM equivale a uno swipe fisico dal bordo: la conferma tattile su iOS 27.3 resta richiesta.

## P0 — Sessione guidata “Avvia test streaming”

Il menu di entrambi i browser espone **Avvia test streaming**. La procedura richiede:

1. avviare la registrazione prima del video;
2. chiudere il pannello;
3. premere Play nel sito e attendere il blocco;
4. riaprire il menu e terminare la registrazione;
5. revisionare il rapporto ed esportare il TXT.

Il titolo e il menu mostrano lo stato attivo e la modalità. Gli eventi hanno tempo relativo monotonic e ordine cronologico. La timeline conserva gli ultimi 500 eventi; conteggi totali, numero di eventi player e avanzamento `currentTime` restano cumulativi anche dopo la rotazione.

### Browser phplus

`StreamingTestRecorder(browser: .phplus)` è indipendente dalla vecchia preferenza `videoDiagnosticsEnabled`. Il test attiva temporaneamente `diagnosticScriptsWanted`, installa gli osservatori nei documenti futuri e nel documento corrente e richiede un’ispezione iniziale. Al termine ripristina la configurazione precedente. Gli esperimenti MMS/profilo alternativo non vengono attivati o disattivati dal test.

### Browser pulito

`StreamingTestRecorder(browser: .clean)` supporta due percorsi distinti:

- **senza JavaScript**, predefinito: nessun user script e nessun handler `phplusMedia`; restano soltanto eventi nativi. Promise, overlay, DOM e stati player sono marcati **Non osservabili**;
- **con JavaScript**, soltanto dopo il toggle esplicito: script e handler vengono installati per la sessione. Al termine sono rimossi per i documenti futuri. L’interfaccia avverte che occorre ricaricare per eliminare anche gli osservatori/prototipi già strumentati nel documento corrente.

Popup creati durante il percorso pulito ricevono script/handler soltanto se il consenso è attivo. Cleanup, chiusura popup, rimozione dati e dispose rimuovono le risorse di diagnostica.

## Eventi osservabili e incompletezza

La diagnostica JavaScript passiva aggiunge:

- snapshot `readyState`, `networkState`, `currentTime`, pausa, muto, ended, inline, fullscreen, visibilità documento e codice errore;
- `durationchange`, `seeking`, `seeked`, `ratechange` e `suspend`;
- `timeupdate` soltanto quando `currentTime` avanza di almeno 0,2 secondi rispetto all’ultimo progresso registrato;
- disponibilità Permissions Policy per autoplay, encrypted-media e fullscreen;
- conferma di installazione per frame, senza origini.

Restano gli eventi 1.7 per inizializzazione, `play()` e Promise originale, attivazione utente, risoluzione/rifiuto, `playing`, `pause`, `waiting`, `stalled`, `emptied`, errori, overlay nello stesso frame, fullscreen DOM/WebKit, segnali encrypted/waitingforkey, CSP e categorie JavaScript consentite.

L’ispezione nativa/JavaScript registra, quando raggiungibili:

- MediaSource, ManagedMediaSource, HLS, EME e legacy keys come sola disponibilità API;
- conteggi di iframe e flag autoplay/encrypted-media/fullscreen/sandbox;
- stati HTTP 401/403, 404 e 5xx delle risorse osservabili, senza nomi risorsa;
- risposte di navigazione HTTP con solo codice;
- conteggi di cookie pertinenti al dominio, senza nomi/valori e senza dedurre login o autorizzazione;
- navigazione iniziata/completata/fallita e terminazione processo WebKit;
- richiesta applicativa e completamento WebKit di `closeAllMediaPresentations()` e `pauseAllMediaPlayback()`, con causa per background, blocco, recupero, chiusura popup o ritorno ai portali.

Se non è acquisito alcun evento player, il TXT dichiara **RAPPORTO INCOMPLETO** e non consente di interpretare la sola intestazione come test completato. Se JavaScript è disattivato, la copertura player è esplicitamente non osservabile per scelta dell’utente. Se un player è in iframe o contesto protetto non raggiunto, il limite viene riportato invece di inventare un valore.

## Privacy e sicurezza

- Esportazione locale tramite `FileDocument`/`.fileExporter`, anteprima revisionabile, nessun invio automatico.
- Solo codici presenti in `MediaDiagnostics.messages` e snapshot numerico/booleano consentito.
- Controllo `CFBoolean` per rifiutare numeri o stringhe presentati come booleani.
- Nessun URL completo, origine, query, nome/valore cookie, credenziale, token, sorgente video, contenuto, messaggio grezzo o chiave DRM nel TXT.
- Nessuna lettura di `src`, `currentSrc`, initData o key system nei listener passivi.
- Nessun proxy remoto, estrazione di stream, aggiramento DRM o modifica dei controlli di accesso.
- Nessun dato reale dei portali aggiunto a sorgenti, fixture, commit, log o artifact.
- Store persistente condiviso, tre portali, login, Face ID, fotocamera/Face Scan, popup, fullscreen e copertura privacy conservati.

## Test preparati ed eseguiti

Eseguiti con esito positivo in questo ambiente Linux:

1. `Tests/media-diagnostics.test.cjs`;
2. `Tests/media-privacy.test.cjs`;
3. `Tests/streaming.test.cjs`, inclusi snapshot, nuovi eventi e `timeupdate` limitato;
4. `Tests/local-video.test.cjs`;
5. `Tests/clean-browser.test.cjs`, con percorso predefinito senza script e opt-in esplicito;
6. `Tests/streaming-report.test.cjs`, con completezza, TXT, assenza trasporto/indirizzi e scope gesture;
7. parsing Tree-sitter di tutti i 18 file Swift di produzione/test, senza nodi di errore;
8. parsing YAML di progetto/workflow, sintassi Python delle fixture, `node --check` dei test modificati e `git diff --check`;
9. scansione statica dei nuovi eventi e dei sorgenti per dati sensibili/URL privati.

Preparati ma **non eseguiti qui** i test XCTest reali su simulatore per: entrambe le modalità, registrazione attiva/disattiva, report incompleto, eventi player e `timeupdate`, snapshot ostili, rotazione timeline, sospensioni native, cronologia multi-step, iframe, slider, gesture UIKit, layout, popup e lifecycle.

Il parsing Tree-sitter non è un typecheck Swift. In questo ambiente non sono presenti `swiftc`, Xcode o simulatori iOS; pertanto compilazione, test macOS e ARM64 non sono rivendicati come verificati. La pipeline `.github/workflows/build.yml` esegue questi passaggi su macOS e crea l’artifact **phplus-1.8** soltanto dopo test e build realmente riusciti.

## Stato GitHub e artifact

La lettura del repository pubblico è disponibile. Il `main` remoto era avanzato rispetto alla copia locale; le sue modifiche sono state incorporate prima del commit 1.8. Il tentativo `git push --dry-run` si è concluso con `could not read Username for 'https://github.com': terminal prompts disabled`. Non sono stati creati branch, release, commit remoti o Action 1.8.

Il `main` 1.7 `9459fc4` aveva una Action fallita nella fase “Real WebKit and lifecycle tests on available iOS simulator”. Esiste un branch separato 1.7 con build riuscita tramite workflow dedicato, ma ciò non costituisce una verifica 1.8 e non è stato usato per bypassare i test della pipeline principale.

La consegna è quindi un unico `phplus-1.8-source.zip`, generato con `git archive` dal commit locale. Contiene sorgenti completi, progetto Xcode committed e XcodeGen, test, fixture, workflow e documentazione. **Non contiene un’IPA.**

## Pubblicazione e prova richiesta

1. Pubblicare il contenuto del pacchetto sul branch `main` del repository, oppure applicare il commit locale con Git.
2. Avviare/verificare la GitHub Action principale. Non usare un eventuale artifact precedente 1.7 come se fosse 1.8.
3. Solo se l’Action completa test e build, scaricare `phplus-1.8-unsigned.ipa` dall’artifact `phplus-1.8` e verificare `SHA256SUMS.txt`.
4. Installare come aggiornamento con lo stesso bundle `com.phplus.app`, senza disinstallare o cancellare dati.
5. Su iPhone iOS 27.3 verificare prima che nessuno swipe torni ai portali, che back/forward WebKit funzionino e che slider/caroselli restino utilizzabili.
6. Ripetere il video reale con **Avvia test streaming** nel Browser phplus. Conservare il TXT.
7. Ripetere nel Browser pulito prima senza script, poi — se servono eventi player — con il toggle JavaScript esplicito. I tre rapporti vanno interpretati soltanto in base agli eventi effettivamente presenti.
8. Non dichiarare il P0 video risolto finché il medesimo servizio non riproduce correttamente sul dispositivo e la timeline non aiuta a spiegare il precedente blocco.

## Limiti interpretativi per il prossimo intervento

Safari e altri browser possono avere integrazioni, contesti e capacità differenti da una `WKWebView` incorporata; anche l’uso di WebKit da parte di un altro browser non rende identici i due ambienti. Il funzionamento in quattro browser restringe il confronto ma non identifica da solo la differenza determinante. Autoplay, Promise, overlay, HTTP, cookie, formato, EME/FairPlay, iframe, policy, processo WebKit e comandi nativi devono essere valutati nella sequenza osservata, senza trasformare una possibilità in causa accertata.
