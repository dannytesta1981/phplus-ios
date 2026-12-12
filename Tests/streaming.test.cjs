const fs=require('node:fs'),vm=require('node:vm'),assert=require('node:assert/strict');
const source=fs.readFileSync('PrivateHub/media-diagnostics.js','utf8').split('// Passive player diagnostics only:')[1].split('// Fixed allowlist classification only.')[0].split('\n').slice(1).join('\n');
const calls=[],listeners={};
const player={error:{code:2},addEventListener:(n,f)=>listeners[n]=f,play(){throw Error('must not play')},pause(){throw Error('must not pause')}};
Object.defineProperty(player,'src',{get(){throw Error('must not read source')},configurable:true});
const document={querySelectorAll:()=>[player],addEventListener(){}};
vm.runInNewContext(source,{document,window:{webkit:{messageHandlers:{phplusMedia:{postMessage:x=>calls.push(x.code)}}}},WeakSet,Array});
listeners.waiting();listeners.stalled();listeners.error();listeners.playing();
assert.deepEqual(calls,['playbackWaiting','playbackStalled','playbackNetwork','playbackPlaying']);
console.log('Passive streaming diagnostics: waiting/stalled/network/playing, no play/pause or source access: PASS');

for (const name of ['src','currentSrc','initData','keySystem','textContent']) {
  Object.defineProperty(player,name,{get(){throw Error('must not inspect '+name)},configurable:true});
}
const start=calls.length;
for (const name of ['play','pause','loadedmetadata','emptied','encrypted','waitingforkey']) listeners[name]({get initData(){throw Error('must not read DRM data')}});
assert.deepEqual(calls.slice(start),['playbackPlay','playbackPause','playbackMetadata','playbackEmptied','playbackEncrypted','playbackWaitingForKey']);
assert(!calls.some(x=>x.includes('http') || x.includes('PRIVATE')));
console.log('Additional passive media events and DRM signals: no source/initData/key/content access: PASS');

const detailSource=fs.readFileSync('PrivateHub/media-diagnostics.js','utf8').split('// Fixed allowlist classification only.')[1].split('\n').slice(2).join('\n');
const detailed=[], handlers={},docHandlers={};
const observed={error:null,querySelectorAll:()=>[],matches:()=>true,addEventListener:(n,f)=>handlers[n]=f};
for(const name of ['src','currentSrc','srcObject','textContent'])Object.defineProperty(observed,name,{get(){throw Error('must not inspect '+name)}});
vm.runInNewContext(detailSource,{document:{querySelectorAll:()=>[observed],addEventListener:(n,f)=>docHandlers[n]=f},window:{webkit:{messageHandlers:{phplusMedia:{postMessage:x=>detailed.push(x)}}}},WeakSet,Array});
for(const [message,expected] of [
 ['Unsupported source type','mediaUnsupportedType'],
 ['AVFoundationErrorDomain Code=-11850 https://PRIVATE.invalid/?token=SECRET','mediaAV11850'],
 ['NSURLErrorDomain: -1200 SECRET','mediaURL1200'],
 ['AVFoundationErrorDomain Code=-118500 SECRET','mediaDetailOmitted'],
 ['https://PRIVATE.invalid/SECRET','mediaDetailOmitted'],
 ['','mediaDetailEmpty'],['X'.repeat(5000),'mediaDetailOmitted']]){
 observed.error={code:4,message};handlers.error();assert.equal(detailed.at(-1).code,expected);
}
docHandlers.securitypolicyviolation({effectiveDirective:'media-src',get blockedURI(){throw Error('must not read blocked URI')}});
assert.equal(detailed.at(-1).code,'playerCSPMedia');
assert(!JSON.stringify(detailed).includes('SECRET'));assert(!JSON.stringify(detailed).includes('PRIVATE'));
assert(detailed.every(x=>Object.keys(x).join(',')==='code'));
console.log('Detailed player categories: bounded allowlist, opaque fallback, malicious messages redacted; no sources/DRM/network mutation: PASS');
