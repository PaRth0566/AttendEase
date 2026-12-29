// Run from the repo root with Node 22+ and sharp 0.35.6 available.
// npm install --prefix .dart_tool/icon-tools --no-save sharp@0.35.6
// node tool/export_icons.cjs
const fs = require('node:fs');
const path = require('node:path');
const sharp = require(require.resolve('sharp', {
  paths: [path.resolve('.dart_tool/icon-tools'), __dirname],
}));
const icons = 'assets/icon';
const res = 'android/app/src/main/res';
const svg = fs.readFileSync(icons + '/attendease.svg', 'utf8');
const teal = '#218BAE'; // Slightly more contrast against the charcoal launcher.
const paths = [...svg.matchAll(/<path ([^>]+)\/>/g)].map(([, attributes]) =>
  Object.fromEntries([...attributes.matchAll(/([\w-]+)="([^"]+)"/g)]
    .map(([, key, value]) => [key, value.replace(/\s+/g, ' ')])));
if (paths.length !== 5 || paths.some(p => !p.d || p.transform)) {
  throw new Error('Expected the five paths of the AttendEase mark');
}

// Centre the original artwork (538, 507) in the adaptive safe circle.
// The extra space belongs to the Android layer, not the standalone logo.
const viewport = 1472;
const dx = viewport / 2 - 538;
const dy = viewport / 2 - 507;
const vector = `<?xml version="1.0" encoding="utf-8"?>
<!-- Generated from assets/icon/attendease.svg by tool/export_icons.cjs. -->
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="108dp" android:height="108dp"
    android:viewportWidth="${viewport}" android:viewportHeight="${viewport}">
    <group android:translateX="${dx}" android:translateY="${dy}">
${paths.map(p => {
  const paint = p.stroke
    ? `android:strokeColor="${teal}" android:strokeWidth="${p['stroke-width']}"
            android:strokeLineCap="round" android:strokeLineJoin="round"`
    : `android:fillColor="${teal}"`;
  return `        <path ${paint}
            android:pathData="${p.d}" />`;
}).join('\n')}
    </group>
</vector>
`;
fs.writeFileSync(res + '/drawable/ic_launcher_foreground.xml', vector);

// Render each raster directly from paths. Keep transparent logo exports
// separate from the white PWA tile and charcoal Android adaptive icon.
function png(size, box = 1024, white = false, color = '#1B7695') {
  const edge = Math.min(size * 4, 4096);
  const source = svg.replace('width="1024" height="1024"',
    `width="${edge}" height="${edge}"`)
    .replace('26 -5 1024 1024', `${538-box/2} ${507-box/2} ${box} ${box}`)
    .replaceAll('#1B7695', color);
  const image = sharp(Buffer.from(source)).resize(size);
  if (white) image.flatten({ background: '#ffffff' });
  return image.png().toBuffer();
}

async function exportIcons() {
  for (const [bucket, size] of Object.entries({
    mdpi: 48, hdpi: 72, xhdpi: 96, xxhdpi: 144, xxxhdpi: 192,
  })) {
    fs.writeFileSync(`${res}/mipmap-${bucket}/ic_launcher.png`, await png(size, 920));
  }
  fs.writeFileSync(icons + '/app_icon2.png', await png(1024));
  fs.writeFileSync(icons + '/app_icon_small.png', await png(112));
  fs.writeFileSync(icons + '/adaptive_fg.png', await png(1024, viewport, false, teal));
  for (const size of [192, 512]) {
    fs.writeFileSync(`web/icons/Icon-${size}.png`, await png(size, 960, true));
    fs.writeFileSync(`web/icons/Icon-maskable-${size}.png`, await png(size, 1140, true));
  }
  fs.writeFileSync('web/icons/apple-touch-icon.png', await png(180, 960, true));

  const sizes = [16, 32, 48];
  const header = Buffer.alloc(6 + sizes.length * 16);
  header.writeUInt16LE(1, 2);
  header.writeUInt16LE(sizes.length, 4);
  const parts = [header];
  let offset = header.length;
  for (const [i, size] of sizes.entries()) {
    const bytes = await png(size, 840);
    if (size <= 32) fs.writeFileSync(`web/icons/favicon-${size}.png`, bytes);
    const pos = 6 + i * 16;
    header[pos] = header[pos + 1] = size;
    header.writeUInt16LE(1, pos + 4);
    header.writeUInt16LE(32, pos + 6);
    header.writeUInt32LE(bytes.length, pos + 8);
    header.writeUInt32LE(offset, pos + 12);
    parts.push(bytes);
    offset += bytes.length;
  }
  fs.writeFileSync('web/favicon.ico', Buffer.concat(parts));
}
exportIcons().catch(error => { console.error(error); process.exitCode = 1; });
