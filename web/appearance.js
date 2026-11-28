(() => {
  const system = window.matchMedia('(prefers-color-scheme: dark)');
  const root = document.documentElement;
  const key = 'flutter.themeMode';
  let mode = 'system';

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
    button.addEventListener('click', () => {
      render(root.dataset.mode === 'dark' ? 'light' : 'dark');
      try { localStorage.setItem(key, JSON.stringify(mode)); } catch { /* Session only. */ }
    });
  });
})();
