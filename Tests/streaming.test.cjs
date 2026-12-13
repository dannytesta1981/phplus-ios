const fs=require('node:fs'),vm=require('node:vm'),assert=require('node:assert/strict');
const source=fs.readFileSync('PrivateHub/media-diagnostics.js','utf8').split('// Passive player diagnostics only:')[1].split('// Fixed allowlist classification only.')[0].split('\n').slice(1).join('\n');
const calls=[],payloads=[],listeners={};
const player={error:{code:2},readyState:3,networkState:2,currentTime:12.25,paused:false,muted:true,ended:false,localName:'video',playsInline:true,addEventListener:(n,f)=>listeners[n]=f,play(){throw Error('must not play')},pause(){throw Error('must not pause')}};
Object.defineProperty(player,'src',{get(){throw Error('must not read source')},configurable:true});
const document={querySelectorAll:()=>[player],addEventListener(){}};
vm.runInNewContext(source,{document,window:{webkit:{messageHandlers:{phplusMedia:{postMessage:x=>{calls.push(x.code);payloads.push(x)}}}}},WeakSet,Array});
listeners.waiting();listeners.stalled();listeners.error();listeners.playing();
assert.deepEqual(calls,['playbackWaiting','playbackStalled','playbackNetwork','playbackPlaying']);
assert.equal(payloads[0].snapshot.ready,3);assert.equal(payloads[0].snapshot.network,2);
assert.equal(payloads[0].snapshot.time,12.25);assert.equal(payloads[0].snapshot.paused,false);
assert.equal(payloads[0].snapshot.inline,true);assert.equal(payloads[0].snapshot.error,2);
assert(payloads.every(x=>Object.keys(x).join(',')==='code,snapshot'));
console.log('Passive streaming diagnostics: waiting/stalled/network/playing, bounded numeric/boolean snapshots, no play/pause or source access: PASS');

for (const name of ['src','currentSrc','initData','keySystem','textContent']) {
  Object.defineProperty(player,name,{get(){throw Error('must not inspect '+name)},configurable:true});
}
const start=calls.length;
for (const name of ['loadstart','canplay','play','pause','loadedmetadata','emptied','encrypted','waitingforkey']) listeners[name]({get initData(){throw Error('must not read DRM data')}});
assert.deepEqual(calls.slice(start),['playbackLoadStart','playbackCanPlay','playbackPlay','playbackPause','playbackMetadata','playbackEmptied','playbackEncrypted','playbackWaitingForKey']);
const extendedStart=calls.length;
for(const name of ['durationchange','seeking','seeked','ratechange','suspend'])listeners[name]();
assert.deepEqual(calls.slice(extendedStart),['playbackDuration','playbackSeeking','playbackSeeked','playbackRateChange','playbackSuspended']);
player.currentTime=12.3;listeners.timeupdate();player.currentTime=12.4;listeners.timeupdate();player.currentTime=12.51;listeners.timeupdate();
assert.equal(calls.filter(x=>x==='playbackTimeProgress').length,2,'timeupdate must be rate-limited by observable currentTime progress');
assert.deepEqual(payloads.filter(x=>x.code==='playbackTimeProgress').map(x=>x.snapshot.time),[12.3,12.51]);
player.webkitDisplayingFullscreen=true;listeners.webkitpresentationmodechanged();
player.webkitDisplayingFullscreen=false;listeners.webkitpresentationmodechanged();
assert.deepEqual(calls.slice(-2),['playbackWebkitFullscreenEnter','playbackWebkitFullscreenExit']);
assert(!calls.some(x=>x.includes('http') || x.includes('PRIVATE')));
console.log('Additional passive media events, state transitions and throttled timeupdate: no source/initData/key/content access: PASS');

const detailSource=fs.readFileSync('PrivateHub/media-diagnostics.js','utf8').split('// Fixed allowlist classification only.')[1].split('// Opt-in play Promise diagnostics only:')[0].split('\n').slice(2).join('\n');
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


// play() instrumentation is opt-in in the native configuration. It must expose
// handled rejections without replacing the site's Promise or starting playback.
const playSource=fs.readFileSync('PrivateHub/media-diagnostics.js','utf8').split('// Opt-in play Promise diagnostics only:')[1].split('// Opt-in source selection diagnostics.')[0].split('\n').slice(2).join('\n');
(async()=>{
  const playCalls=[],playListeners={};
  let originalPromise,receiver,args,hit;
  class Media {
    constructor(){this.localName='video';}
    play(...receivedArgs){receiver=this;args=receivedArgs;return originalPromise;}
    getBoundingClientRect(){return {left:0,top:0,width:640,height:360};}
    contains(node){return node===this;}
  }
  const video=new Media(),overlay={contains:()=>false};hit=overlay;
  originalPromise=Promise.resolve('SITE_VALUE');
  vm.runInNewContext(playSource,{
    HTMLMediaElement:Media,navigator:{userActivation:{isActive:true}},
    document:{elementFromPoint:()=>hit},
    window:{webkit:{messageHandlers:{phplusMedia:{postMessage:x=>playCalls.push(x.code)}}}},
    Reflect,Object,Symbol,Promise
  });
  const returned=video.play('PRIVATE_ARGUMENT');
  assert.strictEqual(returned,originalPromise,'The exact original Promise must reach the site');
  assert.strictEqual(receiver,video);assert.deepEqual(args,['PRIVATE_ARGUMENT']);
  await returned;await Promise.resolve();
  assert.deepEqual(playCalls,['playbackPlayCall','playbackPlayGesture','playbackOverlay','playbackPlayResolved']);

  for(const [name,expected] of [['NotAllowedError','playbackGestureDenied'],['NotSupportedError','playbackPromiseUnsupported'],['AbortError','playbackPlayAbort']]){
    playCalls.length=0;hit=video;
    const reason={name,get message(){throw Error('must not read rejection message')}};
    originalPromise=Promise.reject(reason);
    const original=video.play();await assert.rejects(original,error=>error===reason);
    // Simulate the site handling its own rejection: no unhandledrejection needed.
    await original.catch(()=>{});await Promise.resolve();
    assert(playCalls.includes('playbackPlayRejected'));assert(playCalls.includes(expected));
    assert(playCalls.includes('playbackNoOverlay'));
    assert(!playCalls.some(code=>String(code).includes('PRIVATE')));
  }
  console.log('play() diagnostics: original Promise/receiver/args preserved; handled rejections, autoplay gesture and overlay classified without sensitive data: PASS');
})().catch(error=>{console.error(error);process.exit(1)});
