# phplus 1.4 — Dati dei siti, tastiera e privacy

Aggiornamento dell'app esistente: bundle com.phplus.app, build 7, iPhone ARM64 iOS 17+. Firmare con Feather come aggiornamento mantenendo bundle/identità, senza disinstallare. Nessuna cancellazione automatica dei dati al primo avvio.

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
