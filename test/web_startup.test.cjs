const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const { join } = require('node:path');
const { test } = require('node:test');
const { runInNewContext } = require('node:vm');

const startup = readFileSync(join(__dirname, '../web/startup.js'), 'utf8');

function browser({ cores = 8, memory = 8, software = false, reduceMotion = false, landing = false, build = '' } = {}) {
  const window = new EventTarget();
  const motion = Object.assign(new EventTarget(), { matches: reduceMotion });
  const transparency = Object.assign(new EventTarget(), { matches: false });
  const dataset = landing ? { landing: '' } : {};
  window.attendEaseBuild = build;
  const scripts = [];
  const nodes = new Map();
  const frames = new Map();
  const timers = new Map();
  const marks = [];
  let reloads = 0;
  let timerId = 0;
  window.OffscreenCanvas = class extends EventTarget {
    width = 800;
    height = 600;
    getContext() { return {}; }
  };
  let time = 0;
  let frameId = 0;
  const document = Object.assign(new EventTarget(), {
    baseURI: 'https://example.test/preview/',
    hidden: false,
    documentElement: { dataset },
    createElement: () => ({}),
    head: { append: (node) => scripts.push(node.src) },
    getElementById(id) {
      if (!nodes.has(id)) {
        nodes.set(id, Object.assign(new EventTarget(), {
          hidden: id === 'startup-error',
          setAttribute() {},
        }));
      }
      return nodes.get(id);
    },
  });
  window.matchMedia = query => query.includes('transparency') ? transparency : motion;
  runInNewContext(startup, {
    window, document, URL, Event,
    navigator: { hardwareConcurrency: cores, deviceMemory: memory },
    sessionStorage: { getItem: () => software ? '1' : null, setItem() {} },
    location: { reload() { reloads++; } },
    performance: { now: () => time, mark(name) { marks.push(name); } },
    requestAnimationFrame: (fn) => { frames.set(++frameId, fn); return frameId; },
    cancelAnimationFrame: (id) => frames.delete(id),
    setTimeout(fn, delay) { timers.set(++timerId, { fn, delay }); return timerId; },
    clearTimeout(id) { timers.delete(id); },
  });

  return {
    window, document, motion, transparency, dataset, frames, scripts,
    marks, timers,
    get reloads() { return reloads; },
    fireTimer(delay) {
      const timer = [...timers].find(([, value]) => value.delay === delay);
      assert.ok(timer, 'expected a scheduled timer');
      timers.delete(timer[0]);
      timer[1].fn();
    },
    restore() {
      window.dispatchEvent(Object.assign(new Event('pageshow'), { persisted: true }));
    },
    ready: () => window.dispatchEvent(new Event('attendease-view-ready')),
    interact() {
      time += 3100;
      window.dispatchEvent(new Event('pointerdown'));
    },
    step(ms) {
      time += ms;
      const current = [...frames.values()];
      frames.clear();
      for (const frame of current) frame(time);
    },
  };
}

test('stable 60 Hz and 120 Hz keep full effects without an idle frame loop', () => {
  for (const hz of [60, 120]) {
    const page = browser();
    assert.equal(page.frames.size, 0);
    page.ready();
    for (let i = 0; i < 21; i++) page.step(1000 / hz);
    assert.equal(page.dataset.attendeaseEffects, 'full');
    assert.equal(page.frames.size, 0);
    assert.equal(page.window.attendEaseRendererConfig.canvasKitBaseUrl,
      'https://example.test/preview/canvaskit/');
  }
});

test('30 Hz uses lightweight effects and two smooth samples restore full effects', () => {
  const page = browser();
  page.ready();
  for (let i = 0; i < 21; i++) page.step(1000 / 30);
  assert.equal(page.dataset.attendeaseEffects, 'lightweight');
  page.interact();
  for (let i = 0; i < 21; i++) page.step(1000 / 60);
  assert.equal(page.dataset.attendeaseEffects, 'lightweight');
  page.interact();
  for (let i = 0; i < 21; i++) page.step(1000 / 60);
  assert.equal(page.dataset.attendeaseEffects, 'full');
});

test('missed frames and reduced-motion preferences use lightweight effects', () => {
  const page = browser();
  page.ready();
  for (let i = 0; i < 21; i++) page.step(i % 3 === 0 ? 33 : 16);
  assert.equal(page.dataset.attendeaseEffects, 'lightweight');

  const reduced = browser({ reduceMotion: true });
  assert.equal(reduced.dataset.attendeaseEffects, 'lightweight');
  reduced.ready();
  assert.equal(reduced.frames.size, 0);
  assert.equal(browser({ cores: 2 }).dataset.attendeaseEffects, 'lightweight');
});

test('backgrounding cancels the current sample and resumes with a clean window', () => {
  const page = browser();
  page.ready();
  page.step(17);
  page.document.hidden = true;
  page.document.dispatchEvent(new Event('visibilitychange'));
  page.step(9000);
  assert.equal(page.frames.size, 0);
  page.document.hidden = false;
  page.document.dispatchEvent(new Event('visibilitychange'));
  for (let i = 0; i < 21; i++) page.step(17);
  assert.equal(page.dataset.attendeaseEffects, 'full');
});

test('a landing visit starts the app once, only when asked', () => {
  const page = browser({ landing: true, build: 'v/abc/' });
  assert.deepEqual(page.scripts, []);
  page.window.attendEaseBoot();
  page.window.attendEaseBoot();
  assert.deepEqual(page.scripts, ['v/abc/flutter_bootstrap.js']);
  assert.equal(page.window.attendEaseRendererConfig.entrypointBaseUrl,
    'https://example.test/preview/v/abc/');
  assert.deepEqual(browser().scripts, ['flutter_bootstrap.js']);
});

test('modest hardware and CPU fallback skip sampling from first paint', () => {
  for (const config of [{ cores: 4 }, { memory: 4 }, { software: true }]) {
    const page = browser(config);
    page.ready();
    page.interact();
    assert.equal(page.dataset.attendeaseEffects, 'lightweight');
    assert.equal(page.frames.size, 0);
  }
  assert.equal(browser({ cores: 0, memory: 0 }).dataset.attendeaseEffects, 'full');
});

test('live preferences suspend sampling until both restrictions clear', () => {
  const page = browser();
  page.ready();
  let changes = 0;
  page.window.addEventListener('attendease-effects-changed', () => changes++);
  for (const preference of [page.transparency, page.motion]) {
    preference.matches = true;
    preference.dispatchEvent(new Event('change'));
    assert.equal(page.frames.size, 0);
    assert.equal(page.dataset.attendeaseEffects, 'lightweight');
  }
  page.transparency.matches = false;
  page.transparency.dispatchEvent(new Event('change'));
  assert.equal(changes, 1);
  page.motion.matches = false;
  page.motion.dispatchEvent(new Event('change'));
  assert.equal(changes, 2);
  assert.equal(page.frames.size, 1);
});

test('rejected Flutter bootstrap offers immediate retry and respects a ready view', async () => {
  const { window, document, ready } = browser();
  const template = readFileSync(join(__dirname, '../web/flutter_bootstrap.js'), 'utf8');
  await runInNewContext(template.replace(/{{flutter_\w+}}/g, ''), {
    window, Event, console: { error() {} },
    _flutter: { loader: { async load() { throw Error('offline'); } } },
  });
  const fallback = document.getElementById('startup-error');
  assert.equal(fallback.hidden, false);
  ready();
  window.dispatchEvent(new Event('attendease-boot-failed'));
  assert.equal(fallback.hidden, true);
});

async function bootstrap(page) {
  const template = readFileSync(join(__dirname, '../web/flutter_bootstrap.js'), 'utf8');
  let options;
  await runInNewContext(template.replace(/{{flutter_\w+}}/g, ''), {
    window: page.window, Event,
    _flutter: { loader: { async load(value) { options = value; } } },
  });
  return options;
}

test('engine and runner failures after loader resolution offer immediate retry', async () => {
  for (const phase of ['engine', 'runner']) {
    const page = browser({ software: true, build: 'v/abc/' });
    const options = await bootstrap(page);
    assert.equal(options.config, page.window.attendEaseRendererConfig);
    await options.onEntrypointLoaded({
      async initializeEngine(config) {
        assert.equal(config, options.config);
        if (phase === 'engine') throw Error('sensitive details');
        return { async runApp() { throw Error('sensitive details'); } };
      },
    });
    assert.equal(page.document.getElementById('startup-error').hidden, false);
    assert.equal(page.timers.size, 0);
    assert.equal(page.marks.at(-1), 'attendease-boot-failed');
    assert.doesNotMatch(JSON.stringify(page.marks), /sensitive|abc/);
    page.document.getElementById('startup-retry').dispatchEvent(new Event('click'));
    assert.equal(page.reloads, 1);
  }
});

test('successful bootstrap passes renderer config and records only phase names', async () => {
  const page = browser({ landing: true, software: true });
  assert.deepEqual(page.marks, []);
  page.window.attendEaseBoot();
  const options = await bootstrap(page);
  await options.onEntrypointLoaded({
    async initializeEngine(config) {
      assert.equal(config.canvasKitForceCpuOnly, true);
      return { runApp: page.ready };
    },
  });
  assert.deepEqual(page.marks, [
    'attendease-boot', 'attendease-bootstrap', 'attendease-entrypoint',
    'attendease-engine-ready', 'attendease-view-ready',
  ]);
  assert.equal(page.timers.size, 0);
});

test('only the current versioned entrypoint script failure triggers retry', () => {
  const page = browser({ build: 'v/abc/' });
  const fallback = page.document.getElementById('startup-error');
  function fail(tagName, src) {
    const event = new Event('error');
    Object.defineProperty(event, 'target', { value: { tagName, src } });
    page.window.dispatchEvent(event);
  }
  const url = 'https://example.test/preview/v/abc/main.dart.js';
  fail('LINK', url);
  fail('SCRIPT', url.replace('abc', 'old'));
  assert.equal(fallback.hidden, true);
  fail('SCRIPT', url);
  assert.equal(fallback.hidden, false);
  page.ready();
  assert.equal(fallback.hidden, true);
});

test('page cache suspends the startup timeout and allows late first paint', () => {
  const page = browser();
  assert.equal(page.timers.size, 1);
  page.window.dispatchEvent(new Event('pagehide'));
  assert.equal(page.timers.size, 0);
  page.restore();
  page.fireTimer(20000);
  const fallback = page.document.getElementById('startup-error');
  assert.equal(fallback.hidden, false);
  page.ready();
  assert.equal(fallback.hidden, true);
  page.window.dispatchEvent(new Event('pagehide'));
  assert.equal(page.frames.size, 0);
  page.restore();
  assert.equal(page.frames.size, 1);
  assert.equal(page.timers.size, 0);
});

test('graphics recovery cancels on pagehide and reloads only once on resume', () => {
  const page = browser();
  page.ready();
  const canvas = new page.window.OffscreenCanvas();
  canvas.getContext('webgl2');
  canvas.dispatchEvent(new Event('webglcontextlost'));
  assert.equal(page.frames.size, 0);
  assert.equal(page.timers.size, 1);
  page.window.dispatchEvent(new Event('pagehide'));
  assert.equal(page.timers.size, 0);
  page.restore();
  page.document.dispatchEvent(new Event('visibilitychange'));
  assert.equal(page.timers.size, 1);
  page.fireTimer(100);
  assert.equal(page.reloads, 1);
});
