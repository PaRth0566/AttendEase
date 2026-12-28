(() => {
  const loader = document.getElementById('startup-loader');
  const fallback = document.getElementById('startup-error');
  const message = document.getElementById('startup-message');
  const softwareKey = 'attendease.canvasKitSoftware';
  let started = false;
  let firstFrame = false;
  let suspended = false;
  const inactive = () => suspended || document.hidden;
  // Fixed event names only. No route, account, report or error payloads.
  const mark = window.attendEaseMark = phase => {
    try { performance.mark('attendease-' + phase); } catch { /* optional */ }
  };
  let graphicsLost = false;
  let startupTimer;
  let recoveryTimer;

  function usingSoftware() {
    try {
      return sessionStorage.getItem(softwareKey) === '1';
    } catch {
      return false;
    }
  }

  const software = usingSoftware();
  const build = window.attendEaseBuild || '';
  window.attendEaseRendererConfig = {
    entrypointBaseUrl: new URL(build, document.baseURI).href,
    assetBase: new URL(build, document.baseURI).href,
    canvasKitBaseUrl: new URL(`${build}canvaskit/`, document.baseURI).href,
    ...(software && { renderer: 'canvaskit', canvasKitForceCpuOnly: true }),
  };

  const reducedMotion = window.matchMedia('(prefers-reduced-motion: reduce)');
  const reducedTransparency = window.matchMedia('(prefers-reduced-transparency: reduce)');
  const modestDevice = software ||
    (navigator.deviceMemory > 0 && navigator.deviceMemory <= 4) ||
    (navigator.hardwareConcurrency > 0 && navigator.hardwareConcurrency <= 4);
  const effects = document.documentElement.dataset;
  let frameSample;
  let nextSample = 0;
  let slowRendering = false;
  let smoothSamples = 0;

  function preferLightweight() {
    return modestDevice || reducedMotion.matches || reducedTransparency.matches;
  }

  function updateEffects() {
    const next = preferLightweight() || slowRendering
      ? 'lightweight'
      : 'full';
    if (effects.attendeaseEffects === next) return;
    effects.attendeaseEffects = next;
    window.dispatchEvent(new Event('attendease-effects-changed'));
  }

  // A short visible-tab sample captures the cadence the browser can actually
  // deliver, including OS/browser throttling and dropped frames. Sample only
  // after paint, on resume, or during interaction, with no idle frame loop.
  function sampleFrames() {
    if (!firstFrame || inactive() || graphicsLost ||
        preferLightweight() || frameSample !== undefined ||
        performance.now() < nextSample) return;
    const intervals = [];
    let previous;

    function measure(now) {
      if (previous !== undefined) intervals.push(now - previous);
      previous = now;
      if (intervals.length < 20) {
        frameSample = requestAnimationFrame(measure);
        return;
      }
      frameSample = undefined;
      nextSample = performance.now() + 3000;
      intervals.sort((a, b) => a - b);
      const cadence = intervals[4];
      const missedFrames = intervals.filter(ms => ms > cadence * 1.65).length;
      if (cadence > 22 || missedFrames >= 5) {
        slowRendering = true;
        smoothSamples = 0;
      } else if (slowRendering && ++smoothSamples >= 2) {
        slowRendering = false;
      }
      updateEffects();
    }

    frameSample = requestAnimationFrame(measure);
  }

  function resetFrameSample() {
    if (frameSample !== undefined) cancelAnimationFrame(frameSample);
    frameSample = undefined;
    nextSample = 0;
    sampleFrames();
  }

  updateEffects();
  for (const preference of [reducedMotion, reducedTransparency]) {
    preference.addEventListener('change', () => {
      updateEffects();
      resetFrameSample();
    });
  }
  for (const event of ['pointerdown', 'wheel', 'resize']) {
    window.addEventListener(event, sampleFrames, { passive: true });
  }

  function showRetry(text) {
    message.textContent = text;
    loader.hidden = true;
    fallback.hidden = false;
  }

  function bootFailed() {
    if (!started || firstFrame || graphicsLost) return;
    mark('boot-failed');
    clearTimeout(startupTimer);
    showRetry('AttendEase couldn’t load. Check your connection and try again.');
  }

  window.addEventListener('attendease-boot-failed', bootFailed);

  // With Flutter's callback loader, main.dart.js is an injected script whose
  // network errors do not reject loader.load(). Ignore unrelated page assets.
  const entrypoint = new URL('main.dart.js', window.attendEaseRendererConfig.entrypointBaseUrl).href;
  function scriptFailed(event) {
    if (event.target?.tagName === 'SCRIPT' && event.target.src === entrypoint) bootFailed();
  }

  function waitForFirstFrame() {
    clearTimeout(startupTimer);
    if (started && !firstFrame && !graphicsLost && !inactive() && fallback.hidden) {
      startupTimer = setTimeout(() => {
        mark('startup-timeout');
        showRetry('AttendEase is taking longer than expected to open.');
      }, 20000);
    }
  }

  function recoverGraphics() {
    if (inactive() || recoveryTimer !== undefined || !fallback.hidden) return;
    try {
      sessionStorage.setItem(softwareKey, '1');
    } catch {
      showRetry('AttendEase couldn’t restore the display. Try opening it again.');
      return;
    }
    // Let the browser paint the recovery screen before reloading this route.
    recoveryTimer = setTimeout(() => {
      recoveryTimer = undefined;
      if (!inactive()) location.reload();
    }, 100);
  }

  function handleContextLoss(event) {
    // Ignore the small contexts Flutter uses to probe browser capabilities.
    const canvas = event.currentTarget;
    if (graphicsLost || (canvas.width <= 1 && canvas.height <= 1)) return;
    graphicsLost = true;
    resetFrameSample();
    clearTimeout(startupTimer);
    fallback.hidden = true;
    loader.setAttribute('aria-label', 'Restoring AttendEase');
    loader.hidden = false;
    recoverGraphics();
  }

  if (!window.attendEaseRendererConfig.canvasKitForceCpuOnly) {
    // CanvasKit can use an OffscreenCanvas, whose loss events never reach
    // document or window. Listen on each WebGL canvas as it is created.
    for (const Canvas of [window.HTMLCanvasElement, window.OffscreenCanvas]) {
      if (!Canvas) continue;
      const getContext = Canvas.prototype.getContext;
      Canvas.prototype.getContext = function (type, ...args) {
        const context = getContext.call(this, type, ...args);
        if (context && (type === 'webgl' || type === 'webgl2' || type === 'experimental-webgl')) {
          this.addEventListener('webglcontextlost', handleContextLoss, true);
        }
        return context;
      };
    }
  }

  function resumeView() {
    if (inactive()) return;
    if (graphicsLost) {
      recoverGraphics();
    } else if (firstFrame) {
      window.dispatchEvent(new Event('attendease-view-restored'));
    }
  }

  document.getElementById('startup-retry').addEventListener('click', () => location.reload());
  function refreshLifecycle() {
    waitForFirstFrame();
    resumeView();
    resetFrameSample();
  }

  document.addEventListener('visibilitychange', refreshLifecycle);
  window.addEventListener('pagehide', () => {
    suspended = true;
    clearTimeout(recoveryTimer);
    recoveryTimer = undefined;
    refreshLifecycle();
  });
  window.addEventListener('pageshow', (event) => {
    if (!event.persisted) return;
    suspended = false;
    refreshLifecycle();
  });
  window.addEventListener('attendease-view-ready', () => {
    firstFrame = true;
    window.removeEventListener('error', scriptFailed, true);
    clearTimeout(startupTimer);
    if (!graphicsLost) {
      loader.hidden = true;
      fallback.hidden = true;
      mark('view-ready');
      sampleFrames();
    }
  }, { once: true });

  // A new visitor reads the landing page first, which starts the app when they
  // need it. Everyone else gets it straight away.
  window.attendEaseBoot = () => {
    if (started) return;
    started = true;
    mark('boot');
    window.addEventListener('error', scriptFailed, true);
    const script = document.createElement('script');
    script.src = `${build}flutter_bootstrap.js`;
    script.onerror = bootFailed;
    document.head.append(script);
    waitForFirstFrame();
  };
  if (!('landing' in effects)) window.attendEaseBoot();
})();
