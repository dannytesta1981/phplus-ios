const fs = require('node:fs');
const vm = require('node:vm');
const assert = require('node:assert/strict');
const full = fs.readFileSync('PrivateHub/media-diagnostics.js','utf8');
const native = fs.readFileSync('PrivateHub/MediaDiagnostics.swift','utf8');
const requiredCodes = ['formatSiteCheck','formatCapability','formatCheckUnavailable','sourceDeclaredType','sourceSelected','sourceMediaStream','sourceEmpty','sourceUnobservable','sourceObjectCreated','sourceBlobCreated','mseSourceOpen','mseSourceClosed','mseSourceEnded','sourceBufferAdded','sourceBufferRejected','mseApiAbsent','mmsApiAbsent','emeApiAbsent','emeAccessRequested','emeAccessResolved','emeAccessRejected','emeSetKeysRequested','emeSetKeysResolved','emeSetKeysRejected','emeGenerateRequested','emeGenerateResolved','emeGenerateRejected','emeUpdateRequested','emeUpdateResolved','emeUpdateRejected','httpResourceObserved','httpStatusUnobservable','httpTimingUnobservable','sourceInstrumentationPartial','sourceDiagnosticLimit'];
for (const code of requiredCodes) assert(native.includes(`"${code}":`),`Missing native allowlist entry: ${code}`);
const source = full.split('// Opt-in source selection diagnostics.')[1].split('\n').slice(2).join('\n');

function makeFixture(options = {}) {
  const messages = [], listeners = {}, mediaListeners = {};
  const original = {
    canReceiver:null, canArgs:null, objectReceiver:null, objectArgs:null,
    bufferReceiver:null, bufferArgs:null, emeReceiver:null, emeArgs:null,
    keysReceiver:null, keysArgs:null, sessionReceiver:null, sessionArgs:null
  };
  const bufferToken = {buffer:'SITE_TOKEN'};
  const emePromise = options.emeError ? Promise.reject(options.emeError) : Promise.resolve({access:'SITE_ACCESS'});
  const keysPromise = options.keysError ? Promise.reject(options.keysError) : Promise.resolve();
  const sessionPromise = Promise.resolve();
  const sourceNode = {getAttribute:name => name === 'type' ? 'video/mp4; codecs="avc1.42E01E, mp4a.40.2"' : null};
  const media = {
    currentSrc:'https://PRIVATE.invalid/movie.m3u8?token=SECRET', src:'', srcObject:null,
    querySelectorAll:() => [sourceNode],
    addEventListener:(name,fn) => { mediaListeners[name] = fn; },
    canPlayType:function(...args) { original.canReceiver=this; original.canArgs=args; return 'probably'; },
    setMediaKeys:function(...args) { original.keysReceiver=this; original.keysArgs=args; return keysPromise; }
  };
  function Media() {}
  Media.prototype = media;
  class FakeSource {
    static isTypeSupported(value) { return value.includes('mp4'); }
    addEventListener(name,fn) { (this.listeners ||= {})[name]=fn; }
    addSourceBuffer(...args) {
      original.bufferReceiver=this; original.bufferArgs=args;
      if (options.bufferError) throw options.bufferError;
      return bufferToken;
    }
  }
  class Managed {
    static isTypeSupported(value) { return value.includes('mp4'); }
    addEventListener(name,fn) { (this.listeners ||= {})[name]=fn; }
    addSourceBuffer(...args) {
      original.bufferReceiver=this; original.bufferArgs=args;
      if (options.bufferError) throw options.bufferError;
      return bufferToken;
    }
  }
  const objectURL = 'blob:https://PRIVATE.invalid/SECRET_OBJECT';
  const URLObject = {
    createObjectURL:function(...args) { original.objectReceiver=this; original.objectArgs=args; return objectURL; }
  };
  const navigator = {
    requestMediaKeySystemAccess:function(...args) { original.emeReceiver=this; original.emeArgs=args; return emePromise; }
  };
  class Session {
    generateRequest(...args) { original.sessionReceiver=this; original.sessionArgs=args; return sessionPromise; }
    update(...args) { original.sessionReceiver=this; original.sessionArgs=args; return sessionPromise; }
  }
  if (options.freezeEME) Object.defineProperty(navigator,'requestMediaKeySystemAccess',{value:navigator.requestMediaKeySystemAccess,writable:false,configurable:false});
  let performanceObserver;
  class PerformanceObserver {
    constructor(callback) { this.callback=callback; performanceObserver=this; }
    observe(options) { this.options=options; }
  }
  const document = {
    querySelectorAll:() => [media], createElement:() => media,
    addEventListener:(name,fn) => { listeners[name]=fn; }
  };
  const window = {
    webkit:{messageHandlers:{phplusMedia:{postMessage:message => messages.push(message)}}},
    URL:URLObject, MediaSource:FakeSource, ManagedMediaSource:Managed
  };
  const context = {window,document,navigator,HTMLMediaElement:Media,MediaSource:FakeSource,ManagedMediaSource:Managed,
    URL:URLObject,MediaKeySession:Session,PerformanceObserver,MutationObserver:class {observe(){}},
    Reflect,Object,Symbol,Set,WeakSet,Array,Number,Promise};
  vm.runInNewContext(source,context);
  return {messages,listeners,mediaListeners,original,bufferToken,emePromise,keysPromise,sessionPromise,
    media,FakeSource,Managed,URLObject,navigator,Session,objectURL,performanceObserver};
}

(async () => {
  const f = makeFixture();
  const mime = 'video/mp4; codecs="avc1.42E01E, mp4a.40.2"; token=PRIVATE_MIME';
  assert.equal(f.media.canPlayType(mime),'probably');
  assert.equal(f.original.canReceiver,f.media);
  assert.deepEqual(f.original.canArgs,[mime]);
  assert(f.messages.some(m => m.code==='formatSiteCheck' && m.type.api===1 && m.type.container===1 && m.type.video===1 && m.type.audio===1 && m.type.result===3));
  assert(f.messages.some(m => m.code==='sourceDeclaredType' && m.type.container===1));
  assert(f.messages.some(m => m.code==='sourceSelected' && m.source.scheme===2 && m.source.container===2));
  f.media.currentSrc='data:video/mp4;base64,PRIVATE.m3u8';
  f.mediaListeners.error();
  const dataEvent=f.messages.filter(m=>m.code==='sourceSelected').at(-1);
  assert.equal(dataEvent.source.scheme,5);assert.equal(dataEvent.source.container,0);

  const managed = new f.Managed();
  const returnedURL = f.URLObject.createObjectURL(managed);
  assert.equal(returnedURL,f.objectURL);
  assert.equal(f.original.objectReceiver,f.URLObject);
  assert.equal(f.original.objectArgs[0],managed);
  assert(f.messages.some(m => m.code==='sourceObjectCreated' && m.source.scheme===10));
  managed.listeners.sourceopen();
  assert(f.messages.some(m => m.code==='mseSourceOpen' && m.source.scheme===10));
  const blob = {type:mime};
  assert.equal(f.URLObject.createObjectURL(blob),f.objectURL);
  assert(f.messages.some(m => m.code==='sourceBlobCreated' && m.source.scheme===11 && m.source.container===1));
  const mimeArgs = [mime];
  assert.equal(managed.addSourceBuffer(...mimeArgs),f.bufferToken);
  assert.equal(f.original.bufferReceiver,managed);
  assert.deepEqual(f.original.bufferArgs,mimeArgs);
  assert(f.messages.some(m => m.code==='sourceBufferAdded' && m.type.api===5 && m.type.result===2));

  const config = [{sessionTypes:['persistent-license'],videoCapabilities:[{contentType:mime}]}];
  const access = f.navigator.requestMediaKeySystemAccess('com.apple.fps.1_0?token=PRIVATE_KEYSYSTEM',config);
  assert.equal(access,f.emePromise,'The site must receive the original EME Promise');
  assert.equal(f.original.emeReceiver,f.navigator);
  assert.equal(f.original.emeArgs[1],config);
  const keys = f.media.setMediaKeys({private:'PRIVATE_MEDIA_KEYS'});
  assert.equal(keys,f.keysPromise);
  const session = new f.Session();
  const init = new Uint8Array([1,2,3]);
  assert.equal(session.generateRequest('PRIVATE_INIT_TYPE',init),f.sessionPromise);
  assert.equal(session.update(new Uint8Array([4,5,6])),f.sessionPromise);
  await Promise.all([access,keys,f.sessionPromise]);
  await Promise.resolve(); await Promise.resolve();
  assert(f.messages.some(m => m.code==='emeAccessRequested' && m.eme.system===1 && m.eme.persistent===2));
  assert(f.messages.some(m => m.code==='emeAccessResolved' && m.eme.system===1));
  assert(f.messages.some(m => m.code==='emeSetKeysRequested' && m.eme.keys===2));
  assert(f.messages.some(m => m.code==='emeGenerateResolved'));
  assert(f.messages.some(m => m.code==='emeUpdateResolved'));

  f.performanceObserver.callback({getEntries:() => [
    {responseStatus:403,initiatorType:'video',name:'https://PRIVATE.invalid/movie.m3u8?token=SECRET',startTime:12.4},
    {responseStatus:500,initiatorType:'fetch',name:'https://PRIVATE.invalid/segment.ts?token=SECRET',startTime:30},
    {responseStatus:0,initiatorType:'video',name:'PRIVATE',startTime:0}
  ]});
  assert(f.messages.some(m => m.code==='httpResourceObserved' && m.http.class===4 && m.http.container===2 && m.http.at===12));
  assert(f.messages.some(m => m.code==='httpResourceObserved' && m.http.class===7 && m.http.container===5));
  assert(f.messages.some(m => m.code==='httpStatusUnobservable'));

  const serialized = JSON.stringify(f.messages);
  for (const secret of ['PRIVATE','SECRET','blob:','https:','avc1.42E01E','mp4a.40.2','com.apple.fps']) {
    assert(!serialized.includes(secret),'Raw site data must not reach native code: '+secret);
  }
  assert(f.messages.every(m => Object.keys(m).every(key => ['code','type','source','eme','http'].includes(key))));
  console.log('Source selection: MIME/container/codec enums, source schemes, MSE/MMS and HTTP categories; raw addresses/tokens redacted: PASS');
  console.log('API identity: canPlayType, createObjectURL, addSourceBuffer, EME access/setMediaKeys/session calls preserve receiver, args and returned values/Promises: PASS');

  const reason = {name:'NotSupportedError',message:'PRIVATE_SYNC_ERROR'};
  const failed = makeFixture({bufferError:reason});
  const instance = new failed.Managed();
  assert.throws(() => instance.addSourceBuffer(mime),error => error===reason);
  assert(failed.messages.some(m => m.code==='sourceBufferRejected' && m.type.result===1));
  assert(!JSON.stringify(failed.messages).includes('PRIVATE_SYNC_ERROR'));
  console.log('Synchronous source errors: original error identity preserved and native message remains allowlisted: PASS');

  const accessReason = {name:'NotSupportedError',message:'PRIVATE_ACCESS_REJECTION'};
  const keyReason = {name:'InvalidStateError',message:'PRIVATE_KEY_REJECTION'};
  const rejected = makeFixture({emeError:accessReason,keysError:keyReason});
  const rejectedAccess = rejected.navigator.requestMediaKeySystemAccess('com.widevine.alpha',[]);
  const rejectedKeys = rejected.media.setMediaKeys({secret:'PRIVATE_KEYS'});
  await assert.rejects(rejectedAccess,error => error===accessReason);
  await assert.rejects(rejectedKeys,error => error===keyReason);
  await Promise.resolve(); await Promise.resolve();
  assert(rejected.messages.some(m => m.code==='emeAccessRejected' && m.eme.system===2 && m.eme.error===1));
  assert(rejected.messages.some(m => m.code==='emeSetKeysRejected' && m.eme.error===5));
  assert(!JSON.stringify(rejected.messages).includes('PRIVATE_'));

  const frozen = makeFixture({freezeEME:true});
  const frozenOriginal = frozen.navigator.requestMediaKeySystemAccess;
  const frozenResult = frozen.navigator.requestMediaKeySystemAccess('org.w3.clearkey',[]);
  assert.equal(frozenResult,frozen.emePromise);
  assert.equal(frozen.navigator.requestMediaKeySystemAccess,frozenOriginal);
  assert(frozen.messages.some(m => m.code==='sourceInstrumentationPartial'));
  await frozenResult;
  console.log('Async EME errors and frozen APIs: original rejection/API preserved, fixed categories only, no secrets: PASS');
})().catch(error => { console.error(error); process.exit(1); });
