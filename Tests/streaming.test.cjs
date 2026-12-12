const fs=require('node:fs'),vm=require('node:vm'),assert=require('node:assert/strict');
const source=fs.readFileSync('PrivateHub/media-diagnostics.js','utf8').split('// Passive player diagnostics only:')[1].split('\n').slice(1).join('\n');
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
