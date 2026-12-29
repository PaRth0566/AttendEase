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
    getContext() { return this.context ?? {}; }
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
  const sample = (frame) => { for (let i = 0; i < 21; i++) page.step(frame(i)); };
  const janky = (i) => i % 3 === 0 ? 33 : 16;
  const smooth = () => 16;
  // One bad moment, such as a page being built, does not restyle everything.
  sample(janky);
  assert.equal(page.dataset.attendeaseEffects, 'full');
  page.interact();
  sample(janky);
  assert.equal(page.dataset.attendeaseEffects, 'lightweight');
  for (let i = 0; i < 2; i++) { page.interact(); sample(smooth); }
  assert.equal(page.dataset.attendeaseEffects, 'full');
  // A device that slows down again stays lightweight instead of alternating.
  for (let i = 0; i < 2; i++) { page.interact(); sample(janky); }
  assert.equal(page.dataset.attendeaseEffects, 'lightweight');
  for (let i = 0; i < 3; i++) { page.interact(); sample(smooth); }
  assert.equal(page.dataset.attendeaseEffects, 'lightweight');

  // Neither does redrawing the page in another theme.
  const themed = browser();
  themed.ready();
  for (let i = 0; i < 21; i++) themed.step(janky(i));
  themed.interact();
  themed.step(33);
  themed.window.dispatchEvent(new Event('attendease-mode'));
  assert.equal(themed.frames.size, 0);
  themed.window.dispatchEvent(new Event('pointerdown'));
  assert.equal(themed.frames.size, 0);
  assert.equal(themed.dataset.attendeaseEffects, 'full');

  const reduced = browser({ reduceMotion: true });
  assert.equal(reduced.dataset.attendeaseEffects, 'lightweight');
  reduced.ready();
  assert.equal(reduced.frames.size, 0);
  assert.equal(browser({ cores: 2 }).dataset.attendeaseEffects, 'lightweight');
});

test('a theme change draws from a timer while the browser holds the old page', async () => {
  const page = browser();
  // Boot has already happened; share the frames of a page that has them.
  const landing = browser({ landing: true });
  const { window, timers } = landing;
  const native = new Map();
  let id = 0;
  window.requestAnimationFrame = (fn) => { native.set(++id, fn); return id; };
  window.cancelAnimationFrame = (at) => native.delete(at);
  window.attendEaseBoot();
  const drawn = [];
  const fire = () => landing.fireTimer(0);

  // Ordinary frames still come from the browser, once.
  window.requestAnimationFrame(() => drawn.push('usual'));
  native.get(1)(16);
  assert.deepEqual(drawn, ['usual']);
  native.clear();

  assert.equal(page.window.attendEaseRevealView({}, () => {}), false);
  window.attendEaseReveal = (rect, update) => update();
  let finish;
  window.requestAnimationFrame(() => drawn.push('pending'));
  const cancelled = window.requestAnimationFrame(() => drawn.push('cancelled'));
  window.cancelAnimationFrame(cancelled);
  const shown = window.attendEaseRevealView({}, () => {
    window.requestAnimationFrame(() => drawn.push('theme'));
    return new Promise((resolve) => { finish = resolve; });
  });
  fire();
  assert.deepEqual(drawn, ['usual', 'pending', 'theme']);
  assert.equal(native.size, 0, 'the browser must not run them again');

  // The first change ending must not leave a second one without frames.
  let finishSecond;
  const second = window.attendEaseRevealView({}, () => new Promise((resolve) => { finishSecond = resolve; }));
  finish();
  await shown;
  window.requestAnimationFrame(() => drawn.push('second'));
  fire();
  assert.equal(drawn.at(-1), 'second');
  finishSecond();
  await second;
  window.requestAnimationFrame(() => drawn.push('after'));
  assert.equal([...timers.values()].some((timer) => timer.delay === 0), false);
  assert.equal(native.size, 1);

  // Finishing before the hurried timer fires cancels it so native rAF resumes.
  let finishQuick;
  const quick = window.attendEaseRevealView({}, () => new Promise((resolve) => { finishQuick = resolve; }));
  assert.equal([...timers.values()].some((timer) => timer.delay === 0), true);
  finishQuick();
  await quick;
  assert.equal([...timers.values()].some((timer) => timer.delay === 0), false);
  native.clear();

  // Cancelling a sibling queued frame inside a hurried callback skips it.
  let finishSibling;
  let siblingId;
  const siblingOrder = [];
  window.requestAnimationFrame(() => {
    siblingOrder.push('first');
    window.cancelAnimationFrame(siblingId);
  });
  siblingId = window.requestAnimationFrame(() => siblingOrder.push('skipped'));
  const siblingRun = window.attendEaseRevealView({}, () => new Promise((resolve) => { finishSibling = resolve; }));
  fire();
  assert.deepEqual(siblingOrder, ['first']);
  finishSibling();
  await siblingRun;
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

test('the first real picture opens the page without waiting for a report', async () => {
  const page = browser();
  const shown = [];
  let ready = 0;
  page.window.addEventListener('attendease-view-ready', () => ready++);
  const canvas = new page.window.OffscreenCanvas();
  canvas.context = Object.create({ transferFromImageBitmap: (picture) => shown.push(picture) });
  const context = canvas.getContext('bitmaprenderer');
  const loader = page.document.getElementById('startup-loader');

  context.transferFromImageBitmap(null);
  context.transferFromImageBitmap({ width: 1, height: 1 });
  await Promise.resolve();
  assert.equal(ready, 0);
  context.transferFromImageBitmap({ width: 800, height: 600 });
  context.transferFromImageBitmap({ width: 800, height: 600 });
  assert.equal(shown.length, 4);
  assert.notEqual(loader.hidden, true);
  await Promise.resolve();
  assert.equal(loader.hidden, true);
  assert.equal(ready, 1);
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
