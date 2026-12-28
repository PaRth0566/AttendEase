// The first page for a new visitor. On capable devices with fast networks and
// versioned immutable builds, warm the planner sequentially only once the
// visitor shows intent (hover, keyboard focus, or dragging a PDF). Passive
// reads, low-tier hardware, and slow/metered connections download 0 extra bytes.
(() => {
  const root = document.documentElement;
  const page = document.getElementById('landing');
  if (!page) return;
  if (!('landing' in root.dataset)) {
    page.remove();
    return;
  }

  const problem = page.querySelector('.problem');
  const dropHint = page.querySelector('.drop-hint');
  const warmedUrls = new Set();
  let file;
  let ready = false;
  let prefetchController;
  let prefetchPromise;

  // Sample term so far: [subject, attended, held]. Matches the 75% target used
  // in the planner.
  const sample = [['Computer Networks', 15, 20], ['Data Structures', 14, 16], ['Mathematics', 18, 20]];
  const boxes = [...page.querySelectorAll('.demo input')];
  const score = page.querySelector('.score strong');
  const verdict = page.querySelector('.verdict');

  function showSample() {
    let attended = 0;
    let held = 0;
    let low;
    sample.forEach(([name, a, h], i) => {
      const went = a + (boxes[i].checked ? 0 : 1);
      attended += went;
      held += h + 1;
      const percent = went / (h + 1) * 100;
      if (percent < 75) low ??= `${name} drops to ${percent.toFixed(1)}%, below 75%.`;
    });
    score.textContent = `${(attended / held * 100).toFixed(1)}%`;
    verdict.textContent = low ?? 'Every subject stays above 75%.';
    verdict.toggleAttribute('data-low', !!low);
  }
  boxes.forEach((box) => box.addEventListener('change', showSample));
  showSample();

  function setDragging(active) {
    page.toggleAttribute('data-dragging', active);
    if (dropHint) dropHint.hidden = !active;
  }

  function isSlowConnection() {
    const conn = navigator.connection;
    if (!conn) return false;
    if (conn.saveData) return true;
    if (/^(slow-2g|2g|3g)$/.test(conn.effectiveType || '')) return true;
    if (conn.downlink > 0 && conn.downlink < 1.5) return true;
    if (conn.rtt > 400) return true;
    return false;
  }

  function canPrefetch() {
    if (ready || !('landing' in root.dataset) || document.hidden) return false;
    if (root.dataset.attendeaseEffects === 'lightweight') return false;
    if (navigator.deviceMemory > 0 && navigator.deviceMemory <= 4) return false;
    if (navigator.hardwareConcurrency > 0 && navigator.hardwareConcurrency <= 4) return false;
    if (isSlowConnection()) return false;
    const base = window.attendEaseRendererConfig?.entrypointBaseUrl;
    return typeof base === 'string' && /\/v\/[0-9a-f]+\/$/i.test(base);
  }

  function cancelPrefetch() {
    prefetchController?.abort();
    prefetchController = undefined;
  }

  function leave() {
    cancelPrefetch();
    setDragging(false);
    delete root.dataset.landing;
    window.attendEaseBoot();
  }

  function open(path) {
    // Once started, the planner owns this page's history.
    if (ready) {
      location.assign(path);
      return;
    }
    history.pushState(null, '', path);
    leave();
  }

  function choose(next) {
    setDragging(false);
    if (!next) return;
    const isPdf = /\.pdf$/i.test(next.name || '') || next.type === 'application/pdf';
    if (!isPdf) {
      problem.textContent = 'That isn’t a PDF. Download the report from SAP as a PDF and try again.';
      return;
    }
    if (next.size === 0) {
      problem.textContent = 'That PDF is empty. Download the report from SAP again and try again.';
      return;
    }
    problem.textContent = '';
    file = next;
    const loader = document.getElementById('startup-loader');
    const text = document.getElementById('startup-text');
    if (loader) loader.setAttribute('aria-label', 'Opening your report');
    if (text) text.textContent = 'Opening your report…';
    leave();
  }

  async function drainResponse(res) {
    // Stream chunks to fill the HTTP cache without buffering multi-MB files in
    // one contiguous ArrayBuffer on the JS heap.
    const reader = res.body?.getReader?.();
    if (reader) {
      try {
        while (!(await reader.read()).done) { /* Discard chunk reference. */ }
      } catch (err) {
        reader.cancel?.().catch?.(() => {});
        throw err;
      }
      return;
    }
    await res.arrayBuffer();
  }

  function canvasKitPrefix() {
    // Mirror Flutter's flutter_bootstrap.js blink + codec + segmenter checks so
    // we never download the wrong 5.8-7.2 MB CanvasKit binary.
    const vendor = navigator.vendor || '';
    const ua = navigator.userAgent || '';
    const blink = vendor === 'Google Inc.' || ua.includes('Edg/');
    const chromium = blink && typeof window.ImageDecoder === 'function' &&
      typeof Intl.v8BreakIterator === 'function' && typeof Intl.Segmenter === 'function';
    return `canvaskit/${chromium ? 'chromium/' : ''}`;
  }

  async function warmAhead() {
    if (prefetchPromise || !canPrefetch()) return;
    const base = window.attendEaseRendererConfig.entrypointBaseUrl;
    const kit = canvasKitPrefix();
    const urls = ['main.dart.js', `${kit}canvaskit.js`, `${kit}canvaskit.wasm`]
      .map((name) => base + name)
      .filter((url) => !warmedUrls.has(url));
    if (urls.length === 0) return;

    const controller = typeof AbortController === 'function' ? new AbortController() : undefined;
    prefetchController = controller;
    prefetchPromise = (async () => {
      for (const url of urls) {
        if (controller?.signal.aborted || !canPrefetch()) break;
        try {
          const res = await fetch(url, {
            priority: 'low',
            cache: 'force-cache',
            signal: controller?.signal,
          });
          if (!res.ok) break;
          await drainResponse(res);
          if (!controller?.signal.aborted) warmedUrls.add(url);
        } catch {
          break;
        }
      }
    })();
    try {
      await prefetchPromise;
    } finally {
      if (prefetchController === controller) prefetchController = undefined;
      prefetchPromise = undefined;
    }
  }

  function onIntent(event) {
    if (event.type === 'pointerover' && event.pointerType === 'touch') return;
    if (!event.target?.closest?.('a[data-open], .file')) return;
    warmAhead();
  }

  function onVisibilityChange() {
    if (document.hidden) cancelPrefetch();
  }

  function onConnectionChange() {
    if (isSlowConnection()) cancelPrefetch();
  }

  const input = page.querySelector('.file input');
  if (input) {
    input.addEventListener('change', (event) => {
      choose(event.target.files?.[0]);
      event.target.value = '';
    });
  }

  page.addEventListener('click', (event) => {
    const link = event.target.closest('a[data-open]');
    if (!link || event.defaultPrevented || event.button !== 0 ||
        event.ctrlKey || event.metaKey || event.shiftKey || event.altKey) return;
    event.preventDefault();
    open(link.getAttribute('href'));
  });
  page.addEventListener('pointerover', onIntent, { passive: true });
  page.addEventListener('focusin', onIntent, { passive: true });

  function dragEnter() {
    if (!('landing' in root.dataset)) return;
    setDragging(true);
    warmAhead();
  }
  function dragLeave() {
    setDragging(false);
  }
  window.addEventListener('flutter_drag_enter', dragEnter);
  window.addEventListener('flutter_drag_leave', dragLeave);
  document.addEventListener('visibilitychange', onVisibilityChange);
  navigator.connection?.addEventListener?.('change', onConnectionChange);

  // Files dropped anywhere on the page come through the bridge in index.html.
  window.attendEaseTakeDrop = (dropped) => {
    if (!('landing' in root.dataset)) return false;
    choose(dropped);
    return true;
  };
  window.addEventListener('attendease-view-ready', () => {
    ready = true;
    cancelPrefetch();
    window.removeEventListener('flutter_drag_enter', dragEnter);
    window.removeEventListener('flutter_drag_leave', dragLeave);
    document.removeEventListener('visibilitychange', onVisibilityChange);
    navigator.connection?.removeEventListener?.('change', onConnectionChange);
    window.attendEaseTakeDrop = () => false;
    page.remove();
    if (file) window.attendEaseSendFile(file);
    file = undefined;
  }, { once: true });
})();
