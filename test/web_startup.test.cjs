const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const { join } = require('node:path');
const { test } = require('node:test');
const { runInNewContext } = require('node:vm');

const startup = readFileSync(join(__dirname, '../web/startup.js'), 'utf8');

function browser({ cores = 8, reduceMotion = false, landing = false, build = '' } = {}) {
  const window = new EventTarget();
  const motion = Object.assign(new EventTarget(), { matches: reduceMotion });
  const dataset = landing ? { landing: '' } : {};
  window.attendEaseBuild = build;
  const scripts = [];
  const nodes = new Map();
  const frames = new Map();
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
  window.matchMedia = () => motion;
  runInNewContext(startup, {
    window, document, URL, Event,
    navigator: { hardwareConcurrency: cores },
    sessionStorage: { getItem: () => null },
    performance: { now: () => time, mark() {} },
    requestAnimationFrame: (fn) => { frames.set(++frameId, fn); return frameId; },
    cancelAnimationFrame: (id) => frames.delete(id),
    setTimeout: () => 0,
    clearTimeout() {},
  });

  return {
    window, document, motion, dataset, frames, scripts,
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
