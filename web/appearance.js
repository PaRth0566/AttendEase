(() => {
  const system = window.matchMedia('(prefers-color-scheme: dark)');
  const root = document.documentElement;
  const key = 'flutter.themeMode';
  let mode = 'system';
  let revealing = 0;
  let heading;
  let activeTransition;

  function savedMode() {
    try {
      const value = localStorage.getItem(key) ?? localStorage.getItem('themeMode');
      return value?.replace(/^"|"$/g, '') ?? 'system';
    } catch {
      return 'system';
    }
  }

  function render(value) {
    heading = undefined;
    mode = value === 'dark' || value === 'light' ? value : 'system';
    const dark = mode === 'dark' || (mode === 'system' && system.matches);
    root.dataset.mode = dark ? 'dark' : 'light';
    const chrome = document.querySelector('meta[name="theme-color"]');
    if (chrome) chrome.content = dark ? '#15171B' : '#F7F6F2';
    const button = document.querySelector('[data-toggle-theme]');
    if (button) {
      const label = dark ? 'Switch to light mode' : 'Switch to dark mode';
      button.setAttribute('aria-label', label);
      button.title = label;
      button.hidden = false;
    }
  }

  function restore() {
    render(savedMode());
    window.dispatchEvent(new CustomEvent('attendease-external-mode', { detail: mode }));
  }

  function select(value) {
    render(value);
    try { localStorage.setItem(key, JSON.stringify(mode)); } catch { /* Session only. */ }
  }

  // Changes the theme once, in one frame: nothing on the page may ease its own
  // colours behind the rest.
  function change(update) {
    root.classList.add('is-theme-changing');
    const settle = () => {
      // Read a style back so the new colours land while transitions are off.
      void window.getComputedStyle?.(root).color;
      root.classList.remove('is-theme-changing');
    };
    let done;
    try {
      done = update();
    } catch (error) {
      settle();
      throw error;
    }
    if (typeof done?.then === 'function') return done.then(settle, settle);
    settle();
  }

  // Opens the new theme as a circle from [rect], or fades it in without one.
  // The browser holds a picture of the old page until [update] has finished, so
  // a slow update is never seen half done. Returns false, having done nothing,
  // where the browser or the device should just switch.
  function reveal(rect, update) {
    if (document.hidden ||
        window.matchMedia('(prefers-reduced-motion: reduce)').matches ||
        root.dataset.attendeaseEffects === 'lightweight' ||
        typeof document.startViewTransition !== 'function') return false;

    // A second tap finishes the first change at once and starts its own.
    activeTransition?.skipTransition?.();
    const run = ++revealing;
    const circle = !!rect && (rect.width > 0 || rect.height > 0);
    if (circle) {
      const x = rect.left + rect.width / 2;
      const y = rect.top + rect.height / 2;
      const radius = Math.hypot(
        Math.max(Math.abs(x), Math.abs(window.innerWidth - x)),
        Math.max(Math.abs(y), Math.abs(window.innerHeight - y))
      ) + 1;
      root.style.setProperty('--theme-origin', `${x}px ${y}px`);
      root.style.setProperty('--theme-button-radius', `${Math.hypot(rect.width, rect.height) / 2 + 1}px`);
      root.style.setProperty('--theme-radius', `${radius}px`);
    }
    root.classList.toggle('is-theme-revealing', circle);
    root.classList.toggle('is-theme-fading', !circle);

    let updated = false;
    const apply = () => {
      updated = true;
      return change(update);
    };
    return (async () => {
      let transition;
      // The browser gives the page no taps or scrolling until it has finished,
      // so either one ends it there and then.
      const cut = () => transition?.skipTransition?.();
      const wanted = ['pointerdown', 'wheel', 'keydown'];
      try {
        transition = document.startViewTransition(apply);
        activeTransition = transition;
        for (const type of wanted) window.addEventListener(type, cut, { passive: true });
        // Open for 450ms, or faded in for 300, and a few frames to spare. Ended
        // here rather than by the animation: see appearance.css.
        transition.ready.then(
          () => window.setTimeout?.(cut, circle ? 520 : 370), () => {});
        await transition.finished;
      } catch {
        if (!updated) await apply();
      } finally {
        for (const type of wanted) window.removeEventListener(type, cut);
        // A newer change owns these by now.
        if (run === revealing) {
          root.classList.remove('is-theme-revealing', 'is-theme-fading');
          root.style.removeProperty('--theme-origin');
          root.style.removeProperty('--theme-button-radius');
          root.style.removeProperty('--theme-radius');
          activeTransition = undefined;
        }
      }
    })();
  }
  // The planner's own toggle uses this too, so every page changes the same way.
  window.attendEaseReveal = reveal;

  async function toggle(event) {
    // Pressed again before the last change has been drawn, it turns back.
    const next = (heading ?? root.dataset.mode) === 'dark' ? 'light' : 'dark';
    heading = next;
    const rect = event?.currentTarget?.getBoundingClientRect?.();
    const running = rect && (rect.width || rect.height) &&
      reveal(rect, () => select(next));
    if (running) await running;
    else change(() => select(next));
  }

  render(savedMode());
  system.addEventListener('change', () => change(() => render(mode)));
  window.addEventListener('attendease-mode', (event) => render(event.detail));
  window.addEventListener('storage', (event) => {
    if (event.key === key || event.key === 'themeMode' || event.key === null) restore();
  });
  window.addEventListener('pageshow', (event) => {
    if (event.persisted) restore();
  });
  window.addEventListener('pagehide', () => {
    activeTransition?.skipTransition?.();
  });
  document.addEventListener('visibilitychange', () => {
    if (document.hidden) activeTransition?.skipTransition?.();
  });
  document.addEventListener('DOMContentLoaded', () => {
    const button = document.querySelector('[data-toggle-theme]');
    if (!button) return;
    render(mode);
    button.addEventListener('click', toggle);
  });
})();
