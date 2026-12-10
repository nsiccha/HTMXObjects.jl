import {build} from 'esbuild';
import {readFile, writeFile} from 'node:fs/promises';
// Fails the build when the vendored FlatPPL word list has a category without a style.
import './flatppl.js';
const result = await build({entryPoints: ['editor.js'], bundle: true, minify: true,
  format: 'iife', target: ['es2020'], outfile: 'bundle.js', metafile: true,
  legalComments: 'eof', charset: 'utf8'});
// Ship every bundled dependency's license with the checked-in, offline bundle:
// npm packages, and files vendored under vendor/<name>/ with their LICENSE.
const packages = new Set(), vendored = new Set();
for (const input of Object.keys(result.metafile.inputs)) {
  const parts = input.split('/');
  if (input.startsWith('node_modules/'))
    packages.add(parts[1].startsWith('@') ? parts.slice(0, 3).join('/') : parts.slice(0, 2).join('/'));
  else if (input.startsWith('vendor/')) vendored.add(parts.slice(0, 2).join('/'));
}
const notices = [];
for (const path of [...packages].sort()) {
  const pkg = JSON.parse(await readFile(`${path}/package.json`, 'utf8'));
  const license = await readFile(`${path}/LICENSE`, 'utf8');
  notices.push(`${pkg.name} ${pkg.version}\n${license}`);
}
for (const path of [...vendored].sort())
  notices.push(`${path.slice('vendor/'.length)} (vendored files, see README.md)\n${await readFile(`${path}/LICENSE`, 'utf8')}`);
await writeFile('LICENSES.txt', notices.join('\n\n'));
