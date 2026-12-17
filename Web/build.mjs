// Builds the two pages.
//
//   node build.mjs          dist/site (the guest page, for GitHub Pages) and dist/host (the call inside OpenCam)
//   node build.mjs --app    the same, then copies dist/host into ../Resources/Call, where the app finds it

import { build } from 'esbuild';
import { cpSync, mkdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const dist = join(here, 'dist');
const app = process.argv.includes('--app');
const version = JSON.parse(readFileSync(join(here, 'package.json'), 'utf8')).version;
const note = `/* OpenCam call ${version}. Built from Web/ in https://github.com/theopencam/opencam with build.mjs. Do not edit. */`;

rmSync(dist, { recursive: true, force: true });
const site = join(dist, 'site'), guest = join(site, 'guest'), host = join(dist, 'host');
for (const dir of [guest, host]) mkdirSync(dir, { recursive: true });

const common = {
  bundle: true,
  format: 'esm',
  minify: true,
  legalComments: 'none',
  banner: { js: note },
  target: ['chrome100', 'edge100', 'firefox100', 'safari15'],
  logLevel: 'warning',
};

await build({ ...common, entryPoints: [join(here, 'src/guest/main.ts')], outfile: join(guest, 'app.js'), sourcemap: true });
cpSync(join(here, 'src/guest/index.html'), join(guest, 'index.html'));
cpSync(join(here, 'src/guest/style.css'), join(guest, 'style.css'));
cpSync(join(here, '../Resources/Icon/AppIcon.svg'), join(guest, 'icon.svg'));
// The site's front page only points to the app.
writeFileSync(
  join(site, 'index.html'),
  '<!doctype html><meta charset="utf-8"><title>OpenCam</title><meta http-equiv="refresh" content="0; url=https://github.com/theopencam/opencam"><a href="https://github.com/theopencam/opencam">OpenCam</a>\n',
);
writeFileSync(join(site, '.nojekyll'), '');

await build({ ...common, entryPoints: [join(here, 'src/host/main.ts')], outfile: join(host, 'host.js'), target: ['safari17'] });
cpSync(join(here, 'src/host/index.html'), join(host, 'index.html'));
cpSync(join(here, 'src/host/host.css'), join(host, 'host.css'));

if (app) {
  const into = join(here, '../Resources/Call');
  rmSync(into, { recursive: true, force: true });
  cpSync(host, into, { recursive: true });
  console.log(`Copied the call page into ${into}`);
}
console.log('Built dist/site and dist/host');
