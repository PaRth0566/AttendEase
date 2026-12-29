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
  let slowSamples = 0;
  let restored = false;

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
      // Changing tier redraws every pane, which people see, so one page being
      // built is not enough: only a steady low rate or two bad samples are. A
      // device that slows down again after a second chance stays as it is.
      if (cadence > 22 || missedFrames >= 5) {
        smoothSamples = 0;
        if (cadence > 22 || ++slowSamples >= 2) slowRendering = true;
        else nextSample = performance.now() + 600;
      } else {
        slowSamples = 0;
        if (slowRendering && !restored && ++smoothSamples >= 2) {
          slowRendering = false;
          restored = true;
        }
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

  // While the browser holds a picture of the old theme it runs no animation
  // frames, and the planner draws in nothing else. Until the new theme is drawn
  // its frames, including one already asked for, come from a timer instead.
  let holding = 0;
  let hurried;
  const waitingFrames = new Map();
  let runningDue;

  function hurryFrames() {
    hurried ??= setTimeout(() => {
      hurried = undefined;
      const due = [...waitingFrames];
      waitingFrames.clear();
      const active = new Set(due.map(([id]) => id));
      runningDue = active;
      try {
        for (const [id, { cancel, callback }] of due) {
          if (!active.delete(id)) continue;
          cancel(id);
          try {
            callback(performance.now());
          } catch (error) {
            window.reportError?.(error);
          }
        }
      } finally {
        runningDue = undefined;
      }
    }, 0);
  }

  function shareFrames() {
    const request = window.requestAnimationFrame?.bind(window);
    const cancel = window.cancelAnimationFrame?.bind(window);
    if (!request || !cancel) return;
    window.requestAnimationFrame = callback => {
      const id = request(time => {
        if (waitingFrames.delete(id)) callback(time);
      });
      waitingFrames.set(id, { cancel, callback });
      if (holding) hurryFrames();
      return id;
    };
    window.cancelAnimationFrame = id => {
      waitingFrames.delete(id);
      runningDue?.delete(id);
      cancel(id);
    };
  }

  // The planner's theme switch. False where the theme should simply change.
  window.attendEaseRevealView = (rect, update) => window.attendEaseReveal?.(rect, async () => {
    // Counted: a second tap can start its change before the first has ended.
    holding++;
    if (waitingFrames.size) hurryFrames();
    try {
      await update();
    } finally {
      if (--holding === 0 && hurried !== undefined) {
        clearTimeout(hurried);
        hurried = undefined;
      }
    }
  }) ?? false;

  // The planner has just changed theme. The frames that redraw it say nothing
  // about how fast the device is.
  window.addEventListener('attendease-mode', () => {
    if (!firstFrame) return;
    if (frameSample !== undefined) cancelAnimationFrame(frameSample);
    frameSample = undefined;
    nextSample = performance.now() + 2500;
  });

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

  // Flutter only reports its first picture along with a second one, a good
  // tenth of a second later. Where pictures arrive on a plain canvas the first
  // is seen here, and Flutter's own report changes nothing after that.
  let pictured = false;
  function watchFirstPicture(context) {
    const show = context.transferFromImageBitmap;
    if (pictured || typeof show !== 'function') return;
    context.transferFromImageBitmap = function (picture) {
      const real = picture?.width > 1 && picture.height > 1;
      show.call(this, picture);
      if (pictured || !real) return;
      pictured = true;
      delete context.transferFromImageBitmap;
      // Before the browser paints, so the picture and the loader change places
      // together, and once every canvas of this frame has its own.
      Promise.resolve().then(() => window.dispatchEvent(new Event('attendease-view-ready')));
    };
  }

  if (!window.attendEaseRendererConfig.canvasKitForceCpuOnly) {
    // CanvasKit can use an OffscreenCanvas, whose loss events never reach
    // document or window. Listen on each WebGL canvas as it is created.
    for (const Canvas of [window.HTMLCanvasElement, window.OffscreenCanvas]) {
      if (!Canvas) continue;
      const getContext = Canvas.prototype.getContext;
      Canvas.prototype.getContext = function (type, ...args) {
        const context = getContext.call(this, type, ...args);
        if (context && type === 'bitmaprenderer') watchFirstPicture(context);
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
    shareFrames();
    window.addEventListener('error', scriptFailed, true);
    const script = document.createElement('script');
    script.src = `${build}flutter_bootstrap.js`;
    script.onerror = bootFailed;
    document.head.append(script);
    waitForFirstFrame();
  };
  if (!('landing' in effects)) window.attendEaseBoot();
})();
