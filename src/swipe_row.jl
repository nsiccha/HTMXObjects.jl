# --- Swipe rows: a row of chips or pills that a phone swipes sideways ---
#
# On a phone a row of filter chips or pills that wraps pushes the content it
# filters off the screen: a gallery's 45 tag chips took 13 rows, a glossary's
# twelve topic pills nine (snag `gallery-and-deck-4a9edd54`). There such a row
# stays one line that the finger swipes sideways: the component's stylesheet
# makes it so under `_SWIPE_ROW_MEDIA`, and this runtime keeps the row's
# current item in view and fades the edge the row is cut at. A phone's desktop
# view, a tablet and a mouse keep the wrapping row.
#
# The components hand their rows over as they set up: `gallery_grid`'s tag
# chips (`gallery_controls_script`), `card_deck`'s group pills
# (`card_deck_script`) and a `tabset`'s tab bar (`tabset_script`, snag
# `used-htmxobjects-1608a157`). Each carries the runtime, which installs once.

# Where a row swipes instead of wrapping: a touch screen narrower than 576 px
# (Pico's first width step), which is a phone in its mobile view. The
# stylesheets that make the row one line name the same text; a test holds
# them to it.
const _SWIPE_ROW_MEDIA = "(max-width: 575.98px) and (pointer: coarse)"

# `window.htmxoSwipeRow(row, current)` takes a row over: `current` is a
# selector for its current item (the pressed chip, the chosen pill), kept on
# the row as `data-htmxo-swipe-row`. Where the row swipes, that item is
# scrolled into view (sideways only, so the page never moves) when the row is
# taken over, when it changes size or the screen changes, and when the
# component calls again; an item tapped or chosen in the row is scrolled into
# view too. The row names the edge it is cut at, `data-htmxo-swipe-cut` =
# `left`, `right` or `both`, which the stylesheet fades; elsewhere it names
# none. `window.htmxoSwipeRow.fit(row)` updates that edge alone, after the
# component changed the row's items. Rows due together are measured in one
# frame, and nothing is measured where rows wrap.
const _SWIPE_ROW_SCRIPT = """
(function () {
  if (window.htmxoSwipeRow) return;
  var ROW = matchMedia('$(_SWIPE_ROW_MEDIA)');
  var ROWS = '[data-htmxo-swipe-row]', CUT = 'data-htmxo-swipe-cut';
  // 40 px: the fade's width, so an item scrolled into view is never under it.
  // An item too wide for that on both sides (a long topic on a narrow phone)
  // is centred instead, and one wider than the row shows its left end.
  var PAD = 40;
  function fit(row) {
    var at = Math.abs(row.scrollLeft), rest = row.scrollWidth - row.clientWidth - at;
    var rtl = getComputedStyle(row).direction === 'rtl';
    var left = rtl ? rest > 1 : at > 1, right = rtl ? at > 1 : rest > 1;
    var cut = ROW.matches ? (left && right ? 'both' : left ? 'left' : right ? 'right' : '') : '';
    if (cut) row.setAttribute(CUT, cut); else row.removeAttribute(CUT);
  }
  // The row's item holding `el`: the row's child it sits in.
  function itemOf(row, el) {
    while (el && el.parentElement !== row) el = el.parentElement;
    return el;
  }
  function reveal(row, item) {
    if (!item) { var named = row.getAttribute('data-htmxo-swipe-row'); item = named ? itemOf(row, row.querySelector(named)) : null; }
    if (!item || row.scrollWidth <= row.clientWidth) return;
    var r = item.getBoundingClientRect(), u = row.getBoundingClientRect();
    var pad = Math.max(0, Math.min(PAD, (u.width - r.width) / 2));
    if (r.left < u.left + pad) row.scrollLeft -= u.left + pad - r.left;
    else if (r.right > u.right - pad) row.scrollLeft += Math.min(r.right - u.right + pad, r.left - u.left);
  }
  // row -> what to scroll into view first: an item, `true` (its current
  // item) or `false` (nothing, the edge alone).
  var due = new Map(), frame = 0;
  function later(row, show) {
    if (!row || !ROW.matches) return;
    var before = due.get(row);
    due.set(row, show instanceof Element ? show : before instanceof Element ? before : Boolean(show || before));
    frame = frame || requestAnimationFrame(function () {
      frame = 0;
      var rows = Array.from(due);
      due.clear();
      rows.forEach(function (e) {
        if (!e[0].isConnected) return;
        if (e[1]) reveal(e[0], e[1] instanceof Element ? e[1] : null);
        fit(e[0]);
      });
    });
  }
  // A row's size changes as it first shows (inside a collapsed glossary
  // that opens, say) and as the screen turns.
  var sizes = window.ResizeObserver ? new ResizeObserver(function (entries) {
    entries.forEach(function (e) { if (e.target.isConnected) later(e.target, true); else sizes.unobserve(e.target); });
  }) : null;
  function swipeRow(row, current) {
    if (!(row instanceof Element)) return;
    if (current) row.setAttribute('data-htmxo-swipe-row', current);
    else if (!row.hasAttribute('data-htmxo-swipe-row')) row.setAttribute('data-htmxo-swipe-row', '');
    if (sizes && !row.htmxoSwipeRowSized) { row.htmxoSwipeRowSized = true; sizes.observe(row); }
    later(row, true);
  }
  swipeRow.fit = function (row) { if (row instanceof Element) later(row, false); };
  ROW.addEventListener('change', function () {
    document.querySelectorAll(ROWS).forEach(function (row) {
      if (ROW.matches) later(row, true); else row.removeAttribute(CUT);
    });
  });
  // Scroll events do not bubble; the capture phase sees every row's.
  document.addEventListener('scroll', function (e) {
    var row = e.target;
    if (ROW.matches && row instanceof Element && row.matches(ROWS)) fit(row);
  }, {capture: true, passive: true});
  // A tapped item, or one chosen from the keyboard, comes into view whole.
  function chosen(e) {
    var t = e.target instanceof Element ? e.target : null, row = t && t.closest(ROWS);
    if (row && ROW.matches) later(row, itemOf(row, t));
  }
  document.addEventListener('click', chosen);
  document.addEventListener('change', chosen);
  window.htmxoSwipeRow = swipeRow;
})();
"""
