# A button's second action, taken with Ctrl/Cmd-click or a long press. Its label
# shows which of the two the next click takes.

const _ALTERNATE_TEXTS = (
    en = (alternate="{label}: Ctrl/Cmd-click or press and hold",),
    de = (alternate="{label}: mit Strg/Cmd klicken oder gedrückt halten",))

"""
    alternate_button(label, alternate; vals=(;), type="button", title=nothing, attrs...)

A button with a second action: a plain click takes the one named `label`, a
Ctrl/Cmd-click or half a second's press the one named `alternate`. While the key
or the press is held, the button shows `alternate` in the same width, so nothing
moves.

    alternate_button("Restart", "Restart empty"; vals=(; cold=1),
                     hx_post="/restart", hx_swap="none")

`vals` are the values the request sends for the second action only, on top of the
button's own or its form's, and in place of a field of the same name. In a form,
pass `type="submit"`: Enter in a text field is always the plain action. A button
with an `onclick` of its own reads `event.ctrlKey || event.metaKey`; a long press
arrives there as a click with `ctrlKey` set. Ctrl/Cmd+Enter on the focused button
takes the second action too.

`title` is the tooltip; by default it names the second action and how to take it,
in the page's language (English or German). Say in it what a second action that
cannot be undone does: a held key is easily overlooked.

Any other element can have a second action: give it `data_htmxo_alternate` with
the values as a JSON object, or `"{}"`. Only a link cannot, since a Ctrl/Cmd-click
on one opens a new tab ([`modifier_click_script`](@ref)).

It needs [`alternate_script`](@ref) and [`alternate_styles`](@ref), which
[`htmx`](@ref) pages carry.
"""
function alternate_button(label, alternate; vals=(;), type="button", title=nothing, attrs...)
    if isnothing(title)
        name = strip(replace(sprint(_md_label_words!, h.span(alternate)), r"\s+" => " "))
        title = replace(_lang_entry(_ALTERNATE_TEXTS, page_lang()).alternate, "{label}" => name)
    end
    sent = JSON.Object{String,String}(string(k) => string(v) for (k, v) in pairs(vals))
    h.button(; type, title, data_htmxo_alternate=JSON.json(sent), attrs...)(
        h.span(label; class="htmxo-alternate-off"), h.span(alternate; class="htmxo-alternate-on"))
end

"""
    alternate_script()

Client runtime of [`alternate_button`](@ref) and of any element with
`data-htmxo-alternate`. Moving the finger more than 10 pixels, scrolling or
letting go elsewhere cancels a long press.

Safe to include more than once. Auto-included by [`htmx`](@ref); include it
yourself only on pages built without the shell.
"""
alternate_script() = h.script(Raw(raw"""
(function () {
  'use strict';
  if (window.htmxoAlternate) return;
  window.htmxoAlternate = true;
  var SEL = '[data-htmxo-alternate]', HELD = 'data-htmxo-alternate-held', HOLD_MS = 500, SLOP = 10;
  var press = null, dropped = null, submitter = null, submits = new WeakSet();
  function find(t) { return t && t.closest ? t.closest(SEL) : null; }
  function modified(e) { return e.ctrlKey || e.metaKey; }

  // The key: every button on the page shows what a click does now.
  function key(on) { document.documentElement.toggleAttribute('data-htmxo-alternate-key', on); }
  document.addEventListener('keydown', function (e) {
    if (e.key === 'Control' || e.key === 'Meta') key(true);
    if (e.key !== 'Enter' || !modified(e) || e.repeat) return;
    var el = find(e.target);
    if (!el || el !== e.target) return;
    e.preventDefault();
    second(el, 0, 0);
  }, true);
  document.addEventListener('keyup', function (e) { if (!modified(e)) key(false); }, true);
  window.addEventListener('blur', function () { key(false); });
  document.addEventListener('visibilitychange', function () { if (document.hidden) key(false); });

  function second(el, x, y) {
    el.dispatchEvent(new MouseEvent('click', {bubbles: true, cancelable: true, view: window,
      ctrlKey: true, detail: 1, clientX: x, clientY: y}));
  }

  // The long press.
  function cancel() {
    if (!press) return;
    clearTimeout(press.timer);
    press.el.removeAttribute(HELD);
    press = null;
  }
  document.addEventListener('pointerdown', function (e) {
    cancel();
    dropped = null;
    var el = e.button === 0 && !modified(e) && find(e.target);
    if (!el || el.disabled) return;
    press = {el: el, x: e.clientX, y: e.clientY, held: false};
    press.timer = setTimeout(function () {
      press.held = true;
      el.setAttribute(HELD, '');
      if (navigator.vibrate) navigator.vibrate(15);
    }, HOLD_MS);
  }, true);
  document.addEventListener('pointermove', function (e) {
    if (press && Math.hypot(e.clientX - press.x, e.clientY - press.y) > SLOP) cancel();
  }, true);
  document.addEventListener('pointercancel', cancel, true);
  document.addEventListener('pointerup', function (e) {
    var p = press;
    cancel();
    if (!p || !p.held) return;
    // The browser's own click for this press follows; the one here replaces it.
    dropped = p.el;
    setTimeout(function () { if (dropped === p.el) dropped = null; }, 500);
    if (p.el.isConnected && !p.el.disabled && p.el.contains(document.elementFromPoint(e.clientX, e.clientY)))
      second(p.el, e.clientX, e.clientY);
  }, true);
  // A touch that rests opens the browser's menu; on such a button it is the press.
  document.addEventListener('contextmenu', function (e) {
    if (press && press.el.contains(e.target)) e.preventDefault();
  }, true);

  // A submit does not say which keys its click had. It follows within the click.
  document.addEventListener('click', function (e) {
    if (e.isTrusted && dropped && dropped.contains(e.target)) {
      dropped = null;
      e.preventDefault();
      e.stopImmediatePropagation();
      return;
    }
    submitter = modified(e) ? find(e.target) : null;
    if (submitter) setTimeout(function () { submitter = null; }, 0);
  }, true);
  document.addEventListener('submit', function (e) {
    if (submitter && e.submitter === submitter) submits.add(e);
  }, true);
  document.addEventListener('htmx:configRequest', function (e) {
    var by = e.detail.triggeringEvent, el = null;
    if (by && by.type === 'submit') el = submits.has(by) ? by.submitter : null;
    else if (by && by.type === 'click' && modified(by)) el = find(by.target);
    if (!el) return;
    var vals = JSON.parse(el.getAttribute('data-htmxo-alternate') || '{}');
    Object.keys(vals).forEach(function (name) { e.detail.parameters[name] = vals[name]; });
  });
})();
"""))

"""
    alternate_styles()

Styles of [`alternate_button`](@ref): both labels take the same place, one of them
hidden. Included by [`htmx`](@ref).
"""
alternate_styles() = h.style(Raw("""
[data-htmxo-alternate] { touch-action: manipulation; user-select: none; -webkit-user-select: none; -webkit-touch-callout: none; }
[data-htmxo-alternate]:has(> .htmxo-alternate-on) { display: inline-grid; place-items: center; }
.htmxo-alternate-off, .htmxo-alternate-on { grid-area: 1 / 1; }
.htmxo-alternate-on, [data-htmxo-alternate-key] .htmxo-alternate-off, [data-htmxo-alternate-held] > .htmxo-alternate-off { visibility: hidden; }
[data-htmxo-alternate-key] .htmxo-alternate-on, [data-htmxo-alternate-held] > .htmxo-alternate-on { visibility: visible; }
"""))
