(() => {
  const phone = window.matchMedia('(max-width: 767px)');
  const threshold = 96;
  const indicator = document.createElement('div');
  indicator.className = 'legal-refresh';
  indicator.setAttribute('aria-hidden', 'true');
  document.body.append(indicator);
  document.documentElement.classList.add('has-pull-refresh');

  let start;
  let distance = 0;
  let refreshing = false;

  function cancel() {
    start = null;
    distance = 0;
    indicator.classList.remove('is-pulling');
  }

  document.addEventListener('touchstart', event => {
    if (refreshing) return;
    cancel();
    if (phone.matches && window.scrollY <= 0 && event.touches.length === 1) {
      const { clientX: x, clientY: y } = event.touches[0];
      start = { x, y };
    }
  }, { passive: true });

  document.addEventListener('touchmove', event => {
    if (!start || refreshing) return;
    if (window.scrollY > 0 || event.touches.length !== 1) {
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
      indicator.classList.remove('is-pulling');
      return;
    }
    if (event.cancelable) event.preventDefault();
    const progress = Math.min(1, distance / threshold);
    indicator.style.setProperty('--pull-offset', `${-24 + 76 * progress}px`);
    indicator.style.setProperty('--pull-angle', `${360 * progress}deg`);
    indicator.classList.add('is-pulling');
  }, { passive: false });

  document.addEventListener('touchend', () => {
    if (!start || refreshing) return;
    if (distance < threshold) {
      cancel();
      return;
    }
    refreshing = true;
    start = null;
    indicator.classList.add('is-refreshing');
    window.setTimeout(() => window.location.reload(), 140);
  }, { passive: true });

  document.addEventListener('touchcancel', cancel, { passive: true });
})();
