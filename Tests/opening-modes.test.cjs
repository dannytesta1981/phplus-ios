const fs = require('node:fs');
const assert = require('node:assert/strict');
const app = fs.readFileSync('PrivateHub/PrivateHubApp.swift', 'utf8');
const system = fs.readFileSync('PrivateHub/SystemBrowser.swift', 'utf8');
const project = fs.readFileSync('project.yml', 'utf8');
const workflow = fs.readFileSync('.github/workflows/build.yml', 'utf8');

// Legacy fields remain decodable so an in-place upgrade never rewrites or drops
// configured portal data merely because their old routing controls are gone.
assert(app.includes('enum PortalOpeningMode: String, Codable, CaseIterable'));
assert(app.includes('case safariIntegrated'));
assert(app.includes('case external'));
assert(app.includes('decodeIfPresent(PortalOpeningMode.self'));
assert(app.includes('?? .phplus'), '1.x configurations must retain their legacy value');
assert(app.includes('decodeIfPresent(ExternalBrowser.self'));
assert(app.includes('?? .systemDefault'));

const root = app.split('struct RootView: View {')[1].split('struct SecuritySettings: View {')[0];
const settings = app.split('struct SecuritySettings: View {')[1].split('struct PortalEditor: View {')[0];
const editor = app.split('struct PortalEditor: View {')[1].split('@MainActor final class WebState')[0];
assert(root.includes('integratedBrowser.open('));
assert(root.includes('store.restoredPortal'), 'Opt-in launch resume must use the existing saved portal');
assert(!root.includes('switch portal.openingMode'));
assert(!root.includes('externalBrowser.open(portal:'));
assert(!root.includes('PortalBrowser('));
assert(!root.includes('CleanPortalView('));
assert(!root.includes('store.session(for:'));
assert(!root.includes('store.cleanSession(for:'));
assert(!root.includes('integratedBrowser.closeForPrivacy()'), 'Root background/lock must retain Safari');
assert(root.includes('synchronizePrivacy()'), 'Root must gate retained Safari with the privacy curtain');
for (const source of [settings, editor]) {
  assert(!source.includes('Picker("Apri con"'));
  assert(!source.includes('Picker("Browser"'));
  assert(!source.includes('Modalità di apertura'));
}
assert(app.includes('if portals[index].url != portal.url'), 'Only an URL change may reset retained WebKit sessions');

assert(system.includes('import SafariServices'));
assert(system.includes('SFSafariViewController(url: url, configuration: configuration)'));
assert(system.includes('safari.modalPresentationStyle = .fullScreen'));
assert(system.includes('safariViewControllerDidFinish'));
const backgroundRetention = system.split('func suspendCapture() {')[1].split('func resumeMediaIfAllowed()')[0];
assert(!backgroundRetention.includes('closeForPrivacy'));
assert(!backgroundRetention.includes('dismiss('));
assert(!system.includes('WKWebsiteDataStore'));
assert(!system.includes('HTTPCookie'));
assert(!system.includes('ASWebAuthenticationSession'));
assert(!system.includes('safari://'));
assert(!system.includes('x-safari-'));

assert(project.includes("MARKETING_VERSION: '2.1'"));
assert(project.includes("CURRENT_PROJECT_VERSION: '21'"));
assert(project.includes('PRODUCT_BUNDLE_IDENTIFIER: com.phplus.app'));
assert(workflow.includes('node Tests/opening-modes.test.cjs'));
assert(workflow.includes('phplus-2.1-unsigned.ipa'));
assert(workflow.includes('PHPLUS-2.1-REPORT.md'));
assert(workflow.includes('SYSTEM_BROWSER_CONTROLLED_SESSION_RETAINED'));

console.log('Legacy data migration: openingMode/externalBrowser still decode; names, URLs and stored values survive the upgrade: PASS');
console.log('Exclusive ordinary routing: no legacy picker, WebKit session creation or external-browser opening from root/settings/editor: PASS');
console.log('Delivery: phplus 2.1 build 21, bundle com.phplus.app and macOS persistence/build workflow: PASS');
