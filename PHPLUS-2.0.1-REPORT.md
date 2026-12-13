# phplus 2.0.1 (19) — Conservazione della sessione Safari integrata

## 1. Ambito e baseline

Baseline: **phplus 2.0 build 18**, commit `994dcb5c413805f6425f629696648a9813eb44fc`. La presente versione aggiorna il progetto esistente a **2.0.1 build 19**, senza ricostruirlo e senza cambiare il bundle `com.phplus.app`.

Il difetto corretto è concreto: nella build 18 la sospensione privacy e diversi percorsi di background/blocco chiamavano `closeForPrivacy()`. Quel metodo azzerava il riferimento al `SFSafariViewController`, impostava `active = false`, rimuoveva il delegato e chiudeva il modale. Di conseguenza la normale sospensione dell’app veniva trasformata in distruzione del controller Safari.

L’intervento separa quattro eventi:

1. sospensione/background del processo;
2. blocco Face ID/codice;
3. chiusura volontaria con **Chiudi**;
4. terminazione del processo o distruzione del proprietario.

Non sono stati aggiunti browser alternativi, nuove diagnostiche, modifiche HLS, proxy, estrazione di stream, operazioni DRM o altre funzionalità sperimentali.

## 2. Comportamento implementato

### Background e blocco

`IntegratedBrowserController.suspendCapture()` non chiama più alcuna chiusura. `resumeMediaIfAllowed()` resta senza operazioni per Safari: il ritorno in foreground non riapre Safari e non naviga alla homepage.

Il controller già presentato resta nella gerarchia UIKit e nella proprietà `controller`; non vengono assegnati `nil`, `active = false`, delegato rimosso o `dismiss` nei percorsi di background/blocco. Finché il processo resta attivo, questo conserva la stessa istanza e consente a iOS di mantenerne pagina e sessione.

La revoca dell’autorizzazione continua invece a sospendere le WKWebView attraverso il loro coordinator. Non vengono modificate le policy media delle WebView.

### Copertura privacy sopra il Safari modale

La copertura SwiftUI del `RootView` si trova sotto un controller UIKit modale e non viene considerata sufficiente per proteggere Safari. `PrivacyCurtain` usa quindi una `UIWindow` opaca nella stessa `UIWindowScene`, con `windowLevel = .alert + 1`.

Quando è richiesta autenticazione:

- la finestra resta visibile anche dopo `UIScene.didActivateNotification`;
- accetta input e mostra **Sblocca con Face ID / codice**;
- il pulsante richiama `SecurityController.unlock()` e consente un nuovo tentativo dopo errore o annullamento;
- `reveal(in:)` non può rimuovere la copertura mentre `requiresUnlock` è vero;
- la rimozione avviene soltanto dopo sblocco, con scena `.foregroundActive`.

Con blocco disattivato, la copertura neutra resta comunque presente mentre la scena è inattiva/in background e viene rimossa all’attivazione. Questo evita di scoprire prematuramente lo snapshot dello switcher.

La presenza della finestra e il suo hit handling sono verificabili in XCTest, ma **i pixel effettivi dell’anteprima iOS e l’interazione Face ID reale richiedono prova su iPhone**.

### Chiusura volontaria e nuova apertura

Il callback pubblico `safariViewControllerDidFinish(_:)` continua a chiamare `closeByUser()`. È il percorso del comando **Chiudi** fornito da Safari. Dopo la chiusura, il riferimento viene rilasciato; una nuova apertura esplicita crea quindi un nuovo controller partendo dall’ingresso HTTPS configurato.

### Terminazione del processo

Non è stato aggiunto un handler che finga di conservare oggetti oltre la vita del processo. Alla riapertura:

- il cold start non riapre automaticamente Safari integrato;
- phplus non conosce e non ripristina l’ultima pagina Safari;
- un nuovo tocco sul portale crea una nuova istanza sull’ingresso configurato;
- login e cookie possono sopravvivere soltanto se conservati da iOS e accettati dal servizio.

**Conservare il controller in memoria non risolve la persistenza dopo la terminazione del processo.** Non cercare di copiare cookie o token da Safari, perché non esistono API pubbliche per farlo. Il Test B sul dispositivo resta il requisito decisivo per validare questo punto.

## 3. Mappa completa delle chiamate di chiusura Safari

### Chiamate automatiche rimosse

| Posizione nella build 18 | Chiamata rimossa | Motivo |
|---|---|---|
| `RootView.onChange(of: security.unlocked)` | `integratedBrowser.closeForPrivacy()` | Il blocco ora copre la scena fino all’autenticazione senza distruggere Safari. |
| `RootView.onChange(of: scenePhase)`, ramo `.background` | `integratedBrowser.closeForPrivacy()` | Il background normale deve conservare pagina e sessione mentre il processo è attivo. |
| `WebState.setAuthorization(false)` | `integratedBrowser.closeForPrivacy()` | La revoca dell’autorizzazione sospende le WKWebView, ma non deve eliminare il controller Safari. |
| `PortalBrowser.onChange(of: scenePhase)`, ramo `.background` | `integrated.closeForPrivacy()` | Anche Safari aperto dal menu del portale deve sopravvivere al background. |
| `PortalBrowser.onChange(of: security.unlocked)`, blocco | `integrated.closeForPrivacy()` | La copertura UIKit sostituisce la distruzione come barriera di accesso. |
| `IntegratedBrowserController.suspendCapture()` | `closeForPrivacy()` | Un partecipante a `MediaPrivacyHub` non deve trasformare una sospensione in dismiss di Safari. |

Nei due handler di `PortalBrowser` restano soltanto la chiusura dei pannelli e degli sheet di configurazione/diagnostica già esistenti. Non viene aggiunta una riapertura o navigazione al foreground.

### Chiamate e primitive conservate

| Posizione nella 2.0.1 | Percorso conservato | Motivo |
|---|---|---|
| `IntegratedBrowserController.safariViewControllerDidFinish(_:)` | `closeByUser()` | Chiusura volontaria tramite il comando **Chiudi** di Safari. |
| `IntegratedBrowserController.open(...)`, presentazione non riuscita | `closeForPrivacy()` | Cleanup se `SFSafariViewController` non risulta realmente presentato; evita stato attivo e riferimento residuo. |
| `WebState.dispose()` | `integratedBrowser.closeForPrivacy()` | Rilascio del controller posseduto quando il proprietario viene distrutto. |
| `IntegratedBrowserController.close(resumeOriginal:)` | `controller = nil`, `active = false`, delegato rimosso e unico `safari.dismiss(animated: false)` | Implementazione centrale usata soltanto dai percorsi espliciti precedenti; non è più raggiunta da background/blocco. |
| Cleanup differito del test Safari reale | `browser.closeForPrivacy()` e `state.dispose()` | Evita modali e stati residui fra test; non è codice di produzione. |
| Chiusura finale nel test Safari reale | `browser.closeByUser()` | Verifica esplicita del percorso volontario e dell’assenza di un controller residuo. |

Non esiste una chiamata applicativa speciale alla terminazione del processo: il sistema distrugge naturalmente gli oggetti in memoria. Il metodo `SystemBrowserController.close()` del browser esterno resta un no-op e non è un percorso di chiusura di Safari integrato.

## 4. Sessioni, dati e limiti pubblici di SafariServices

Safari integrato resta un vero `SFSafariViewController` normale, non privato, modale e full-screen. phplus continua a passare soltanto l’ingresso HTTPS configurato. Non legge URL corrente, contenuto, cronologia, cookie, credenziali o token del controller.

Non sono state introdotte cancellazioni di cookie o dati web. I comandi di pulizia WebKit già esistenti restano azioni esplicite e non vengono estesi a Safari. `WKWebsiteDataStore.default()` e `.nonPersistent()` restano invariati.

Il test sintetico su `localhost` distingue due affermazioni:

- la stessa istanza non viene distrutta durante background/blocco;
- una nuova istanza può riutilizzare cookie/localStorage della sessione normale, se iOS li conserva.

Il secondo controllo **non equivale** al Test B: non termina il processo fra le due istanze, non usa il servizio reale e non dimostra la validità di un login, AgeKey o DRM.

## 5. Invarianti verificati sul sorgente

Restano invariati rispetto alla baseline 2.0:

- `PrivateHub/BrowserNavigationGestures.swift`;
- `PrivateHub/CleanBrowser.swift`;
- `PrivateHub/MediaDiagnostics.swift`;
- `PrivateHub/media-diagnostics.js`.

Il diff di questi quattro file è vuoto. Non sono quindi state modificate la riproduzione video, che funziona in Safari integrato, né lo swipe delle WKWebView, già corretto.

Restano inoltre:

- bundle `com.phplus.app`;
- iOS 17+, iPhone ARM64 come configurazione di rilascio;
- Face ID/codice e relative impostazioni;
- tre portali e preferenze Codable per portale;
- Browser phplus, Safari integrato e browser esterno della 2.0;
- assenza di `UIBackgroundModes` e Live Activities;
- aggiornamento senza disinstallazione o cancellazione dati.

La compatibilità con Feather resta predisposta tramite bundle e configurazione esistenti; firma e installazione reali non sono state eseguite qui e non vengono dichiarate verificate.

## 6. Verifiche eseguite localmente

### Esito positivo

1. `Tests/safari-retention.test.cjs` — assenza di chiusure nei percorsi background/autorizzazione, copertura persistente e interattiva, reveal subordinato allo sblocco, versione e workflow.
2. `Tests/opening-modes.test.cjs` — routing e preferenze 2.0 conservati, nessuna riapertura automatica al cold start.
3. `Tests/source-diagnostics.test.cjs`.
4. `Tests/media-diagnostics.test.cjs`.
5. `Tests/media-privacy.test.cjs`.
6. `Tests/streaming.test.cjs`.
7. `Tests/streaming-report.test.cjs`.
8. `Tests/local-video.test.cjs`.
9. `Tests/clean-browser.test.cjs`.

Sono inoltre riusciti:

- controllo sintattico di tutti i file CJS;
- `py_compile` delle fixture Python;
- parsing YAML di `project.yml` e workflow;
- `git diff --check`;
- verifica del diff vuoto per i quattro file invarianti;
- parsing sintattico di **19 file Swift** senza errori.

Il parsing Swift è soltanto sintattico: **non è typecheck, compilazione o esecuzione**.

### Preparati, ma non eseguiti in questo ambiente

Il test XCTest `testRealIntegratedSafariRetainsBackgroundPageAndSeparatesUserClose()` è predisposto per simulatore e verifica:

- riproduzione del solo MP4 sintetico già previsto;
- identità dello stesso Safari dopo `MediaPrivacyHub.suspendAll()`;
- identità dopo `WebState.setAuthorization(false)` e successivo sblocco;
- stesso `root.presentedViewController`, senza dismiss o ricreazione;
- copertura opaca e interattiva;
- distruzione soltanto dopo `safariViewControllerDidFinish`;
- nuova istanza dopo chiusura volontaria e apertura esplicita;
- cookie/localStorage sintetici fra nuove istanze;
- nessuna riapertura o navigazione automatica al resume.

`testLockedCurtainBlocksSafariSceneUntilExplicitUnlock()` verifica copertura, livello di scena, input e pulsante di retry. Non simula i pixel reali dello switcher né Face ID fisico.

La GitHub Actions macOS è aggiornata per eseguire le nove suite, gli XCTest e soltanto dopo una build riuscita creare `phplus-2.0.1-unsigned.ipa`, con controlli ARM64, versione 2.0.1 build 19 e soltanto iPhone. Nessuna Action è stata avviata da questa consegna.

## 7. Procedura obbligatoria su iPhone

### Precondizioni comuni

1. Installare la 2.0.1 come aggiornamento con bundle `com.phplus.app`, senza disinstallare e senza cancellare dati.
2. Attivare **Blocco Face ID / codice iPhone**.
3. Impostare il portale su **Safari integrato**.
4. Annotare modello, versione iOS e servizio usato, senza pubblicare credenziali, cookie, token o indirizzi privati.

### Test A — background e ritorno nello stesso processo

**Stato: NON ESEGUITO.**

1. Aprire esplicitamente il portale in Safari integrato.
2. Completare il login reale e navigare a una pagina interna riconoscibile, diversa dalla homepage.
3. Passare a un’altra app senza terminare phplus; attendere alcuni secondi.
4. Aprire lo switcher iOS e osservare l’anteprima di phplus: deve essere visibile soltanto la schermata neutra, non il contenuto del portale.
5. Rientrare in phplus. Prima dello sblocco non deve essere possibile vedere o toccare il contenuto Safari.
6. Annullare una prima richiesta Face ID/codice: la copertura deve restare e il pulsante **Sblocca con Face ID / codice** deve consentire un nuovo tentativo.
7. Completare l’autenticazione.

**Criterio di superamento:** dopo lo sblocco ricompare la stessa pagina interna, la sessione è ancora valida, non compare la homepage e non viene richiesto un nuovo login. La copertura non rivela contenuto prima dell’autenticazione. Verificare separatamente che l’anteprima dello switcher non esponga pixel del portale.

Se la pagina resta ma il login scade, il Test A non è pienamente superato: registrare il comportamento senza attribuirlo automaticamente a phplus o al servizio.

### Test B — terminazione completa e nuova istanza

**Stato: NON ESEGUITO. Requisito principale per la versione definitiva.**

1. Completare prima il Test A ed essere ancora autenticati sul servizio.
2. Aprire lo switcher iOS e terminare completamente phplus con uno swipe verso l’alto.
3. Rilanciare phplus dalla schermata Home e completare lo sblocco.
4. Verificare che Safari non si apra automaticamente.
5. Toccare esplicitamente lo stesso portale configurato con **Safari integrato**.
6. Verificare che si apra l’ingresso configurato in una nuova istanza; phplus non deve ripristinare automaticamente l’ultima pagina Safari.
7. Eseguire un’azione che richieda realmente autenticazione, non limitarsi a una pagina potenzialmente cacheata.

**Criterio di superamento:** il login sopravvive realmente alla terminazione del processo e alla ricreazione del controller, senza nuovo accesso. La persistenza della pagina precedente non è richiesta né promessa.

Se viene richiesto il login, il Test B è fallito per quel dispositivo/servizio: conservare il controller in memoria non può correggere questo esito. Non dichiarare il Test B superato senza questa prova su iPhone.

### Matrice di accettazione

| Prova | Esito disponibile in questa consegna |
|---|---|
| Nove suite statiche/JavaScript | Superate localmente |
| Parsing sintattico Swift | Superato su 19 file; non typecheck |
| XCTest Safari/copertura su simulatore | Preparati, non eseguiti qui |
| Build Release ARM64 e IPA | Non eseguite; nessuna IPA generata |
| Firma/installazione Feather | Non eseguita |
| Test A su iPhone | Non eseguito |
| Anteprima switcher e Face ID fisico | Non verificati |
| **Test B su iPhone** | **Non eseguito; nessuna persistenza dopo terminazione dichiarata risolta** |

## 8. Stato della consegna

La consegna contiene sorgente 2.0.1 build 19, test e workflow aggiornati. Non contiene account, URL privati dei portali o il rapporto privato originale.

In questo ambiente non sono disponibili Xcode, `xcodebuild` o simulatori iOS. Non è stata generata alcuna IPA, non è stata effettuata una compilazione ARM64 e non viene dichiarato superato alcun test su iPhone. La versione definitiva richiede soprattutto l’esito reale del **Test B**.
