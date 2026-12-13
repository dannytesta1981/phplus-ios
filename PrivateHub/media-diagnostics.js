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
