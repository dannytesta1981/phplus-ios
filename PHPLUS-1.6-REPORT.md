# phplus 1.6 (14) — Rapporto modifiche, diagnostica e test

Data di preparazione: 13 dicembre 2026.

## Stato della build in questa sessione

Il codice 1.6 è stato registrato in un commit Git locale. L’aggiornamento del repository remoto non è riuscito: dopo un errore TLS iniziale, il secondo tentativo ha accertato l’assenza di credenziali GitHub. La GitHub Action macOS non è stata avviata; di conseguenza l’IPA ARM64 e i risultati dei test su simulatore non sono ancora stati generati in questa sessione. Il pacchetto sorgente e questo rapporto non vanno presentati come prova di una compilazione device avvenuta.

Per produrre gli artifact occorre pubblicare il contenuto del pacchetto sul branch `main` del repository autorizzato: il workflow `Build phplus IPA` eseguirà test, compilazione e verifiche prima di creare `phplus-1.6-unsigned.ipa`.

## Sintesi

Il nuovo dettaglio — anteprima visibile, successivo oscuramento e riproduzione che non inizia — è stato affrontato sulla sequenza di inizializzazione, non come un presunto problema di buffering.

Nel codice 1.5.0 è presente questo percorso applicativo:

1. `BrowserHost.didMoveToWindow()` rileva il distacco del contenitore dalla finestra.
2. `onWindowChange(false)` programma `suspendCapture(reason: "WebView scollegata dalla finestra")`.
3. `suspendCapture` chiama `closeAllMediaPresentations()` e `pauseAllMediaPlayback()` su ogni WebView.

Una transizione fullscreen WebKit può quindi incontrare un comando nativo di chiusura/pausa che non è una richiesta del sito. La 1.6 corregge questo comportamento senza disattivare la privacy durante il background reale.

Il percorso è identificato nel codice. La conferma che sia l’unico evento responsabile sul servizio reale richiede il rapporto 1.6 acquisito durante il malfunzionamento; il sito reale non è stato accessibile durante la preparazione e non viene dichiarato risolto.

## Modifiche implementate

### Motore media e privacy

- La sospensione per distacco viene ignorata quando almeno una WebView ha `fullscreenState` diverso da `notInFullscreen`: ingresso, presenza o uscita dal fullscreen.
- Il distacco senza fullscreen continua a sospendere i media.
- Restano invariati gli arresti per background, blocco, chiusura portale, recupero, rimozione dati e cleanup.
- Nessuna nuova modifica automatica a sorgenti, DRM, richieste, cookie, User-Agent, MMS o `disableRemotePlayback`.
- Restano `WKWebsiteDataStore.default()` per le sessioni normali, la stessa WebView mantenuta in memoria, popup con configurazione WebKit e supporto inline.

### Diagnostica video, disabilitata per default

Nuova voce **Impostazioni → Diagnostica video → Registra eventi tecnici**.

Quando attivata raccoglie localmente:

- `loadstart`, `loadedmetadata`, `canplay`, `play`, `playing`, `pause`, `waiting`, `stalled`, `error`, `emptied`;
- chiamata di `HTMLMediaElement.play()`, attivazione utente disponibile, risoluzione e rejection;
- rejection gestite anche dal sito, senza fare affidamento sul solo `unhandledrejection`;
- `NotAllowedError`, `NotSupportedError` e `AbortError`;
- presenza di un possibile overlay HTML al centro del video, soltanto nel frame accessibile;
- fullscreen DOM, presentazione fullscreen WebKit del video e stato fullscreen nativo durante il distacco;
- stato `paused`, `readyState`, `networkState`, tempo, mute, inline, visibilità e `media.error` durante il controllo manuale;
- richieste e completamento delle operazioni native `closeAllMediaPresentations` e `pauseAllMediaPlayback`;
- errori JavaScript, rejection non gestite, CSP e categorie multimediali già presenti, con redazione.

La strumentazione di `play()` conserva receiver, argomenti e la stessa Promise restituita al sito. Non avvia, mette in pausa o ricarica autonomamente il video.

La disattivazione cancella il rapporto video corrente, interrompe subito l’accettazione nativa dei messaggi e rimuove gli script per i documenti futuri. Nel documento già aperto gli osservatori restano inerti fino al reload. Nessun invio automatico a server esterni.

## Procedura per il test sul sito reale

1. Installare la 1.6 come aggiornamento, senza disinstallare la versione precedente.
2. Aprire **Impostazioni → Diagnostica video** e attivare **Registra eventi tecnici**.
3. Aprire il portale e ricaricare la pagina per osservare l’inizializzazione completa.
4. Non attivare gli esperimenti MMS, `disableRemotePlayback` o User-Agent durante questa prova.
5. Ripetere l’apertura del video fino all’oscuramento/blocco.
6. Aprire **⋯ → Controlla streaming → Copia rapporto streaming**.
7. Incollare il rapporto in un file locale e disattivare nuovamente la diagnostica.

Interpretazione della sequenza:

- `playbackPlayCall` seguito da rejection e relativo nome: il rifiuto avviene nella Promise del sito/WebKit; la categoria va distinta da una pausa nativa.
- `playbackPlayResolved` senza `playing`, seguito da richiesta nativa `pauseAllMediaPlayback`: la riproduzione è stata interrotta dal contenitore dopo la risoluzione.
- `APP MEDIA` con “Nessuna sospensione” durante fullscreen: il nuovo guard ha impedito il falso arresto.
- `pause` del player immediatamente preceduto da una richiesta `APP MEDIA`: forte evidenza temporale di intervento phplus.
- Overlay rilevato: elemento HTML nel medesimo frame da esaminare; non dimostra da solo che blocchi il playback.
- Nessun evento nel documento principale: possibile iframe o contesto non osservabile, non prova di assenza del player.

## Verifiche eseguite durante la preparazione

Superati in locale:

- diagnostica API/contesto/policy, errori di acquisizione e redazione;
- limiti privacy Face Scan e assenza di hook `visibilitychange`/`pagehide` che mettono in pausa;
- eventi passivi media senza accesso a sorgente o DRM;
- classificazione errori player senza esportare messaggi o URL;
- chiamata `play()` con Promise, receiver e argomenti originali preservati;
- rejection gestite, attivazione utente e classificazione overlay senza dati sensibili;
- controlli MMS esistenti, inclusa esclusione dei MediaStream e limite a tre ripristini;
- controllo sintattico di tutti i file Swift e JavaScript;
- controllo di coerenza fra codici JavaScript e descrizioni native;
- `git diff --check`.

Test iOS aggiunti alla pipeline macOS:

- diagnostica disabilitata per default e assenza iniziale di user script;
- attivazione/disattivazione degli script e cancellazione del rapporto;
- rejection `AbortError` gestita dal sito, stessa Promise e assenza del messaggio privato nel rapporto;
- distacco reale senza fullscreen che continua a sospendere i media per privacy;
- tutti i precedenti test WebKit, navigazione, sessione, Face Scan, Safari e persistenza.

I risultati della compilazione e dei test simulatori sono nei log/artifact della GitHub Action. La loro presenza in questo elenco come test predisposti non equivale a una dichiarazione di esecuzione riuscita.

## Non verificato sul servizio reale

- Apertura e riproduzione del sito interessato su iPhone fisico.
- DRM, licenze, verifiche di identità e accettazione AgeKey del servizio.
- Overlay interni a iframe cross-origin o controlli nativi non accessibili al DOM.
- Compatibilità definitiva dello stream reale.

Un video HTML5 pubblico o un MP4 sintetico non sostituisce questa verifica.

## Istruzioni Feather

1. Scaricare `phplus-1.6-unsigned.ipa` dall’artifact GitHub Actions `phplus-1.6`.
2. Verificare il file con il valore pubblicato in `SHA256SUMS.txt`.
3. Aprire Feather e scegliere la normale procedura di firma/installazione dell’IPA.
4. Installare sopra la versione esistente, mantenendo bundle ID `com.phplus.app`; non disinstallare prima.
5. Avviare phplus e verificare portali, login, Face ID e fotocamera prima del test video.
6. Se la vecchia versione resta installata con un’identità diversa, non cancellarla finché i dati non sono stati verificati: la scelta del certificato/profilo resta responsabilità dell’utente e di Feather.

L’IPA della pipeline è non firmato, destinato a iPhone fisico ARM64, iOS 17+. Non contiene modalità background audio/video aggiunte né telemetria obbligatoria.
