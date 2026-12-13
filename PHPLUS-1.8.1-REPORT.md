# phplus 1.8.1 (17) — Audit streaming e incremento diagnostico

Data: 13 dicembre 2026. Baseline funzionale: phplus 1.8 build 16, originariamente preparata nel commit `44204e3c3d3774bde82ce221cad29e7eea1e30c4`. Prima della consegna è stato incorporato il `main` pubblico aggiornato a `c912a464eaa82c7a726105231e15f845cb1241d6`, che comprende la stessa 1.8 e il fix di compilazione `lines.append(contentsOf: ["", "CRONOLOGIA"])`. Versione preparata: 1.8.1 build 17, bundle `com.phplus.app`, iPhone ARM64, iOS 17+.

## Esito

- **Causa immediata dimostrata dal rapporto reale 1.8:** la sorgente del player viene rifiutata durante selezione/caricamento iniziale, con `NotSupportedError` e `MediaError.code = 4`, prima di metadati, `canplay`, `playing` e avanzamento.
- **Causa radice non ancora dimostrata:** il rapporto 1.8 non classifica sorgente, MIME/codec, MSE/MMS, risposta media o percorso EME effettivo. Non è quindi legittimo attribuire il guasto a un codec, a ManagedMediaSource, a HTTP, a FairPlay o a una differenza Safari/WKWebView.
- La 1.8.1 implementa l’osservazione mancante e Web Inspector opzionale. **Non applica una nuova correzione automatica al player**, perché nessuna delle correzioni candidate è ancora motivata dai dati.
- **Lo streaming non è dichiarato risolto.** Serve un rapporto 1.8.1 acquisito durante lo stesso guasto sul dispositivo reale.
- Navigazione, gesture, swipe e layout non sono stati modificati. `BrowserNavigationGestures.swift` non presenta differenze rispetto alla 1.8.

## Evidenze aggregate dal rapporto reale

Il rapporto utente non viene copiato nel repository. Sono utilizzati soltanto aggregati e sequenza redatta.

- 153 eventi in circa 19,49 secondi; 128 eventi player.
- App inizialmente attiva, sbloccata, non sospesa e con finestra visibile.
- All’inizio il player principale era già in `readyState=0`, `networkState=3`, errore 4 e tempo 0: era quindi in corso o si era appena concluso un tentativo precedente alla registrazione.
- Otto cicli approssimativamente ogni 2,3 secondi. Nel primo ciclo completo: `emptied`, chiamata `play()` senza attivazione utente, possibile overlay, nuovo `emptied`, evento `play`, `waiting`, `loadstart`, rifiuto `NotSupportedError`, secondo rifiuto ed errore media 4.
- Nessun `loadedmetadata`, `canplay`, `playing` o `timeupdate`; nessun avanzamento.
- Nessun comando nativo `pauseAllMediaPlayback` o `closeAllMediaPresentations` prima dei fallimenti.
- Eventi player osservati nel frame principale. Tre iframe risultavano privi dei rispettivi `allow` per autoplay/encrypted-media/fullscreen e con sandbox, ma quegli attributi non spiegano direttamente l’errore del player principale.
- Disponibilità iniziale: MediaSource assente, ManagedMediaSource presente, EME presente, HLS/MP4 generici dichiarati riproducibili. Questo è un dato di API, non la prova che MMS, HLS o EME siano stati scelti.
- Cookie pertinenti presenti e in maggioranza persistenti: nessun nome/valore esportato e nessuna deduzione di autenticazione o autorizzazione.

### Cosa è escluso come spiegazione sufficiente

1. **Pausa/chiusura nativa phplus:** il primo errore precede qualsiasi comando applicativo del genere nella timeline.
2. **Solo autoplay o gesto:** il rifiuto è `NotSupportedError`, accompagnato da errore media 4; non un semplice `NotAllowedError`. Il video era inoltre muto negli snapshot.
3. **Solo overlay HTML:** l’overlay viene osservato dopo la chiamata `play()` e non spiega da solo l’errore della sorgente.
4. **Attributi dei tre iframe:** il player osservato è nel frame principale.
5. **Falso rifiuto creato soltanto dal wrapper della Promise:** esiste anche l’evento media `error` con codice 4. Resta comunque utile il confronto senza strumentazione per escludere effetti di timing.

Questi punti non escludono ogni possibile contributo di policy, rete, DRM o configurazione: indicano che il rapporto 1.8 non li dimostra come causa.

## Matrice di copertura prima della 1.8.1

| Area | Stato nel rapporto 1.8 |
|---|---|
| Errore immediato e ordine eventi | Dimostrato |
| Retry/sostituzione sorgente | Dimostrato come sequenza DOM, non come URL/formato |
| MIME/container/codec effettivo | Non osservabile |
| HTTPS, blob, data, MediaStream o altro schema | Non osservabile |
| Uso effettivo MediaSource/ManagedMediaSource | Non osservabile |
| `sourceopen` e `addSourceBuffer` | Non osservabile |
| Scelta HLS nativa da parte del sito | Non osservabile |
| Key system richiesto ed esiti EME | Non osservabile |
| HTTP status della risposta media | Non osservabile |
| Content-Type della risposta media | Non osservabile con le API usate |
| Autenticazione/autorizzazione del servizio | Non dimostrata dai conteggi cookie |
| Differenza determinante Safari/WKWebView | Non dimostrata |

## Implementazione 1.8.1

### Classificazione MIME, codec e supporto

La sezione opt-in `phplus.media-diagnostics.source-selection`:

- osserva `HTMLMediaElement.canPlayType`, `MediaSource.isTypeSupported` e `ManagedMediaSource.isTypeSupported`;
- esegue anche controlli locali con una lista fissa di tipi campione HLS, MP4/H.264/AAC, HEVC, WebM/VP9/Opus e DASH, senza richiedere stream;
- classifica il `type` degli elementi `<source>`;
- riduce container a enum e codec a bitmask: MP4, HLS, DASH, WebM, MPEG-TS, Ogg; H.264, HEVC, VP8, VP9, AV1, AAC, MP3, Opus, Vorbis, AC-3, E-AC-3, FLAC e categorie “altro”;
- distingue `probably`, `maybe`, nessun supporto e booleani MSE/MMS.

Un MIME dichiarato dal sito o un formato dedotto dal suffisso **non viene presentato come Content-Type della risposta**.

### Sorgente e MediaSource/ManagedMediaSource

- `currentSrc`/`src` sono letti soltanto nella sezione esplicitamente strumentata per classificare localmente schema e suffisso; il valore non viene inviato al codice nativo.
- `URL.createObjectURL` distingue MediaSource, ManagedMediaSource e Blob, senza conservare o esportare l’oggetto URL.
- Gli oggetti MSE/MMS vengono osservati per `sourceopen`, `sourceclose` e `sourceended`.
- `addSourceBuffer` registra tipo dichiarato ed esito, senza leggere `appendBuffer` o dati multimediali.
- Blob generici e oggetti MSE/MMS hanno codici e conteggi separati.

### EME/DRM

Sono osservati, se presenti:

- `navigator.requestMediaKeySystemAccess` con categoria FairPlay, Widevine, ClearKey o altro, richiesta di sessione persistente ed esito;
- `setMediaKeys`, soltanto presenza/rimozione dell’oggetto ed esito;
- `MediaKeySession.generateRequest` e `update`, soltanto invocazione ed esito.

Gli errori sono ridotti a nomi consentiti. Non vengono letti o esportati initData, contenuto delle licenze, chiavi, messaggi o key system grezzi. Non vengono creati key system, sessioni o licenze dalla diagnostica.

### HTTP e autenticazione

`PerformanceObserver` usa `PerformanceResourceTiming.responseStatus` quando esiste e classifica 2xx, 3xx, 401, 403, 404, altri 4xx e 5xx, iniziatore e suffisso. Il tempo di navigazione della risorsa è un intero limitato; il nome risorsa non lascia JavaScript.

Se `PerformanceObserver` o `responseStatus` manca, il report dice **Non osservabile**. Le richieste media native, alcuni contesti cross-origin, header Content-Type, corpo risposta e autorizzazione del servizio possono restare non osservabili con API pubbliche. Non sono stati introdotti custom scheme, proxy o intercettazione HTTPS.

### Timeline e completezza

Tutti i nuovi eventi entrano nello stesso `StreamingTestRecorder` con `ProcessInfo.processInfo.systemUptime`. Il report aggiunge conteggi cumulativi per sorgente, MIME/codec, MSE/MMS, EME e HTTP. Ogni gruppo senza eventi è esplicitamente **Non osservabile**; questo non equivale a “non utilizzato”.

I limiti per categoria impediscono che controlli ripetitivi saturino la timeline. Il raggiungimento del limite viene registrato.

## Non-invasività e percorso Browser pulito

I wrapper conservano receiver, argomenti e valori/Promise restituiti. `addSourceBuffer` rilancia lo stesso errore sincrono; i rifiuti EME raggiungono il sito con la Promise originale. Le fixture verificano anche API non configurabili: in quel caso l’osservazione viene omessa e l’originale resta invariato.

La strumentazione modifica temporaneamente alcuni prototipi/metodi nel documento: non si dichiara che i test sintetici escludano ogni effetto di timing sul servizio reale. Il confronto deve comprendere:

1. Browser pulito senza JavaScript per il comportamento non strumentato;
2. Browser pulito con JavaScript esplicito per la selezione dettagliata;
3. Browser phplus con lo stesso test per confrontare configurazione e comandi nativi.

Nel Browser pulito predefinito `diagnosticScriptsWanted` resta falso, user script e handler sono assenti e il report player è incompleto/non osservabile. Popup futuri ereditano script soltanto con consenso attivo. Stop, cleanup e chiusura rimuovono script/handler per i documenti futuri; il documento già strumentato richiede reload per eliminare i wrapper.

Il recupero MMS `disableRemotePlayback` e il profilo User-Agent alternativo restano esperimenti manuali preesistenti. Il test non li attiva/disattiva e la 1.8.1 non li rende automatici.

## Web Inspector opzionale

`WebInspectorPolicy` usa soltanto `WKWebView.isInspectable`.

- Default `false` a ogni avvio; nessuna chiave `UserDefaults`.
- Attivazione tramite toggle e seconda conferma esplicita.
- Consenso valido per il processo corrente.
- Applicazione a root e popup esistenti/future, Browser phplus e pulito, tramite `WebSessionRegistry`.
- Il test streaming non modifica questa preferenza.
- L’interfaccia avverte che Safari su Mac autorizzato può mostrare pagine, richieste e dati di sessione.

Web Inspector non installa script, non cambia player/policy e non concede permessi. L’effettiva ispezione da macOS non è automatizzabile nella fixture iOS e resta da provare manualmente.

## Perché nessun fallback HLS o modifica DRM è stata applicata

Un eventuale `canPlayType(HLS)=probably` dimostra soltanto una capacità dichiarata del contesto. Non dimostra che:

- il servizio esponga un manifest HLS alternativo;
- il player sappia selezionarlo in WKWebView;
- la risposta sia raggiungibile/autorizzata;
- codec, chiavi o licenze siano compatibili.

Sostituire URL, intercettare richieste o forzare il percorso MMS/HLS sarebbe arbitrario e potrebbe violare i vincoli su stream e DRM. Se il nuovo rapporto mostrasse un percorso nativo offerto e normalmente selezionabile dal sito, una modifica potrà essere valutata soltanto tramite API pubbliche e comportamento ordinario del player, senza estrazione o sostituzione di stream.

## Ipotesi residue ordinate e criteri di lettura

1. **Container/codec o percorso scelto non supportato nel contesto incorporato.** Indizi: `formatSiteCheck`, dichiarazione `<source>`, schema/suffisso e supporto negativo coerente prima dell’errore 4.
2. **Inizializzazione MSE/MMS non compatibile.** Indizi: oggetto MSE/MMS creato, assenza di `sourceopen`, oppure `addSourceBuffer` rifiutato con tipo classificato. Se compare questo pattern, il recupero MMS manuale può essere riesaminato come esperimento motivato, non come soluzione già provata.
3. **Risposta HTTP/sessione non utilizzabile.** Indizi: 401/403/404/5xx temporalmente associati alla risorsa con iniziatore/suffisso coerente. Un HTTP generico di pagina non basta; Content-Type e autorizzazione possono richiedere Web Inspector manuale.
4. **Percorso EME non supportato o non autorizzato.** Indizi: richiesta key system rifiutata, `setMediaKeys`/sessione fallita, `encrypted`/`waitingforkey`. Nessuna chiave o licenza verrà acquisita per la diagnosi automatica.
5. **Differenza strutturale Safari/WKWebView.** Da considerare solo dopo che stessa sorgente, formato e percorso sono stati identificati e il confronto senza script esclude effetti della strumentazione. Il funzionamento in altri browser non dimostra da solo quale capacità differisca.

Se il nuovo rapporto non contiene eventi dei gruppi pertinenti, la causa radice resta non osservabile: non verrà scelta comunque un’ipotesi.

## Test eseguiti in questo ambiente

Le sette suite seguenti sono eseguite con esito positivo:

1. `Tests/source-diagnostics.test.cjs`: MIME/container/codec, schemi, Blob/MSE/MMS, HTTP, EME risolto/rifiutato, errori sincroni, API congelate, identità di receiver/argomenti/valori/Promise e assenza di stringhe sensibili;
2. `Tests/media-diagnostics.test.cjs`;
3. `Tests/media-privacy.test.cjs`, inclusi default e consenso Web Inspector;
4. `Tests/streaming.test.cjs`, con listener passivi separati e Promise `play()` originale;
5. `Tests/streaming-report.test.cjs`, inclusi nuovi conteggi e invarianza dello scope gesture;
6. `Tests/local-video.test.cjs`;
7. `Tests/clean-browser.test.cjs`, con default senza script/handler e nessuna attivazione Inspector dal test.

Sono inoltre riusciti: parsing sintattico di tutti i 19 file Swift di produzione/test senza nodi di errore, parsing YAML di progetto/workflow, controllo sintattico di tutti i JavaScript/CJS, compilazione bytecode delle fixture Python e `git diff --check`. Il parsing Swift non è un typecheck e non sostituisce Xcode.

Sono preparati XCTest reali per:

- parser `selectionDetail` con valori validi, booleani numerici, out-of-range, infiniti e stringhe ostili;
- copertura “Non osservabile” e conteggi cumulativi;
- selezione di un MP4 sintetico in WebKit, tipo `<source>`, Blob e assenza di indirizzi nel TXT;
- MMS reale su simulatore e classificazione dell’oggetto, senza bytes o DRM;
- default `isInspectable=false`, consenso su viste esistenti/future in entrambe le modalità, assenza di script e ripristino a false;
- tutte le regressioni 1.8 su lifecycle, cookie, popup, fullscreen, cronologia, iframe, slider, layout, gesture e Face Scan.

XCTest e build richiedono macOS/Xcode e non vanno considerati eseguiti finché la GitHub Action non li completa realmente. Un MP4 sintetico, eventi DOM o un Blob non dimostrano compatibilità con il servizio reale.

## Procedura richiesta sul dispositivo

1. Installare solo una IPA 1.8.1 realmente prodotta dalla pipeline, come aggiornamento con lo stesso bundle, senza disinstallare o cancellare dati.
2. Verificare che swipe, back/forward, popup, login, Face ID e Face Scan siano invariati.
3. Lasciare spenti gli esperimenti MMS/User-Agent per la prima acquisizione.
4. Nel Browser phplus aprire **Avvia test streaming**, avviare prima del video, chiudere il pannello, premere Play, attendere almeno due cicli di fallimento, terminare ed esportare il TXT.
5. Nel Browser pulito ripetere prima senza JavaScript. Poi, solo se servono dettagli sorgente/Promise, ripetere con il toggle JavaScript esplicito.
6. Se HTTP/Content-Type o frame restano non osservabili, attivare Web Inspector soltanto dopo aver letto l’avvertenza, ispezionare localmente da un Mac autorizzato e disattivarlo al termine. Non esportare URL, cookie, token, licenze o contenuti nel repository pubblico.
7. Confrontare le coperture e la sequenza. Non dichiarare risolto lo streaming finché lo stesso contenuto non avanza realmente sul dispositivo.

## Stato consegna

Il pacchetto sorgente include progetto Xcode committed, XcodeGen, workflow, fixture, test e documentazione. La pipeline produce `phplus-1.8.1-unsigned.ipa` soltanto dopo test e build ARM64 riusciti.

Dopo il commit locale 1.8.1, `git push --dry-run origin main` si è concluso con `could not read Username for 'https://github.com': terminal prompts disabled`. Il remoto non è stato aggiornato, **nessuna GitHub Action 1.8.1 è stata avviata e nessuna IPA 1.8.1 è stata compilata**. La consegna consiste quindi nel sorgente completo e in questo rapporto; l’hash del commit e lo SHA-256 dell’archivio sono forniti nella consegna esterna.
