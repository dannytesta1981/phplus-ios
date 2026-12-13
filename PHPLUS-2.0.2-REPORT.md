# phplus 2.0.2 (20) — Cambio rapido tra i tre portali

## 1. Baseline e ambito

Baseline: **phplus 2.0.1 build 19**, commit `91bd9531fe0394504152d97d9886174832432fd1`.

L’utente conferma su iPhone, per la build 19:

- streaming video funzionante in Safari integrato;
- Test A superato: pagina e sessione conservate dopo background;
- Test B superato: login persistente dopo chiusura completa e riapertura di phplus.

Questi risultati costituiscono la baseline da preservare, non test rieseguiti sulla build 20. La 2.0.2 modifica soltanto il percorso **Fine/Chiudi → scelta portale → nuovo Safari** e aggiorna le etichette di versione.

## 2. Selettore rapido

Dopo una chiusura volontaria di Safari, la stessa `RootView` mostra **Cambia portale** con i tre record già presenti in `PortalStore`.

Ogni riga:

- usa `portal.title`, quindi conserva il nome personalizzato;
- ha un’area di tocco ampia e identificatore `quickPortal_<id>`;
- apre direttamente `SFSafariViewController` tramite `openIntegrated(portal)`;
- non richiede conferme, pannelli esplicativi o passaggi dalla WKWebView;
- resta disabilitata soltanto se il relativo URL configurato è vuoto.

Il contenuto della lista cambia dentro la `NavigationStack` esistente. Non vengono ricreati `RootView`, `PortalStore`, le sessioni WebKit o la schermata principale a ogni cambio. Il comando opzionale **Home** ripristina la lista originale con impostazioni, modifica dei portali e modalità configurate.

Il selettore non è una nuova modalità browser: è soltanto un percorso rapido verso il Safari integrato già esistente.

## 3. Ordine dismiss → selezione → presentazione

`IntegratedBrowserController.open` accetta ora un callback opzionale `onUserDismissed`. Il callback:

1. viene associato alla specifica apertura;
2. viene catturato soltanto se `close(resumeOriginal:)` riceve `true`, quindi dal percorso volontario `closeByUser()`;
3. viene rimosso insieme al riferimento Safari;
4. viene eseguito nel completion di `safari.dismiss(animated: false)`, dopo la ripresa dei media originariamente prevista;
5. imposta `quickSwitching = true` e chiude l’eventuale navigazione a un portale WK.

La selezione successiva è sempre un nuovo tocco dell’utente. Il metodo `open` conserva i guard già presenti: app attiva e autorizzata, nessun controller già attivo, anchor visibile e `presenter.presentedViewController == nil`. La presentazione resta `animated: false`.

Se Safari era stato aperto dal menu di `PortalBrowser`, il callback riporta `selected = nil`: la root esistente mostra il selettore senza distruggere il relativo `WebState`. Se Safari era stato aperto dalla root, la root è già presente e cambia soltanto il contenuto della lista.

### Percorsi che non mostrano il selettore

- `suspendCapture()` durante background/blocco: invariato, nessuna chiusura e nessun callback;
- `closeForPrivacy()`: cattura un callback nullo e lo azzera;
- fallimento di presentazione: cleanup esistente, senza finto ciclo volontario;
- `WebState.dispose()`: rilascio esistente, senza selettore;
- terminazione del processo: nessuna ripresa automatica di Safari.

## 4. Funzionalità preservate

Non sono stati modificati:

- creazione e configurazione di `SFSafariViewController`;
- sessione normale persistente, cookie e login;
- riproduzione video e gestione HLS;
- conservazione di Safari in background e copertura Face ID/privacy;
- chiusura volontaria esistente, cui è soltanto aggiunto un callback successivo al dismiss;
- bundle `com.phplus.app`;
- swipe e navigazione;
- fotocamera, Face Scan e verifica età;
- modalità Browser phplus, Safari integrato ed esterno.

Non sono stati aggiunti pulsanti, overlay o API private dentro Safari. Non vengono promesse schede Safari permanenti: ogni nuova apertura usa la sessione persistente già verificata dall’utente sulla build 19.

Rispetto alla baseline 2.0.1 il diff è vuoto per:

- `PrivateHub/MediaPrivacy.swift`;
- `PrivateHub/SecurityController.swift`;
- `PrivateHub/BrowserNavigationGestures.swift`;
- `PrivateHub/CleanBrowser.swift`;
- `PrivateHub/MediaDiagnostics.swift`;
- `PrivateHub/media-diagnostics.js`;
- `PrivateHub/CapturePolicy.swift`;
- `PrivateHub/WebsiteData.swift`.

Non sono state introdotte nuove diagnostiche: sono cambiati soltanto i numeri di versione nei rapporti già esistenti.

## 5. Test preparati ed eseguiti

### Eseguiti localmente con esito positivo

1. `Tests/quick-switcher.test.cjs` — tre nomi personalizzati, apertura con un tocco, root non ricreata, callback esclusivamente volontario e successivo al dismiss, assenza di controlli dentro Safari.
2. `Tests/safari-retention.test.cjs` — background/blocco e persistenza della 2.0.1 invariati.
3. `Tests/opening-modes.test.cjs` — routing e preferenze esistenti invariati.
4. `Tests/source-diagnostics.test.cjs`.
5. `Tests/media-diagnostics.test.cjs`.
6. `Tests/media-privacy.test.cjs`.
7. `Tests/streaming.test.cjs`.
8. `Tests/streaming-report.test.cjs`.
9. `Tests/local-video.test.cjs`.
10. `Tests/clean-browser.test.cjs`.

Sono inoltre verificati controllo sintattico CJS, fixture Python, YAML, `git diff --check` e parsing sintattico di 19 file Swift. Il parsing Swift non è typecheck o compilazione.

### XCTest predisposto per GitHub Actions/simulatore

`testRealIntegratedSafariRetainsBackgroundPageAndSeparatesUserClose()` conserva i precedenti controlli video, sessione e background e aggiunge la sequenza sintetica:

**Portale 1 → Fine → Portale 2 → Fine → Portale 3 → Fine → Portale 1 → Fine.**

Per ciascuna chiusura verifica che:

- il callback arrivi con `root.presentedViewController == nil`;
- il conteggio dei completion aumenti una sola volta;
- la nuova apertura avvenga soltanto dopo il completion precedente;
- il nuovo Safari sia effettivamente presentato e sia una nuova istanza;
- non vi siano presentazioni multiple o controller residui.

Verifica inoltre che background e blocco lascino invariato il controller e non incrementino il conteggio del selettore. Cookie/localStorage restano controllati soltanto sulla fixture `localhost`; non sono una nuova prova del servizio reale.

## 6. Procedura obbligatoria su iPhone — build 20

**Stato: NON ESEGUITA.**

1. Installare la 2.0.2 come aggiornamento della 2.0.1, senza disinstallare o cancellare dati.
2. Verificare che i tre portali abbiano i nomi personalizzati attesi e siano già autenticati in Safari integrato.
3. Aprire **Portale 1** e controllare rapidamente login e video.
4. Premere **Fine/Chiudi**: deve comparire subito **Cambia portale**, senza schermate intermedie.
5. Toccare una sola volta **Portale 2**: deve aprirsi soltanto il suo Safari, senza conferme.
6. Ripetere **Fine → Portale 3 → Fine → Portale 1**.
7. Ripetere l’intero ciclo almeno tre volte, anche rapidamente.
8. A ogni apertura verificare assenza di doppi Safari, schermate nere/bloccate, pulsanti Fine non funzionanti, homepage indesiderate o richieste di login impreviste.
9. Durante un ciclo passare in background e rientrare: deve comparire la protezione Face ID esistente; dopo lo sblocco Safari deve essere lo stesso, non il selettore.
10. Tornare eventualmente con **Home** e verificare che impostazioni, nomi e modalità configurate siano ancora disponibili.

**Criterio di superamento:** tutti i cicli restano reattivi, ogni tocco produce una sola presentazione, Fine mostra sempre il selettore dopo il dismiss e nessun portale perde involontariamente la sessione. Background e Face ID conservano il comportamento confermato sulla build 19.

La persistenza reale del login e lo streaming della build 20 non vengono dichiarati nuovamente testati finché questa procedura non è eseguita su iPhone.

## 7. Progetto, workflow e limiti di consegna

`project.yml` e `phplus.xcodeproj` sono aggiornati a **2.0.2 build 20**. La GitHub Actions macOS esegue le dieci suite, gli XCTest e i controlli esistenti prima di una eventuale build Release ARM64 e creazione di `phplus-2.0.2-unsigned.ipa`.

In questo ambiente non sono disponibili Xcode o simulatori iOS. Non sono stati eseguiti XCTest, compilazione, Action, firma Feather o test su iPhone della build 20. Nessuna IPA viene dichiarata generata in questa consegna.
