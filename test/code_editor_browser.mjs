import assert from 'node:assert/strict';
import {createServer} from 'node:http';
import {execFileSync} from 'node:child_process';
import {readFile, mkdir} from 'node:fs/promises';
import {resolve, extname, join} from 'node:path';
import {chromium} from '../assets/code_editor/node_modules/playwright-core/index.mjs';

const fixture = process.env.CODE_EDITOR_FIXTURE;
assert(fixture, 'Generate a fixture with test/code_editor_fixture.jl and set CODE_EDITOR_FIXTURE');
const evidence = process.env.CODE_EDITOR_EVIDENCE;
if (evidence) await mkdir(evidence, {recursive: true});
const root = resolve(fixture);
const escape = s => s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');
let posts = 0;
const server = createServer(async (req, res) => {
  try {
    const path = new URL(req.url, 'http://localhost').pathname;
    if (path === '/echo') {
      let body = '';
      for await (const chunk of req) body += chunk;
      posts++;
      res.setHeader('content-type', 'text/html');
      res.end(escape(JSON.stringify(Object.fromEntries(new URLSearchParams(body)))));
      return;
    }
    const file = resolve(root, '.' + (path === '/' ? '/index.html' : path === '/fragment' ? '/fragment.html' : path));
    if (!file.startsWith(root + '/')) { res.writeHead(403).end(); return; }
    const types = {'.html': 'text/html; charset=utf-8', '.js': 'application/javascript', '.css': 'text/css'};
    res.setHeader('content-type', types[extname(file)] || 'application/octet-stream');
    res.end(await readFile(file));
  } catch (error) { res.writeHead(404).end(String(error)); }
});
await new Promise(r => server.listen(0, '127.0.0.1', r));
const origin = `http://127.0.0.1:${server.address().port}`;
const browser = await chromium.launch({executablePath: process.env.CHROME || execFileSync('which', ['google-chrome'], {encoding:'utf8'}).trim(),
  headless: true, args: ['--no-sandbox', '--disable-gpu', '--disable-dev-shm-usage']});
const context = await browser.newContext({permissions: ['clipboard-read', 'clipboard-write'], viewport: {width: 1400, height: 1100}});
const page = await context.newPage();
const errors = [];
page.on('pageerror', e => errors.push(String(e)));
// The production assets must be entirely local, including all CodeMirror code.
const external = [];
await context.route('**/*', route => {
  if (!route.request().url().startsWith(origin)) { external.push(route.request().url()); return route.abort(); }
  return route.continue();
});
const api = (method, ...args) => page.evaluate(([method, args]) => window.htmxoCodeEditor[method](...args), [method, args]);
const editor = id => page.locator('[data-htmxo-code-editor]').filter({has: page.locator(`input[type=hidden][name="${id}"]`)});
const body = () => editor('body').locator('.cm-content');
const checks = [];
async function check(name, run) { await run(); checks.push(name); console.log('PASS', name); }
try {
  const original = 'α = "😀"\n# e\u0301 and <markup>\n\n';
  const stream = await readFile(join(root, 'stream.html'), 'utf8');
  await check('head assets wait for complete editor markup during parsing', async () => {
    const textarea = stream.indexOf('<textarea', stream.indexOf('<body'));
    const midText = stream.indexOf('😀', textarea);
    const beforeHost = stream.indexOf('<div', stream.indexOf('</textarea>', textarea));
    const beforeDiagnostics = stream.indexOf('<div', beforeHost + 1);
    assert(0 < textarea && textarea < midText && midText < beforeHost && beforeHost < beforeDiagnostics);
    for (const cut of [textarea, midText, beforeHost, beforeDiagnostics]) {
      await page.goto('about:blank');
      // Separate browser tasks let the observer run between parser chunks.
      await page.evaluate(chunk => {
        document.open();
        window.editorErrors = [];
        document.addEventListener('htmxo:code-editor-error', e => window.editorErrors.push(String(e.detail.error)));
        document.write(chunk);
      }, stream.slice(0, cut));
      assert.equal(await api('getValue', 'model'), null);
      assert.deepEqual(errors, []);
      assert.deepEqual(await page.evaluate(() => window.editorErrors), []);
      assert.equal(await page.locator('.cm-editor, input[name=body]').count(), 0);
      const fallback = page.locator('textarea[name=body]');
      if (cut > textarea) assert.equal(await fallback.isVisible(), true);
      const expected = cut === beforeDiagnostics ? 'typed before mount\n' : original;
      if (cut === beforeDiagnostics) {
        await fallback.fill(expected);
        assert.deepEqual(await page.evaluate(() => new FormData(document.forms[0]).getAll('body')), [expected]);
      }
      await page.evaluate(chunk => document.write(chunk), stream.slice(cut));
      // Mount as soon as the last child arrives, without a DOMContentLoaded rescue.
      assert.equal(await page.evaluate(() => document.readyState), 'loading');
      assert.equal(await api('getValue', 'model'), expected);
      await page.evaluate(() => document.close());
      await page.waitForLoadState('domcontentloaded');
      assert.equal(await page.locator('.cm-editor').count(), 1);
      assert.equal(await page.locator('[data-code-editor-diagnostics] button').count(), expected === original ? 2 : 0);
      assert.deepEqual(await page.evaluate(() => new FormData(document.forms[0]).getAll('body')), [expected]);
      assert.deepEqual(await page.evaluate(() => window.editorErrors), []);
      assert.deepEqual(errors, []);
    }
  });
  await check('complete fragments mount and clean up after DOM ready', async () => {
    const form = stream.slice(stream.lastIndexOf('<form'), stream.lastIndexOf('</form>') + '</form>'.length);
    await page.evaluate(html => { document.body.innerHTML = html; }, form);
    assert.equal(await api('getValue', 'model'), original);
    assert.equal(await page.locator('.cm-editor').count(), 1);
    const edited = 'α\r\nβ\n';
    assert.equal(await api('setValue', 'model', edited), true);
    const removed = await page.locator('form').elementHandle();
    await removed.evaluate(el => el.remove());
    assert.equal(await api('getValue', 'model'), null);
    assert.equal(await removed.evaluate(el => el.querySelector('.cm-editor, input[name=body]')), null);
    assert.equal(await removed.evaluate(el => el.querySelector('textarea[name=body]').hidden), false);
    await removed.evaluate(el => document.body.append(el));
    assert.equal(await api('getValue', 'model'), edited);
    assert.deepEqual(await page.evaluate(() => window.editorErrors), []);
  });
  await page.goto(origin);
  await page.waitForFunction(() => document.querySelectorAll('[data-code-editor-ready]').length === 5);
  await check('exact Unicode/newline/empty form values and HTMX posts', async () => {
    const values = [original, '', '\n', '\r\nα\r\n😀\rX\n', '\t e\u0301\n</textarea><script>window.injected=1</script>\n'];
    for (const value of values) {
      assert.equal(await api('setValue', 'model', value), true);
      assert.equal(await api('getValue', 'model'), value);
      assert.equal(await page.evaluate(() => new FormData(document.querySelector('form')).get('body')), value);
      const before = posts;
      await page.getByRole('button', {name: 'Submit', exact: true}).click();
      await page.waitForFunction(value => { try { return JSON.parse(document.querySelector('#echo').textContent).body === value; } catch { return false; } }, value);
      assert.equal(posts, before + 1);
    }
    assert.equal(await page.evaluate(() => window.injected), undefined);
  });
  await check('keyboard selection, actual clipboard copy/paste, undo and focus escape', async () => {
    await api('setValue', 'model', 'before');
    await body().click();
    await page.keyboard.press('Control+a');
    await page.keyboard.press('Control+c');
    assert.equal(await page.evaluate(() => navigator.clipboard.readText()), 'before');
    await page.evaluate(() => navigator.clipboard.writeText('pasted 😀\nα'));
    await page.keyboard.press('Control+v');
    await page.waitForFunction(() => window.htmxoCodeEditor.getValue('model') === 'pasted 😀\nα');
    await page.keyboard.press('Control+z');
    assert.equal(await api('getValue', 'model'), 'before');
    await page.keyboard.press('Control+y');
    assert.equal(await api('getValue', 'model'), 'pasted 😀\nα');
    await page.keyboard.press('Tab');
    assert.equal(await body().evaluate(el => el.contains(document.activeElement)), false);
    assert.equal(await api('getValue', 'helper'), 'f(x) = x + 1\n');
  });
  await check('typing over multiline selections preserves exact source and form values', async () => {
    const sources = ['alpha\nbeta', 'alpha\nbeta\n', 'alpha\nbeta\n\n', '\n', '\r\nα\r\n😀', 'α😀\ne\u0301'];
    for (const source of sources) for (const method of ['type', 'insertText']) {
      await api('setValue', 'model', source);
      await body().click();
      await page.keyboard.press('Control+a');
      await page.keyboard.press('Control+c');
      assert.equal(await page.evaluate(() => navigator.clipboard.readText()), source);
      await page.keyboard[method]('replacement');
      await page.waitForFunction(() => window.htmxoCodeEditor.getValue('model') === 'replacement', null, {timeout: 2000});
      assert.equal(await page.evaluate(() => new FormData(document.querySelector('form')).get('body')), 'replacement');
      await page.keyboard.press('Control+z');
      assert.equal(await api('getValue', 'model'), source);
      await page.keyboard.press('Control+y');
      assert.equal(await api('getValue', 'model'), 'replacement');
    }
    // A selected suffix must keep the preceding line, and an intentional
    // newline must survive. Trimming getValue()/form values would fail these.
    await api('setValue', 'model', 'keep\nalpha\nbeta');
    await body().click();
    await page.keyboard.press('Control+End');
    await page.keyboard.press('Shift+Home');
    await page.keyboard.press('Shift+ArrowUp');
    assert.equal(await page.evaluate(() => window.getSelection().toString()), 'alpha\nbeta');
    await page.keyboard.insertText('replacement');
    await page.waitForFunction(() => window.htmxoCodeEditor.getValue('model') === 'keep\nreplacement', null, {timeout: 2000});
    await page.keyboard.press('Enter');
    assert.equal(await api('getValue', 'model'), 'keep\nreplacement\n');
    assert.equal(await page.evaluate(() => new FormData(document.querySelector('form')).get('body')), 'keep\nreplacement\n');
  });
  await check('diagnostic scalar offsets, first/last positions, validation and stale results', async () => {
    const value = 'α😀e\u0301\n\n';
    await api('setValue', 'model', value);
    const d = (line, column, end_column=column) => ({source_id: 'model', line, column, end_column, message: 'A source diagnostic'});
    assert.equal(await api('setDiagnostics', 'model', [d(1,1,2),d(1,2,3),d(1,4,5),d(3,1)], value), true);
    for (const [index, selected] of [[0,'α'],[1,'😀'],[2,'\u0301'],[3,'']]) {
      assert.equal(await api('focusDiagnostic', 'model', index), true);
      assert.equal(await page.evaluate(() => window.getSelection().toString()), selected);
    }
    await editor('body').getByRole('button', {name: '1:2 — A source diagnostic'}).click();
    assert.equal(await page.evaluate(() => window.getSelection().toString()), '😀');
    for (const invalid of [d(0,1), d(1,0), d(4,1), d(1,6), d(1,1.5), d(1,3,2), {...d(1,1),source_id:'helper'}, {...d(1,1),end_line:5}])
      assert.equal(await api('setDiagnostics', 'model', [invalid], value), false);
    assert.equal(await api('focusDiagnostic', 'missing', 0), false);
    assert.equal(await api('focusDiagnostic', 'model', -1), false);
    assert.equal(await api('focusDiagnostic', 'model', 0.5), false);
    assert.equal(await api('setDiagnostics', 'model', [d(1,1)], 'older source'), false);
    await body().click();
    await page.keyboard.press('Control+End');
    await page.keyboard.type('x');
    assert.equal(await api('focusDiagnostic', 'model', 0), false);
    assert.equal(await editor('body').locator('[data-code-editor-diagnostics] button').count(), 0);
    await api('setValue', 'model', '');
    assert.equal(await api('setDiagnostics', 'model', [d(1,1)], ''), true);
    assert.equal(await api('focusDiagnostic', 'model', 0), true);
  });
  await check('read-only output, syntax highlighting and independent editors', async () => {
    const output = await api('getValue', 'output');
    await editor('output').locator('.cm-content').click();
    await page.keyboard.press('Control+a');
    await page.keyboard.type('overwrite');
    assert.equal(await api('getValue', 'output'), output);
    await page.keyboard.press('Control+c');
    assert.equal(await page.evaluate(() => navigator.clipboard.readText()), output);
    assert((await editor('output').locator('.tok-keyword, .tok-typeName').count()) > 0);
    assert((await editor('helper').locator('.tok-number').count()) > 0);
  });
  await check('FlatPPL comments, doc-comment prose and model vocabulary', async () => {
    // Each rendered line as [class, text] pairs of its highlighted spans.
    const lines = await editor('flatppl').locator('.cm-content').evaluate(content =>
      [...content.querySelectorAll('.cm-line')].map(line => ({text: line.textContent,
        tokens: [...line.querySelectorAll('[class*="tok-"]')].map(span => [span.className, span.textContent])})));
    const has = (i, cls, text) => assert(lines[i].tokens.some(([c, t]) => c === cls && t === text), `${i}: ${cls} ${text} in ${JSON.stringify(lines[i])}`);
    // The %%% block, fences included, is one comment per line: `for`, `module` and `$` stay prose.
    for (const i of [0, 1, 2, 3]) assert.deepEqual(lines[i].tokens, [['tok-comment', lines[i].text]], JSON.stringify(lines[i]));
    has(4, 'tok-keyword', 'flatppl_compat'); has(4, 'tok-keyword', '='); has(4, 'tok-string', '"0.1"');
    assert.deepEqual(lines[6].tokens, [['tok-comment', '# Five groups, one count each.']]);
    has(7, 'tok-number', '5');
    has(8, 'tok-keyword', '~'); has(8, 'tok-typeName', 'Normal'); has(8, 'tok-comment', '% Population mean of the log rates');
    has(9, 'tok-keyword', 'iid');
    has(10, 'tok-keyword', 'lawof');
    assert(!lines[10].tokens.some(([c, t]) => t === 'record' && c.includes('tok-keyword')));
    if (evidence) for (const theme of ['light', 'dark']) {
      await page.evaluate(theme => document.documentElement.dataset.theme = theme, theme);
      await editor('flatppl').screenshot({path: join(evidence, `flatppl-${theme}.png`)});
    }
    await page.evaluate(() => delete document.documentElement.dataset.theme);
  });
  await check('input/change events exactly once and form reset', async () => {
    await page.evaluate(() => {
      window.editorEvents = [];
      for (const type of ['input','change']) document.querySelector('form').addEventListener(type, e => {
        if (e.target.closest('[data-htmxo-code-editor]')?.querySelector('input[name=body]')) window.editorEvents.push(type);
      });
    });
    await api('setValue', 'model', 'event source');
    await body().click();
    await page.keyboard.press('Control+End');
    await page.keyboard.type('!');
    await page.getByRole('button', {name: 'Submit', exact: true}).focus();
    assert.deepEqual(await page.evaluate(() => window.editorEvents), ['input','input','change']);
    await page.getByRole('button', {name: 'Reset', exact: true}).click();
    await page.waitForFunction(value => window.htmxoCodeEditor.getValue('model') === value, original);
    assert.equal(await api('focusDiagnostic', 'model', 1), true);
  });
  await check('search stays inside the editor form boundary', async () => {
    await body().click();
    const before = await page.evaluate(() => window.editorEvents.length);
    await page.keyboard.press('Control+f');
    const search = editor('body').locator('input[name=search]');
    await search.fill('α');
    assert.equal(await page.evaluate(() => new FormData(document.querySelector('form')).has('search')), false);
    assert.equal(await page.evaluate(() => window.editorEvents.length), before);
    await page.keyboard.press('Escape');
  });
  await check('repeated HTMX swaps clean up editors and do not duplicate events', async () => {
    await page.evaluate(() => {
      window.cardInputs = 0;
      document.addEventListener('input', e => { if (e.target.name === 'card') window.cardInputs++; });
    });
    for (let i=0; i<6; i++) {
      await page.getByRole('button', {name:'Replace source card'}).click();
      await page.waitForFunction(() => window.htmxoCodeEditor.getValue('card') === 'new card\n');
      await api('setValue', 'card', `edited ${i}`);
      assert.equal(await page.locator('#swap-slot .cm-editor').count(), 1);
    }
    assert.equal(await page.evaluate(() => window.cardInputs), 6);
    await page.evaluate(() => document.querySelector('#swap-slot').replaceChildren());
    await page.waitForFunction(() => window.htmxoCodeEditor.getValue('card') === null);
  });
  await check('duplicate identities fail closed and explicit remount preserves exact values', async () => {
    const value = 'α\r\n😀\n';
    await api('setValue', 'helper', value);
    await page.evaluate(() => {
      const root = document.querySelector('input[name=helper]').closest('[data-htmxo-code-editor]');
      window.htmxoCodeEditor.destroy(root);
      window.htmxoCodeEditor.mount(root);
    });
    assert.equal(await api('getValue', 'helper'), value);
    await page.evaluate(() => {
      const root = document.querySelector('input[name=helper]').closest('[data-htmxo-code-editor]');
      const duplicate = root.cloneNode(true);
      duplicate.id = 'duplicate-helper';
      duplicate.querySelector('[data-code-editor-host]').replaceChildren();
      duplicate.querySelector('input[type=hidden]').remove();
      duplicate.querySelector('textarea').hidden = false;
      root.after(duplicate);
    });
    await page.waitForFunction(() => window.htmxoCodeEditor.getValue('helper') === null);
    assert.equal(await api('setValue', 'helper', 'wrong card'), false);
    await page.locator('#duplicate-helper').evaluate(el => el.remove());
    await page.waitForFunction(() => window.htmxoCodeEditor.getValue('helper') !== null);
    assert.equal(await api('getValue', 'helper'), value);
  });
  await check('light/dark desktop views, both scroll axes and accessible labels', async () => {
    const long = Array.from({length: 70}, (_, i) => `value_${i} = "${'long source '.repeat(30)}"`).join('\n');
    await api('setValue', 'model', long);
    for (const width of [1400,980]) for (const theme of ['light','dark']) {
      await page.setViewportSize({width,height:1100});
      await page.evaluate(theme => document.documentElement.dataset.theme = theme, theme);
      await editor('body').locator('label').click();
      assert.equal(await body().evaluate(el => el === document.activeElement), true);
      const geometry = await editor('body').locator('.cm-scroller').evaluate(el => {
        el.scrollLeft = 120; el.scrollTop = 90;
        return {x:el.scrollLeft,y:el.scrollTop, width:el.clientWidth, page:document.documentElement.scrollWidth, viewport:innerWidth};
      });
      assert(geometry.x > 0 && geometry.y > 0, JSON.stringify(geometry));
      assert(geometry.page <= geometry.viewport + 1, JSON.stringify(geometry));
      assert.equal(await page.evaluate(() => getComputedStyle(document.documentElement).fontSize), '16px');
      if (evidence) await page.screenshot({path:join(evidence,`editor-${width}-${theme}.png`),fullPage:true});
    }
  });
  await check('offline inline bundle', async () => {
    await page.goto(origin + '/inline.html');
    await page.waitForFunction(() => window.htmxoCodeEditor?.getValue('offline') !== null);
    assert.equal(await api('getValue', 'offline'), original);
  });
  await check('asset failure leaves a labelled editable named textarea', async () => {
    await page.route('**/code_editor_script.js*', route => route.abort());
    await page.goto(origin);
    const fallback = page.locator('textarea[name=body]');
    assert.equal(await fallback.isVisible(), true);
    await fallback.fill('fallback α\n');
    assert.equal(await page.evaluate(() => new FormData(document.querySelector('form')).get('body')), 'fallback α\n');
    await page.getByRole('button', {name:'Submit', exact:true}).click();
    await page.waitForFunction(() => document.querySelector('#echo').textContent.includes('fallback'));
    assert.equal(await page.locator('.cm-editor').count(), 0);
    await page.unroute('**/code_editor_script.js*');
  });
  await check('initialization failure restores the native control', async () => {
    await page.addInitScript(() => {
      const original = Element.prototype.appendChild;
      Element.prototype.appendChild = function(child) {
        if (this.hasAttribute('data-code-editor-host')) throw Error('Injected construction failure');
        return original.call(this, child);
      };
      window.initializationErrors = 0;
      document.addEventListener('htmxo:code-editor-error', () => window.initializationErrors++);
    });
    await page.goto(origin);
    await page.waitForFunction(() => window.initializationErrors >= 4);
    const fallback = page.locator('textarea[name=body]');
    assert.equal(await fallback.isVisible(), true);
    assert.equal(await page.locator('.cm-editor').count(), 0);
    await fallback.fill('still editable');
    assert.equal(await page.evaluate(() => new FormData(document.querySelector('form')).get('body')), 'still editable');
  });
  await check('no-JavaScript fallback remains a working form', async () => {
    const noJS = await browser.newContext({javaScriptEnabled:false});
    try {
      const fallbackPage = await noJS.newPage();
      await fallbackPage.goto(origin);
      assert.equal(await fallbackPage.locator('textarea[name=body]').isVisible(), true);
      await fallbackPage.locator('textarea[name=body]').fill('no script α');
      assert.equal(await fallbackPage.locator('textarea[name=body]').inputValue(), 'no script α');
    } finally { await noJS.close(); }
  });
  assert.deepEqual(errors, []);
  assert.deepEqual(external, []);
  console.log(JSON.stringify({passed: checks.length, checks, externalRequests: external.length, pageErrors: errors.length}));
} finally {
  await browser.close();
  await new Promise(r => server.close(r));
}
