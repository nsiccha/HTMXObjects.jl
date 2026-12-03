import {build} from 'esbuild';
import {readFile, writeFile} from 'node:fs/promises';
const result = await build({entryPoints: ['editor.js'], bundle: true, minify: true,
  format: 'iife', target: ['es2020'], outfile: 'bundle.js', metafile: true,
  legalComments: 'eof', charset: 'utf8'});
// Ship every bundled dependency's license with the checked-in, offline bundle.
const packages = new Set();
for (const input of Object.keys(result.metafile.inputs)) {
  if (!input.startsWith('node_modules/')) continue;
  const parts = input.split('/');
  packages.add(parts[1].startsWith('@') ? parts.slice(0, 3).join('/') : parts.slice(0, 2).join('/'));
}
const notices = [];
for (const path of [...packages].sort()) {
  const pkg = JSON.parse(await readFile(`${path}/package.json`, 'utf8'));
  const license = await readFile(`${path}/LICENSE`, 'utf8');
  notices.push(`${pkg.name} ${pkg.version}\n${license}`);
}
await writeFile('LICENSES.txt', notices.join('\n\n'));
