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
  window.addEventListener('error', () => emit('jsError'));
  window.addEventListener('unhandledrejection', event => {
    emit('promiseError');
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
