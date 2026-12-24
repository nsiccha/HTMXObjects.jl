# What an idiomorph swap keeps: `htmx(...; idiomorph_version)` loads the library
# and this rule set right after it.

"""
    morph_rules_script()

The rules of a page's `morph` swaps, for a page that loads idiomorph with
`htmx(...; idiomorph_version=...)`; the shell adds them itself. A swap with
`hx_swap="morph:outerHTML"` or `"morph:innerHTML"` changes the elements on the
page to match the answer instead of replacing them.

The answer cannot know what the reader has opened since, so these stay as they
are on the page:

- a `<details>` the reader opened or closed;
- a table row's open or closed detail ([`master_detail_table`](@ref)), and a
  `detail_url` detail that has loaded: it loads again when its URL changes;
- the text in the field that has the focus.

The tables bring back open branches, the search and the selection themselves,
as after any swap. A sort needs the server: see [`sortable_table`](@ref).

`data_htmxo_morph="server"` on an element of the answer lets the answer decide
for it and everything inside, for example to close a section once its form is
saved. On a table row it covers the row's detail too.

Idiomorph matches elements by `id`. Give a `<details>` in a list an `id`, or an
entry added above it can take over its place, open or closed.

The rules are idiomorph's defaults (`Idiomorph.defaults`) and call the callbacks
set there before. An app's own rules can wrap them in the same way. Without
idiomorph the script does nothing.
"""
morph_rules_script() = h.script(Raw("""
(function () {
  if (window.htmxoMorphRules || !window.Idiomorph) return;
  window.htmxoMorphRules = true;
  var on = Idiomorph.defaults.callbacks;
  var attribute = on.beforeAttributeUpdated, before = on.beforeNodeMorphed, after = on.afterNodeMorphed;
  // The elements the answer now being swapped in decides for.
  var server = new WeakSet();
  var SLOT = 'htmxo-md-detail-slot';

  function isDetail(n) {
    return n.tagName === 'TR' && n.id.indexOf('detail-') === 0 &&
      Boolean(n.querySelector(':scope > td > .htmxo-md-detail, :scope > td > .' + SLOT));
  }
  function detailOf(row) {
    var d = row.id.indexOf('row-') === 0 && document.getElementById('detail-' + row.id.slice(4));
    return d && isDetail(d) ? d : null;
  }
  function readers(name, n, type) {
    if (server.has(n)) return false;
    if (name === 'open') return n.tagName === 'DETAILS';
    if (name === 'hidden') return isDetail(n);
    if (type !== 'update') return false;
    if (name === 'data-htmxo-detail-open') return true;
    // A tree row's own `aria-expanded` is about its branch, which the table keeps.
    return name === 'aria-expanded' && (n.hasAttribute('data-htmxo-detail-toggle') ||
      (n.tagName === 'TR' && !n.hasAttribute('data-htmxo-tree-open') && Boolean(detailOf(n))));
  }

  Idiomorph.defaults.ignoreActiveValue = true;
  on.beforeAttributeUpdated = function (name, n, type) {
    return readers(name, n, type) ? false : attribute(name, n, type);
  };
  on.beforeNodeMorphed = function (n, fresh) {
    if (n.nodeType === 1 && fresh.nodeType === 1) {
      var row = isDetail(n) && document.getElementById('row-' + n.id.slice(7));
      if (fresh.closest('[data-htmxo-morph="server"]') || (row && server.has(row))) server.add(n);
      else server.delete(n);
      // A detail that has loaded, or is loading, from the same address.
      if (n.classList.contains(SLOT) && !server.has(n) && (n.dataset.loaded === '1' || n.dataset.loading === '1') &&
          n.getAttribute('hx-get') === fresh.getAttribute('hx-get')) return false;
    }
    return before(n, fresh);
  };
  on.afterNodeMorphed = function (n, fresh) {
    if (n.nodeType === 1) {
      // The button's sign came from the answer, its state did not.
      if (n.hasAttribute('data-htmxo-detail-toggle') && n.hasAttribute('data-htmxo-disclosure'))
        n.textContent = n.getAttribute('aria-expanded') === 'true' ? '$(_md_disclosure_glyph(true))' : '$(_md_disclosure_glyph(false))';
      if (n.classList.contains(SLOT) && !n.closest('tr[hidden]') && window.htmxoLoadSlot) htmxoLoadSlot(n);
    }
    return after(n, fresh);
  };
})();
"""))
