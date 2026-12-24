# Modal dialogs: `hx_link(url; dialog=...)` opens a page in a box over this one,
# and `dialog_box` is a box for content the page already has. The browser's own
# `<dialog>` keeps Tab inside, closes on Escape and gives the focus back.

const _DIALOG_TEXTS = (en = (close="Close",), de = (close="Schließen",))

# The box a link's page opens in. `dialog_script` makes it when it is first
# needed, so the link's `hx-target` finds it.
const _PAGE_DIALOG = "htmxo-dialog"

_dialog_attrs(::Nothing) = (;)
_dialog_attrs(dialog::Bool) = dialog ? _dialog_attrs("") : (;)
_dialog_attrs(title::AbstractString) =
    (; data_htmxo_dialog=title, hx_target="#$_PAGE_DIALOG-body", hx_swap="innerHTML", aria_haspopup="dialog")

"""
    dialog_box(title, body...; id, attrs...)

A modal dialog with a title, a close button and `body`, closed until something
opens it.

A button opens it by its `id`:

    h.button("Settings"; type="button", data_htmxo_dialog_open="settings")
    dialog_box("Settings", settings_form; id="settings")

Escape and the close button close it, and so does any button inside with
`data-htmxo-dialog-close`, or `HX-Trigger: htmxo:dialog-close` in the answer to
a request sent from it: `hx_response(row; trigger="htmxo:dialog-close",
toast="Saved")`. While it is open, Tab stays inside; afterwards the focus is back
where it was. A script opens it with `document.getElementById(id).showModal()`.

To open another page's content, use [`hx_link`](@ref)`(url; dialog=true)`, which
needs no box of its own. The close button's label is in the page's language,
English or German. Extra attributes go to the `<dialog>`. It needs
[`dialog_script`](@ref) and [`dialog_styles`](@ref), which [`htmx`](@ref) pages
carry.
"""
dialog_box(title, body...; id::AbstractString, class=nothing, attrs...) =
    _dialog_box(title, body, id, _lang_entry(_DIALOG_TEXTS, page_lang()).close;
                class=isnothing(class) ? "htmxo-dialog" : "htmxo-dialog $class", attrs...)

_dialog_box(title, body, id, close; attrs...) =
    h.dialog(; id, aria_labelledby="$id-title", attrs...)(
        h.article(
            h.header(h.h2(title; id="$id-title"),
                     h.button("×"; type="button", aria_label=close, title=close, data_htmxo_dialog_close="")),
            h.div(body...; id="$id-body", class="htmxo-dialog-body")))

"""
    dialog_script()

Client runtime of [`hx_link`](@ref)`(url; dialog=...)` and [`dialog_box`](@ref).
A link's page opens in one box that the script adds to the page. It opens when
the request starts and is emptied when it closes (a request still running is
dropped). A page that fails shows its error article in the box; a request without
an answer closes the box again, and its toast shows on the page. A link inside the
box loads into the same box.

Safe to include more than once. Auto-included by [`htmx`](@ref); include it
yourself only on pages built without the shell.
"""
dialog_script() = h.script(Raw(raw"""
(function () {
  'use strict';
  if (window.htmxoDialogs) return;
  var ID = """ * script_json(_PAGE_DIALOG) * raw""", CLOSE = """ *
        script_json(map(t -> t.close, _DIALOG_TEXTS)) * raw""";
  var MARKUP = """ * script_json(repr("text/html", _dialog_box("", (), _PAGE_DIALOG, ""; class="htmxo-dialog"))) * raw""";
  // The link whose page the box shows, who had the focus, and whether the
  // page has arrived.
  var link = null, opener = null, filled = false;
  window.htmxoDialogs = true;
  function pageBox() {
    var box = document.getElementById(ID);
    if (!box) {
      document.body.insertAdjacentHTML('beforeend', MARKUP);
      box = document.getElementById(ID);
    }
    return box;
  }
  function body() { return document.getElementById(ID + '-body'); }
  function show(box, from) {
    opener = from;
    // `close` first: `showModal` brings a box to the front only when it opens.
    if (box.open) box.close();
    box.showModal();
  }
  function closest(e, selector) { return e.target && e.target.closest ? e.target.closest(selector) : null; }
  // Before htmx or a preload looks for the link's target.
  ['pointerover', 'focusin', 'click'].forEach(function (name) {
    document.addEventListener(name, function (e) { if (closest(e, '[data-htmxo-dialog]')) pageBox(); }, true);
  });
  document.addEventListener('click', function (e) {
    var button = closest(e, '[data-htmxo-dialog-open], [data-htmxo-dialog-close]');
    if (!button || e.defaultPrevented) return;
    var id = button.getAttribute('data-htmxo-dialog-open');
    if (id === null) {
      var around = button.closest('dialog');
      if (around) around.close();
      return;
    }
    var box = document.getElementById(id);
    if (box && box.showModal) show(box, button);
    else console.error('htmxo: no dialog with the id "' + id + '" on this page');
  });
  document.addEventListener('htmx:beforeRequest', function (e) {
    var d = e.detail, from = d.elt, target = d.target;
    if (!target || target !== body() || !from.hasAttribute('data-htmxo-dialog')) return;
    var headers = d.requestConfig && d.requestConfig.headers;
    if (headers && headers['HX-Preloaded'] === 'true') return;
    var box = pageBox(), language = (from.closest('[lang]') || document.documentElement).lang.split('-')[0];
    var close = box.querySelector('[data-htmxo-dialog-close]');
    close.title = CLOSE[language] || CLOSE.en;
    close.setAttribute('aria-label', close.title);
    document.getElementById(ID + '-title').textContent =
      from.getAttribute('data-htmxo-dialog') || from.textContent.replace(/\s+/g, ' ').trim();
    if (!box.contains(from)) {
      target.replaceChildren();
      filled = false;
      show(box, from);
    }
    link = from;
  }, true);
  document.addEventListener('htmx:afterSwap', function (e) { if (e.detail.target === body()) filled = true; }, true);
  document.addEventListener('htmx:afterRequest', function (e) {
    var d = e.detail, box = document.getElementById(ID);
    if (!box || d.target !== body() || ((d.requestConfig || {}).elt || d.elt) !== link) return;
    link = null;
    if (!d.successful && !filled && box.open) box.close();
  });
  document.addEventListener('htmxo:dialog-close', function (e) {
    var around = closest(e, 'dialog');
    if (around && around.open) around.close();
  });
  // `close` does not bubble. The event comes a moment after the box closed, and
  // it may be open again by then.
  document.addEventListener('close', function (e) {
    var box = e.target;
    if (!box.matches || !box.matches('dialog.htmxo-dialog') || box.open) return;
    if (box.id === ID) {
      if (link && window.htmx) htmx.trigger(link, 'htmx:abort');
      link = null;
      body().replaceChildren();
    }
    // A browser that does not focus a link on its click has nothing to go back to.
    var focused = document.activeElement;
    if (opener && opener.isConnected && (!focused || focused === document.body)) opener.focus();
    opener = null;
  }, true);
})();
"""))

"""
    dialog_styles()

Styles of the boxes of [`dialog_script`](@ref): the title and the close button
stay in sight while the content scrolls, and the box fits a narrow screen.
`--htmxo-dialog-width` sets the widest it gets (`48rem`). Included by
[`htmx`](@ref).
"""
dialog_styles() = h.style(Raw(raw"""
.htmxo-dialog > article { display: flex; flex-direction: column; box-sizing: border-box; width: var(--htmxo-dialog-width, 48rem); max-width: 100%; max-height: calc(100dvh - 4rem); overflow: hidden; }
.htmxo-dialog > article > header { display: flex; flex: none; align-items: center; justify-content: space-between; gap: 1rem; }
.htmxo-dialog > article > header > h2 { margin: 0; font-size: 1.25rem; overflow-wrap: anywhere; }
.htmxo-dialog > article > header > button { flex: none; width: 2.5rem; height: 2.5rem; margin: 0; padding: 0; border: 0; border-radius: .25rem; background: none; box-shadow: none; color: inherit; font-size: 1.5rem; line-height: 1; cursor: pointer; }
.htmxo-dialog > article > header > button:is(:hover, :focus-visible) { background: color-mix(in srgb, currentColor 12%, transparent); }
.htmxo-dialog > article > header > button:focus-visible { outline: 2px solid var(--htmxo-accent, Highlight); outline-offset: 1px; }
.htmxo-dialog-body { flex: 1 1 auto; min-height: 4rem; overflow: auto; overscroll-behavior: contain; overflow-wrap: break-word; }
.htmxo-dialog-body > :last-child { margin-bottom: 0; }
"""))
