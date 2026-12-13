const fs = require('node:fs');
const assert = require('node:assert/strict');
const app = fs.readFileSync('PrivateHub/PrivateHubApp.swift', 'utf8');
const system = fs.readFileSync('PrivateHub/SystemBrowser.swift', 'utf8');
const project = fs.readFileSync('project.yml', 'utf8');
const workflow = fs.readFileSync('.github/workflows/build.yml', 'utf8');

const root = app.split('struct RootView: View {')[1].split('struct SecuritySettings: View {')[0];
const settings = app.split('struct SecuritySettings: View {')[1].split('struct PortalEditor: View {')[0];
const editor = app.split('struct PortalEditor: View {')[1].split('@MainActor final class WebState')[0];
const store = app.split('@MainActor final class PortalStore: ObservableObject {')[1].split('struct RootView: View {')[0];

assert(root.includes('ForEach(store.portals)'));
assert(root.includes('Button { openIntegrated(portal) }'));
assert(root.includes('Label(portal.title, systemImage: "safari")'));
assert(root.includes('Button("Impostazioni", systemImage: "gearshape")'));
assert(root.includes('IntegratedBrowserAnchor(browser: integratedBrowser)'));
for (const forbidden of [
  'PortalBrowser(', 'CleanPortalView(', 'BrowserView(', 'WKWebView',
  'navigationDestination', 'externalBrowser', 'SystemBrowserController',
  'switch portal.openingMode', 'store.session(for:', 'store.cleanSession(for:'
]) assert(!root.includes(forbidden), `Ordinary root must not reach legacy browser path: ${forbidden}`);
assert(!root.includes('RootView(curtain:'), 'Switching must not reconstruct the root');

assert(root.includes('guard security.unlocked, scenePhase == .active, !portal.url.isEmpty'));
assert(root.includes('store.activate(portal.id)'), 'Last used portal must be recorded for the opt-in launch preference');
assert(root.includes('onUserDismissed: showQuickSwitcher'));
const launch = root.split('private func openLastPortalAtLaunchIfNeeded() {')[1];
assert(launch.includes('guard !automaticOpenHandled, restored, security.unlocked, scenePhase == .active'));
assert(launch.includes('automaticOpenHandled = true'), 'Automatic opening must happen at most once per process launch');
assert(launch.includes('guard store.openLastPortal, !integratedBrowser.active, let portal = store.restoredPortal'));
assert(launch.includes('guard security.unlocked, scenePhase == .active, !integratedBrowser.active'));
assert(root.includes('security.backgrounded(); synchronizePrivacy();'));
assert(root.includes('security.becameActive(); store.setAuthorization(security.unlocked)'));

assert(store.includes('static let openLastPortalDefaultsKey = "phplus.safari.openLastPortal"'));
assert(store.includes('defaults.object(forKey: Self.openLastPortalDefaultsKey) as? Bool ?? false'));
assert(store.includes('defaults.set(enabled, forKey: Self.openLastPortalDefaultsKey)'));
assert(store.includes('if let saved = try files.read("portals.json"'), 'Existing configured portals must still be decoded');
assert(store.includes('if portals[index].url != portal.url'), 'Existing URL-change policy must remain limited to URL changes');
for (const forbidden of ['removeData', 'httpCookieStore', 'WKWebsiteDataStore', 'removeAllCachedResponses', 'HTTPCookie']) {
  assert(!store.includes(forbidden), `Portal migration/startup must not delete or inspect web data: ${forbidden}`);
}

assert(settings.includes('Toggle("Blocco Face ID / codice iPhone"'));
assert(settings.includes('ForEach(store.portals)'));
assert(settings.includes('PortalEditor(portal: portal)'));
assert(settings.includes('Toggle("Apri automaticamente l’ultimo portale"'));
for (const forbidden of [
  'Browser pulito', 'Browser phplus', 'Diagnostica video', 'Web Inspector',
  'User-Agent', 'Browser esterno', 'Compatibilità video', 'Confronto browser'
]) assert(!settings.includes(forbidden), `Legacy setting still visible: ${forbidden}`);
for (const forbidden of ['Modalità di apertura', 'Picker("Apri con', 'externalBrowser', 'Browser pulito', 'WKWebView']) {
  assert(!editor.includes(forbidden), `Portal editor exposes removed option: ${forbidden}`);
}
assert(editor.includes('TextField("Nome", text: $portal.title)'));
assert(editor.includes('TextField("Indirizzo HTTPS", text: $portal.url)'));

assert(system.includes('SFSafariViewController(url: url, configuration: configuration)'));
assert(system.includes('safari.modalPresentationStyle = .fullScreen'));
assert(system.includes('presenter.present(safari, animated: false)'));
assert(system.includes('func suspendCapture() {\n        // Background is not Safari dismissal.'));
assert(system.includes('dismissedByUser?()'));
assert(!system.includes('addSubview('), 'No controls may be added above Safari');

assert(project.includes("MARKETING_VERSION: '2.1'"));
assert(project.includes("CURRENT_PROJECT_VERSION: '21'"));
assert(project.includes('PRODUCT_BUNDLE_IDENTIFIER: com.phplus.app'));
assert(workflow.includes('node Tests/exclusive-safari.test.cjs'));
assert(workflow.includes('phplus-2.1-unsigned.ipa'));
assert(workflow.includes('PHPLUS-2.1-REPORT.md'));
console.log('Exclusive hub: Face ID gate, three custom portals and direct SFSafariViewController only; no ordinary WKWebView route: PASS');
console.log('Essential settings: portal editing, Face ID and opt-in last-portal launch (default false, once per process): PASS');
console.log('Delivery: phplus 2.1 build 21, unchanged bundle and macOS workflow: PASS');
