// Moves a finished web build's app files under v/<hash>/ so browsers can keep
// them for a year: a new release has a new hash, and only index.html is ever
// checked again. Runs by itself before `firebase deploy` (see firebase.json)
// and does nothing to a build it has already handled.
import { createHash } from 'node:crypto';
import { cpSync, existsSync, mkdirSync, readFileSync, readdirSync, renameSync, rmSync, writeFileSync } from 'node:fs';
import { join, relative } from 'node:path';
import { fileURLToPath } from 'node:url';

const out = process.argv[2] ?? fileURLToPath(new URL('../build/web', import.meta.url));
const index = join(out, 'index.html');
const unset = "window.attendEaseBuild = '';";

let html = readFileSync(index, 'utf8');
if (!html.includes(unset)) {
  if (!/attendEaseBuild = 'v\/[0-9a-f]+\/'/.test(html)) throw new Error('index.html has no build path to fill in.');
  console.log('Web build is already versioned.');
  process.exit(0);
}
// Left over from an earlier release built into the same folder.
rmSync(join(out, 'v'), { recursive: true, force: true });

const files = (dir) => readdirSync(dir, { withFileTypes: true }).flatMap((entry) =>
  entry.isDirectory() ? files(join(dir, entry.name)) : [join(dir, entry.name)]);

const scripts = readdirSync(out).filter((name) => /^main\.dart\.js/.test(name) || name === 'flutter_bootstrap.js');
const hash = createHash('sha256');
for (const file of [...scripts.map((name) => join(out, name)), ...files(join(out, 'canvaskit')), ...files(join(out, 'assets'))].sort()) {
  hash.update(relative(out, file)).update(readFileSync(file));
}
const base = `v/${hash.digest('hex').slice(0, 12)}/`;
mkdirSync(join(out, base), { recursive: true });
for (const name of [...scripts, 'canvaskit']) {
  if (existsSync(join(out, name))) renameSync(join(out, name), join(out, base, name));
}
// The legal pages use a few of these from their usual place.
cpSync(join(out, 'assets'), join(out, base, 'assets'), { recursive: true });

html = html.replace(unset, `window.attendEaseBuild = '${base}';`).replaceAll("url('assets/", `url('${base}assets/`);
writeFileSync(index, html);
// Standalone legal pages also share the versioned fonts and icon so browsers
// can cache them immutably instead of revalidating with no-cache.
for (const file of ['legal.css', 'privacy-policy.html', 'delete-account.html']) {
  const path = join(out, file);
  if (!existsSync(path)) continue;
  const updated = readFileSync(path, 'utf8').replaceAll('/assets/assets/', `/${base}assets/assets/`);
  writeFileSync(path, updated);
}
console.log(`Web build versioned as ${base}`);
