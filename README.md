# phplus 2.1 (21) — Hub privato esclusivamente Safari

La 2.1 parte dalla **2.0.2 build 20**, commit `b554f13f1c3953cb1f70781aa9ab1f62a1c688ef`. L’utente ha confermato su iPhone streaming in Safari integrato, login persistenti dopo chiusura completa, Face ID, cambio rapido e passaggio in background. Questi risultati descrivono la baseline da preservare, non test rieseguiti sulla build 21.

## Percorso ordinario

All’avvio parte direttamente Face ID/codice quando il blocco è attivo. Dopo lo sblocco, la schermata principale mostra i tre portali con i nomi configurati e il comando **Impostazioni**. Un tocco apre soltanto il relativo `SFSafariViewController`; **Fine/Chiudi** riporta alla stessa root, pronta per un altro portale, senza conferme o ricostruzione della schermata.

La root non crea né ripristina `WebState`, `CleanBrowserState`, `PortalBrowser` o `CleanPortalView` e non instrada più in base alle vecchie modalità di apertura. Dall’interfaccia ordinaria sono stati rimossi Browser phplus, Browser pulito, compatibilità video, diagnostica streaming, User-Agent, Web Inspector e browser esterni. Non vengono aggiunte barre o controlli sopra Safari.

Il codice WebKit storico resta compilato ma dormiente: non è raggiungibile dalla root e non viene cancellato durante questa migrazione. I campi Codable legacy restano decodificabili, così nomi, indirizzi e valori già salvati non vengono persi. Non sono state aggiunte operazioni di rimozione di cookie, localStorage, credenziali o dati WebKit; phplus non copia cookie o token da Safari.

## Impostazioni e apertura dell’ultimo portale

Le impostazioni contengono soltanto blocco Face ID/codice, modifica dei tre portali e **Apri automaticamente l’ultimo portale**. Questa preferenza è disattivata per default. Se attivata esplicitamente, l’apertura avviene solo dopo lo sblocco, con scena attiva e al massimo una volta per avvio del processo. Il ritorno dal background non innesca una nuova apertura e conserva il Safari già presentato.

`PrivateHub/SystemBrowser.swift` non presenta modifiche rispetto alla build 20: restano invariati configurazione Safari, sessione, callback dopo il dismiss, background e ciclo di vita. Restano inoltre invariati privacy, sicurezza, player/HLS, swipe, navigazione, fotocamera e verifica età. Bundle `com.phplus.app`, iOS 17+ e destinazione iPhone ARM64 sono conservati.

## Verifica e consegna

Le undici suite statiche/JavaScript passano localmente. Sono inoltre riusciti controllo sintattico CJS, compilazione delle fixture Python, parsing YAML, `git diff --check` e parsing sintattico di 19 file Swift; quest’ultimo non è typecheck o compilazione. Sono predisposti XCTest per conservazione dei tre portali, migrazione non distruttiva, preferenza dell’ultimo portale, Face ID, Safari e background.

In questo ambiente non sono disponibili Xcode/simulatori iOS: nessun XCTest, build ARM64, IPA, GitHub Action o test fisico della 2.1 viene dichiarato eseguito. La procedura di accettazione su iPhone e i limiti sono in `PHPLUS-2.1-REPORT.md`. La workflow macOS aggiornata esegue test e build soltanto quando avviata su GitHub.

Le sezioni seguenti conservano la cronologia precedente.

# Cronologia — phplus 2.0.2 (20) — Cambio rapido tra i tre portali

> Nota storica: questa sezione documenta la build 20. Nella 2.1 il selettore dei tre portali diventa la root permanente; Home, modalità di apertura e percorsi WKWebView non fanno più parte dell’interfaccia ordinaria.


La 2.0.2 parte dalla 2.0.1 build 19, il cui funzionamento su iPhone è stato confermato dall’utente: streaming in Safari integrato, Test A e Test B superati. Questi comportamenti non vengono modificati.

## Uso del selettore rapido

1. Aprire normalmente un portale in Safari integrato.
2. Premere **Fine/Chiudi** in Safari.
3. Dopo il completamento del dismiss compare **Cambia portale**, dentro la schermata principale già esistente, con i nomi personalizzati dei tre portali.
4. Un solo tocco apre direttamente il relativo `SFSafariViewController`, senza homepage intermedia, conferme o animazioni aggiuntive.

Il pulsante opzionale **Home** mostra la lista originale con impostazioni e modalità di apertura configurate. Il cambio rapido non aggiunge una modalità browser e non ricrea `RootView`, `PortalStore` o le sessioni WebKit conservate.

## Sequenza UIKit e privacy

Il callback del selettore viene conservato soltanto per una chiusura volontaria e invocato nel completion di `safari.dismiss(animated: false)`. Background, blocco, cleanup privacy e distruzione del proprietario non lo invocano. Una nuova presentazione può quindi avvenire soltanto dopo un nuovo tocco, con il modale precedente già rimosso.

Restano invariati configurazione e persistenza di Safari, sessione normale, cookie/login, background, Face ID, copertura `PrivacyCurtain`, player/HLS, swipe, navigazione, fotocamera e verifica età. Non vengono aggiunti pulsanti o overlay dentro Safari e non vengono promesse schede permanenti: viene riutilizzata la sessione persistente già verificata sulla build 19.

Sono previste dieci suite statiche/JavaScript e XCTest su tre cicli volontari con callback successivo al dismiss, assenza di callback al background e possibilità di una nuova apertura senza conflitti. I test su iPhone della sequenza **Portale 1 → Fine → Portale 2 → Fine → Portale 3 → Fine → Portale 1** restano da eseguire sulla build 20.

In questo ambiente non sono disponibili Xcode/simulatori iOS: nessun XCTest, build ARM64, IPA o test fisico della 2.0.2 viene dichiarato eseguito. Dettagli e accettazione sono in `PHPLUS-2.0.2-REPORT.md`.

Le sezioni seguenti conservano la cronologia precedente.

# Cronologia — phplus 2.0.1 (19) — Conservazione di Safari integrato

> Nota storica: questa sezione documenta la build 19. Streaming, Test A e Test B sono stati successivamente confermati dall’utente su iPhone; il comportamento di ritorno dopo Fine è ora sostituito dal selettore rapido della 2.0.2.

La 2.0.1 parte dalla 2.0 build 18 senza ricostruire il progetto. Corregge il ciclo di vita di **Safari integrato**: i normali passaggi in background e il blocco Face ID/codice non distruggono più il `SFSafariViewController`. Finché il processo resta attivo, la stessa istanza resta presentata con pagina e sessione; il ritorno non apre la homepage e non crea automaticamente un nuovo controller.

## Separazione fra sospensione, privacy e chiusura

- **Background e blocco:** una finestra UIKit opaca nella stessa `UIWindowScene`, a livello `.alert + 1`, copre anche il Safari modale. Mentre è richiesto lo sblocco resta visibile e interattiva, con il comando **Sblocca con Face ID / codice** per ritentare dopo un annullamento o un errore. Viene rimossa soltanto quando la scena è attiva e l’autenticazione è completata.
- **Chiusura volontaria:** il comando **Chiudi** di Safari continua a passare da `safariViewControllerDidFinish` e rilascia il controller. Una successiva apertura esplicita crea una nuova istanza.
- **Distruzione del proprietario:** `WebState.dispose()` continua a rilasciare il Safari posseduto; anche una presentazione UIKit fallita effettua cleanup.
- **Terminazione del processo:** non esiste un handler che conservi oggetti in memoria oltre il processo. Alla riapertura phplus non ripristina automaticamente la pagina precedente: una nuova apertura parte dall’ingresso configurato. La sopravvivenza del login dipende dai dati conservati da iOS e dal servizio.

Non cercare di copiare cookie o token da Safari, perché non esistono API pubbliche per farlo. Conservare il controller in memoria **non** risolve da solo la persistenza dopo la terminazione del processo. Non vengono cancellati cookie o dati web.

L’effettiva protezione dei pixel dell’anteprima nello switcher iOS, il comportamento Face ID reale e i test A/B richiedono un iPhone. La copertura SwiftUI del `RootView`, da sola, non sarebbe sufficiente sopra un controller UIKit modale; per questo la protezione è applicata a livello di scena.

## Invarianti e verifica

Restano invariati bundle `com.phplus.app`, Face ID, impostazioni, tre portali, compatibilità predisposta per Feather, riproduzione video e swipe delle WKWebView. Non sono stati introdotti browser alternativi, nuove diagnostiche, modifiche HLS o altre funzionalità sperimentali. `BrowserNavigationGestures.swift`, `CleanBrowser.swift`, `MediaDiagnostics.swift` e `media-diagnostics.js` non presentano diff rispetto alla 2.0.

Le nove suite statiche/JavaScript passano localmente. Sono predisposti XCTest su simulatore per identità dello stesso Safari attraverso background/blocco, copertura UIKit interattiva, chiusura volontaria e cookie/localStorage sintetici fra nuove istanze. Questi test non equivalgono al login reale dopo terminazione del processo.

In questo ambiente non sono disponibili Xcode/simulatori iOS: XCTest, compilazione ARM64, firma Feather, Test A e Test B su iPhone non sono dichiarati eseguiti o superati. Nessuna IPA è stata generata qui. La mappa completa delle chiusure e le procedure di accettazione sono in `PHPLUS-2.0.1-REPORT.md`.

Le sezioni seguenti conservano la cronologia precedente.

# Cronologia — phplus 2.0 (18) — Modalità browser per ciascun portale

> Nota storica: questa sezione descrive la build 18. La chiusura di Safari integrato in background/blocco qui documentata è stata sostituita dalla conservazione introdotta nella 2.0.1.

La 2.0 aggiunge **Impostazioni del portale → Modalità di apertura**, senza modificare player, diagnostica HLS, gesture o layout della 1.8.1. Ogni portale conserva la propria scelta in `portals.json`; i file delle versioni precedenti vengono letti con **Browser phplus** come default e non richiedono cancellazione o migrazione dei dati web.

## Modalità disponibili

- **Browser phplus:** percorso esistente con `WKWebsiteDataStore.default()`, login e cookie WebKit persistenti, Face Scan, popup, fullscreen e privacy in background. Il Browser pulito globale resta disponibile e condivide lo stesso archivio WebKit persistente.
- **Safari integrato:** apre direttamente un vero `SFSafariViewController` modale a schermo intero. Non è una WKWebView rinominata e non riceve script o modifiche del player. Usa una sessione normale, non privata. phplus non legge pagina, cookie, credenziali o cronologia e non presume condivisione con la WKWebView. Safari viene chiuso al blocco/background e non viene riaperto automaticamente.
- **Browser esterno:** apre soltanto l’ingresso HTTPS configurato nel browser predefinito di iOS oppure, se installato e compatibile, in Chrome, Firefox o Microsoft Edge tramite i rispettivi schemi URL. Non esiste fallback silenzioso a un altro browser. La scelta è specifica del portale e non cambia il default di sistema.

Cambiare soltanto modalità non distrugge la WebView conservata e non elimina dati. Safari integrato e le app esterne non vengono mai aperti automaticamente al cold start: serve un nuovo tocco sul portale. Il Face ID di phplus non protegge schede, cronologia o anteprime dei browser esterni.

Login, verifica dell’età, AgeKey e Face Scan possono essere riutilizzati soltanto quando il browser e il servizio lo consentono. Una sessione privata `WKWebsiteDataStore.nonPersistent()` resta temporanea; phplus non può forzare la modalità privata di Safari o di un browser esterno e non copia cookie/token fra contesti.

## Motori alternativi e streaming

Non viene incorporato Chromium, Gecko o un altro motore. Nell’UE Apple richiede entitlement autorizzati, requisiti funzionali/privacy/sicurezza e una distribuzione compatibile; in questo progetto non sono disponibili né un motore reale integrabile né entitlement/profili che ne dimostrino la firmabilità tramite Feather. Una WKWebView non viene presentata come motore differente.

Non è stato introdotto alcun fallback HLS, proxy, estrazione di stream, cambio automatico di User-Agent o intervento DRM. `BrowserNavigationGestures.swift`, `CleanBrowser.swift`, `MediaDiagnostics.swift` e `media-diagnostics.js` sono invariati rispetto alla 1.8.1. Lo streaming del servizio reale non è dichiarato risolto.

## Verifica e consegna

Le otto suite statiche/JavaScript passano nell’ambiente locale. Sono predisposti test XCTest per migrazione e persistenza delle preferenze, trasformazione degli URL esterni, Safari modale, conservazione della WebView e riutilizzo di cookie/localStorage di un sito sintetico fra due aperture Safari. La pipeline macOS richiede questi test prima della compilazione ARM64.

Qui non sono disponibili Xcode/simulatori iOS: XCTest, build dispositivo e IPA non sono rivendicati come eseguiti. Dettagli, fonti, limiti e procedura di accettazione sul servizio reale sono in `PHPLUS-2.0-REPORT.md`.

Le sezioni seguenti conservano la cronologia precedente.

# phplus 1.8.1 (17) — Diagnosi della sorgente su evidenze reali

La 1.8.1 parte dal rapporto 1.8 acquisito su iPhone con iOS 27.3. La sequenza mostra otto cicli di sostituzione/selezione della sorgente, `play()`, `waiting`, `loadstart`, rifiuto `NotSupportedError` ed errore media 4 prima di metadati, `canplay`, `playing` o avanzamento. Il primo errore non è preceduto da `pauseAllMediaPlayback` o `closeAllMediaPresentations` dell’app. Questi dati escludono il solo gesto/autoplay, un overlay HTML o un comando nativo come spiegazione sufficiente, ma **non identificano ancora MIME, codec, percorso MSE/MMS/HLS, risposta media o DRM effettivo**.

Di conseguenza questa versione amplia la diagnostica invece di introdurre un fallback HLS, un cambio di profilo o una modifica MMS non motivati. La causa immediata osservata è una sorgente rifiutata prima dei metadati; la causa radice resta **Non osservabile** finché un nuovo test 1.8.1 sul servizio reale non acquisisce gli eventi aggiunti. Lo streaming non è dichiarato risolto.

## Diagnostica sorgente, formati, EME e HTTP

Con **Avvia test streaming**, la modalità JavaScript esplicita aggiunge agli eventi 1.8:

- classificazione di container, MIME e codec tramite enum/bitmask; controlli del sito e campioni fissi con `canPlayType()` e `isTypeSupported()`;
- schema della sorgente limitato a classi come HTTPS, HTTP, blob, data, MediaStream o altro, e formato dedotto soltanto dal suffisso;
- creazione di oggetti MediaSource/ManagedMediaSource/Blob, `sourceopen`/`sourceclose`/`sourceended` ed esito di `addSourceBuffer`, senza leggere bytes;
- richieste `requestMediaKeySystemAccess`, `setMediaKeys`, `generateRequest` e `update` con soli esiti/categorie, senza initData, licenze o chiavi;
- classi HTTP e iniziatore da `PerformanceResourceTiming.responseStatus`, quando disponibile, senza nomi risorsa;
- correlazione nella stessa timeline monotonic e copertura esplicita **Non osservabile** per ogni gruppo senza eventi.

Le API osservate conservano receiver, argomenti, valori di ritorno e Promise originali. Poiché alcuni prototipi vengono temporaneamente avvolti, i test sintetici non dimostrano l’assenza di ogni effetto di timing sul sito reale: il confronto nel Browser pulito senza JavaScript resta necessario. Il Content-Type della risposta, la rete media nativa, gli iframe non raggiunti e i contesti protetti possono restare non osservabili. La presenza di HLS, MMS o EME non dimostra che il servizio offra o autorizzi un percorso compatibile.

Il **Browser pulito predefinito resta senza script e senza handler**. Solo il toggle esplicito del test installa temporaneamente la diagnostica; al termine vengono rimossi script/handler per i documenti futuri e occorre ricaricare per eliminare gli osservatori già inseriti nel documento corrente.

## Web Inspector opzionale

**Impostazioni → Web Inspector → Consenti ispezione locale** richiede una seconda conferma. `WKWebView.isInspectable` è `false` all’avvio, non viene salvato tra gli avvii e non viene attivato dal test streaming. Dopo il consenso viene applicato a WebView root e popup esistenti/future in entrambe le modalità. Safari su un Mac autorizzato può mostrare contenuti e dati di sessione: attivare solo per la diagnosi e disattivare al termine. L’opzione non installa script e non modifica player o permessi.

## Vincoli conservati

Navigazione, swipe e layout della 1.8 non sono stati modificati; `BrowserNavigationGestures.swift` è invariato. Restano bundle `com.phplus.app`, tre portali, cookie/dati persistenti, login, Face ID, fotocamera/Face Scan, popup, fullscreen e privacy in background. Nessuna cancellazione dati è richiesta per l’aggiornamento.

Il TXT è revisionabile prima dell’esportazione, resta locale e non contiene URL, origini, cookie, token, password, key system grezzi, licenze o contenuti. Nessun proxy, estrazione di stream, invio a server esterni o aggiramento DRM/controlli di accesso è introdotto. Il rapporto utente originale non è incluso nel repository.

## Verifica e build

La pipeline esegue sette suite JavaScript/statiche, i test WebKit/lifecycle su simulatore e soltanto dopo una build riuscita crea **phplus-1.8.1**, verificando ARM64, iOS 17+, versione 1.8.1 build 17 e soltanto iPhone. Sono preparati test per parser nativi ostili, copertura del report, selezione WebKit reale, MMS e propagazione di `isInspectable`.

In questo ambiente non sono disponibili Xcode/simulatori iOS: XCTest, compilazione e IPA non sono qui rivendicati come eseguiti. Dettagli, matrice delle ipotesi e procedura per il nuovo rapporto sono in `PHPLUS-1.8.1-REPORT.md`.

Le sezioni seguenti conservano la cronologia precedente.

# phplus 1.8 (16) — Navigazione prevedibile e test streaming guidato

La 1.8 parte dal riscontro reale su iOS 27.3: sia Browser phplus sia Browser pulito falliscono sul medesimo video, mentre altri browser sullo stesso iPhone lo riproducono. Non viene introdotta una nuova correzione speculativa al player e lo streaming non è dichiarato risolto. La priorità è acquisire una sequenza osservabile prima di attribuire una causa.

## Swipe e ritorno ai portali

Mentre un portale è visibile, `BrowserNavigationGestureScope` disabilita soltanto `interactiveContentPopGestureRecognizer` (quando disponibile) e `interactivePopGestureRecognizer` del navigation controller. Entrambi gli stati originali vengono conservati e ripristinati all’uscita. In entrambe le modalità `WKWebView.allowsBackForwardNavigationGestures` resta attivo: la cronologia WebKit conserva il suo comportamento edge standard, mentre slider, gallerie e caroselli non-edge restano ai recognizer del sito. phplus non installa un recognizer globale e non intercetta tutti gli swipe.

Il ritorno alla scelta dei tre portali avviene soltanto con il comando esplicito **Portali**. I pulsanti Indietro/Avanti continuano a usare la cronologia della WebView. Le fixture coprono navigazione su più pagine, avanti/indietro, iframe e slider orizzontale; il comportamento tattile dal bordo richiede comunque conferma sull’iPhone reale.

## Avvia test streaming

Nel menu **⋯** del browser selezionare **Avvia test streaming prima di premere Play**, chiudere il pannello, riprodurre il video e attendere il blocco. Riaprire quindi il pannello, terminare la registrazione, revisionare il testo ed esportare il TXT. Il titolo e il menu indicano quando la registrazione è attiva e quale modalità è in uso.

- **Browser phplus:** il test attiva temporaneamente la diagnostica JavaScript indipendentemente dalla vecchia preferenza nelle Impostazioni; non modifica gli esperimenti MMS/User-Agent già scelti.
- **Browser pulito, percorso predefinito:** nessuno script e nessun handler JavaScript; sono registrati soltanto eventi nativi. Promise, eventi DOM, overlay e stati player restano **Non osservabili** e il rapporto è dichiarato incompleto.
- **Browser pulito con consenso esplicito:** il toggle **Attiva temporaneamente diagnostica JavaScript** abilita gli stessi osservatori per la sola sessione. Al termine script e handler vengono rimossi per i documenti futuri; ricaricare per eliminare anche gli osservatori già inseriti nel documento corrente.

La timeline include, quando raggiungibili, inizializzazione, `play()` e Promise originale, attivazione utente, `playing`, `pause`, `waiting`, `stalled`, `emptied`, `error`, `readyState`, `networkState`, `currentTime`, `timeupdate`, seeking, fullscreen, overlay nello stesso frame, MediaSource/ManagedMediaSource, HLS, EME/FairPlay come sola disponibilità API, iframe/Permissions Policy, terminazione del processo WebKit e risposte HTTP osservabili. Include inoltre la causa applicativa e il completamento di `closeAllMediaPresentations()` e `pauseAllMediaPlayback()` per background, blocco, chiusura e ritorno ai portali.

Il report distingue dati osservati, assenti e non raggiungibili. Senza eventi player riporta **RAPPORTO INCOMPLETO**; un avvio, una schermata o un MP4 sintetico non equivalgono alla prova del servizio reale. La presenza di EME/HLS non dimostra supporto al contenuto o alla licenza. Un iframe cross-origin e gli overlay nativi WebKit possono restare non osservabili.

## Privacy e limiti

Il TXT è revisionabile prima dell’esportazione e non viene inviato automaticamente. Contiene soltanto categorie fisse e valori numerici/booleani consentiti: nessun URL completo, origine, nome o valore di cookie, credenziale, token, percorso, sorgente video, contenuto o chiave DRM. I conteggi di cookie non dimostrano login o autorizzazione. Nessun proxy remoto, estrazione di stream o aggiramento di DRM/controlli di accesso viene introdotto.

Safari e gli altri browser possono offrire contesti, integrazioni e capacità differenti da una `WKWebView` incorporata; il solo fatto che quattro browser funzionino non identifica quale differenza sia determinante. Serve il report acquisito durante il guasto sul servizio reale. La 1.8 conserva bundle `com.phplus.app`, tre portali, login persistenti, Face ID, fotocamera/Face Scan, popup, fullscreen, privacy in background e dati durante l’aggiornamento.

La pipeline macOS esegue i controlli statici, i test WebKit/lifecycle e soltanto dopo una build riuscita crea l’artifact **phplus-1.8**, verificando ARM64, iOS 17+, versione 1.8 build 16 e soltanto iPhone. L’audit storico è in `PHPLUS-1.7-AUDIT.md`; esiti e limiti della consegna corrente sono in `PHPLUS-1.8-REPORT.md`.

Le sezioni seguenti conservano la cronologia precedente.

# phplus 1.7 (15) — Browser pulito di confronto e stabilità layout

La 1.6 non ha risolto il problema video reale: la correzione fullscreen resta valida, ma non era sufficiente. La 1.7 non dichiara una nuova risoluzione speculativa. Introduce un confronto separato e misurabile fra WKWebView standard e Browser phplus.

## Browser pulito

Attivare **Impostazioni → Confronto browser → Usa Browser pulito**, poi aprire normalmente uno dei tre portali. Per tornare al percorso phplus disattivare la stessa opzione. La scelta non elimina dati e non richiede disinstallazione.

Il Browser pulito usa `WKWebsiteDataStore.default()` condiviso, `allowsInlineMediaPlayback = true` e i normali default WebKit per le altre policy multimediali. Non installa user script, non modifica User-Agent, `HTMLMediaElement`, PiP o AirPlay, non interviene sul player e non sospende i media per distacchi della gerarchia mentre l’app è attiva. Background, blocco Face ID/codice, chiusura e pulizia dati restano protetti. Popup, fullscreen e prompt camera/microfono sono supportati senza grant automatici.

Procedura di confronto:

1. Nel Browser phplus lasciare gli esperimenti MMS/UA disattivati e ripetere il problema; se serve un dettaglio Promise usare la diagnostica opzionale 1.6.
2. Tornare all’elenco, attivare Browser pulito e aprire lo stesso portale con la stessa sessione persistente.
3. Ripetere lo stesso gesto sullo stesso video senza ricreare dati o cambiare User-Agent.
4. Se il video funziona soltanto nel Browser pulito, segnalarlo: la differenza fra configurazioni delimita la causa. Se fallisce in entrambi, non viene inventata una causa WKWebView; servono gli eventi del player reale o una fixture equivalente.
5. Disattivare Browser pulito per tornare al percorso precedente. Il passaggio non trasferisce cookie da/verso Safari di sistema.

## Layout

Sono stati rimossi dal corpo del Browser phplus il pulsante Safari centrale e i relativi testi di stato ridondanti; le funzioni restano nel menu. La WebView usa vincoli standard agli edge del contenitore, senza override `contentInsetAdjustmentBehavior = .never`, vincolo diretto a `keyboardLayoutGuide` o zoom forzato.

I test misurano frame, bounds, trasformazioni e zoom prima/dopo Safari modale e verificano il ridimensionamento del Browser pulito. Non essendo disponibile una schermata del difetto, la 1.7 non afferma di aver individuato una trasformazione di scala inesistente nel codice.

La pipeline verifica inoltre che l’IPA sia ARM64, iOS 17+, build 15 e soltanto iPhone (`UIDeviceFamily = 1`), oltre ai precedenti controlli. L’audit pre-intervento è in `PHPLUS-1.7-AUDIT.md`; esiti e limiti sono nel rapporto finale.

Le sezioni seguenti conservano la cronologia precedente.

# phplus 1.6 (14) — Inizializzazione player iOS e diagnostica mirata

Aggiornamento dell’app esistente: bundle `com.phplus.app`, iPhone ARM64, iOS 17+. Firmare con Feather come aggiornamento mantenendo bundle e identità, senza disinstallare. Nessuna cancellazione automatica dei dati al primo avvio.

## Evento applicativo identificato e correzione

Nel codice 1.5.0 il distacco del contenitore dalla finestra (`BrowserHost.didMoveToWindow`) poteva invocare `suspendCapture(reason: "WebView scollegata dalla finestra")`. Quel metodo richiede sia `closeAllMediaPresentations()` sia `pauseAllMediaPlayback()`. Una transizione del player WebKit non deve essere trattata come background o chiusura del portale: la 1.6 legge `WKWebView.fullscreenState` e non sospende per distacco mentre una presentazione fullscreen è in ingresso, attiva o in uscita.

Restano invariati gli arresti intenzionali per background reale, blocco Face ID/codice, chiusura del portale, recupero, pulizia e distruzione della sessione. Un test iOS verifica anche che il distacco senza fullscreen continui a sospendere i media. Le schermate privacy esistenti non sono state usate come spiegazione dell’oscuramento: sono opache e coprono l’intera scena.

Questa è una correzione di un comando di pausa/chiusura presente nell’app, non la prova che il servizio reale sia già compatibile. Per confermare la sequenza sul sito interessato serve il rapporto 1.6 raccolto durante il problema; nessuna risoluzione dello streaming reale viene dichiarata senza quel riscontro.

## Diagnostica video opzionale

La diagnostica è disabilitata per impostazione predefinita. Per il test:

1. Aprire phplus → **Impostazioni** → **Diagnostica video** → attivare **Registra eventi tecnici**.
2. Aprire il portale, ricaricare la pagina e ripetere l’apertura del video senza attivare gli esperimenti MMS/UA.
3. Aprire menu **⋯** → **Controlla streaming** → **Copia rapporto streaming**.
4. Disattivare la registrazione al termine. La disattivazione cancella gli eventi video correnti, blocca subito la ricezione nativa e rimuove gli script dai documenti futuri; gli osservatori già inseriti nel documento corrente restano inerti fino al reload.

Il rapporto distingue `loadstart`, `canplay`, chiamata e Promise originale di `play()`, risoluzione/rifiuto (`NotAllowedError`, `NotSupportedError`, `AbortError`), attivazione utente, eventi `play`/`playing`/`pause`, overlay HTML rilevabile nel medesimo frame, fullscreen DOM/WebKit, stato media e comandi nativi di phplus. La Promise originale, il receiver e gli argomenti restano invariati; phplus non chiama autonomamente `play()`, `pause()` o `load()` per la diagnostica. Gli errori gestiti dal sito sono osservabili senza dipendere da `unhandledrejection`.

Non vengono esportati URL, origini, cookie, token, query, sorgenti, frame, messaggi grezzi o contenuti DRM. Un iframe cross-origin resta un contesto separato e gli overlay nativi WebKit possono non essere visibili al DOM. L’assenza di un evento non prova da sola una causa.

Le modifiche sperimentali precedenti (`disableRemotePlayback`, MMS e profilo User-Agent) restano soltanto azioni esplicite; non vengono attivate automaticamente dalla 1.6. Store persistente, tre portali, sessioni, Face ID, fotocamera, popup, Safari di sistema e copertura privacy restano presenti.

Le sezioni seguenti conservano la cronologia delle versioni precedenti.

## Cache e cookie

Menu del portale → Dati siti: cache e cookie.

- Svuota solo cache: cache web di tutti i portali, senza eliminare cookie, localStorage o IndexedDB. Interrompe i media attivi. Ricaricare esplicitamente la pagina, eventualmente con Ricarica senza cache (solo GET).
- Elimina cookie dei domini scelti: può disconnettere. LocalStorage e IndexedDB non sono selezionati per questa operazione.
- Azzera tutti i dati dei domini scelti: elimina anche storage web e service worker disponibili. Può richiedere nuovi accessi e verifiche.

Le operazioni richiedono conferma. I domini provengono dai record WebKit: uno stesso dominio registrabile può essere condiviso da più portali. Selezionare esplicitamente anche gli eventuali domini di login/CDN; l'app non tenta di indovinarne tutti i collegamenti. Cache globale e rimozione selettiva sono etichettate separatamente. La pulizia cookie/dati chiude le pagine interne normali prima della rimozione per ridurre la ricreazione immediata dei dati; l'elenco portali e i dati dei domini non scelti restano. Dopo la pulizia è richiesta la riapertura esplicita, senza ripetere automaticamente operazioni o URL di autenticazione.

## Navigazione privata

Menu → Apri sessione privata in phplus: WKWebsiteDataStore.nonPersistent() separato, nuova sessione a ogni apertura, nessuna copia dei cookie normali, nessun checkpoint su disco della pagina privata. Face ID e la copertura privacy proteggono anche questa vista. I dati temporanei possono restare in memoria mentre è aperta/in background; la chiusura termina la sessione. Non rende anonimi verso sito, rete o provider.

È una WebView interna: non viene presentata come Safari e può avere limitazioni per AgeKey, DRM o alcuni player. Mantiene i normali controlli Face Scan e consenso per sito, senza forzare verifiche o intercettare token.

Per Safari privato: Menu → Browser esterno / Safari privato → Copia indirizzo per Safari privato, poi aprire Safari e incollare in una scheda del gruppo Privata. La copia è locale e scade dopo due minuti. iOS non espone un'opzione pubblica per forzare il modo privato di Safari mediante UIApplication.open. Nessuna sessione ASWebAuthenticationSession senza callback viene reintrodotta. L'apertura esterna ordinaria resta solo dietro ulteriore conferma esplicita e riporta che la modalità privata non è garantita; cookie e privacy esterni dipendono dal browser.

## Tastiera e streaming

Le WebView root e popup usano vincoli Auto Layout verso UIKeyboardLayoutGuide invece del frame/autoresizing manuale. SwiftUI non riduce una seconda volta la vista per la tastiera. Rimane il ridimensionamento WebKit del documento, senza CSS/viewport o zoom forzati. Comando nativo Nascondi tastiera sempre raggiungibile. Il layout di singoli siti complessi necessita comunque prova sul dispositivo.

Controlla streaming registra solo readyState, networkState, pausa e codice errore del player. Il monitor passivo aggiunge eventi playing/waiting/stalled/error e non legge URL dei media, titoli o contenuti né chiama play/pause. Non è stato osservato il sito segnalato: cache/cookie sono un'ipotesi, non una diagnosi. Possibili altre cause sono rete/CDN, codec, DRM, player o limitazioni del sito in WKWebView. La sessione privata permette una prova con dati puliti senza distruggere il login normale.

Face ID/codice, store persistente normale, ripristino consentito, consenso fotocamera e privacy background della 1.3.2 sono conservati. Nessun veto OpenAge o sospensione persistente dei media reintrodotti. Test automatizzati su dati selettivi, isolamento privato, geometria viewport e diagnostica; nessuna verifica reale di streaming/Face Scan/Safari privato su iPhone dichiarata superata.

## Streaming 1.4.1, build 8

Intervento mirato: WebView principali e popup vengono creati con `mediaTypesRequiringUserActionForPlayback = []`, tramite API pubblica WebKit, così i player che avviano/riprendono il video dopo operazioni asincrone non dipendono da un ulteriore gesto imposto dal contenitore. Questo può consentire autoplay e audio del sito mentre è aperto; phplus non chiama `play()` e continua a interrompere media al blocco/background. Nessuna autorizzazione camera/microfono è concessa automaticamente.

L’errore 4 è ora etichettato come errore streaming, non come prova di limite volontario del sito. Monitor passivo di play/pause/metadati/cambio sorgente e segnali encrypted/waitingforkey; non legge initData, chiavi o sorgenti. Promise non gestite classificate per nome fisso, senza modificare il player o i risultati delle Promise. Gli eventi APP MEDIA indicano quando phplus richiede un’interruzione, con tempo relativo.

Menu → Controlla streaming → Copia rapporto streaming: esporta solo eventi tecnici con tempo relativo e API disponibili, senza origine/URL/cookie/credenziali. La presenza di API EME, HLS o MediaSource non prova che lo stream o un DRM specifico siano supportati. Copia locale con scadenza di due minuti. Diagnostica e segnali JS sono indicativi e possono essere alterati dal sito.

Questa è una build di compatibilità e diagnosi: non è stata osservata la sessione reale del sito segnalato. L’origine del blocco non è accertata; non si dichiara risolto lo streaming e non si rimuovono controlli di accesso/età/DRM. Nessun URL sito è incorporato o richiesto. Non si falsificano identità browser, token o verifiche. La sessione persistente, i dati configurati, la fotocamera e Face ID mantengono le politiche precedenti. Installare come aggiornamento senza disinstallare.

## Recupero video 1.4.2, build 9

Menu → Compatibilità video iPhone (questa pagina) imposta la proprietà pubblica `disableRemotePlayback=true` sui video del documento principale e su quelli aggiunti successivamente nello stesso documento. Opera solo su richiesta esplicita, quando l’app è sbloccata e visibile; viene persa con una nuova navigazione del documento. Ripremere Play sul sito se necessario. I frame di altri documenti non sono modificati. Video con un `MediaStream` già assegnato (es. fotocamera) sono esclusi. Nessuna sorgente o URL è letta/cambiata, nessun `play()`/`load()` viene chiamato e nessuna WebView viene ricreata. Non si aggiungono alias a MediaSource né si alterano costruttori, cookie, token, richieste o DRM. La normale riproduzione e la scansione facciale non attivano questa modalità automaticamente.

Apple documenta che ManagedMediaSource richiede una sorgente alternativa AirPlay o la disabilitazione della riproduzione remota sul media element. La proprietà nativa WKWebViewConfiguration che disabilita AirPlay non imposta l’attributo DOM. Questo comando prova il secondo percorso documentato mantenendo AirPlay e PiP disabilitati. Fonti: https://developer.apple.com/videos/play/wwdc2023/10122/ e https://webkit.org/blog/15036/how-to-use-media-source-extensions-with-airplay/ . Non è provato che il sito segnalato usi MMS o che questa sia la causa del suo errore 4.

Il rapporto reale 1.4.1 ha mostrato readyState=0, networkState=3, nessun evento playing/metadati e ripetuti errori 4 prima dello stop nativo. Quindi non dimostra l’avvio effettivo del video, un errore cookie, un rifiuto DRM o uno stop iniziale causato dall’app. MediaSource assente e ManagedMediaSource presente non dimostrano un difetto. Il nuovo comando è un recupero opzionale da verificare sul dispositivo, non una risoluzione dichiarata.

## 1.4.3, build 10

La schermata reale dell’utente conferma che il comando 1.4.2 aveva aggiornato un video, mentre i rapporti successivi indicavano il flag remoto nuovamente falso. Il codice 1.4.2 osservava aggiunte DOM e loadstart, ma non le modifiche successive dell’attributo disableremoteplayback. Questo è un limite concreto della gestione del flag, non la prova della causa dell’errore 4 del sito.

Dopo l’attivazione esplicita, la 1.4.3 osserva anche quell’attributo e tenta fino a 3 ripristini per ciascun video nello stesso documento. Poi smette di riscriverlo: niente ciclo infinito contro il sito. Restano esclusi gli elementi già associati a MediaStream; nessun src, token o chiave è letto o cambiato, nessun play/load/reload è invocato. La navigazione a un nuovo documento disattiva il recupero; nessuna applicazione automatica su nuove pagine o flussi Face Scan.

Il rapporto conserva separatamente l’esito dell’ultimo comando nativo, anche quando il log circolare lo ha perso, e indica se il recupero è presente nel documento corrente, quanti ripristini ha fatto e se ha raggiunto il limite. Non attribuisce più l’assenza del log alla mancata pressione del comando. Gli stati JS restano indicativi. Il sito reale e l’effettiva risoluzione dello streaming richiedono verifica su iPhone.

Le WebView principali e i popup non attivano più allowsBackForwardNavigationGestures: gli swipe orizzontali nella pagina restano al sito. Indietro/Avanti restano nei pulsanti; il gesto dal bordo del NavigationStack è quello di sistema. Non vengono aggiunti riconoscitori personalizzati né intercettati eventi touch della pagina. La sensibilità reale va verificata su iPhone.

## 1.4.4, build 11

La 1.4.3 disabilitava il gesto di cronologia WKWebView ma lasciava attivo il riconoscitore di ritorno dell’intero contenuto del UINavigationController, disponibile da iOS 26. BrowserNavigationGestureScope, applicato solo al portale visibile, imposta isEnabled=false sul pubblico interactiveContentPopGestureRecognizer, conserva il valore originale e lo ripristina quando la schermata scompare o il rappresentabile viene rimosso. Riapplica la scelta durante comparsa e layout per i cambiamenti del contenitore SwiftUI. Non modifica interactivePopGestureRecognizer (gesto dal bordo), delegati di gesti, recognizer del sito o pan della scroll view. Pulsanti Indietro/Avanti, Home, Chiudi restano disponibili. La sensibilità reale va verificata sul dispositivo.

Fonte primaria: https://developer.apple.com/documentation/uikit/uinavigationcontroller/interactivecontentpopgesturerecognizer/ . La presenza di questo livello non gestito nella 1.4.3 è verificata nel codice; senza il sito reale non è una dimostrazione di quale riconoscitore abbia intercettato ogni gesto segnalato.

Il codice MMS e gli osservatori video della 1.4.3 restano invariati. Il rapporto iPhone 1.4.3 ricevuto indica ultimo comando non registrato e recupero assente nel documento corrente; non è una prova di riproduzione dopo applicazione del recupero, né un motivo per modificare ulteriormente codec/DRM o cookie. Nessuna risoluzione dello streaming reale viene dichiarata.


## 1.4.5 (12): prova browser alternativa e dettaglio streaming

Il rapporto reale 1.4.4 conferma errore 4 con recupero attivo e disableRemotePlayback=true: quel recupero non basta per il servizio. La causa esatta non è identificata.

Il menu “Prova profilo browser alternativo” propone un esperimento facoltativo: con conferma ricarica la sola pagina GET HTTPS corrente sulla medesima WebView, con identificatori Version/Safari derivati da UA iPhone strettamente validato e versione iOS in esecuzione. Resta WKWebView: non aggiunge codec, API, DRM, passkey o supporto AgeKey. Il servizio può scegliere un player diverso, ma non è dimostrato che sia la causa reale. Nessuna modifica automatica: profilo standard predefinito, ripristinabile dal menu, non salvato fra processi, non applicato ai popup. Non usarlo durante pagamenti o verifiche: la conferma ricarica la pagina e può interrompere un’operazione. Cookie e dati web non vengono rimossi o trasferiti.

La diagnostica osserva passivamente MediaError.message ma invia al codice nativo solo categorie fisse riconosciute; nessun messaggio grezzo, URL, stack, token, corpo risposta o chiave DRM. Testo sconosciuto o troppo lungo è omesso. Distingue alcune categorie JS e violazioni CSP; un controllo esplicito riporta conteggi HTTP 401/403, 404 e 5xx delle ultime 200 risorse osservabili, senza leggere nomi/indirizzi. Non dimostrano che quelle risorse siano il video; richieste cross-origin o native possono non essere visibili e valori assenti non escludono errori. I segnali del sito possono essere alterati dal sito stesso.

Test aggiunti: server HTTPS sintetico che seleziona un MP4 in base al profilo, riproduzione reale sul simulatore, ritorno standard e conservazione cookie/localStorage/stessa WebView; diniego del cambio su lock e POST; redazione messaggi con URL/token ostili, CSP e categorie errore. Non sono test del servizio reale, DRM o iPhone fisico. Conservata la correzione dei gesti 1.4.4, confermata funzionante dall’utente su iPhone.

Fonti API: https://developer.apple.com/documentation/webkit/wkwebview/customuseragent ; https://bugs.webkit.org/show_bug.cgi?id=228008 ; https://github.com/WebKit/WebKit/blob/main/Source/WebCore/html/HTMLMediaElement.cpp . Il ramo WebKit main non prova la specifica revisione installata su iOS.


## 1.5.0 (13): browser di sistema Safari dentro phplus

La prova reale 1.4.5 con profilo alternativo e disableRemotePlayback entrambi attivi continua a fallire con errore 4, senza dettaglio WebKit. Nessuna causa cookie/DRM o rifiuto intenzionale è dimostrata. La 1.5.0 aggiunge un percorso distinto con SFSafariViewController: un browser di sistema realmente presentato modale a schermo intero, con barra e Chiudi di iOS, senza script di phplus, cambio UA, intercettazione di richieste o lettura del suo contenuto. Non è una nuova WKWebView travestita da Safari e non è l’app Safari completa.

Dal portale normale usare il pulsante visibile “Browser di sistema (Safari)”, leggere le condizioni e premere “Apri portale nel browser di sistema”. Viene passato solo l’ingresso HTTPS configurato dall’utente, non un URL di verifica catturato. Il browser ha una sessione separata: nessuna copia di cookie, login o token. Può richiedere un nuovo login. I suoi dati sono gestiti da iOS e non vengono cancellati dai comandi cache/cookie della WKWebView. Non è una modalità incognito; non viene offerto dalla sessione privata WK. Il pulsante Safari di sistema può aprire schede esterne normali, fuori dalla protezione Face ID di phplus.

Privacy: prima dell’apertura vengono messi in pausa i media delle WebView esistenti, senza distruggerne le istanze/dati. Il browser di sistema viene chiuso al background o blocco, anche con Face ID disattivato; al ritorno resta il normale accesso Face ID/codice se attivo, senza riaprire automaticamente Safari. La pagina corrente di Safari non è accessibile/salvabile dall’app: una successiva apertura riparte dall’ingresso configurato, secondo la sessione che il servizio/iOS mantiene. La WebView originale mantiene la sua pagina. L’anteprima neutra già presente copre la scena in inattività; controlli media/PiP/AirPlay sono di iOS e la loro assenza fuori dall’app non è garantita. Questi limiti sono mostrati prima dell’apertura.

Test aggiunti: vero SFSafariViewController modale tramite l’ancora SwiftUI di produzione; sito HTTPS controllato che comunica al proprio server l’evento playing di un MP4, osservato dal test senza ispezionare Safari; consenso iniziale caricamento, chiusura per blocco e background, callback Chiudi, mancata riapertura automatica; medesima WKWebView con DOM volatile/cookie/localStorage conservati; input HTTPS/autorizzazione/presentatore. La pipeline richiede anche il marcatore server di riproduzione prima della build device. Non sono prove dello streaming reale, DRM, AgeKey o di un iPhone fisico. Nessuna compatibilità definitiva del servizio viene dichiarata.

Fonti: https://developer.apple.com/documentation/safariservices/sfsafariviewcontroller ; https://developer.apple.com/documentation/safariservices/sfsafariviewcontroller/configuration-swift.class ; https://developer.apple.com/documentation/safariservices/sfsafariviewcontrollerdelegate . Le API pubbliche sono opache al contenuto; Safari viene presentato modale, mai incorporato come figlio o nascosto per navigare. La copertura neutra è limitata alla protezione della scena durante inattività/blocco, non a una navigazione invisibile.
