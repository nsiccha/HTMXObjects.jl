(async function () {
  const checks = {}, selector = '.member[data-key]';
  const get = window.__htmxoDomMembers(selector, ['class', 'data-key']);
  const fixture = document.getElementById('fixture'), left = document.getElementById('left');
  const right = document.getElementById('right');
  const same = name => {
    const expected = Array.from(document.querySelectorAll(selector)), actual = get();
    checks[name] = expected.length === actual.length && expected.every((el, i) => el === actual[i]);
  };
  let wideScans = 0;
  const query = Element.prototype.querySelectorAll;
  Element.prototype.querySelectorAll = function (selector) {
    if (this === document.body || this === document.documentElement) wideScans++;
    return query.call(this, selector);
  };
  try {
    same('initial-order');
    document.getElementById('a').outerHTML = '<i id="replacement" class="member" data-key="a"></i>';
    same('replacement-before-observer');
    const replacement = document.getElementById('replacement');
    replacement.removeAttribute('data-key'); same('attribute-removal');
    replacement.setAttribute('data-key', 'new'); same('attribute-addition');
    fixture.prepend(right); same('moved-subtree-order');
    left.remove(); same('removed-subtree');
    left.querySelector('.member').className = '';
    fixture.append(left); same('detached-attribute-change');
    const parent = document.createElement('section');
    fixture.append(parent);
    parent.innerHTML = '<div><b class="member" data-key="c"></b></div>';
    parent.firstChild.append(document.createElement('span'));
    same('nested-additions');
    right.remove(); fixture.append(right); same('same-task-move');
    replacement.className = 'member';
    await new Promise(resolve => setTimeout(resolve, 0));
    same('observer-delivery');
    for (let i = 0; i < 50; i++) {
      replacement.textContent = 'update ' + i;
      get();
    }
    checks['no-document-rescans'] = wideScans === 0;
  } finally {
    Element.prototype.querySelectorAll = query;
    document.getElementById('checks').textContent = JSON.stringify(checks);
    document.body.dataset.done = 'true';
  }
})().catch(error => { document.getElementById('checks').textContent = String(error.stack); document.body.dataset.done = 'error'; });
