(() => {
  const system = window.matchMedia('(prefers-color-scheme: dark)');
  const root = document.documentElement;
  const key = 'flutter.themeMode';
  let mode = 'system';
  let switching = false;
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

  async function toggle(event) {
    if (switching) return;
    const next = root.dataset.mode === 'dark' ? 'light' : 'dark';
    const rect = event?.currentTarget?.getBoundingClientRect?.();
    if (document.hidden ||
        window.matchMedia('(prefers-reduced-motion: reduce)').matches ||
        root.dataset.attendeaseEffects === 'lightweight' ||
        typeof document.startViewTransition !== 'function' ||
        !rect || (!rect.width && !rect.height)) {
      select(next);
      return;
    }

    switching = true;
    const x = rect.left + rect.width / 2;
    const y = rect.top + rect.height / 2;
    const radius = Math.hypot(
      Math.max(Math.abs(x), Math.abs(window.innerWidth - x)),
      Math.max(Math.abs(y), Math.abs(window.innerHeight - y))
    ) + 1;
    root.style.setProperty('--theme-origin', `${x}px ${y}px`);
    root.style.setProperty('--theme-button-radius', `${Math.hypot(rect.width, rect.height) / 2 + 1}px`);
    root.style.setProperty('--theme-radius', `${radius}px`);
    root.classList.add('is-theme-revealing');

    try {
      activeTransition = document.startViewTransition(() => select(next));
      activeTransition.ready.catch(() => {});
      await activeTransition.finished;
    } catch {
      if (mode !== next) select(next);
    } finally {
      root.classList.remove('is-theme-revealing');
      root.style.removeProperty('--theme-origin');
      root.style.removeProperty('--theme-button-radius');
      root.style.removeProperty('--theme-radius');
      activeTransition = undefined;
      switching = false;
    }
  }

  render(savedMode());
  system.addEventListener('change', () => render(mode));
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
