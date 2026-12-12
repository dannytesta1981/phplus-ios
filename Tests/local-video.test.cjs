const fs=require('node:fs'),vm=require('node:vm'),assert=require('node:assert/strict');
const script=fs.readFileSync('PrivateHub/MediaDiagnostics.swift','utf8').split('enum LocalVideoCompatibility')[1].split('"""')[1];
function fixture(available=true) {
 const callbacks=[], listeners={}, videos=[];
 class MediaStream {}
 function video(camera=false) {
  const node={localName:'video',srcObject:camera?new MediaStream():null,disableRemotePlayback:false,querySelectorAll:()=>[]};
  for(const name of ['src','currentSrc','mediaKeys','play','load','pause']) Object.defineProperty(node,name,{get(){throw Error('must not access '+name)}});
  return node;
 }
 const document={querySelectorAll:()=>videos,addEventListener:(name,fn)=>listeners[name]=fn};
 const window={};const context={window,document,Symbol,Object,MediaStream,MutationObserver:class{constructor(f){callbacks.push(f)}observe(){}}};
 if(available)context.ManagedMediaSource=function(){};
 return {context,window,videos,video,callbacks,listeners,run:()=>vm.runInNewContext('(function(){'+script+'})()',context)};
}
let f=fixture(false);assert.equal(f.run().available,false);assert.equal(f.callbacks.length,0);
f=fixture();const ordinary=f.video(),camera=f.video(true);f.videos.push(ordinary,camera);
assert.equal(f.run().changed,1);assert.equal(ordinary.disableRemotePlayback,true);assert.equal(camera.disableRemotePlayback,false);
assert.equal(f.run().changed,0);assert.equal(f.callbacks.length,1);
const later=f.video();f.callbacks[0]([{addedNodes:[later]}]);assert.equal(later.disableRemotePlayback,true);
const laterCamera=f.video(true);f.callbacks[0]([{addedNodes:[laterCamera]}]);assert.equal(laterCamera.disableRemotePlayback,false);
ordinary.disableRemotePlayback=false;f.listeners.loadstart({target:ordinary});assert.equal(ordinary.disableRemotePlayback,true);
console.log('Explicit local video compatibility: availability, idempotency, camera stream exclusion, new elements; no source/keys/play/load/pause access: PASS');
// A site can reset the reflected attribute after loadstart. Repair at most 3 times.
for(let i=0;i<2;i++) { ordinary.disableRemotePlayback=false; f.callbacks[0]([{type:'attributes',target:ordinary}]); assert.equal(ordinary.disableRemotePlayback,true); }
const helper=f.window[Symbol.for('phplus.local-video-compatibility')];
assert.equal(helper.snapshot().restored,3);
ordinary.disableRemotePlayback=false;f.callbacks[0]([{type:'attributes',target:ordinary}]);
assert.equal(ordinary.disableRemotePlayback,false);assert.equal(helper.snapshot().limited,1);
f.callbacks[0]([{type:'attributes',target:ordinary}]);assert.equal(helper.snapshot().limited,1);
camera.disableRemotePlayback=false;f.callbacks[0]([{type:'attributes',target:camera}]);assert.equal(camera.disableRemotePlayback,false);
console.log('Attribute reset: 3 repairs, then bounded stop; camera exclusion retained: PASS');
