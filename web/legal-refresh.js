(() => {
  // Standalone legal pages do not load the planner's startup script.
  const { deviceMemory, hardwareConcurrency } = navigator;
  const modest = (deviceMemory > 0 && deviceMemory <= 4) ||
    (hardwareConcurrency > 0 && hardwareConcurrency <= 4);
  const reduced = window.matchMedia(
    '(prefers-reduced-motion: reduce), (prefers-reduced-transparency: reduce)'
  );
  function updateEffects() {
    document.documentElement.dataset.attendeaseEffects =
      modest || reduced.matches ? 'lightweight' : 'full';
  }
  updateEffects();
  reduced.addEventListener('change', updateEffects);

  const phone = window.matchMedia('(max-width: 767px)');
  const threshold = 96;
  let indicator;

  let start;
  let distance = 0;
  let refreshing = false;
  let reloadTimer;
  let attached = false;

  function ensureIndicator() {
    if (!indicator) {
      indicator = document.createElement('div');
      indicator.className = 'legal-refresh';
      indicator.setAttribute('aria-hidden', 'true');
    }
    if (!indicator.parentNode) document.body.append(indicator);
    return indicator;
  }

  function cancel() {
    start = null;
    distance = 0;
    if (!indicator) return;
    indicator.classList.remove('is-pulling');
    indicator.style.removeProperty('--pull-offset');
    indicator.style.removeProperty('--pull-angle');
  }

  function reset() {
    clearTimeout(reloadTimer);
    reloadTimer = undefined;
    refreshing = false;
    indicator?.classList.remove('is-refreshing');
    cancel();
  }

  function onTouchStart(event) {
    if (refreshing) return;
    cancel();
    const scale = window.visualViewport?.scale ?? 1;
    if (phone.matches && window.scrollY <= 0 && scale <= 1.01 && event.touches.length === 1) {
      const { clientX: x, clientY: y } = event.touches[0];
      start = { x, y };
    }
  }

  function onTouchMove(event) {
    if (!start || refreshing) return;
    const scale = window.visualViewport?.scale ?? 1;
    if (window.scrollY > 0 || scale > 1.01 || event.touches.length !== 1) {
      cancel();
      return;
    }
    const touch = event.touches[0];
    const dx = Math.abs(touch.clientX - start.x);
    const dy = touch.clientY - start.y;
    if (dy < -8 || (dx > 12 && dx > dy)) {
      cancel();
      return;
    }
    distance = dy;
    if (dy <= 12) {
      indicator?.classList.remove('is-pulling');
      return;
    }
    if (event.cancelable) event.preventDefault();
    const el = ensureIndicator();
    const progress = Math.min(1, distance / threshold);
    el.style.setProperty('--pull-offset', `${-24 + 76 * progress}px`);
    el.style.setProperty('--pull-angle', `${360 * progress}deg`);
    el.classList.add('is-pulling');
  }

  function onTouchEnd() {
    if (!start || refreshing) return;
    if (distance < threshold) {
      cancel();
      return;
    }
    refreshing = true;
    start = null;
    ensureIndicator().classList.add('is-refreshing');
    reloadTimer = window.setTimeout(() => window.location.reload(), 140);
  }

  function syncListeners() {
    const active = phone.matches;
    document.documentElement.classList.toggle('has-pull-refresh', active);
    if (active && !attached) {
      ensureIndicator();
      document.addEventListener('touchstart', onTouchStart, { passive: true });
      document.addEventListener('touchmove', onTouchMove, { passive: false });
      document.addEventListener('touchend', onTouchEnd, { passive: true });
      document.addEventListener('touchcancel', cancel, { passive: true });
      attached = true;
    } else if (!active && attached) {
      document.removeEventListener('touchstart', onTouchStart);
      document.removeEventListener('touchmove', onTouchMove);
      document.removeEventListener('touchend', onTouchEnd);
      document.removeEventListener('touchcancel', cancel);
      attached = false;
      reset();
      indicator?.remove?.();
    }
  }

  syncListeners();
  phone.addEventListener('change', syncListeners);
  document.addEventListener('visibilitychange', () => {
    if (document.hidden && !refreshing) cancel();
  });
  window.addEventListener('pageshow', (event) => {
    if (event.persisted) reset();
  });
})();
