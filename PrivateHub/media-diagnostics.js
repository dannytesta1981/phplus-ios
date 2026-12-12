(() => {
  'use strict';
  const emit = code => {
    try { window.webkit.messageHandlers.phplusMedia.postMessage({code}); } catch (_) {}
  };
  const known = new Set(['NotAllowedError','SecurityError','NotFoundError','NotReadableError','OverconstrainedError','AbortError','TypeError']);
  const reportContext = () => {
    emit(window.isSecureContext ? 'secure' : 'insecure');
    emit(navigator.mediaDevices && typeof navigator.mediaDevices.getUserMedia === 'function' ? 'available' : 'unavailable');
    const policy = document.permissionsPolicy || document.featurePolicy;
    if (!policy || typeof policy.allowsFeature !== 'function') { emit('policyUnknown'); return; }
    try {
      emit(policy.allowsFeature('camera') ? 'policyCameraAllowed' : 'policyCameraDenied');
      if (!policy.allowsFeature('microphone')) emit('policyMicDenied');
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
  if (typeof document.querySelectorAll !== 'function') return;
  const seen = new WeakSet();
  const emit = code => { try { window.webkit.messageHandlers.phplusMedia.postMessage({code}); } catch (_) {} };
  const attach = node => {
    if (!node || typeof node.querySelectorAll !== 'function') return;
    const media = Array.from(node.querySelectorAll('video,audio'));
    if (node.matches && node.matches('video,audio')) media.push(node);
    for (const element of media) {
      if (seen.has(element)) continue;
      seen.add(element);
      for (const [name, code] of [['play','playbackPlay'],['pause','playbackPause'],['loadedmetadata','playbackMetadata'],['emptied','playbackEmptied'],['encrypted','playbackEncrypted'],['waitingforkey','playbackWaitingForKey']]) {
        element.addEventListener(name, () => emit(code));
      }
      element.addEventListener('playing', () => emit('playbackPlaying'));
      element.addEventListener('waiting', () => emit('playbackWaiting'));
      element.addEventListener('stalled', () => emit('playbackStalled'));
      element.addEventListener('error', () => emit(({1:'playbackAborted',2:'playbackNetwork',3:'playbackDecode',4:'playbackUnsupported'})[element.error && element.error.code] || 'playbackUnknown'));
    }
  };
  attach(document);
  document.addEventListener('DOMContentLoaded', () => attach(document), {once:true});
  if (typeof MutationObserver !== 'undefined') new MutationObserver(records => {
    for (const record of records) for (const node of record.addedNodes) attach(node);
  }).observe(document, {childList:true,subtree:true});
})();

// Fixed allowlist classification only. Native receives no raw message, URL,
// source, stack, key, response body or credentials. No player/network wrapping.
(() => {
  'use strict';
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
