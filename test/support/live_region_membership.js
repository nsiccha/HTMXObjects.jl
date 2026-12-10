(async function () {
  const checks = {}, sleep = ms => new Promise(resolve => setTimeout(resolve, ms));
  const check = (name, value) => { checks[name] = !!value; };
  const region = document.getElementById('region');
  const fragment = (id, key, trigger = 'sse:refresh-' + key) => {
    const el = document.createElement('div');
    el.id = id; el.dataset.key = key; el.setAttribute('hx-trigger', trigger);
    el.innerHTML = '<span>content</span>';
    return el;
  };
  const keys = r => new URL(r.__htmxoLive.source.url).searchParams.getAll('key').sort().join(',');
  const emit = (r, name) => r.__htmxoLive.source.dispatchEvent(new Event(name));
  const delivered = [];
  window.htmx = {trigger(el, name) { if (name.startsWith('sse:')) delivered.push(el.id + ':' + name); }};
  const first = fragment('first', 'a'), second = fragment('second', 'a');
  region.append(first, second);
  await sleep(100);
  check('shared-key-stream', keys(region) === 'a');
  const source = region.__htmxoLive.source;
  let wideScans = 0;
  const query = Element.prototype.querySelectorAll;
  Element.prototype.querySelectorAll = function (selector) {
    if (this === region || this === document.body || this === document.documentElement) wideScans++;
    return query.call(this, selector);
  };
  try {
    for (let i = 0; i < 50; i++) first.firstChild.textContent = 'update ' + i;
    first.dispatchEvent(new CustomEvent('htmx:afterSettle', {bubbles: true}));
    await sleep(100);
    check('content-update-no-region-scan', wideScans === 0);
    check('content-update-keeps-stream', region.__htmxoLive.source === source);
    const replacement = fragment('replacement', 'a');
    first.replaceWith(replacement);
    emit(region, 'refresh-a'); // Before MutationObserver delivery.
    check('replacement-current-at-dispatch', delivered.includes('replacement:sse:refresh-a') &&
      delivered.includes('second:sse:refresh-a') && !delivered.some(x => x.startsWith('first:')));
    check('dispatch-no-region-scan', wideScans === 0);
    await sleep(100);
    check('same-key-keeps-stream', region.__htmxoLive.source === source);
    replacement.dataset.key = 'b';
    replacement.setAttribute('hx-trigger', 'sse:refresh-b, sse:other consume');
    await sleep(100);
    check('key-change-reconnects', source.closed && keys(region) === 'a,b');
    delivered.length = 0;
    emit(region, 'other'); emit(region, 'refresh-a');
    check('wire-name-index', delivered.join('|') === 'replacement:sse:other|second:sse:refresh-a');
    replacement.removeAttribute('hx-trigger');
    await sleep(100);
    check('trigger-removal-unsubscribes', keys(region) === 'a');
    replacement.setAttribute('data-hx-trigger', 'sse:data-b');
    await sleep(100);
    delivered.length = 0; emit(region, 'data-b');
    check('data-trigger-supported', keys(region) === 'a,b' && delivered.join() === 'replacement:sse:data-b');

    const nested = document.createElement('section');
    nested.dataset.htmxoLiveDiscover = ''; nested.dataset.htmxoLiveBase = '/nested';
    nested.append(fragment('nested-item', 'c'));
    region.append(nested);
    await sleep(100);
    check('nested-region-owns-fragments', keys(region) === 'a,b' && keys(nested) === 'c');
    nested.append(replacement);
    await sleep(100);
    check('move-transfers-ownership', keys(region) === 'a' && keys(nested) === 'b,c');
    delivered.length = 0; emit(region, 'data-b'); emit(nested, 'data-b');
    check('move-dispatches-once', delivered.join() === 'replacement:sse:data-b');

    const outer = region.__htmxoLive.source;
    second.remove(); region.append(second); // A move within one delivery batch.
    await sleep(100);
    check('same-batch-move-keeps-stream', region.__htmxoLive.source === outer);
    second.remove();
    await sleep(100);
    check('empty-region-closes-stream', outer.closed && region.__htmxoLive.source === null);
    const nestedSource = nested.__htmxoLive.source;
    nested.remove();
    await sleep(100);
    check('removed-region-tears-down', nestedSource.closed && !nested.__htmxoLive);
    region.append(fragment('last', 'last'));
    window.htmxoLiveRegion.resync();
    check('explicit-resync', keys(region) === 'last');
  } finally {
    Element.prototype.querySelectorAll = query;
    document.getElementById('checks').textContent = JSON.stringify(checks);
    document.body.dataset.done = 'true';
  }
})().catch(error => { document.getElementById('checks').textContent = String(error.stack); document.body.dataset.done = 'error'; });
