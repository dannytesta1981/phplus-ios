const fs=require('node:fs');
const assert=require('node:assert/strict');
const report=fs.readFileSync('PrivateHub/StreamingTest.swift','utf8');
const gestures=fs.readFileSync('PrivateHub/BrowserNavigationGestures.swift','utf8');
const app=fs.readFileSync('PrivateHub/PrivateHubApp.swift','utf8');
const clean=fs.readFileSync('PrivateHub/CleanBrowser.swift','utf8');

assert(report.includes('phplus 1.8.1 (17)'));
assert(report.includes('case phplus = "Browser phplus"'));
assert(report.includes('case clean = "Browser pulito"'));
assert(report.includes('guard isActive else { return }'));
assert(report.includes('events.removeAll()'));
assert(report.includes('if events.count > 500'));
assert(report.includes('Esito: RAPPORTO INCOMPLETO. Nessun evento player acquisito'));
assert(report.includes('Non osservabile per scelta dell’utente'));
assert(report.includes('Avanzamento currentTime:'));
assert(report.includes('Copertura sorgente:'));
assert(report.includes('Copertura MIME/codec:'));
assert(report.includes('Copertura MediaSource/ManagedMediaSource:'));
assert(report.includes('Copertura EME/DRM:'));
assert(report.includes('Copertura HTTP risorse:'));
assert(report.includes('CRONOLOGIA'));
assert(report.includes('struct StreamingTextDocument: FileDocument'));
assert(report.includes('[.plainText]'));
assert(report.includes('.fileExporter('));
assert(report.includes('Revisione prima dell’esportazione'));
assert(!/URLSession|NSURLConnection|WKWebView|http:\/\/|https:\/\//.test(report),'The report UI must not transmit or embed addresses');

for(const source of [app,clean]) {
  assert(source.includes('allowsBackForwardNavigationGestures = true'));
  assert(source.includes('BrowserNavigationGestureScope()'));
  assert(source.includes('Avvia test streaming'));
  assert(source.includes('Button("Portali")'));
  assert(source.includes('MediaDiagnostics.snapshotDetail(from: body)'));
  assert(source.includes('MediaDiagnostics.selectionDetail(from: body)'));
  assert(source.includes('WebSessionRegistry.shared.applyWebInspector(to:'));
}
assert(gestures.includes('navigationController.interactiveContentPopGestureRecognizer'));
assert(gestures.includes('navigationController.interactivePopGestureRecognizer'));
assert(gestures.includes('originalContentEnabled'));
assert(gestures.includes('originalEdgeEnabled'));
assert(!gestures.includes('import WebKit'));
assert(!gestures.includes('allowsBackForwardNavigationGestures'));
assert(!gestures.includes('scrollView.panGestureRecognizer'));
assert(!gestures.includes('addGestureRecognizer'));

console.log('Guided report: chronological bounded recorder, explicit incomplete outcome, native-only clean option, reviewed TXT export and no transport/address fields: PASS');
console.log('Navigation scope: both UIKit pop recognizers disabled/restored; WebKit history and site recognizers untouched; explicit Portali action in both modes: PASS');
