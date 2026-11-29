(() => {
  const system = window.matchMedia('(prefers-color-scheme: dark)');
  const root = document.documentElement;
  const key = 'flutter.themeMode';
  let mode = 'system';
  let switching = false;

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
      button.textContent = dark ? 'Light mode' : 'Dark mode';
      button.setAttribute('aria-label', dark ? 'Switch to light mode' : 'Switch to dark mode');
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

  async function toggle() {
    if (switching) return;
    const next = root.dataset.mode === 'dark' ? 'light' : 'dark';
    if (window.matchMedia('(prefers-reduced-motion: reduce)').matches || !Element.prototype.animate) {
      select(next);
      return;
    }

    switching = true;
    const screen = document.createElement('div');
    screen.className = 'theme-shutters';
    screen.setAttribute('aria-hidden', 'true');
    const shutters = [document.createElement('div'), document.createElement('div')];
    screen.append(...shutters);
    document.body.append(screen);

    function slide(from, to, duration, easing) {
      const frames = [{ transform: `scaleY(${from})` }, { transform: `scaleY(${to})` }];
      const options = { duration, easing, fill: 'forwards' };
      const dim = [from, to].map(progress => ({
        backgroundColor: `rgba(11, 11, 13, ${0.24 * progress})`
      }));
      return Promise.all([
        screen.animate(dim, options).finished,
        ...shutters.map(shutter => shutter.animate(frames, options).finished)
      ]);
    }

    try {
      await slide(0, 1, 160, 'cubic-bezier(.55, .055, .675, .19)');
      select(next);
      await slide(1, 0, 240, 'cubic-bezier(.215, .61, .355, 1)');
    } catch {
      select(next);
    } finally {
      screen.remove();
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
  document.addEventListener('DOMContentLoaded', () => {
    const button = document.querySelector('[data-toggle-theme]');
    if (!button) return;
    render(mode);
    button.addEventListener('click', toggle);
  });
})();
