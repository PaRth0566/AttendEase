(() => {
  const loader = document.getElementById('startup-loader');
  const fallback = document.getElementById('startup-error');
  const message = document.getElementById('startup-message');
  const softwareKey = 'attendease.canvasKitSoftware';
  let firstFrame = false;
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

  window.attendEaseRendererConfig = usingSoftware()
    ? { renderer: 'canvaskit', canvasKitForceCpuOnly: true }
    : {};

  function showRetry(text) {
    message.textContent = text;
    loader.hidden = true;
    fallback.hidden = false;
  }

  function waitForFirstFrame() {
    clearTimeout(startupTimer);
    if (!firstFrame && !graphicsLost && !document.hidden && fallback.hidden) {
      startupTimer = setTimeout(() => {
        showRetry('AttendEase is taking longer than expected to open.');
      }, 20000);
    }
  }

  function recoverGraphics() {
    if (document.hidden || recoveryTimer !== undefined || !fallback.hidden) return;
    try {
      sessionStorage.setItem(softwareKey, '1');
    } catch {
      showRetry('AttendEase couldn’t restore the display. Try opening it again.');
      return;
    }
    // Let the browser paint the recovery screen before reloading this route.
    recoveryTimer = setTimeout(() => {
      recoveryTimer = undefined;
      if (!document.hidden) location.reload();
    }, 100);
  }

  function handleContextLoss(event) {
    // Ignore the small contexts Flutter uses to probe browser capabilities.
    const canvas = event.currentTarget;
    if (graphicsLost || (canvas.width <= 1 && canvas.height <= 1)) return;
    graphicsLost = true;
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
    if (document.hidden) return;
    if (graphicsLost) {
      recoverGraphics();
    } else if (firstFrame) {
      window.dispatchEvent(new Event('attendease-view-restored'));
    }
  }

  document.getElementById('startup-retry').addEventListener('click', () => location.reload());
  document.addEventListener('visibilitychange', () => {
    waitForFirstFrame();
    resumeView();
  });
  window.addEventListener('pageshow', (event) => {
    if (event.persisted) resumeView();
  });
  window.addEventListener('attendease-view-ready', () => {
    firstFrame = true;
    clearTimeout(startupTimer);
    if (!graphicsLost) {
      loader.hidden = true;
      fallback.hidden = true;
    }
  }, { once: true });
  waitForFirstFrame();
})();
