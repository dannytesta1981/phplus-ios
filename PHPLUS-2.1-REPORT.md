# phplus 2.1 (21) — Hub privato esclusivamente Safari

## 1. Baseline, ambito e stato della consegna

Baseline: **phplus 2.0.2 build 20**, commit `b554f13f1c3953cb1f70781aa9ab1f62a1c688ef`, repository `dannytesta1981/phplus-ios`.

L’utente ha confermato sulla build 20, su iPhone reale:

- riproduzione dello streaming in Safari integrato;
- login persistenti anche dopo chiusura completa dell’app;
- Face ID funzionante;
- cambio rapido fra portali funzionante;
- passaggio in background funzionante.

Questi sono risultati della **baseline**, non test rieseguiti sulla build 21. La 2.1 elimina i percorsi ordinari diversi da Safari e semplifica avvio e impostazioni, senza modificare `IntegratedBrowserController`, la configurazione di `SFSafariViewController` o il comportamento di background/privacy già verificato.

Consegna predisposta: sorgenti completi, test, progetto Xcode/XcodeGen, workflow GitHub Actions e questo rapporto. In questo ambiente non sono disponibili Xcode, simulatori iOS o credenziali GitHub: nessuna IPA, compilazione ARM64, Action o prova fisica della build 21 viene dichiarata eseguita.

## 2. Architettura della 2.1

### 2.1 Avvio e Face ID

`phplusApp` e `SecurityController` conservano il meccanismo esistente. `RootView.task` richiama `security.becameActive()` quando la scena è attiva: con il blocco abilitato, l’autenticazione parte senza un pulsante intermedio. La root e il selettore restano inaccessibili finché `security.unlocked` non è vero.

La copertura UIKit `PrivacyCurtain` continua a operare nella stessa `UIWindowScene`, sopra il Safari modale, fino allo sblocco. In caso di annullamento o errore resta il comando di nuovo tentativo già esistente.

### 2.2 Root come unico selettore

La root contiene:

- le righe dei tre record `store.portals`, con `portal.title` e identificatori `quickPortal_<id>`;
- il comando **Impostazioni**;
- eventuali errori di archiviazione locale;
- l’anchor invisibile necessario a presentare Safari, senza controlli sovrapposti.

Ogni selezione valida richiama soltanto `openIntegrated(portal)`, che:

1. verifica sblocco, scena attiva e URL non vuoto;
2. registra il portale con `store.activate(portal.id)`;
3. invoca `IntegratedBrowserController.open` con l’URL HTTPS configurato;
4. conserva il callback `onUserDismissed: showQuickSwitcher`.

La root è già il selettore rapido. Dopo **Fine/Chiudi**, `showQuickSwitcher()` chiude soltanto l’eventuale pannello Impostazioni e azzera l’errore di apertura: non crea una nuova `RootView`, un nuovo `PortalStore` o un browser WK.

### 2.3 Assenza del percorso WKWebView ordinario

Nel blocco `RootView` non sono presenti:

- `PortalBrowser`, `CleanPortalView` o `BrowserView`;
- `WKWebView` o `navigationDestination` verso i browser interni;
- `store.session(for:)` o `store.cleanSession(for:)`;
- routing tramite `portal.openingMode`;
- `SystemBrowserController` o apertura di browser esterni.

Le strutture WebKit di `PortalStore` restano lazy e non vengono richiamate dalla root. Di conseguenza l’avvio e il normale utilizzo non istanziano una WebView e non possono aprire automaticamente il vecchio Browser phplus.

### 2.4 Codice WebKit conservato ma dormiente

La rimozione fisica del codice WebKit non è necessaria per eliminare il percorso ordinario e avrebbe aumentato il rischio di modifiche distruttive a dati, migrazione e test. Il codice storico resta quindi nel progetto per questi motivi delimitati:

- compatibilità di decodifica dei dati esistenti;
- conservazione delle strutture di ripristino e dei test di regressione;
- assenza di una dimostrazione che una cancellazione estesa non alteri funzioni essenziali.

Questa scelta non equivale a mantenere una modalità browser accessibile: i relativi ingressi sono stati rimossi da root, impostazioni ed editor. Non sono state aggiunte modalità browser o funzioni sperimentali.

## 3. Impostazioni essenziali

`SecuritySettings` espone soltanto:

- **Blocco Face ID / codice iPhone**;
- elenco dei tre portali con accesso al rispettivo editor;
- **Apri automaticamente l’ultimo portale**.

Sono stati rimossi dall’interfaccia Browser pulito, Browser phplus, confronto browser, compatibilità/diagnostica video, Web Inspector, User-Agent e opzioni di browser esterno.

`PortalEditor` conserva nome e indirizzo HTTPS. Durante il salvataggio aggiorna il record esistente senza eliminare i campi legacy dell’oggetto `Portal`. La validazione HTTPS esistente resta invariata.

## 4. Ultimo portale: preferenza opzionale

La chiave `UserDefaults` è `phplus.safari.openLastPortal`; il valore predefinito è `false`.

`PortalStore` conserva già `ResumeState.activePortal`. Ogni apertura esplicita aggiorna tale valore. `restoredPortal` restituisce soltanto un portale configurato con URL non vuoto.

`openLastPortalAtLaunchIfNeeded()` richiede contemporaneamente:

- inizializzazione della root completata;
- autenticazione riuscita o blocco disattivato;
- scena attiva;
- preferenza esplicitamente attiva;
- assenza di un Safari già attivo;
- ultimo portale valido;
- flag `automaticOpenHandled` non ancora consumato.

Il flag limita l’apertura automatica a una sola opportunità per avvio del processo. Il ritorno dal background non rimette in discussione la scelta e non apre una nuova istanza. Con preferenza disattivata, dopo lo sblocco vengono mostrati direttamente i tre portali.

## 5. Migrazione non distruttiva

Restano decodificati `openingMode` ed `externalBrowser`, compresi i default per i file 1.x. Non vengono più mostrati o usati per il routing ordinario, ma i valori presenti nei record non vengono azzerati.

La migrazione dei portali continua a usare `portals.json` e, se necessario, `privatehub.portals.v1`. Non sono state aggiunte chiamate a rimozione dati WebKit, cookie, cache, localStorage o credenziali. Non vengono letti o copiati cookie/token da Safari: non esistono API pubbliche per farlo.

L’aggiornamento deve essere installato con lo stesso bundle `com.phplus.app`, senza disinstallazione. La conservazione effettiva del login sui servizi reali dipende da Safari/iOS e dal servizio e deve essere verificata nuovamente sulla build 21.

## 6. Invarianti preservati

Il diff è vuoto rispetto alla build 20 per:

- `PrivateHub/SystemBrowser.swift`;
- `PrivateHub/MediaPrivacy.swift`;
- `PrivateHub/SecurityController.swift`;
- `PrivateHub/BrowserNavigationGestures.swift`;
- `PrivateHub/CleanBrowser.swift`;
- `PrivateHub/MediaDiagnostics.swift`;
- `PrivateHub/media-diagnostics.js`;
- `PrivateHub/LocalVideoCompatibility.swift`;
- `PrivateHub/CapturePolicy.swift`;
- `PrivateHub/WebsiteData.swift`.

Restano quindi invariati:

- costruzione e presentazione full-screen di `SFSafariViewController`;
- sessione Safari e gestione dei dati da parte di iOS;
- conservazione dello stesso controller durante background/blocco;
- callback volontario dopo `safari.dismiss(animated: false)`;
- copertura privacy e autenticazione;
- player, HLS, navigazione e swipe;
- fotocamera, microfono e flussi di verifica età;
- bundle, iOS 17+, iPhone e ARM64.

Non sono stati aggiunti overlay o barre dentro Safari, proxy, estrazione di stream, modifiche DRM o copie di credenziali. Le sole modifiche al codice diagnostico dormiente sono le etichette di versione.

## 7. Test eseguiti localmente

### 7.1 Suite statiche/JavaScript: 11/11 superate

1. `Tests/exclusive-safari.test.cjs` — root esclusivamente Safari, assenza del routing WK ordinario, impostazioni essenziali, preferenza default off, apertura automatica limitata e assenza di cancellazione dati nella migrazione.
2. `Tests/quick-switcher.test.cjs` — tre nomi personalizzati, un tocco, root permanente, callback dopo dismiss e nessun controllo sopra Safari.
3. `Tests/safari-retention.test.cjs` — conservazione Safari in background/blocco e separazione fra chiusura volontaria e disposal.
4. `Tests/opening-modes.test.cjs` — decodifica dei dati legacy conservata, picker e routing precedenti assenti dal percorso ordinario.
5. `Tests/source-diagnostics.test.cjs`.
6. `Tests/media-diagnostics.test.cjs`.
7. `Tests/media-privacy.test.cjs`.
8. `Tests/streaming.test.cjs`.
9. `Tests/streaming-report.test.cjs`.
10. `Tests/local-video.test.cjs`.
11. `Tests/clean-browser.test.cjs` — confini del codice dormiente e sua assenza dalla root 2.1.

Ulteriori controlli riusciti:

- `node --check` sui file CJS;
- compilazione delle fixture Python;
- parsing di `project.yml` e `.github/workflows/build.yml`;
- `git diff --check`;
- parsing sintattico di tutti i 19 file Swift;
- verifica del diff vuoto sui file critici elencati sopra;
- verifica di versione 2.1 build 21 e bundle `com.phplus.app`.

Il parsing Swift verifica la sintassi, **non** il typecheck, il linking o la compilazione dell’app.

### 7.2 Test Apple predisposti ma non eseguiti qui

Il nuovo XCTest `testExclusiveSafariHubKeepsThreeCustomPortalsAndLastPortalPreference()` usa tre portali personalizzati con differenti valori legacy e verifica:

- decodifica integrale dei record;
- preferenza ultimo portale disattivata per default;
- persistenza dell’attivazione del portale 2;
- persistenza e successiva disattivazione della preferenza;
- corretto `restoredPortal` dopo riapertura dello store.

Restano predisposti i test esistenti su avvio automatico di Face ID, autenticazioni stale, migrazione, Safari reale su fixture HTTPS, background, ciclo volontario di cambio rapido e dati WebKit sintetici. La sequenza Safari già presente è:

**1 → Fine → 2 → Fine → 3 → Fine → 1 → Fine.**

Nessuno di questi XCTest è stato eseguito localmente sulla 2.1. I test WebKit storici non dimostrano che una WebView venga usata dalla nuova root; servono a non perdere copertura sul codice dormiente e sui dati esistenti.

## 8. Procedura obbligatoria di accettazione su iPhone — build 21

**Stato: NON ESEGUITA.** Installare come aggiornamento della 2.0.2 tramite la stessa identità/bundle, senza disinstallare e senza cancellare dati.

### A. Aggiornamento, portali e avvio con preferenza disattivata

1. Annotare prima dell’aggiornamento nomi e indirizzi dei tre portali e lasciare disattivata l’apertura automatica.
2. Installare la build 21 senza disinstallare la 20.
3. Aprire phplus: Face ID/codice deve comparire subito, senza un pulsante iniziale.
4. Dopo lo sblocco devono comparire direttamente i tre portali, non una WebView e non una homepage legacy.
5. Verificare in Impostazioni che nomi e URL siano identici a quelli annotati.

### B. Apertura diretta e assenza dei percorsi legacy

1. Toccare una sola volta ciascun portale.
2. Deve aprirsi soltanto Safari integrato a schermo intero, senza conferme o passaggi intermedi.
3. Non devono comparire Browser phplus, Browser pulito, diagnostica, compatibilità video, User-Agent o browser esterni.
4. Verificare rapidamente streaming e, se richiesto dal normale servizio, fotocamera/verifica età senza modificare i flussi del sito.

### C. Cambio rapido

1. Eseguire **Portale 1 → Fine → Portale 2 → Fine → Portale 3 → Fine → Portale 1 → Fine**.
2. Ripetere almeno tre volte, anche rapidamente.
3. Dopo ogni Fine deve essere visibile la stessa lista dei portali; ogni tocco deve produrre un solo Safari.
4. Non devono verificarsi doppi controller, schermate nere, blocchi o homepage indesiderate.

### D. Background, blocco e privacy

1. Aprire un portale e passare in background senza premere Fine.
2. Rientrare e sbloccare con Face ID/codice.
3. Deve ricomparire lo stesso Safari e la stessa pagina, non il selettore o una nuova apertura automatica.
4. Ripetere durante riproduzione e verificare che il comportamento resti quello della build 20.

### E. Persistenza del login dopo chiusura completa

1. Con l’apertura automatica disattivata, chiudere Safari con Fine e terminare phplus dallo switcher iOS.
2. Riaprire, sbloccare e verificare che venga mostrata la lista, senza vecchia WebView automatica.
3. Aprire ciascun portale e controllare lo stato di login.
4. Non dichiarare il test superato se un servizio richiede una nuova autenticazione: registrare il portale e la sequenza senza esportare credenziali o token.

### F. Apertura opzionale dell’ultimo portale

1. Aprire e chiudere il Portale 2, poi attivare **Apri automaticamente l’ultimo portale**.
2. Terminare e riaprire phplus: dopo Face ID deve aprirsi direttamente il Portale 2 in Safari.
3. Passare in background e rientrare: non deve essere creato un secondo Safari né riaperta la homepage.
4. Premere Fine, disattivare la preferenza, terminare e riaprire: dopo lo sblocco deve comparire la lista dei tre portali.

### G. Modifica delle impostazioni

1. Cambiare temporaneamente il nome di un portale, salvare e verificare il nome nella root.
2. Ripristinare il nome originale.
3. Verificare che Face ID possa essere gestito soltanto tramite il toggle esistente e con la normale autenticazione.
4. Confermare che le impostazioni non contengano alcuna opzione browser/video legacy.

**Criterio di superamento:** tutti gli scenari A–G soddisfano il comportamento atteso, senza perdita involontaria di configurazione o login e senza regressioni di streaming, background, Face ID, fotocamera o verifica età. Finché questa procedura non è eseguita, tali risultati non sono dichiarati superati sulla build 21.

## 9. Workflow GitHub Actions e compilazione

`.github/workflows/build.yml` è aggiornato a 2.1 build 21 e comprende:

- generazione del progetto con XcodeGen;
- controllo delle policy e tutte le undici suite statiche;
- XCTest WebKit/lifecycle su simulatore disponibile;
- build Release iPhone ARM64 senza firma;
- verifiche di bundle, versione, architettura, destinazione iPhone e permessi;
- creazione, soltanto dopo build riuscita, di `phplus-2.1-unsigned.ipa`;
- artifact `phplus-2.1`, sorgenti e rapporto, inclusi i rapporti storici.

La workflow è predisposta, non eseguita in questa consegna. Dopo una build reale, l’IPA non firmata può essere firmata successivamente con Feather come aggiornamento, mantenendo bundle e identità. Nessun file IPA è incluso o simulato nel pacchetto sorgenti locale.
