# phplus 2.0 (18) — Browser ibrido, streaming e sessioni persistenti

## 1. Ambito ed evidenza di partenza

Baseline: commit 1.8.1 `86e0c3fcbd86653414a2c9c42898f46ef9e4756d`, bundle `com.phplus.app`, iPhone ARM64, iOS 17+. La nuova versione è **2.0 build 18**.

Il brief conferma che il rapporto reale classifica la sorgente come HLS e mostra `NotSupportedError`, `MEDIA_ERR_SRC_NOT_SUPPORTED` (4), assenza di metadati e assenza di avanzamento, senza sospensioni native prima del primo errore. Questi elementi descrivono il rifiuto della sorgente, ma non dimostrano da soli quale differenza di Safari o dei browser esterni lo eviti.

La 2.0 cambia il **contesto di apertura**, non il player. Non sono stati aggiunti fallback HLS, intercettazioni di rete, proxy, estrazioni di stream, modifiche automatiche di MIME/codec/User-Agent, operazioni EME o aggiramenti DRM/autenticazione.

## 2. Analisi di fattibilità

| Opzione | Esito | Implementazione e limiti |
|---|---|---|
| A — Browser phplus | Supportata | Percorso WKWebView 1.8.1 conservato, con archivio persistente e protezioni esistenti. Non implica compatibilità con il video reale. |
| B — Safari integrato | Supportata | `SFSafariViewController` pubblico, visibile e modale. Contenuto e dati restano opachi all’app; nessuna promessa di condivisione con WKWebView o di riproduzione. |
| C — Browser esterno | Supportata con disponibilità da verificare | `UIApplication.open` verso il default di iOS o schemi Chrome/Firefox/Edge. Il browser deve essere installato e accettare lo schema; nessun fallback silenzioso. |
| Motore non-WebKit incorporato | Non incluso | Mancano motore integrabile, entitlement Apple autorizzati, requisiti di distribuzione e prova di firma/installazione tramite Feather. |

Apple documenta `SFSafariViewController` come interfaccia web autonoma: l’app non può accedere a interazioni, AutoFill, cronologia o dati dei siti. Per questo la 2.0 non tenta di osservare il player al suo interno né di copiarne la sessione: [documentazione SFSafariViewController](https://developer.apple.com/documentation/safariservices/sfsafariviewcontroller).

Per i motori alternativi nell’UE, Apple richiede il Web Browser Engine Entitlement oppure l’Embedded Browser Engine Entitlement, con disponibilità regionale e requisiti funzionali, di sicurezza, privacy e aggiornamento. La pagina ufficiale indica iOS 17.4/iPadOS 18 come minimi per queste capacità e include, fra gli altri, requisiti Web Platform Tests/Test262: [Using alternative browser engines in the European Union](https://developer.apple.com/support/alternative-browser-engines/) e [BrowserEngineKit](https://developer.apple.com/documentation/browserenginekit).

Feather può firmare un IPA con i profili disponibili, ma non sostituisce l’autorizzazione Apple per un entitlement limitato e non fornisce Chromium/Gecko. Non essendo presenti un entitlement profile autorizzato e un motore reale da collegare, aggiungere nomi, stub o entitlement inventati produrrebbe soltanto una build non dimostrata. Per questo non esiste una finta modalità “motore alternativo” nell’interfaccia.

## 3. Architettura implementata

### Preferenza per portale

`Portal` contiene ora:

- `openingMode`: `.phplus`, `.safariIntegrated`, `.external`;
- `externalBrowser`: `.systemDefault`, `.chrome`, `.firefox`, `.edge`.

Il decoder Codable assegna `.phplus` e `.systemDefault` quando i campi mancano. Un `portals.json` 1.x conserva quindi comportamento e configurazione senza toccare i dati WebKit. Le preferenze sono scritte con la stessa protezione file esistente.

L’editor del singolo portale presenta il selettore **Apri con** e, soltanto per la modalità esterna, il selettore del browser. La preferenza è indipendente per ciascuno dei tre portali.

`PortalStore.update` elimina una sessione conservata soltanto quando cambia l’URL, come nel baseline. Cambiare modalità o browser non chiama rimozione dati, non azzera cookie e non ricrea la WebView.

### Routing dall’elenco

- Modalità A: il NavigationStack apre il PortalBrowser/CleanPortalView esistente.
- Modalità B: l’hub presenta direttamente Safari integrato tramite l’ancora UIKit già usata dal progetto.
- Modalità C: l’hub richiede l’apertura esterna e resta disponibile al ritorno.

Al cold start viene ripresa automaticamente soltanto una modalità A. Safari integrato e le app esterne richiedono sempre una nuova azione esplicita; non vengono riaperte dopo sblocco o foreground.

### Safari integrato

Viene passato soltanto l’ingresso HTTPS configurato, mai un URL di verifica catturato. La configurazione è normale, non Reader e non privata; il controller è full-screen, con Chiudi e controlli di iOS. Non viene incorporato come child nascosto.

Al blocco Face ID/codice o background, Safari integrato viene chiuso e la copertura neutra resta attiva. L’app non conosce l’ultima pagina: una nuova apertura riparte dall’ingresso configurato. La persistenza di login/AgeKey dipende dai dati che iOS e il servizio mantengono, non dalla memorizzazione della pagina da parte di phplus.

### Browser esterno

Per un ingresso HTTPS valido e senza userinfo:

- default iOS: URL invariato;
- Chrome: schema `googlechromes`;
- Edge: schema `microsoft-edge-https`;
- Firefox: `firefox://open-url` con l’ingresso come singolo query item codificato.

Gli schemi specifici sono meccanismi pubblici di interazione fra app, ma la loro disponibilità può cambiare e va verificata con le versioni installate. Il completion di `UIApplication.open` indica soltanto se iOS ha accettato l’apertura, non se il login, AgeKey o il video funzionino. In caso di rifiuto viene mostrato un errore e **non** viene aperto un altro browser.

La scelta non modifica il browser predefinito del sistema. “Dedicato al portale” significa che phplus applica quella scelta soltanto al portale configurato; non significa che il browser esterno diventi una sandbox esclusiva o che non possa essere usato da altre app.

## 4. Sessioni normali, private e persistenza

### Browser phplus

Le sessioni normali usano `WKWebsiteDataStore.default()` e conservano i dati secondo le normali regole WebKit/servizio. Il Browser pulito condivide lo stesso archivio. I test lifecycle esistenti verificano cookie persistente, localStorage e IndexedDB su due processi del simulatore; non dimostrano la durata imposta dal servizio reale.

La sessione privata usa `WKWebsiteDataStore.nonPersistent()`: non eredita i cookie normali e dura fino alla chiusura. Per questo login e AgeKey possono dover essere ripetuti. Non è anonimizzazione verso il sito o la rete.

### Safari integrato

La modalità presentata è normale, non privata. Non si presume che i dati coincidano con quelli della WKWebView o dell’app Safari. Un test sintetico preparato verifica che una seconda apertura di Safari integrato osservi lo stesso cookie/localStorage della prima; il risultato deve essere confermato dalla pipeline macOS.

### Browser esterni

La persistenza appartiene al profilo normale del browser e al servizio. phplus non legge, importa o esporta cookie/token e non può forzare una scheda privata. Se l’utente sceglie manualmente una sessione privata nel browser, login e verifiche possono non sopravvivere alla chiusura. Il Face ID di phplus non protegge quel browser.

## 5. Privacy e invarianti

Restano nome/icona discreti, tre portali, bundle invariato, Face ID automatico, copertura in background, fotocamera/Face Scan, login WebKit e assenza di telemetria. Non sono stati inseriti URL reali, account o dati dei portali nei sorgenti/test.

Sono rimasti invariati rispetto al commit baseline:

- `PrivateHub/BrowserNavigationGestures.swift`;
- `PrivateHub/CleanBrowser.swift`;
- `PrivateHub/MediaDiagnostics.swift`;
- `PrivateHub/media-diagnostics.js`.

Non sono state modificate le toolbar o il layout delle WebView. L’aggiornamento non richiede disinstallazione o pulizia dei dati.

## 6. Test

### Eseguiti localmente con esito positivo

1. `Tests/opening-modes.test.cjs` — routing, migrazione Codable, assenza di cold start esterno, schemi browser, limiti privacy e versione.
2. `Tests/source-diagnostics.test.cjs`.
3. `Tests/media-diagnostics.test.cjs`.
4. `Tests/media-privacy.test.cjs`.
5. `Tests/streaming.test.cjs`.
6. `Tests/streaming-report.test.cjs`.
7. `Tests/local-video.test.cjs`.
8. `Tests/clean-browser.test.cjs`.

Sono inoltre riusciti controllo sintattico JavaScript/CJS, compilazione delle fixture Python, parsing YAML, `git diff --check` e verifica di diff vuoto per i quattro file invarianti elencati sopra.

### Preparati per macOS/simulatore, non eseguiti qui

- round-trip su disco delle modalità per portale;
- default 1.x = Browser phplus/default iOS;
- conservazione della stessa WebView cambiando soltanto modalità;
- conversione default/Chrome/Firefox/Edge e rifiuto HTTP/userinfo;
- rifiuto apertura senza fallback;
- vero Safari modale e MP4 sintetico riprodotto;
- cookie/localStorage sintetici conservati in una seconda apertura Safari;
- chiusura Safari al blocco/background e nessuna riapertura automatica;
- precedenti test WebKit, lifecycle, Face Scan, gesture e persistenza fra processi.

Il sito di test è esclusivamente `localhost` con marker fittizi. Cookie/localStorage sintetici non provano login, AgeKey, DRM o compatibilità del servizio reale.

### Workflow

La GitHub Actions macOS esegue le otto suite, gli XCTest e i marker di riproduzione/persistenza Safari prima della build Release. Solo dopo una build riuscita crea `phplus-2.0-unsigned.ipa` e verifica ARM64, versione 2.0 build 18, bundle esistente e soltanto iPhone.

## 7. Procedura di accettazione sull’iPhone

1. Installare la 2.0 come aggiornamento con lo stesso bundle, senza disinstallare e senza cancellare dati.
2. Verificare che un portale 1.x si apra ancora in Browser phplus e che login, Face Scan e swipe restino invariati.
3. Per il portale problematico scegliere **Safari integrato**. Completare gli eventuali login/verifiche richiesti e aprire lo stesso video usato nei test precedenti.
4. Verificare metadati, avanzamento effettivo e audio, non soltanto anteprima o apertura della pagina.
5. Chiudere Safari, bloccare/sbloccare phplus e riaprire il portale. Verificare separatamente se il servizio conserva login e AgeKey. Ripetere dopo un riavvio dell’app.
6. Se Safari integrato non soddisfa il criterio, scegliere **Browser esterno**, prima il default noto funzionante e poi, se necessario, uno specifico installato. Usare il profilo normale per la prova di persistenza.
7. Nel browser esterno verificare video e login dopo chiusura/riapertura del browser. Non attribuire a phplus la protezione Face ID delle schede esterne.
8. Ripetere un controllo su un altro portale per confermare che la scelta sia indipendente e non cambi il default degli altri.

**Criterio di successo:** almeno una modalità deve mostrare avanzamento reale del medesimo video e conservare il login secondo le regole del servizio. L’esito non è disponibile in questo ambiente e non viene anticipato.

## 8. Stato build e pubblicazione

In questo ambiente non sono presenti Xcode, `xcodebuild`, `xcodegen` o simulatore iOS. Non è stata eseguita una compilazione ARM64, non è stata avviata una GitHub Action e **nessuna IPA 2.0 è stata generata**. Il sorgente e il workflow sono predisposti per pubblicazione e build reale.
