# --- Swipe rows: a row of chips or pills that a phone swipes sideways ---
#
# On a phone a row of filter chips or pills that wraps pushes the content it
# filters off the screen: a gallery's 45 tag chips took 13 rows, a glossary's
# twelve topic pills nine (snag `gallery-and-deck-4a9edd54`). There such a row
# stays one line that the finger swipes sideways: the component's stylesheet
# makes it so under `_SWIPE_ROW_MEDIA`, and this runtime keeps the row's
# current item in view and fades the edge the row is cut at, with a button
# there that scrolls the row. A phone's desktop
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

# The edge a row is cut at (snag `swipe-row-cut-sh-0acbadf0`): a fade alone
# showed nothing where the cut fell in the gap between two items, and the
# row then looked complete. So each cut edge carries a 44 px button with a
# chevron (› or ‹) in the row's text colour, which scrolls the row by what it
# shows. The row is clear under the chevron's outer 28 px and fades over the
# 40 px inside that; an item scrolled into view keeps clear of both.
const _SWIPE_ROW_CUE = 44
const _SWIPE_ROW_CLEAR = 28
const _SWIPE_ROW_FADE = 40

# The rows' own style, which the runtime installs once: the cut edges' fade
# and buttons, for every component's rows alike. A button sits beside its row,
# in the row's parent (made a containing block where it is not one), because
# the fade masks whatever the row itself draws at its edge.
const _SWIPE_ROW_STYLE = let c = _SWIPE_ROW_CLEAR, e = _SWIPE_ROW_CLEAR + _SWIPE_ROW_FADE
    mask(m) = "-webkit-mask-image: $m; mask-image: $m;"
    """
.htmxo-swipe-cue { display: none; }
@media $(_SWIPE_ROW_MEDIA) {
[data-htmxo-swipe-host] { position: relative; }
[data-htmxo-swipe-row][data-htmxo-swipe-cut="right"] { $(mask("linear-gradient(to right, #000 calc(100% - $(e)px), transparent calc(100% - $(c)px))")) }
[data-htmxo-swipe-row][data-htmxo-swipe-cut="left"] { $(mask("linear-gradient(to left, #000 calc(100% - $(e)px), transparent calc(100% - $(c)px))")) }
[data-htmxo-swipe-row][data-htmxo-swipe-cut="both"] { $(mask("linear-gradient(to right, transparent $(c)px, #000 $(e)px, #000 calc(100% - $(e)px), transparent calc(100% - $(c)px))")) }
.htmxo-swipe-cue:not([hidden]) {
    position: absolute; z-index: 1; display: flex; align-items: center; justify-content: flex-start;
    box-sizing: border-box; width: $(_SWIPE_ROW_CUE)px; margin: 0; padding: 0 9px;
    color: inherit; font-size: 1.75rem; font-weight: 600; line-height: 1;
    cursor: pointer; -webkit-user-select: none; user-select: none; -webkit-tap-highlight-color: transparent;
}
.htmxo-swipe-cue[data-htmxo-swipe-cue="right"] { justify-content: flex-end; }
}
"""
end

# `window.htmxoSwipeRow(row, current)` takes a row over: `current` is a
# selector for its current item (the pressed chip, the chosen pill), kept on
# the row as `data-htmxo-swipe-row`. Where the row swipes, that item is
# scrolled into view (sideways only, so the page never moves) when the row is
# taken over, when it changes size or the screen changes, and when the
# component calls again; an item tapped or chosen in the row is scrolled into
# view too. The row names the edge it is cut at, `data-htmxo-swipe-cut` =
# `left`, `right` or `both`, and each such edge shows its button
# (`.htmxo-swipe-cue`, `data-htmxo-swipe-cue` = its side); elsewhere it names
# none and shows none. The buttons are for the finger only: every item stays
# in the Tab order and is read out, so they are hidden from both.
# `window.htmxoSwipeRow.fit(row)` updates that edge alone, after the
# component changed the row's items. Rows due together are measured in one
# frame, and nothing is measured where rows wrap.
const _SWIPE_ROW_SCRIPT = """
(function () {
  if (window.htmxoSwipeRow) return;
  var ROW = matchMedia('$(_SWIPE_ROW_MEDIA)');
  var ROWS = '[data-htmxo-swipe-row]', CUT = 'data-htmxo-swipe-cut', CUE = 'data-htmxo-swipe-cue';
  var STILL = matchMedia('(prefers-reduced-motion: reduce)');
  var style = document.createElement('style');
  style.setAttribute('data-htmxo-swipe-row-style', '');
  style.textContent = $(JSON.json(_SWIPE_ROW_STYLE));
  (document.head || document.documentElement).appendChild(style);
  // $(_SWIPE_ROW_CLEAR + _SWIPE_ROW_FADE) px: a cut edge's clear strip and fade, so an item scrolled into
  // view is under neither. An item too wide for that on both sides (a long
  // topic on a narrow phone) is centred instead, and one wider than the row
  // shows its left end.
  var EDGE = $(_SWIPE_ROW_CLEAR + _SWIPE_ROW_FADE);
  function fit(row) {
    var at = Math.abs(row.scrollLeft), rest = row.scrollWidth - row.clientWidth - at;
    var rtl = getComputedStyle(row).direction === 'rtl';
    var left = rtl ? rest > 1 : at > 1, right = rtl ? at > 1 : rest > 1;
    var cut = ROW.matches ? (left && right ? 'both' : left ? 'left' : right ? 'right' : '') : '';
    if (cut) row.setAttribute(CUT, cut); else row.removeAttribute(CUT);
    if (cut || row.htmxoSwipeCues) place(row, cut);
  }
  // The row's two buttons, made when it is first cut, beside it in its
  // parent, which then holds them in place.
  function cues(row) {
    if (row.htmxoSwipeCues) return row.htmxoSwipeCues;
    var host = row.parentElement, made = {};
    if (getComputedStyle(host).position === 'static') host.setAttribute('data-htmxo-swipe-host', '');
    ['left', 'right'].forEach(function (side) {
      var cue = document.createElement('span');
      cue.className = 'htmxo-swipe-cue';
      cue.setAttribute(CUE, side);
      cue.setAttribute('aria-hidden', 'true');
      cue.hidden = true;
      cue.textContent = side === 'left' ? '‹' : '›';
      cue.addEventListener('click', function (e) { e.preventDefault(); e.stopPropagation(); page(row, side); });
      host.insertBefore(cue, row.nextSibling);
      made[side] = cue;
    });
    // The parent's size changes as what sits above the row in it does.
    if (sizes) sizes.observe(host);
    return row.htmxoSwipeCues = made;
  }
  // Shows the buttons of the edges `cut` names, over those edges.
  function place(row, cut) {
    var c = cues(row);
    c.left.hidden = !/left|both/.test(cut);
    c.right.hidden = !/right|both/.test(cut);
    [c.left, c.right].forEach(function (cue) {
      if (cue.hidden) return;
      cue.style.top = row.offsetTop + 'px';
      cue.style.height = row.offsetHeight + 'px';
      cue.style.left = (cue === c.left ? row.offsetLeft : row.offsetLeft + row.offsetWidth - cue.offsetWidth) + 'px';
    });
  }
  // A tap on an edge's button scrolls the row by what it shows: the first
  // item reaching into that edge comes to the other edge, past its fade.
  function page(row, side) {
    var u = row.getBoundingClientRect(), right = side === 'right';
    var items = Array.prototype.filter.call(row.children, function (e) { return e.getBoundingClientRect().width > 0; });
    if (!right) items.reverse();
    var next = items.find(function (e) {
      var r = e.getBoundingClientRect();
      return right ? r.right > u.right - EDGE : r.left < u.left + EDGE;
    });
    var r = next && next.getBoundingClientRect();
    var by = Math.max(r ? (right ? r.left - u.left - EDGE : u.right - EDGE - r.right) : 0, u.width / 3);
    row.scrollBy({left: right ? by : -by, behavior: STILL.matches ? 'auto' : 'smooth'});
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
    var pad = Math.max(0, Math.min(EDGE, (u.width - r.width) / 2));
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
  // A row's parent is watched once the row has buttons. A row taken out of
  // the page takes its buttons with it.
  var sizes = window.ResizeObserver ? new ResizeObserver(function (entries) {
    entries.forEach(function (e) {
      var t = e.target, row = t.matches(ROWS);
      if (!t.isConnected) {
        sizes.unobserve(t);
        if (row && t.htmxoSwipeCues) { t.htmxoSwipeCues.left.remove(); t.htmxoSwipeCues.right.remove(); t.htmxoSwipeCues = null; }
      } else if (row) later(t, true);
      else Array.prototype.forEach.call(t.children, function (r) { if (r.matches(ROWS)) later(r, false); });
    });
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
      if (ROW.matches) later(row, true); else fit(row);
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
