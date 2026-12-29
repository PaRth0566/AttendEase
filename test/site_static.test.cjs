const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const { join } = require('node:path');
const { test } = require('node:test');
const { runInNewContext } = require('node:vm');

const rootDir = join(__dirname, '..');
const read = (rel) => readFileSync(join(rootDir, rel), 'utf8');

const indexHtml = read('web/index.html');
const privacyHtml = read('web/privacy-policy.html');
const deleteHtml = read('web/delete-account.html');
const appearanceCss = read('web/appearance.css');
const appearanceJs = read('web/appearance.js');
const landingCss = read('web/landing.css');
const landingJs = read('web/landing.js');
const legalCss = read('web/legal.css');
const legalRefreshJs = read('web/legal-refresh.js');
const firebaseJson = JSON.parse(read('firebase.json'));

function inlineScripts(html) {
  return [...html.matchAll(/<script(?:\s[^>]*)?>([\s\S]*?)<\/script>/gi)]
    .map((m) => m[1])
    .filter((code) => code.trim().length > 0);
}

function makeClassList() {
  const set = new Set();
  return {
    add: (...names) => names.forEach((n) => set.add(n)),
    remove: (...names) => names.forEach((n) => set.delete(n)),
    contains: (name) => set.has(name),
    toggle: (name, force) => {
      const next = force === undefined ? !set.has(name) : !!force;
      if (next) set.add(name);
      else set.delete(name);
      return next;
    },
  };
}

function makeStyle() {
  const map = new Map();
  return {
    setProperty: (k, v) => map.set(k, String(v)),
    removeProperty: (k) => map.delete(k),
    getPropertyValue: (k) => map.get(k) ?? '',
  };
}

function luminance(hex) {
  const r = parseInt(hex.slice(1, 3), 16) / 255;
  const g = parseInt(hex.slice(3, 5), 16) / 255;
  const b = parseInt(hex.slice(5, 7), 16) / 255;
  const lin = (c) => (c <= 0.03928 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4);
  return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b);
}

function contrastRatio(a, b) {
  const l1 = luminance(a);
  const l2 = luminance(b);
  return (Math.max(l1, l2) + 0.05) / (Math.min(l1, l2) + 0.05);
}

function parsePaletteVars(css) {
  const lightBlock = css.match(/:root\s*\{([\s\S]*?)\}/)[1];
  const darkBlock = css.match(/:root\[data-mode="dark"\]\s*\{([\s\S]*?)\}/)[1];
  const parse = (block) => {
    const vars = {};
    for (const [, k, v] of block.matchAll(/--([a-z-]+)\s*:\s*(#[0-9a-fA-F]{6})\s*;/g)) {
      vars[k] = v;
    }
    return vars;
  };
  return { light: parse(lightBlock), dark: parse(darkBlock) };
}

class FakeCustomEvent extends Event {
  constructor(type, init = {}) {
    super(type);
    this.detail = init.detail;
  }
}

test('build versioning, script order, and firebase rewrite contracts stay intact', () => {
  assert.ok(indexHtml.includes("window.attendEaseBuild = '';"));
  assert.ok(indexHtml.includes("url('assets/assets/fonts/Inter-Regular.ttf')"));
  assert.ok(indexHtml.includes("url('assets/assets/fonts/Inter-SemiBold.ttf')"));
  assert.ok(indexHtml.includes("url('assets/assets/fonts/PlusJakartaSans-Regular.ttf')"));
  assert.ok(indexHtml.includes("url('assets/assets/fonts/PlusJakartaSans-Bold.ttf')"));
  assert.ok(indexHtml.includes('<base href="$FLUTTER_BASE_HREF">'));
  assert.ok(indexHtml.includes('google-signin-client_id'));

  const startupPos = indexHtml.indexOf('<script src="startup.js"></script>');
  const landingPos = indexHtml.indexOf('<script src="landing.js"></script>');
  assert.ok(startupPos > 0 && landingPos > startupPos);

  const rewrites = firebaseJson.hosting.rewrites;
  assert.ok(rewrites.some((r) => r.source === '/privacy-policy' && r.destination === '/privacy-policy.html'));
  assert.ok(rewrites.some((r) => r.source === '/delete-account' && r.destination === '/delete-account.html'));
  assert.ok(rewrites.some((r) => r.source === '**' && r.destination === '/index.html'));
});

test('index.html inline route gate handles new, returning, deep links, and blocked storage', () => {
  const [routeScript] = inlineScripts(indexHtml);

  function runRoute({ pathname, baseURI = 'https://example.test/', storage = {}, blockStorage = false, browser = {} }) {
    const dataset = {};
    const preloads = [];
    const window = {};
    const document = {
      baseURI,
      documentElement: { dataset },
      createElement: (tag) => ({ tag }),
      head: { append: (el) => preloads.push(el) },
    };
    const localStorage = {
      getItem(k) {
        if (blockStorage) throw new Error('blocked');
        return k in storage ? storage[k] : null;
      },
    };
    runInNewContext(routeScript, {
      window, document, location: { pathname }, URL, localStorage,
      navigator: { vendor: '', userAgent: '' }, Intl: {}, ...browser,
    });
    return { dataset, preloads };
  }

  for (const p of ['/', '/web', '/web/', '/web/home', '/web/home/', '/web/upload']) {
    const res = runRoute({ pathname: p });
    assert.equal('landing' in res.dataset, true, `expected landing on ${p}`);
    assert.equal(res.preloads.length, 0, `expected no preload on ${p}`);
  }

  for (const p of ['/web/faq', '/web/terms', '/login', '/web/dashboard']) {
    const res = runRoute({ pathname: p });
    assert.equal('landing' in res.dataset, false, `expected app on ${p}`);
    assert.deepEqual(res.preloads.map((link) => [link.rel, link.as, link.href]), [
      ['preload', 'script', 'main.dart.js'],
      ['preload', 'fetch', 'canvaskit/canvaskit.wasm'],
    ]);
    // Without it the browser fetches the engine a second time.
    assert.equal(res.preloads[1].crossOrigin, 'anonymous');
  }

  // The same build of the engine that Flutter's loader will ask for.
  const chromium = { ImageDecoder() {}, Intl: { v8BreakIterator() {}, Segmenter() {} } };
  for (const [browser, engine] of [
    [{ ...chromium, navigator: { vendor: 'Google Inc.', userAgent: '' } }, 'canvaskit/chromium/canvaskit.wasm'],
    [{ ...chromium, navigator: { vendor: '', userAgent: 'x Edg/1' } }, 'canvaskit/chromium/canvaskit.wasm'],
    [{ ...chromium, navigator: { vendor: 'Apple Computer, Inc.', userAgent: '' } }, 'canvaskit/canvaskit.wasm'],
    [{ navigator: { vendor: 'Google Inc.', userAgent: '' } }, 'canvaskit/canvaskit.wasm'],
  ]) {
    assert.equal(runRoute({ pathname: '/web/faq', browser }).preloads[1].href, engine);
  }

  const returningReport = runRoute({
    pathname: '/web/home',
    storage: { 'flutter.web_report_v1': '{}' },
  });
  assert.equal('landing' in returningReport.dataset, false);
  assert.equal('skeleton' in returningReport.dataset, true);
  assert.equal(returningReport.preloads.length, 2);

  const returningAccount = runRoute({
    pathname: '/',
    storage: { 'flutter.local_account_storage': 'owner:abc' },
  });
  assert.equal('landing' in returningAccount.dataset, false);
  assert.equal('skeleton' in returningAccount.dataset, true);

  const blocked = runRoute({ pathname: '/', blockStorage: true });
  assert.equal('landing' in blocked.dataset, true);
  assert.equal(blocked.preloads.length, 0);

  const subpath = runRoute({ pathname: '/preview/web/home', baseURI: 'https://example.test/preview/' });
  assert.equal('landing' in subpath.dataset, true);
});

test('index.html drag bridge ignores non-file drags, resets on viewport exit, and handles read errors', () => {
  const [, dropScript] = inlineScripts(indexHtml);
  const window = new EventTarget();
  const document = new EventTarget();
  const events = [];
  for (const name of ['flutter_drag_enter', 'flutter_drag_leave', 'flutter_file_dropped', 'flutter_file_drop_error']) {
    window.addEventListener(name, () => events.push(name));
  }

  let failRead = false;
  let errorShownCount = 0;
  const dialog = {
    open: false,
    showModal() {
      if (this.open) throw new Error('InvalidStateError: dialog already open');
      this.open = true;
      errorShownCount++;
    },
  };
  document.getElementById = (id) => (id === 'file-error' ? dialog : null);
  class FakeFileReader {
    readAsDataURL() {
      if (failRead) {
        this.onerror?.();
      } else {
        this.onload?.({ target: { result: 'data:application/pdf;base64,JVBERi0=' } });
      }
    }
  }

  runInNewContext(dropScript, {
    window,
    document,
    CustomEvent: FakeCustomEvent,
    FileReader: FakeFileReader,
    Array,
  });

  const makeDrag = (type, { types = ['Files'], relatedTarget = {}, files = [] } = {}) => {
    const e = new Event(type);
    e.preventDefault = () => { e.defaultPreventedFlag = true; };
    e.dataTransfer = { types, files };
    e.relatedTarget = relatedTarget;
    return e;
  };

  // Text drag and text drop should be ignored.
  const textDrag = makeDrag('dragenter', { types: ['text/plain'] });
  document.dispatchEvent(textDrag);
  const textDrop = makeDrag('drop', { types: ['text/plain'] });
  document.dispatchEvent(textDrop);
  assert.equal(textDrop.defaultPreventedFlag, undefined);
  assert.equal(events.length, 0);

  // Nested file dragenter / dragleave exiting viewport resets cleanly.
  document.dispatchEvent(makeDrag('dragenter'));
  document.dispatchEvent(makeDrag('dragenter'));
  document.dispatchEvent(makeDrag('dragleave', { relatedTarget: null }));
  assert.deepEqual(events, ['flutter_drag_enter', 'flutter_drag_enter', 'flutter_drag_leave']);

  // Drop forwards to attendEaseSendFile when attendEaseTakeDrop returns false.
  events.length = 0;
  window.attendEaseTakeDrop = () => false;
  let received;
  window.addEventListener('flutter_file_dropped', () => {
    received = [window._flutterDropFileName, window._flutterDropFileBase64];
  });
  document.dispatchEvent(makeDrag('drop', { files: [{ name: 'report.pdf' }] }));
  assert.deepEqual(received, ['report.pdf', 'JVBERi0=']);
  assert.equal(window._flutterDropFileName, null);
  assert.equal(window._flutterDropFileBase64, null);
  assert.deepEqual(events, ['flutter_drag_leave', 'flutter_file_dropped']);

  // FileReader error emits flutter_file_drop_error and ignores duplicate open.
  events.length = 0;
  failRead = true;
  window.attendEaseSendFile({ name: 'bad.pdf' });
  window.attendEaseSendFile({ name: 'bad2.pdf' });
  assert.deepEqual(events, ['flutter_file_drop_error', 'flutter_file_drop_error']);
  assert.equal(errorShownCount, 1);
});

test('appearance.js syncs mode, persists preference, and skips view transition on reduced motion or lightweight', async () => {
  function setupAppearance({
    saved = {},
    systemDark = false,
    reducedMotion = false,
    effects = 'full',
    withTransition = true,
  } = {}) {
    const window = new EventTarget();
    const store = new Map(Object.entries(saved));
    const dataset = { attendeaseEffects: effects };
    const classList = makeClassList();
    const style = makeStyle();
    const meta = { content: '#F7F6F2' };
    const button = Object.assign(new EventTarget(), {
      hidden: true,
      title: '',
      attrs: {},
      setAttribute(k, v) { this.attrs[k] = v; },
      getBoundingClientRect: () => ({ left: 100, top: 20, width: 44, height: 44 }),
    });
    const sysMedia = Object.assign(new EventTarget(), { matches: systemDark });
    const motMedia = Object.assign(new EventTarget(), { matches: reducedMotion });
    let transitions = 0;
    let skipCalled = 0;
    let externalModes = [];
    window.addEventListener('attendease-external-mode', (e) => externalModes.push(e.detail));

    const document = Object.assign(new EventTarget(), {
      hidden: false,
      documentElement: { dataset, classList, style },
      querySelector(sel) {
        if (sel === 'meta[name="theme-color"]') return meta;
        if (sel === '[data-toggle-theme]') return button;
        return null;
      },
    });
    if (withTransition) {
      document.startViewTransition = (cb) => {
        transitions++;
        cb();
        return {
          ready: Promise.resolve(),
          finished: Promise.resolve(),
          skipTransition: () => { skipCalled++; },
        };
      };
    }
    window.matchMedia = (q) => (q.includes('prefers-color-scheme') ? sysMedia : motMedia);
    window.innerWidth = 400;
    window.innerHeight = 800;

    runInNewContext(appearanceJs, {
      window,
      document,
      localStorage: {
        getItem: (k) => (store.has(k) ? store.get(k) : null),
        setItem: (k, v) => store.set(k, v),
      },
      CustomEvent: FakeCustomEvent,
    });
    document.dispatchEvent(new Event('DOMContentLoaded'));

    return {
      window, document, dataset, classList, style, meta, button, store, sysMedia,
      transitions: () => transitions,
      skipCalled: () => skipCalled,
      externalModes,
      async clickToggle() {
        const e = new Event('click');
        Object.defineProperty(e, 'currentTarget', { value: button });
        button.dispatchEvent(e);
        await Promise.resolve();
        await Promise.resolve();
      },
    };
  }

  // Initial system dark mode
  const sys = setupAppearance({ systemDark: true });
  assert.equal(sys.dataset.mode, 'dark');
  assert.equal(sys.meta.content, '#15171B');
  assert.equal(sys.button.hidden, false);
  assert.equal(sys.button.attrs['aria-label'], 'Switch to light mode');

  // Reads quoted flutter.themeMode
  const savedDark = setupAppearance({ saved: { 'flutter.themeMode': '"dark"' } });
  assert.equal(savedDark.dataset.mode, 'dark');

  // Toggle uses view transition on full effects
  const full = setupAppearance({ systemDark: false, effects: 'full' });
  await full.clickToggle();
  assert.equal(full.dataset.mode, 'dark');
  assert.equal(full.store.get('flutter.themeMode'), '"dark"');
  assert.equal(full.transitions(), 1);
  assert.equal(full.classList.contains('is-theme-revealing'), false);

  // Toggle skips view transition on lightweight devices
  const light = setupAppearance({ systemDark: false, effects: 'lightweight' });
  await light.clickToggle();
  assert.equal(light.dataset.mode, 'dark');
  assert.equal(light.transitions(), 0);

  // Toggle skips view transition on reduced motion or hidden tab
  const reduced = setupAppearance({ systemDark: true, reducedMotion: true });
  await reduced.clickToggle();
  assert.equal(reduced.dataset.mode, 'light');
  assert.equal(reduced.transitions(), 0);

  const hidden = setupAppearance({ systemDark: false, effects: 'full' });
  hidden.document.hidden = true;
  await hidden.clickToggle();
  assert.equal(hidden.dataset.mode, 'dark');
  assert.equal(hidden.transitions(), 0);

  // Active transition is skipped on pagehide
  let resolveFinish;
  const pageHideCase = setupAppearance({ systemDark: false, effects: 'full' });
  pageHideCase.document.startViewTransition = (cb) => {
    cb();
    return {
      ready: Promise.resolve(),
      finished: new Promise((r) => { resolveFinish = r; }),
      skipTransition() {
        pageHideCase.hiddenSkipped = (pageHideCase.hiddenSkipped || 0) + 1;
        resolveFinish();
      },
    };
  };
  const clickPromise = pageHideCase.clickToggle();
  pageHideCase.window.dispatchEvent(new Event('pagehide'));
  await clickPromise;
  assert.equal(pageHideCase.hiddenSkipped, 1);

  // Storage event & bfcache pageshow restore external mode
  full.store.set('flutter.themeMode', '"light"');
  const storageEv = new Event('storage');
  storageEv.key = 'flutter.themeMode';
  full.window.dispatchEvent(storageEv);
  assert.equal(full.dataset.mode, 'light');
  assert.deepEqual(full.externalModes, ['light']);

  full.store.set('flutter.themeMode', '"dark"');
  const pageShow = new Event('pageshow');
  pageShow.persisted = true;
  full.window.dispatchEvent(pageShow);
  assert.equal(full.dataset.mode, 'dark');
  assert.deepEqual(full.externalModes, ['light', 'dark']);
});

test('appearance.js reveals once the page has changed, and lets a second tap take over', async () => {
  const media = Object.assign(new EventTarget(), { matches: false });
  const classes = new Set();
  const root = {
    dataset: { attendeaseEffects: 'full' },
    classList: {
      add: (name) => classes.add(name),
      remove: (...names) => names.forEach((name) => classes.delete(name)),
      toggle: (name, on) => (on ? classes.add(name) : classes.delete(name)),
    },
    style: makeStyle(),
  };
  const timers = [];
  const window = Object.assign(new EventTarget(), {
    setTimeout: (run, ms) => timers.push([run, ms]), matchMedia: () => media, innerWidth: 400, innerHeight: 800, getComputedStyle: () => ({ color: '' }),
  });
  const started = [];
  const document = Object.assign(new EventTarget(), {
    hidden: false, documentElement: root, querySelector: () => null,
    startViewTransition(update) {
      let finish;
      const run = { ready: Promise.resolve(), finished: new Promise((r) => { finish = r; }), skipped: 0 };
      run.skipTransition = () => { run.skipped++; finish(); };
      run.finish = finish;
      run.updated = update();
      started.push(run);
      return run;
    },
  });
  runInNewContext(appearanceJs, { window, document, localStorage: { getItem: () => null, setItem() {} }, CustomEvent: FakeCustomEvent });
  const rect = { left: 10, top: 10, width: 44, height: 44 };

  // Nothing eases its own colours until a slow page has drawn the new theme.
  let drawn;
  const first = window.attendEaseReveal(rect, () => new Promise((r) => { drawn = r; }));
  assert.equal(classes.has('is-theme-changing'), true);
  assert.equal(classes.has('is-theme-revealing'), true);
  drawn();
  await started[0].updated;
  assert.equal(classes.has('is-theme-changing'), false);

  // The older reveal ends without clearing up after the newer one.
  const second = window.attendEaseReveal(rect, () => {});
  assert.equal(started[0].skipped, 1);
  await first;
  assert.equal(classes.has('is-theme-revealing'), true);
  started[1].finish();
  await second;
  assert.equal(classes.has('is-theme-revealing'), false);

  // Anyone who goes on using the page gets it back straight away.
  const cut = window.attendEaseReveal(rect, () => {});
  window.dispatchEvent(new Event('wheel'));
  assert.equal(started[2].skipped, 1);
  await cut;
  window.dispatchEvent(new Event('wheel'));
  assert.equal(started[2].skipped, 1);

  // Without a starting point it fades. A weak device, which just switches, is told so.
  const fade = window.attendEaseReveal(null, () => {});
  assert.equal(classes.has('is-theme-revealing'), false);
  assert.equal(classes.has('is-theme-fading'), true);
  // The page ends it, once it is open. The animations themselves run on well
  // past that, or the old theme can show for a frame at the very end.
  await Promise.resolve();
  const [end, wait] = timers.at(-1);
  assert.equal(started[3].skipped, 0);
  end();
  assert.equal(started[3].skipped, 1);
  await fade;
  assert.equal(classes.size, 0);
  assert.equal(wait, 370);
  assert.equal(timers[0][1], 520);
  const lasting = [...appearanceCss.matchAll(/animation: theme-[\w-]+ (\d+)ms/g)].map((m) => Number(m[1]));
  assert.equal(lasting.length, 5);
  assert.ok(lasting.every((ms) => ms > 4 * 520));
  root.dataset.attendeaseEffects = 'lightweight';
  let ran = false;
  assert.equal(window.attendEaseReveal(rect, () => { ran = true; }), false);
  assert.equal(ran, false);
});

test('landing.js handles sample math, PDF validation, drag state, navigation, and gated streaming intent prefetch', async () => {
  function setupLanding({
    isLanding = true,
    effects = 'full',
    saveData = false,
    effectiveType = '4g',
    downlink = 10,
    rtt = 50,
    deviceMemory = 8,
    hardwareConcurrency = 8,
    vendor = 'Google Inc.',
    userAgent = 'Mozilla/5.0 Chrome/130.0',
    hasChrome = true,
    hasImageDecoder = true,
    hasV8BreakIterator = true,
    hasSegmenter = true,
    hidden = false,
    baseUrl = 'https://example.test/v/123abc/',
    useStream = true,
    fetchImpl,
  } = {}) {
    const window = new EventTarget();
    window.attendEaseRendererConfig = baseUrl ? { entrypointBaseUrl: baseUrl } : undefined;
    if (hasChrome) window.chrome = {};
    if (hasImageDecoder) window.ImageDecoder = function ImageDecoder() {};
    const boots = [];
    const sentFiles = [];
    const pushedPaths = [];
    const assignedPaths = [];
    const fetchedUrls = [];
    const fetchOpts = [];
    const aborted = [];
    let streamReads = 0;
    let arrayBufferReads = 0;
    let removed = false;

    const dataset = isLanding ? { landing: '', attendeaseEffects: effects } : { attendeaseEffects: effects };
    const boxes = [true, false, false].map((checked) => Object.assign(new EventTarget(), { checked }));
    const score = { textContent: '' };
    const verdict = {
      textContent: '',
      attrs: {},
      toggleAttribute(name, force) {
        if (force) this.attrs[name] = '';
        else delete this.attrs[name];
      },
    };
    const problem = { textContent: '' };
    const dropHint = { hidden: true };
    const input = Object.assign(new EventTarget(), { value: '' });
    const loader = { attrs: {}, setAttribute(k, v) { this.attrs[k] = v; } };
    const startupText = { textContent: '' };

    const page = Object.assign(new EventTarget(), {
      attrs: {},
      toggleAttribute(name, force) {
        if (force) this.attrs[name] = '';
        else delete this.attrs[name];
      },
      remove() { removed = true; },
      querySelector(sel) {
        if (sel === '.problem') return problem;
        if (sel === '.drop-hint') return dropHint;
        if (sel === '.score strong') return score;
        if (sel === '.verdict') return verdict;
        if (sel === '.file input') return input;
        return null;
      },
      querySelectorAll(sel) {
        if (sel === '.demo input') return boxes;
        return [];
      },
    });

    const document = Object.assign(new EventTarget(), {
      hidden,
      documentElement: { dataset },
      getElementById(id) {
        if (id === 'landing') return page;
        if (id === 'startup-loader') return loader;
        if (id === 'startup-text') return startupText;
        return null;
      },
    });

    const connection = Object.assign(new EventTarget(), { saveData, effectiveType, downlink, rtt });
    window.attendEaseBoot = () => boots.push(true);
    window.attendEaseSendFile = (f) => sentFiles.push(f);
    window.location = { assign: (p) => assignedPaths.push(p) };

    const fakeFetch = fetchImpl ?? ((url, opts = {}) => {
      fetchedUrls.push(url);
      fetchOpts.push(opts);
      if (opts.signal) {
        opts.signal.addEventListener('abort', () => aborted.push(url));
      }
      const res = {
        ok: true,
        arrayBuffer: () => {
          arrayBufferReads++;
          return Promise.resolve(new ArrayBuffer(8));
        },
      };
      if (useStream) {
        let count = 0;
        res.body = {
          getReader: () => ({
            read: () => {
              streamReads++;
              count++;
              return Promise.resolve(count === 1 ? { done: false, value: new Uint8Array(4) } : { done: true });
            },
            cancel: () => Promise.resolve(),
          }),
        };
      }
      return Promise.resolve(res);
    });

    const fakeIntl = {
      ...(hasV8BreakIterator && { v8BreakIterator: function v8BreakIterator() {} }),
      ...(hasSegmenter && { Segmenter: function Segmenter() {} }),
    };

    runInNewContext(landingJs, {
      window,
      document,
      history: { pushState: (_s, _t, p) => pushedPaths.push(p) },
      location: window.location,
      navigator: { connection, deviceMemory, hardwareConcurrency, vendor, userAgent },
      Intl: fakeIntl,
      fetch: fakeFetch,
      AbortController,
      Event,
    });

    const dispatchIntent = (type = 'pointerover', pointerType = 'mouse', selectorMatch = true) => {
      const e = new Event(type);
      e.pointerType = pointerType;
      Object.defineProperty(e, 'target', {
        value: { closest: (sel) => (selectorMatch && sel.includes('a[data-open]') ? {} : null) },
      });
      page.dispatchEvent(e);
    };

    return {
      window, document, dataset, page, boxes, score, verdict, problem, dropHint,
      input, loader, startupText, boots, sentFiles, pushedPaths, assignedPaths,
      fetchedUrls, fetchOpts, aborted, connection,
      streamReads: () => streamReads,
      arrayBufferReads: () => arrayBufferReads,
      isRemoved: () => removed,
      dispatchIntent,
      settle: async () => {
        for (let i = 0; i < 6; i++) await new Promise((r) => setImmediate(r));
      },
    };
  }

  // Non-landing visits remove #landing immediately.
  const appVisit = setupLanding({ isLanding: false });
  assert.equal(appVisit.isRemoved(), true);
  assert.equal(appVisit.boots.length, 0);

  // Sample planner initial calculation and updates.
  const landing = setupLanding();
  assert.equal(landing.score.textContent, '83.1%');
  assert.equal(landing.verdict.textContent, 'Computer Networks drops to 71.4%, below 75%.');
  assert.equal('data-low' in landing.verdict.attrs, true);

  landing.boxes[0].checked = false;
  landing.boxes[0].dispatchEvent(new Event('change'));
  assert.equal(landing.score.textContent, '84.7%');
  assert.equal(landing.verdict.textContent, 'Every subject stays above 75%.');
  assert.equal('data-low' in landing.verdict.attrs, false);

  // Drag enter/leave toggles visual hint.
  landing.window.dispatchEvent(new Event('flutter_drag_enter'));
  assert.equal('data-dragging' in landing.page.attrs, true);
  assert.equal(landing.dropHint.hidden, false);
  landing.window.dispatchEvent(new Event('flutter_drag_leave'));
  assert.equal('data-dragging' in landing.page.attrs, false);
  assert.equal(landing.dropHint.hidden, true);

  // Rejects non-PDF and empty PDF.
  assert.equal(landing.window.attendEaseTakeDrop({ name: 'notes.txt', type: 'text/plain', size: 100 }), true);
  assert.match(landing.problem.textContent, /isn’t a PDF/);
  assert.equal(landing.boots.length, 0);

  assert.equal(landing.window.attendEaseTakeDrop({ name: 'empty.pdf', type: 'application/pdf', size: 0 }), true);
  assert.match(landing.problem.textContent, /empty/i);
  assert.equal(landing.boots.length, 0);

  // Accepts valid PDF, boots once, removes #landing and hands off on ready.
  const pdf = { name: 'sap.pdf', type: 'application/pdf', size: 4200 };
  assert.equal(landing.window.attendEaseTakeDrop(pdf), true);
  assert.equal(landing.problem.textContent, '');
  assert.equal('landing' in landing.dataset, false);
  assert.equal(landing.loader.attrs['aria-label'], 'Opening your report');
  assert.equal(landing.startupText.textContent, 'Opening your report…');
  assert.equal(landing.boots.length, 1);
  assert.equal(landing.window.attendEaseTakeDrop(pdf), false);

  landing.window.dispatchEvent(new Event('attendease-view-ready'));
  assert.equal(landing.isRemoved(), true);
  assert.deepEqual(landing.sentFiles, [pdf]);

  // data-open ignores modified clicks and intercepts plain left click.
  const nav = setupLanding();
  const makeLinkEvent = (overrides = {}) => {
    const e = new Event('click');
    e.button = 0;
    e.ctrlKey = false;
    e.metaKey = false;
    e.shiftKey = false;
    e.altKey = false;
    e.preventDefault = () => { e.prevented = true; };
    Object.assign(e, overrides);
    Object.defineProperty(e, 'target', {
      value: { closest: () => ({ getAttribute: () => '/web/faq' }) },
    });
    return e;
  };
  const ctrlClick = makeLinkEvent({ ctrlKey: true });
  nav.page.dispatchEvent(ctrlClick);
  assert.equal(!!ctrlClick.prevented, false);
  assert.deepEqual(nav.pushedPaths, []);

  const plainClick = makeLinkEvent();
  nav.page.dispatchEvent(plainClick);
  assert.equal(plainClick.prevented, true);
  assert.deepEqual(nav.pushedPaths, ['/web/faq']);
  assert.equal(nav.boots.length, 1);

  // Zero speculative downloads on passive load.
  const passive = setupLanding();
  passive.window.dispatchEvent(new Event('load'));
  await passive.settle();
  assert.deepEqual(passive.fetchedUrls, []);

  // Touch pointerover does not trigger prefetch.
  passive.dispatchIntent('pointerover', 'touch');
  await passive.settle();
  assert.deepEqual(passive.fetchedUrls, []);

  // Low-tier, lightweight, slow/metered, hidden, and unversioned skip even on intent.
  for (const opts of [
    { effects: 'lightweight' },
    { deviceMemory: 4 },
    { hardwareConcurrency: 4 },
    { saveData: true },
    { effectiveType: 'slow-2g' },
    { effectiveType: '2g' },
    { effectiveType: '3g' },
    { downlink: 1.0 },
    { rtt: 500 },
    { hidden: true },
    { baseUrl: '' },
    { baseUrl: 'https://example.test/' },
  ]) {
    const skip = setupLanding(opts);
    skip.dispatchIntent('pointerover', 'mouse');
    skip.dispatchIntent('focusin', '');
    await skip.settle();
    assert.deepEqual(skip.fetchedUrls, [], `expected no prefetch for ${JSON.stringify(opts)}`);
  }

  // Full Blink + ImageDecoder + v8BreakIterator + Segmenter warms chromium variant
  // sequentially via stream reader without allocating arrayBuffer, and never duplicates.
  const chromium = setupLanding();
  chromium.dispatchIntent('pointerover', 'mouse');
  await chromium.settle();
  assert.deepEqual(chromium.fetchedUrls, [
    'https://example.test/v/123abc/main.dart.js',
    'https://example.test/v/123abc/canvaskit/chromium/canvaskit.js',
    'https://example.test/v/123abc/canvaskit/chromium/canvaskit.wasm',
  ]);
  assert.ok(chromium.fetchOpts.every((o) => o.cache === 'force-cache' && o.priority === 'low'));
  assert.ok(chromium.streamReads() > 0);
  assert.equal(chromium.arrayBufferReads(), 0);
  chromium.dispatchIntent('focusin', '');
  await chromium.settle();
  assert.equal(chromium.fetchedUrls.length, 3);

  // Missing Intl.Segmenter matches flutter_bootstrap.js fallback to standard canvaskit.
  const noSegmenter = setupLanding({ hasSegmenter: false });
  noSegmenter.dispatchIntent('focusin', '');
  await noSegmenter.settle();
  assert.deepEqual(noSegmenter.fetchedUrls, [
    'https://example.test/v/123abc/main.dart.js',
    'https://example.test/v/123abc/canvaskit/canvaskit.js',
    'https://example.test/v/123abc/canvaskit/canvaskit.wasm',
  ]);

  // Network degradation mid-flight aborts active prefetch immediately.
  let degradeSignal;
  const degrading = setupLanding({
    fetchImpl: (_url, opts) => {
      degradeSignal = opts.signal;
      return new Promise(() => {});
    },
  });
  degrading.dispatchIntent('pointerover', 'mouse');
  assert.equal(degradeSignal.aborted, false);
  degrading.connection.effectiveType = '3g';
  degrading.connection.dispatchEvent(new Event('change'));
  assert.equal(degradeSignal.aborted, true);

  // Backgrounding tab mid-flight aborts active prefetch immediately.
  let bgSignal;
  const backgrounded = setupLanding({
    fetchImpl: (_url, opts) => {
      bgSignal = opts.signal;
      return new Promise(() => {});
    },
  });
  backgrounded.dispatchIntent('pointerover', 'mouse');
  backgrounded.document.hidden = true;
  backgrounded.document.dispatchEvent(new Event('visibilitychange'));
  assert.equal(bgSignal.aborted, true);
});

test('legal-refresh.js attaches touchmove and indicator only on mobile and guards zoom, hidden tab, and bfcache', () => {
  const window = new EventTarget();
  const phone = Object.assign(new EventTarget(), { matches: false });
  const classList = makeClassList();
  let appended = 0;
  let removed = 0;
  const indicator = {
    className: '',
    parentNode: null,
    classList: makeClassList(),
    style: makeStyle(),
    setAttribute() {},
    remove() { this.parentNode = null; removed++; },
  };
  let reloads = 0;
  let timerFn;
  const listenerOpts = new Map();
  const document = Object.assign(new EventTarget(), {
    hidden: false,
    documentElement: { classList, dataset: {} },
    body: { append(el) { el.parentNode = this; appended++; } },
    createElement: () => indicator,
  });
  const origAdd = document.addEventListener.bind(document);
  const origRemove = document.removeEventListener.bind(document);
  document.addEventListener = (type, fn, opts) => {
    listenerOpts.set(type, opts);
    return origAdd(type, fn, opts);
  };
  document.removeEventListener = (type, fn) => {
    listenerOpts.delete(type);
    return origRemove(type, fn);
  };

  window.scrollY = 0;
  window.visualViewport = { scale: 1 };
  window.location = { reload: () => { reloads++; } };
  const reduced = Object.assign(new EventTarget(), { matches: false });
  window.matchMedia = (query) => query.includes('prefers-') ? reduced : phone;
  window.setTimeout = (fn) => { timerFn = fn; return 1; };

  runInNewContext(legalRefreshJs, {
    window,
    navigator: { hardwareConcurrency: 8 },
    document,
    Event,
    clearTimeout() {},
  });

  // Desktop does not append indicator or attach non-passive touchmove.
  assert.equal(appended, 0);
  assert.equal(listenerOpts.has('touchmove'), false);

  assert.equal(document.documentElement.dataset.attendeaseEffects, 'full');
  reduced.matches = true;
  reduced.dispatchEvent(new Event('change'));
  assert.equal(document.documentElement.dataset.attendeaseEffects, 'lightweight');

  // Mobile appends indicator and attaches touchmove non-passively.
  phone.matches = true;
  phone.dispatchEvent(new Event('change'));
  assert.equal(appended, 1);
  assert.equal(classList.contains('has-pull-refresh'), true);
  assert.equal(listenerOpts.get('touchmove')?.passive, false);

  const touch = (type, y, { x = 10, count = 1, cancelable = true } = {}) => {
    const e = new Event(type);
    e.cancelable = cancelable;
    e.preventDefault = () => { e.prevented = true; };
    e.touches = Array.from({ length: count }, () => ({ clientX: x, clientY: y }));
    document.dispatchEvent(e);
    return e;
  };

  // Pinched zoom ignores pull.
  window.visualViewport.scale = 1.5;
  touch('touchstart', 100);
  touch('touchmove', 220);
  assert.equal(indicator.classList.contains('is-pulling'), false);
  window.visualViewport.scale = 1;

  // Short pull cancels and clears CSS properties; hidden tab also cancels.
  touch('touchstart', 100);
  touch('touchmove', 140);
  assert.equal(indicator.classList.contains('is-pulling'), true);
  document.hidden = true;
  document.dispatchEvent(new Event('visibilitychange'));
  assert.equal(indicator.classList.contains('is-pulling'), false);
  assert.equal(indicator.style.getPropertyValue('--pull-offset'), '');
  document.hidden = false;

  touch('touchstart', 100);
  touch('touchmove', 140);
  touch('touchend', 140);
  assert.equal(indicator.classList.contains('is-pulling'), false);
  assert.equal(indicator.style.getPropertyValue('--pull-offset'), '');
  assert.equal(indicator.style.getPropertyValue('--pull-angle'), '');

  // Full pull triggers reload.
  touch('touchstart', 100);
  touch('touchmove', 220);
  touch('touchend', 220);
  assert.equal(indicator.classList.contains('is-refreshing'), true);
  assert.equal(typeof timerFn, 'function');
  timerFn();
  assert.equal(reloads, 1);

  // bfcache pageshow clears refreshing state.
  const ps = new Event('pageshow');
  ps.persisted = true;
  window.dispatchEvent(ps);
  assert.equal(indicator.classList.contains('is-refreshing'), false);

  // Switching to desktop detaches listeners, class, and indicator element.
  phone.matches = false;
  phone.dispatchEvent(new Event('change'));
  assert.equal(classList.contains('has-pull-refresh'), false);
  assert.equal(listenerOpts.has('touchmove'), false);
  assert.equal(removed, 1);
});

test('static pages preserve copy, use small app icon, safe-area viewport, and skip links', () => {
  for (const [name, html] of [
    ['index.html', indexHtml],
    ['privacy-policy.html', privacyHtml],
    ['delete-account.html', deleteHtml],
  ]) {
    assert.match(html, /viewport-fit=cover/, `${name} missing viewport-fit=cover`);
    assert.match(html, /class="skip-link"/, `${name} missing skip link`);
    assert.match(html, /app_icon_small\.png/, `${name} should use crisp small icon`);
    assert.equal(html.includes('app_icon2.png'), false, `${name} should not load 177KB app_icon2.png`);
    assert.match(html, /app_icon_small\.png"[^>]*decoding="async"/, `${name} icon should decode async`);
  }

  assert.match(indexHtml, /id="landing-content"\s+tabindex="-1"/);
  assert.equal(/<h2[^>]*style=/.test(indexHtml), false);
  assert.match(privacyHtml, /id="main"\s+tabindex="-1"/);
  assert.match(privacyHtml, /parthrathod05066@gmail\.com/);
  assert.match(privacyHtml, /Updated 5 December 2026/);
  assert.match(deleteHtml, /id="main"\s+tabindex="-1"/);
  assert.match(deleteHtml, /parthrathod05066@gmail\.com/);
  assert.match(deleteHtml, /Account deletion is permanent\./);
  assert.match(deleteHtml, /Updated 5 December 2026/);
});

test('CSS protects narrow headers, touch targets, weak devices, accessibility, and printing', () => {
  // Narrow header overflow fix & touch targets
  assert.match(landingCss, /@media \(max-width: 767px\)[\s\S]*?#landing header \.nav\[href="\/web\/faq"\]\s*\{\s*display:\s*none;/);
  assert.match(landingCss, /#landing \.nav\s*\{[\s\S]*?white-space:\s*nowrap/);
  assert.match(landingCss, /#landing \.nav\s*\{[\s\S]*?flex:\s*none/);
  assert.match(landingCss, /#landing \.brand\s*\{[\s\S]*?min-width:\s*0/);
  assert.match(landingCss, /#landing \.brand div\s*\{[\s\S]*?text-overflow:\s*ellipsis/);
  assert.match(legalCss, /\.wordmark\s*\{[\s\S]*?min-height:\s*44px/);
  assert.match(legalCss, /\.theme-toggle\s*\{[\s\S]*?flex:\s*none[\s\S]*?min-width:\s*44px[\s\S]*?min-height:\s*44px/);
  assert.match(indexHtml, /#startup-retry\s*\{[\s\S]*?min-height:\s*44px/);

  // Weak-device & reduced-transparency fallbacks
  assert.match(appearanceCss, /:root\[data-attendease-effects="lightweight"\] \.glass-bar\s*\{[\s\S]*?backdrop-filter:\s*none/);
  assert.match(appearanceCss, /@media \(prefers-reduced-transparency: reduce\)[\s\S]*?backdrop-filter:\s*none/);
  assert.match(appearanceCss, /@supports not \(\(backdrop-filter: blur\(1px\)\)/);
  assert.match(appearanceCss, /@media \(forced-colors: active\)/);
  assert.match(appearanceCss, /:root\[data-attendease-effects="lightweight"\] \.glass-edge\s*\{\s*transition:\s*none;/);

  // Reduced-motion gating, keyboard focus, landscape/zoom, & legal typography/scroll/print polish
  assert.match(indexHtml, /input:not\(\[type="checkbox"\]\):not\(\[type="radio"\]\):not\(\[type="file"\]\)/);
  assert.match(indexHtml, /id="file-error"\s+aria-labelledby="file-error-title"\s+aria-describedby="file-error-desc"/);
  assert.match(indexHtml, /#file-error button:focus-visible,\s*#startup-retry:focus-visible/);
  assert.match(landingCss, /scroll-padding-top:\s*calc\(5rem/);
  assert.match(landingCss, /min-height:\s*52px/);
  assert.match(landingCss, /@supports selector\(:has\(\*\)\)/);
  assert.match(landingCss, /@media \(max-width: 26rem\)[\s\S]*?#landing \.demo label/);
  assert.match(landingCss, /@media \(max-height: 500px\)[\s\S]*?#landing header\s*\{\s*position:\s*static;/);
  assert.match(legalCss, /Inter-SemiBold\.ttf/);
  assert.match(legalCss, /section\[id\]\s*\{[\s\S]*?scroll-margin-top:\s*calc\(5\.5rem/);
  assert.match(legalCss, /@media \(max-height: 500px\)[\s\S]*?\.site-header\s*\{\s*position:\s*static;/);
  assert.match(legalCss, /@media print/);
  assert.match(appearanceCss, /:root\[data-attendease-effects="lightweight"\]\.is-theme-revealing::view-transition-new\(root\)/);
  assert.match(indexHtml, /\[data-attendease-effects="lightweight"\] \.skeleton i/);
  assert.match(indexHtml, /min-width:\s*768px[\s\S]*?--gutter:\s*32px/);
  assert.match(indexHtml, /min-width:\s*1024px[\s\S]*?--gutter:\s*64px/);
});

test('light and dark palette tokens meet WCAG AA text contrast', () => {
  const { light, dark } = parsePaletteVars(appearanceCss);
  const rgb = (hex) => [1, 3, 5].map((i) => parseInt(hex.slice(i, i + 2), 16));
  const over = (fg, a, bg) => fg.map((v, i) => Math.round(v * a + bg[i] * (1 - a)));
  const hexOf = (c) => `#${c.map((v) => v.toString(16).padStart(2, '0')).join('')}`;
  const ltPaneBot = over([255, 255, 255], 0.52, rgb('#eae9e4'));
  const dkPaneTop = over([255, 255, 255], 0.105, rgb('#15171b'));
  const checks = [
    [light.ink, light.page, 'light ink/page'],
    [light.muted, light.page, 'light muted/page'],
    [light.muted, hexOf(ltPaneBot), 'light muted/pane'],
    [light.accent, light.page, 'light accent/page'],
    [light['on-accent'], light.accent, 'light on-accent/accent'],
    [light.danger, light.page, 'light danger/page'],
    [light.danger, hexOf(over(rgb(light.danger), 0.09, ltPaneBot)), 'light danger/danger-soft'],
    [light.ok, light.page, 'light ok/page'],
    [light.ok, hexOf(over(rgb(light.ok), 0.10, ltPaneBot)), 'light ok/ok-soft'],
    [light['on-accent'], hexOf(over([255, 255, 255], 0.14, rgb(light.accent)).map((v) => Math.min(255, Math.round(v * 1.07)))), 'light file hover'],
    [dark.ink, dark.page, 'dark ink/page'],
    [dark.muted, dark.page, 'dark muted/page'],
    [dark.muted, hexOf(dkPaneTop), 'dark muted/pane'],
    [dark.accent, dark.page, 'dark accent/page'],
    [dark['on-accent'], dark.accent, 'dark on-accent/accent'],
    [dark.danger, dark.page, 'dark danger/page'],
    [dark.danger, hexOf(over(rgb(dark.danger), 0.15, dkPaneTop)), 'dark danger/danger-soft'],
    [dark.ok, dark.page, 'dark ok/page'],
    [dark.ok, hexOf(over(rgb(dark.ok), 0.14, dkPaneTop)), 'dark ok/ok-soft'],
  ];
  for (const [fg, bg, label] of checks) {
    assert.ok(contrastRatio(fg, bg) >= 4.5, `${label} contrast below 4.5:1`);
  }
});

test('version_web_build versions index and legal font/icon URLs idempotently', () => {
  const { execFileSync } = require('node:child_process');
  const { mkdtempSync, mkdirSync, writeFileSync, rmSync, existsSync } = require('node:fs');
  const { tmpdir } = require('node:os');
  const dir = mkdtempSync(join(tmpdir(), 'attendease-version-'));
  try {
    mkdirSync(join(dir, 'canvaskit'), { recursive: true });
    mkdirSync(join(dir, 'assets/assets/fonts'), { recursive: true });
    mkdirSync(join(dir, 'assets/assets/icon'), { recursive: true });
    writeFileSync(join(dir, 'main.dart.js'), 'console.log(1);');
    writeFileSync(join(dir, 'flutter_bootstrap.js'), '// boot');
    writeFileSync(join(dir, 'canvaskit/canvaskit.wasm'), 'wasm');
    writeFileSync(join(dir, 'assets/assets/fonts/Inter-Regular.ttf'), 'font');
    writeFileSync(join(dir, 'assets/assets/icon/app_icon_small.png'), 'png');
    writeFileSync(join(dir, 'index.html'), indexHtml);
    writeFileSync(join(dir, 'legal.css'), legalCss);
    writeFileSync(join(dir, 'privacy-policy.html'), privacyHtml);
    writeFileSync(join(dir, 'delete-account.html'), deleteHtml);

    const script = join(rootDir, 'tool/version_web_build.mjs');
    execFileSync(process.execPath, [script, dir]);
    const versionedIndex = readFileSync(join(dir, 'index.html'), 'utf8');
    const match = versionedIndex.match(/attendEaseBuild = '(v\/[0-9a-f]+\/)';/);
    assert.ok(match, 'expected versioned base path');
    const base = match[1];
    assert.ok(existsSync(join(dir, base, 'assets/assets/fonts/Inter-Regular.ttf')));
    assert.ok(existsSync(join(dir, 'assets/assets/fonts/Inter-Regular.ttf')));

    const versionedLegalCss = readFileSync(join(dir, 'legal.css'), 'utf8');
    assert.ok(versionedLegalCss.includes(`url('/${base}assets/assets/fonts/Inter-SemiBold.ttf')`));
    assert.ok(!versionedLegalCss.includes("url('/assets/assets/"));
    for (const page of ['privacy-policy.html', 'delete-account.html']) {
      const html = readFileSync(join(dir, page), 'utf8');
      assert.ok(html.includes(`src="/${base}assets/assets/icon/app_icon_small.png"`));
      assert.ok(!html.includes('src="/assets/assets/'));
    }

    // Running a second time must be a no-op and not double-prefix URLs.
    execFileSync(process.execPath, [script, dir]);
    assert.equal(readFileSync(join(dir, 'legal.css'), 'utf8'), versionedLegalCss);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});
