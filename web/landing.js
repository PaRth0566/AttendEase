// The first page for a new visitor. The planner is a 3 MB download, so it is
// fetched quietly in the background and only started when it is needed.
(() => {
  const root = document.documentElement;
  const page = document.getElementById('landing');
  if (!('landing' in root.dataset)) {
    page.remove();
    return;
  }

  const problem = page.querySelector('.problem');
  let file;
  let ready = false;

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

  function leave() {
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
    if (!next) return;
    if (!/\.pdf$/i.test(next.name)) {
      problem.textContent = 'That isn’t a PDF. Download the report from SAP as a PDF and try again.';
      return;
    }
    problem.textContent = '';
    file = next;
    document.getElementById('startup-loader').setAttribute('aria-label', 'Opening your report');
    document.getElementById('startup-text').textContent = 'Opening your report…';
    leave();
  }

  page.querySelector('.file input').addEventListener('change', (event) => {
    choose(event.target.files[0]);
    event.target.value = '';
  });
  page.addEventListener('click', (event) => {
    const link = event.target.closest('a[data-open]');
    if (!link || event.ctrlKey || event.metaKey || event.shiftKey) return;
    event.preventDefault();
    open(link.getAttribute('href'));
  });

  // Files dropped anywhere on the page come through the bridge in index.html.
  window.attendEaseTakeDrop = (dropped) => {
    if (!('landing' in root.dataset)) return false;
    choose(dropped);
    return true;
  };
  window.addEventListener('attendease-view-ready', () => {
    ready = true;
    page.remove();
    if (file) window.attendEaseSendFile(file);
  }, { once: true });

  // Warm the browser cache once the page has settled.
  function fetchAhead() {
    if (navigator.connection?.saveData) return;
    const chromium = !!window.chrome && typeof window.ImageDecoder === 'function' &&
      typeof Intl.v8BreakIterator === 'function';
    const kit = `canvaskit/${chromium ? 'chromium/' : ''}`;
    const base = window.attendEaseRendererConfig.entrypointBaseUrl;
    for (const name of ['main.dart.js', `${kit}canvaskit.js`, `${kit}canvaskit.wasm`]) {
      fetch(base + name, { priority: 'low' }).then((r) => r.arrayBuffer()).catch(() => {});
    }
  }
  window.addEventListener('load', () => setTimeout(fetchAhead, 1200), { once: true });
})();
