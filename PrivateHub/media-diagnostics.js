(() => {
  'use strict';
  const installed = Symbol.for('phplus.media-diagnostics.context');
  if (window[installed]) return;
  window[installed] = true;
  const emit = code => {
    try { window.webkit.messageHandlers.phplusMedia.postMessage({code}); } catch (_) {}
  };
  const known = new Set(['NotAllowedError','SecurityError','NotFoundError','NotReadableError','OverconstrainedError','AbortError','TypeError']);
  const reportContext = () => {
    emit('diagnosticInstalled');
    emit(window.isSecureContext ? 'secure' : 'insecure');
    emit(navigator.mediaDevices && typeof navigator.mediaDevices.getUserMedia === 'function' ? 'available' : 'unavailable');
    const policy = document.permissionsPolicy || document.featurePolicy;
    if (!policy || typeof policy.allowsFeature !== 'function') { emit('policyUnknown'); return; }
    try {
      emit(policy.allowsFeature('camera') ? 'policyCameraAllowed' : 'policyCameraDenied');
      if (!policy.allowsFeature('microphone')) emit('policyMicDenied');
      emit(policy.allowsFeature('autoplay') ? 'policyAutoplayAllowed' : 'policyAutoplayDenied');
      emit(policy.allowsFeature('encrypted-media') ? 'policyEncryptedAllowed' : 'policyEncryptedDenied');
      emit(policy.allowsFeature('fullscreen') ? 'policyFullscreenAllowed' : 'policyFullscreenDenied');
    } catch (_) { emit('policyUnknown'); }
  };
  reportContext();
  document.addEventListener('DOMContentLoaded', reportContext, {once: true});
  const errorCategory = error => {
    try { if (['TypeError','ReferenceError','SyntaxError','RangeError'].includes(error?.name)) emit('js'+error.name); } catch (_) {}
  };
  window.addEventListener('error', event => { emit('jsError'); errorCategory(event.error); });
  window.addEventListener('unhandledrejection', event => {
    emit('promiseError'); errorCategory(event.reason);
    // Fixed categories only; never read the message, stack, URL or media data.
    try {
      if (event.reason && event.reason.name === 'NotAllowedError') emit('playbackGestureDenied');
      if (event.reason && event.reason.name === 'NotSupportedError') emit('playbackPromiseUnsupported');
    } catch (_) {}
  });
  const media = navigator.mediaDevices;
  if (!media || typeof media.getUserMedia !== 'function') return;
  const original = media.getUserMedia;
  try {
    media.getUserMedia = function(...args) {
      emit('request');
      let promise;
      try { promise = Reflect.apply(original, this, args); }
      catch (error) { emit(known.has(error && error.name) ? error.name : 'otherMediaError'); throw error; }
      return promise.then(stream => { emit('success'); return stream; }, error => {
        emit(known.has(error && error.name) ? error.name : 'otherMediaError');
        throw error;
      });
    };
  } catch (_) { emit('instrumentationUnavailable'); }
})();

// Passive player diagnostics only: never read src, titles, URLs or media contents.
(() => {
  'use strict';
  const installed = Symbol.for('phplus.media-diagnostics.events');
  if (window[installed]) return;
  window[installed] = true;
  if (typeof document.querySelectorAll !== 'function') return;
  const seen = new WeakSet();
  const emit = (code, element) => {
    try {
      const message = {code};
      if (element) {
        message.snapshot = {
          ready: Number.isInteger(element.readyState) ? element.readyState : -1,
          network: Number.isInteger(element.networkState) ? element.networkState : -1,
          time: Number.isFinite(element.currentTime) ? element.currentTime : -1,
          paused: element.paused === true,
          muted: element.muted === true,
          ended: element.ended === true,
          inline: element.localName === 'video' ? element.playsInline === true : null,
          fullscreen: document.fullscreenElement === element || element.webkitDisplayingFullscreen === true,
          hidden: document.visibilityState === 'hidden',
          error: Number.isInteger(element.error?.code) ? element.error.code : 0
        };
      }
      window.webkit.messageHandlers.phplusMedia.postMessage(message);
    } catch (_) {}
  };
  const attach = node => {
    if (!node || typeof node.querySelectorAll !== 'function') return;
    const media = Array.from(node.querySelectorAll('video,audio'));
    if (node.matches && node.matches('video,audio')) media.push(node);
    for (const element of media) {
      if (seen.has(element)) continue;
      seen.add(element);
      for (const [name, code] of [['loadstart','playbackLoadStart'],['canplay','playbackCanPlay'],['play','playbackPlay'],['pause','playbackPause'],['loadedmetadata','playbackMetadata'],['emptied','playbackEmptied'],['encrypted','playbackEncrypted'],['waitingforkey','playbackWaitingForKey'],['durationchange','playbackDuration'],['seeking','playbackSeeking'],['seeked','playbackSeeked'],['ratechange','playbackRateChange'],['suspend','playbackSuspended']]) {
        element.addEventListener(name, () => emit(code, element));
      }
      let lastProgress = -1;
      element.addEventListener('timeupdate', () => {
        const time = Number.isFinite(element.currentTime) ? element.currentTime : -1;
        if (time >= 0 && Math.abs(time - lastProgress) >= 0.2) {
          lastProgress = time;
          emit('playbackTimeProgress', element);
        }
      });
      element.addEventListener('webkitpresentationmodechanged', () => emit(element.webkitDisplayingFullscreen === true ? 'playbackWebkitFullscreenEnter' : 'playbackWebkitFullscreenExit', element));
      element.addEventListener('playing', () => emit('playbackPlaying', element));
      element.addEventListener('waiting', () => emit('playbackWaiting', element));
      element.addEventListener('stalled', () => emit('playbackStalled', element));
      element.addEventListener('error', () => emit(({1:'playbackAborted',2:'playbackNetwork',3:'playbackDecode',4:'playbackUnsupported'})[element.error && element.error.code] || 'playbackUnknown', element));
    }
  };
  attach(document);
  document.addEventListener('fullscreenchange', () => emit(document.fullscreenElement ? 'playbackFullscreenEnter' : 'playbackFullscreenExit'));
  document.addEventListener('DOMContentLoaded', () => attach(document), {once:true});
  if (typeof MutationObserver !== 'undefined') new MutationObserver(records => {
    for (const record of records) for (const node of record.addedNodes) attach(node);
  }).observe(document, {childList:true,subtree:true});
})();

// Fixed allowlist classification only. Native receives no raw message, URL,
// source, stack, key, response body or credentials. No player/network wrapping.
(() => {
  'use strict';
  const installed=Symbol.for('phplus.media-diagnostics.details');
  if(window[installed])return;
  window[installed]=true;
  const emit=code=>{try {window.webkit.messageHandlers.phplusMedia.postMessage({code});}catch(_){}};
  const seen=new WeakSet();
  const detail=element=>{
    try {
      const message=element.error?.message;
      if(typeof message!=='string' || !message) {emit('mediaDetailEmpty');return;}
      if(message.length>4096) {emit('mediaDetailOmitted');return;}
      if(message==='Unsupported source type') {emit('mediaUnsupportedType');return;}
      const av=message.match(/\bAVFoundationErrorDomain(?:\s+Code=|\s*:\s*)(-118(?:50|48|35|33|31|29|28|21))\b/);
      if(av) {emit('mediaAV'+av[1].slice(1));return;}
      const net=message.match(/\bNSURLErrorDomain(?:\s+Code=|\s*:\s*)(-1009|-1001|-1200)\b/);
      if(net) {emit('mediaURL'+net[1].slice(1));return;}
      emit('mediaDetailOmitted');
    } catch(_) {emit('mediaDetailOmitted');}
  };
  const attach=node=>{
    if(!node || typeof node.querySelectorAll!=='function')return;
    const items=Array.from(node.querySelectorAll('video,audio'));
    if(node.matches?.('video,audio'))items.push(node);
    for(const element of items) {
      if(seen.has(element))continue;seen.add(element);
      element.addEventListener('error',()=>detail(element));
    }
  };
  if(typeof document.querySelectorAll!=='function')return;
  attach(document);
  document.addEventListener('DOMContentLoaded',()=>attach(document),{once:true});
  document.addEventListener('securitypolicyviolation',event=>{
    if(event.effectiveDirective==='media-src')emit('playerCSPMedia');
    if(event.effectiveDirective==='connect-src')emit('playerCSPConnect');
  });
  if(typeof MutationObserver!=='undefined')new MutationObserver(records=>{
    for(const record of records)for(const node of record.addedNodes)attach(node);
  }).observe(document,{childList:true,subtree:true});
})();


// Opt-in play Promise diagnostics only: preserve the original receiver,
// arguments, return value and rejection. Never start, pause or reload media.
(() => {
  'use strict';
  if (typeof HTMLMediaElement !== 'function') return;
  const marker = Symbol.for('phplus.media-diagnostics.play');
  if (window[marker]) return;
  const emit = code => { try { window.webkit.messageHandlers.phplusMedia.postMessage({code}); } catch (_) {} };
  const inspectOverlay = element => {
    try {
      if (!element || element.localName !== 'video' || typeof document.elementFromPoint !== 'function') return;
      const rect = element.getBoundingClientRect();
      if (!(rect.width > 0 && rect.height > 0)) return;
      const hit = document.elementFromPoint(rect.left + rect.width / 2, rect.top + rect.height / 2);
      const covered = !!hit && hit !== element && !element.contains(hit) && !hit.contains(element);
      emit(covered ? 'playbackOverlay' : 'playbackNoOverlay');
    } catch (_) {}
  };
  const reject = error => {
    emit('playbackPlayRejected');
    try {
      if (error?.name === 'NotAllowedError') emit('playbackGestureDenied');
      else if (error?.name === 'NotSupportedError') emit('playbackPromiseUnsupported');
      else if (error?.name === 'AbortError') emit('playbackPlayAbort');
    } catch (_) {}
  };
  const prototype = HTMLMediaElement.prototype;
  const original = prototype.play;
  if (typeof original !== 'function') return;
  const descriptor = Object.getOwnPropertyDescriptor(prototype, 'play');
  const instrumented = function(...args) {
    emit('playbackPlayCall');
    try { emit(navigator.userActivation?.isActive === true ? 'playbackPlayGesture' : 'playbackPlayNoGesture'); } catch (_) {}
    inspectOverlay(this);
    let result;
    try { result = Reflect.apply(original, this, args); }
    catch (error) { reject(error); throw error; }
    if (result && typeof result.then === 'function') {
      // Observe a separate branch, including rejections handled by the site.
      // The caller receives the exact original Promise, not a derived one.
      result.then(() => emit('playbackPlayResolved'), reject);
    }
    return result;
  };
  try {
    Object.defineProperty(prototype, 'play', {
      value: instrumented,
      writable: descriptor?.writable ?? true,
      enumerable: descriptor?.enumerable ?? false,
      configurable: descriptor?.configurable ?? true
    });
    Object.defineProperty(window, marker, {value:{original,instrumented}, configurable:true});
  } catch (_) {
    try { if (prototype.play === instrumented) Object.defineProperty(prototype, 'play', {...descriptor}); } catch (_) {}
  }
})();

// Opt-in source selection diagnostics. URLs, MIME strings, key systems and error
// messages are classified locally and reduced to fixed numeric enums before the
// native allowlist sees them. Wrapped APIs keep receiver, arguments and identity
// of returned values/Promises. No stream, response, key or license is read.
(() => {
  'use strict';
  const marker = Symbol.for('phplus.media-diagnostics.source-selection');
  if (window[marker]) return;
  Object.defineProperty(window, marker, {value:true, configurable:true});
  const post = (code, fields) => {
    try { window.webkit.messageHandlers.phplusMedia.postMessage({code, ...(fields || {})}); } catch (_) {}
  };
  const budgets = {type:96, source:96, eme:48, http:96};
  const limited = new Set();
  const emit = (code, group, fields) => {
    if (budgets[group] <= 0) {
      if (!limited.has(group)) { limited.add(group); post('sourceDiagnosticLimit'); }
      return;
    }
    budgets[group]--;
    post(code, fields);
  };
  const container = mime => {
    const value = typeof mime === 'string' ? mime.slice(0,2048).toLowerCase().split(';')[0].trim() : '';
    if (value === 'video/mp4' || value === 'audio/mp4' || value === 'application/mp4') return 1;
    if (['application/vnd.apple.mpegurl','application/x-mpegurl','audio/mpegurl','audio/x-mpegurl'].includes(value)) return 2;
    if (value === 'application/dash+xml') return 3;
    if (value === 'video/webm' || value === 'audio/webm') return 4;
    if (value === 'video/mp2t') return 5;
    if (value === 'video/ogg' || value === 'audio/ogg' || value === 'application/ogg') return 6;
    return value ? 7 : 0;
  };
  const classify = mime => {
    const value = typeof mime === 'string' ? mime.slice(0,2048).toLowerCase() : '';
    const codecs = value.includes('codecs=') ? value.slice(value.indexOf('codecs=') + 7) : '';
    let video = 0, audio = 0;
    if (/(?:avc1|avc3|h264)/.test(codecs)) video |= 1;
    if (/(?:hvc1|hev1|hevc|h265)/.test(codecs)) video |= 2;
    if (/(?:^|[\s,"'])vp8(?:$|[\s,"'])/.test(codecs)) video |= 4;
    if (/(?:vp09|vp9)/.test(codecs)) video |= 8;
    if (/(?:av01|av1)/.test(codecs)) video |= 16;
    if (/(?:mp4a\.40|mp4a|aac)/.test(codecs)) audio |= 1;
    if (/(?:mp3|mpeg)/.test(codecs)) audio |= 2;
    if (/opus/.test(codecs)) audio |= 4;
    if (/vorbis/.test(codecs)) audio |= 8;
    if (/(?:ac-3|ac3)/.test(codecs)) audio |= 16;
    if (/(?:ec-3|ec3)/.test(codecs)) audio |= 32;
    if (/flac/.test(codecs)) audio |= 64;
    if (codecs) {
      const tokens = codecs.replace(/^["']|["'].*$/g,'').split(',').map(x=>x.trim()).filter(Boolean);
      for (const token of tokens) {
        if (/^(?:avc1|avc3|hvc1|hev1|vp8|vp09|vp9|av01)/.test(token)) continue;
        if (/^(?:mp4a|mp3|opus|vorbis|ac-3|ec-3|flac)/.test(token)) continue;
        if (/^(?:h264|hevc|h265|av1|aac|ac3|ec3)/.test(token)) continue;
        // Unknown codec tokens are counted but never exported verbatim.
        if (/^(?:mp4a\.)/.test(token)) audio |= 128; else video |= 32;
      }
    }
    return {container:container(value), video, audio};
  };
  const typeFields = (api, mime, result) => ({type:{api, ...classify(mime), result}});
  const emitType = (code, api, mime, result) => emit(code, 'type', typeFields(api,mime,result));
  const formatFromAddress = value => {
    // The address is read only for local suffix classification and is never sent.
    if (typeof value !== 'string') return 0;
    const text = value.slice(0,4096).toLowerCase();
    if (/\.m3u8(?:$|[?#])/.test(text)) return 2;
    if (/\.mpd(?:$|[?#])/.test(text)) return 3;
    if (/\.mp4(?:$|[?#])/.test(text)) return 1;
    if (/\.webm(?:$|[?#])/.test(text)) return 4;
    if (/\.ts(?:$|[?#])/.test(text)) return 5;
    return 0;
  };
  const sourceFields = (scheme, format=0) => ({source:{scheme, container:format}});
  const inspectSource = element => {
    try {
      let value = element.currentSrc || element.src || '';
      if (!value && element.srcObject) {
        const isStream = typeof MediaStream === 'function' && element.srcObject instanceof MediaStream;
        emit(isStream ? 'sourceMediaStream' : 'sourceSelected', 'source', sourceFields(isStream ? 6 : 8));
        return;
      }
      if (typeof value !== 'string' || !value) { emit('sourceEmpty', 'source', sourceFields(1)); return; }
      const lower = value.slice(0,64).toLowerCase();
      const scheme = lower.startsWith('https:') ? 2 : lower.startsWith('http:') ? 3 : lower.startsWith('blob:') ? 4 : lower.startsWith('data:') ? 5 : lower.startsWith('filesystem:') ? 7 : 8;
      emit('sourceSelected', 'source', sourceFields(scheme,scheme === 5 ? 0 : formatFromAddress(value)));
    } catch (_) { emit('sourceUnobservable', 'source'); }
  };
  const seenMedia = new WeakSet();
  const attachMedia = node => {
    if (!node || typeof node.querySelectorAll !== 'function') return;
    const items = Array.from(node.querySelectorAll('video,audio'));
    if (node.matches?.('video,audio')) items.push(node);
    for (const element of items) {
      if (seenMedia.has(element)) continue;
      seenMedia.add(element);
      for (const name of ['loadstart','error']) element.addEventListener(name, () => inspectSource(element));
      try {
        for (const source of Array.from(element.querySelectorAll('source')).slice(0,16)) {
          emitType('sourceDeclaredType',0,source.getAttribute('type') || '',0);
        }
      } catch (_) {}
      inspectSource(element);
    }
  };
  if (typeof document.querySelectorAll === 'function') {
    attachMedia(document);
    document.addEventListener('DOMContentLoaded', () => attachMedia(document), {once:true});
    if (typeof MutationObserver !== 'undefined') new MutationObserver(records => {
      for (const record of records) for (const node of record.addedNodes) attachMedia(node);
    }).observe(document,{childList:true,subtree:true});
  }

  const defineWrapper = (target, name, factory) => {
    try {
      const original = target[name];
      if (typeof original !== 'function') return null;
      const descriptor = Object.getOwnPropertyDescriptor(target,name);
      const wrapped = factory(original);
      const attributes = descriptor ? {...descriptor,value:wrapped} : {value:wrapped,writable:true,enumerable:false,configurable:true};
      Object.defineProperty(target,name,attributes);
      return original;
    } catch (_) { post('sourceInstrumentationPartial'); return null; }
  };
  const resultForCanPlay = value => value === 'probably' ? 3 : value === 'maybe' ? 2 : 1;
  let originalCanPlay = null;
  if (typeof HTMLMediaElement === 'function') {
    originalCanPlay = defineWrapper(HTMLMediaElement.prototype,'canPlayType', original => function(...args) {
      const result = Reflect.apply(original,this,args);
      emitType('formatSiteCheck',1,args[0],resultForCanPlay(result));
      return result;
    });
  }
  const originalTypeSupport = {};
  for (const [name,api] of [['MediaSource',2],['ManagedMediaSource',3]]) {
    const ctor = window[name];
    if (typeof ctor !== 'function') { post(api === 2 ? 'mseApiAbsent' : 'mmsApiAbsent'); continue; }
    originalTypeSupport[api] = typeof ctor.isTypeSupported === 'function' ? ctor.isTypeSupported : null;
    defineWrapper(ctor,'isTypeSupported',original => function(...args) {
      const result = Reflect.apply(original,this,args);
      emitType('formatSiteCheck',api,args[0],result === true ? 2 : 1);
      return result;
    });
  }

  // Fixed local capability checks use only constants compiled into phplus.
  // They do not ask the service for a stream and do not select a source.
  try {
    const samples = [
      'application/vnd.apple.mpegurl; codecs="avc1.42E01E, mp4a.40.2"',
      'video/mp4; codecs="avc1.42E01E, mp4a.40.2"',
      'video/mp4; codecs="hvc1.1.6.L93.B0, mp4a.40.2"',
      'video/webm; codecs="vp09.00.10.08, opus"',
      'application/dash+xml'
    ];
    const element = document.createElement('video');
    if (originalCanPlay) for (const sample of samples) {
      try { emitType('formatCapability',1,sample,resultForCanPlay(Reflect.apply(originalCanPlay,element,[sample]))); }
      catch (_) { emit('formatCheckUnavailable','type'); }
    }
    for (const [name,api] of [['MediaSource',2],['ManagedMediaSource',3]]) {
      const ctor = window[name];
      if (typeof originalTypeSupport[api] !== 'function') continue;
      for (const sample of samples.slice(0,4)) {
        try { emitType('formatCapability',api,sample,Reflect.apply(originalTypeSupport[api],ctor,[sample]) === true ? 2 : 1); }
        catch (_) { emit('formatCheckUnavailable','type'); }
      }
    }
  } catch (_) { post('sourceInstrumentationPartial'); }

  const attachedSources = new WeakSet();
  const watchSource = (object, scheme) => {
    if (!object || (typeof object !== 'object' && typeof object !== 'function') || attachedSources.has(object)) return;
    attachedSources.add(object);
    for (const [event,code] of [['sourceopen','mseSourceOpen'],['sourceclose','mseSourceClosed'],['sourceended','mseSourceEnded']]) {
      try { object.addEventListener(event,() => emit(code,'source',sourceFields(scheme))); } catch (_) {}
    }
  };
  if (window.URL && typeof window.URL.createObjectURL === 'function') {
    defineWrapper(window.URL,'createObjectURL',original => function(...args) {
      const result = Reflect.apply(original,this,args);
      let scheme = 11, mime = '';
      try {
        if (typeof MediaSource === 'function' && args[0] instanceof MediaSource) scheme = 9;
        else if (typeof ManagedMediaSource === 'function' && args[0] instanceof ManagedMediaSource) scheme = 10;
        else if (typeof args[0]?.type === 'string') mime = args[0].type;
      } catch (_) {}
      emit(scheme === 11 ? 'sourceBlobCreated' : 'sourceObjectCreated','source',{...sourceFields(scheme,container(mime)),...typeFields(0,mime,0)});
      if (scheme === 9 || scheme === 10) watchSource(args[0],scheme);
      return result;
    });
  }
  for (const [name,api,scheme] of [['MediaSource',4,9],['ManagedMediaSource',5,10]]) {
    const ctor = window[name];
    if (typeof ctor !== 'function') continue;
    defineWrapper(ctor.prototype,'addSourceBuffer',original => function(...args) {
      try {
        const result = Reflect.apply(original,this,args);
        emit('sourceBufferAdded','source',typeFields(api,args[0],2));
        return result;
      } catch (error) {
        emit('sourceBufferRejected','source',typeFields(api,args[0],1));
        throw error;
      }
    });
  }

  const keySystem = value => {
    if (typeof value !== 'string') return 4;
    const system = value.slice(0,128).toLowerCase();
    if (system.startsWith('com.apple.fps')) return 1;
    if (system === 'com.widevine.alpha') return 2;
    if (system === 'org.w3.clearkey') return 3;
    return 4;
  };
  const emeError = error => {
    try { return ({NotSupportedError:1,NotAllowedError:2,AbortError:3,TypeError:4,InvalidStateError:5,QuotaExceededError:6})[error?.name] || 7; }
    catch (_) { return 7; }
  };
  const emeFields = (system=0,error=0,persistent=0,keys=0) => ({eme:{system,error,persistent,keys}});
  if (typeof navigator !== 'undefined' && typeof navigator.requestMediaKeySystemAccess === 'function') {
    defineWrapper(navigator,'requestMediaKeySystemAccess',original => function(...args) {
      const system = keySystem(args[0]);
      let persistent = 0;
      try { persistent = Array.isArray(args[1]) && args[1].some(config => Array.isArray(config?.sessionTypes) && config.sessionTypes.includes('persistent-license')) ? 2 : 1; }
      catch (_) {}
      let result;
      try { result = Reflect.apply(original,this,args); }
      catch (error) { emit('emeAccessRejected','eme',emeFields(system,emeError(error),persistent)); throw error; }
      emit('emeAccessRequested','eme',emeFields(system,0,persistent));
      if (result && typeof result.then === 'function') result.then(
        () => emit('emeAccessResolved','eme',emeFields(system,0,persistent)),
        error => emit('emeAccessRejected','eme',emeFields(system,emeError(error),persistent))
      );
      return result;
    });
  } else post('emeApiAbsent');
  if (typeof HTMLMediaElement === 'function') {
    defineWrapper(HTMLMediaElement.prototype,'setMediaKeys',original => function(...args) {
      let result;
      try { result = Reflect.apply(original,this,args); }
      catch (error) { emit('emeSetKeysRejected','eme',emeFields(0,emeError(error),0,args[0] === null ? 1 : 2)); throw error; }
      const keys = args[0] === null ? 1 : 2;
      emit('emeSetKeysRequested','eme',emeFields(0,0,0,keys));
      if (result && typeof result.then === 'function') result.then(
        () => emit('emeSetKeysResolved','eme',emeFields(0,0,0,keys)),
        error => emit('emeSetKeysRejected','eme',emeFields(0,emeError(error),0,keys))
      );
      return result;
    });
  }
  if (typeof MediaKeySession === 'function') {
    for (const [name,call,ok,fail] of [
      ['generateRequest','emeGenerateRequested','emeGenerateResolved','emeGenerateRejected'],
      ['update','emeUpdateRequested','emeUpdateResolved','emeUpdateRejected']
    ]) {
      defineWrapper(MediaKeySession.prototype,name,original => function(...args) {
        let result;
        try { result = Reflect.apply(original,this,args); }
        catch (error) { emit(fail,'eme',emeFields(0,emeError(error))); throw error; }
        emit(call,'eme',emeFields());
        if (result && typeof result.then === 'function') result.then(
          () => emit(ok,'eme',emeFields()),
          error => emit(fail,'eme',emeFields(0,emeError(error)))
        );
        return result;
      });
    }
  }

  const httpClass = status => status >= 200 && status <= 299 ? 1 : status >= 300 && status <= 399 ? 2 : status === 401 ? 3 : status === 403 ? 4 : status === 404 ? 5 : status >= 400 && status <= 499 ? 6 : status >= 500 && status <= 599 ? 7 : 8;
  const initiator = value => ({video:1,audio:2,fetch:3,xmlhttprequest:4,script:5})[value] || 6;
  let statusUnavailable = false;
  const resource = entry => {
    try {
      const status = entry.responseStatus;
      if (!Number.isInteger(status) || status < 100 || status > 599) {
        if (!statusUnavailable) { statusUnavailable = true; emit('httpStatusUnobservable','http'); }
        return;
      }
      emit('httpResourceObserved','http',{http:{class:httpClass(status),initiator:initiator(entry.initiatorType),container:formatFromAddress(entry.name),at:Number.isFinite(entry.startTime) ? Math.max(0,Math.min(86400000,Math.round(entry.startTime))) : 0}});
    } catch (_) {}
  };
  if (typeof PerformanceObserver === 'function') {
    try {
      const observer = new PerformanceObserver(list => {
        try { for (const entry of list.getEntries()) resource(entry); } catch (_) {}
      });
      try { observer.observe({type:'resource',buffered:true}); }
      catch (_) { observer.observe({entryTypes:['resource']}); }
    } catch (_) { post('httpTimingUnobservable'); }
  } else post('httpTimingUnobservable');
})();
