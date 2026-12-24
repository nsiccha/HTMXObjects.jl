# `htmx(...; scripts=:after_paint)`: the page paints before its scripts run.
#
# Every classic script the head would carry — the vendored libraries, the
# runtime's script blocks and the scripts in `extra_head` — moves into the
# inert `<template id="htmxo-scripts">`, and `_SCRIPT_LOADER`, inline in the
# head, adds them once the page has painted, in their order. Only the
# stylesheets hold the first paint, so on a slow link the page shows when its
# HTML and CSS have arrived. A script this table names joins only when the
# page shows what uses it, at the first paint or whenever a swap or a script
# brings it later; any other script always joins.

# When a page in that mode runs a script (`_script_entry`):
# - `uses`: a CSS selector; the script runs once the page shows a match.
# - `with`: the name of another script it runs together with: `"htmx"` for
#   the libraries and blocks that act only on htmx's requests and swaps, which
#   all run once the page shows an htmx attribute (`hx-*`, `data-hx-*`,
#   `sse-connect`, `ws-connect`). A page without that script (`htmx_version=
#   nothing`, an app loading htmx itself) runs them always.
# - `needs`: the scripts it calls into, which run with it, before it.
# Neither `uses` nor `with`: always. A block whose code page scripts may call
# without any markup of its own — the browser formatters and the table texts
# (`comparison`), `htmxoToast`, `htmxoCopy` — runs always.
const _SCRIPT_ALWAYS = (; uses=nothing, with=nothing, needs=())
_script_shown(uses; with=nothing, needs=()) = (; uses, with, needs)
const _SCRIPT_WITH_HTMX = (; uses=nothing, with="htmx", needs=())
# Tables from `render_table`, `sortable_table` and `master_detail_table`, with
# their CSV button (`download_table`) and the formatters the runtime calls.
const _SCRIPT_TABLES = _script_shown("table"; needs=(:comparison, :toast_script))

const _SCRIPT_USES = (
    # The vendored libraries (`_VENDOR_ASSETS`): htmx with its extensions.
    htmx = _SCRIPT_WITH_HTMX, sse = _SCRIPT_WITH_HTMX, ws = _SCRIPT_WITH_HTMX,
    preload = _SCRIPT_WITH_HTMX, idiomorph = _SCRIPT_WITH_HTMX,
    hyperscript = _script_shown("[_], [script], [data-script], script[type=\"text/hyperscript\"]"),
    # The runtime's script blocks (`_runtime_blocks`).
    ready = _SCRIPT_ALWAYS,
    preload_runtime = _SCRIPT_WITH_HTMX,
    morph_rules = _SCRIPT_WITH_HTMX,
    request_feedback_script = _SCRIPT_WITH_HTMX,
    compose_box_script = _script_shown(".htmxo-compose-form, .htmxo-compose-textarea"),
    toast_script = _SCRIPT_ALWAYS,
    copy = _SCRIPT_ALWAYS,
    dialog = _script_shown("[data-htmxo-dialog], .htmxo-dialog"),
    alternate = _script_shown("[data-htmxo-alternate]"),
    live_thread_script = _script_shown("[data-htmxo-thread]"),
    tabset_script = _script_shown(".tabset"),
    comparison = _SCRIPT_ALWAYS,
    stream_probe = _SCRIPT_WITH_HTMX,
    redirect_history = _SCRIPT_WITH_HTMX,
    modifier_click = _SCRIPT_WITH_HTMX,
    live_region = _SCRIPT_WITH_HTMX,
    # Treebars' script ticks the running clocks of any tree and keeps a
    # reader's choices across updates, and `treebarRender` (Treebars 0.1.13)
    # draws a Web Worker's snapshots into a `.treebar-ws-frame`: any Treebars
    # markup uses it, so a page without htmx that shows a tree, or the frame
    # it will draw into, has it once `htmxoReady` calls back.
    treebars_script = _script_shown(".treebar-node, .treebar-ws-frame, .treebar-board, .treebar-poller"; with="htmx"),
    live_refresh = _SCRIPT_WITH_HTMX,
    auto_terminal = _SCRIPT_WITH_HTMX,
    mutation_poll = _SCRIPT_WITH_HTMX,
    operation_stream = _SCRIPT_WITH_HTMX,
    sent_ahead = _SCRIPT_WITH_HTMX,
    semantic_refresh = _SCRIPT_WITH_HTMX,
    semantic_browser = _script_shown("[data-htmxo-browser], template[data-htmxo-disclosure]";
                                     needs=(:comparison, :semantic_refresh, :semantic_follow)),
    semantic_follow = _SCRIPT_WITH_HTMX,
    show_when = _script_shown("[data-show-when], [data-show-when-field]"),
    choice_list = _script_shown(".htmxo-choice-list"),
    # A number field; table cells carry `data-htmxo-number` too.
    number_control = _script_shown("input[data-htmxo-number-field]"; needs=(:comparison,)),
    url_params = _script_shown("[data-htmxo-url-params]"),
    # A link or `htmxoReveal` opens a row or a tab on a page without htmx too.
    url_anchor = _script_shown("table, .tabset"; with="htmx"),
    instance_scope = _SCRIPT_WITH_HTMX,
    glossary = _script_shown(".htmxo-term, details.htmxo-glossary-disclosure"),
    unit_script = _script_shown("[data-htmxo-unit], [data-htmxo-unit-view]"),
    math_script = _script_shown(".htmxo-math"),
    syntax_script = _script_shown("code[class*=\"language-\"]"),
    table_runtime = _SCRIPT_TABLES,
    download_table = _SCRIPT_TABLES,
    # The page helpers and component assets an app puts into `extra_head`.
    sortable_table = _SCRIPT_TABLES,
    master_detail = _SCRIPT_ALWAYS,
    pdf_panel_script = _script_shown("[data-htmxo-pdf-viewer], [data-htmxo-pdf-ref]"),
    card_deck_script = _script_shown("[data-htmxo-deck]"),
    code_editor_script = _script_shown(".htmxo-code-editor"),
)

_script_use(::Nothing) = _SCRIPT_ALWAYS
_script_use(name::Symbol) = get(_SCRIPT_USES, name, _SCRIPT_ALWAYS)

# The attributes `_SCRIPT_LOADER` reads from an entry of the template.
const _SCRIPT_ENTRY_ATTRS = (Symbol("data-htmxo-block"), Symbol("data-htmxo-uses"),
    Symbol("data-htmxo-with"), Symbol("data-htmxo-needs"))

_scripts_after_paint(scripts) = _scripts_after_paint(Val(scripts))
_scripts_after_paint(::Val{:blocking}) = false
_scripts_after_paint(::Val{:after_paint}) = true
_scripts_after_paint(::Val{S}) where {S} = throw(ArgumentError(
    "htmx: unknown scripts mode $(repr(S)) — use :blocking (the default) or :after_paint."))

# One script as an entry of the template: named, with what makes it run.
function _script_entry(node::Node, name)
    use = _script_use(name)
    attrs = copy(HTMX.attrs(node))
    isnothing(name) || (attrs[Symbol("data-htmxo-block")] = string(name))
    isnothing(use.uses) || (attrs[Symbol("data-htmxo-uses")] = use.uses)
    isnothing(use.with) || (attrs[Symbol("data-htmxo-with")] = use.with)
    isempty(use.needs) || (attrs[Symbol("data-htmxo-needs")] = join(use.needs, ' '))
    Node(HTMX.tag(node), attrs, copy(HTMX.children(node)))
end

# A classic script, which holds the first paint where it stands in the head.
# A module, an `async` or `defer` script and a data block (`type` other than
# JavaScript) do not, and stay where they are.
_holds_paint(node) = false
function _holds_paint(node::Node)
    HTMX.tag(node) === :script || return false
    attrs = HTMX.attrs(node)
    set(key) = (v = get(attrs, key, nothing); !(isnothing(v) || v === false))
    (set(:async) || set(:defer) || set(:nomodule)) && return false
    type = get(attrs, :type, nothing)
    isnothing(type) || lowercase(strip(string(type))) in ("", "text/javascript", "application/javascript")
end

# The name of a script the shell knows: a library (named as the shell builds
# it), a linked runtime block, or an inline one (`runtime=:inline`).
function _script_name(node::Node, texts)
    attrs = HTMX.attrs(node)
    for key in (Symbol("data-htmxo-block"), Symbol("data-htmxo-runtime"))
        name = get(attrs, key, nothing)
        isnothing(name) || return Symbol(name)
    end
    _runtime_block_name(node, texts)
end

# The head of a page whose scripts run after the first paint: every other
# node in place, then the loader and the template of the scripts.
function _after_paint_head(nodes)
    kept = Any[]
    entries = Any[]
    texts = _runtime_catalog().texts
    for node in nodes
        if _holds_paint(node)
            push!(entries, _script_entry(node, _script_name(node, texts)))
        else
            push!(kept, node)
        end
    end
    (kept..., h.script(Raw(_SCRIPT_LOADER)), h.template(entries...; id="htmxo-scripts"))
end

# A page that loads its scripts some other way still has `htmxoReady`, so a
# page script reads the same in either mode: in a parsed head every script has
# run by the time the body's own scripts do.
_ready_script() = h.script(Raw(
    "window.htmxoReady = window.htmxoReady || function (fn) { fn(); };\n"))

# Script text as every page carries it: without indentation, blank lines and
# whole-line `//` comments.
_inline_js(text) = join((lstrip(l) for l in split(text, '\n')
                         if !isempty(strip(l)) && !startswith(lstrip(l), "//")), '\n') * '\n'

# Runs the template's scripts once the page has painted, and later the ones
# that content shown later uses. Each batch runs as a parsed head's scripts
# would: in order, an inline one after the files before it, seeing
# `document.readyState === 'loading'`; a `DOMContentLoaded` listener one adds
# (and a `load` listener, once the page has loaded) is called after the batch,
# after the callbacks given to `htmxoReady`. So htmx, its extensions and the
# runtime set themselves up exactly as in a parsed page, from the same code.
#
# `htmxoReady(fn)` calls `fn` once every script that the page's content uses
# has run: at once when nothing is missing, else after the batch that loads it.
const _SCRIPT_LOADER = _inline_js(raw"""
(() => {
  if (window.htmxoReady) return;
  const HX = "descendant-or-self::*[@*[starts-with(name(),'hx-') or starts-with(name(),'data-hx-') or name()='sse-connect' or name()='ws-connect']]";
  const listen = EventTarget.prototype.addEventListener;
  let entries = null, named = null, combined = '', observer = null;
  let busy = false, loaded = false, late = [], fns = [], next = [], nextFns = [];
  listen.call(window, 'load', () => { loaded = true; });
  const report = e => window.reportError ? reportError(e) : setTimeout(() => { throw e; });
  const call = fn => { try { fn(); } catch (e) { report(e); } };
  const hx = root => document.evaluate(HX, root, null, XPathResult.ANY_UNORDERED_NODE_TYPE, null).singleNodeValue !== null;
  const shows = (root, sel) => root.matches(sel) || root.querySelector(sel) !== null;
  // The scripts `root` needs that have not run, with what they need, in order.
  const wanted = root => {
    const want = new Set();
    const add = e => {
      if (!e || e.state || want.has(e)) return;
      want.add(e);
      e.needs.forEach(n => add(named.get(n)));
      if (e.name) entries.forEach(u => u.with === e.name && add(u));
    };
    if (combined && shows(root, combined))
      entries.forEach(e => !e.state && e.uses && shows(root, e.uses) && add(e));
    entries.forEach(e => !e.state && !e.uses && !e.with && add(e));
    const x = named.get('htmx');
    if (x && !x.state && hx(root)) add(x);
    return entries.filter(e => want.has(e));
  };
  const remember = () => {
    combined = entries.filter(e => !e.state && e.uses).map(e => e.uses).join(', ');
  };
  // A parsed head's view of the page, while a batch runs.
  const pretend = on => {
    if (!on) { delete document.readyState; delete document.addEventListener; delete window.addEventListener; return; }
    Object.defineProperty(document, 'readyState', {configurable: true, get: () => 'loading'});
    const hold = function (type, l, o) {
      const target = this || window;
      if (l && (type === 'DOMContentLoaded' || (type === 'load' && target === window && loaded))) late.push([target, type, l]);
      else listen.call(target, type, l, o);
    };
    document.addEventListener = hold;
    window.addEventListener = hold;
  };
  // Files in parallel, run in order; an inline script once the files before it ran.
  const run = (list, then) => {
    let i = 0, last = null;
    const settled = (s, f) => {
      const g = () => { s.removeEventListener('load', g); s.removeEventListener('error', g); f(); };
      listen.call(s, 'load', g);
      listen.call(s, 'error', g);
    };
    const step = () => {
      while (i < list.length) {
        const t = list[i].node, file = t.hasAttribute('src');
        if (!file && last) { const l = last; last = null; settled(l, step); return; }
        i++;
        const s = document.createElement('script');
        for (const a of t.attributes) s.setAttribute(a.name, a.value);
        if (file) {
          s.async = false;
          listen.call(s, 'error', () => console.error('htmxo: could not load the script ' + s.src));
          last = s;
        } else s.text = t.textContent;
        document.head.appendChild(s);
      }
      last ? settled(last, then) : then();
    };
    step();
  };
  const start = list => {
    busy = true;
    list.forEach(e => { e.state = 'queued'; });
    remember();
    pretend(true);
    run(list, () => {
      list.forEach(e => { e.state = 'done'; });
      const held = late;
      late = [];
      pretend(false);
      let fn;
      while ((fn = fns.shift())) call(fn);
      held.forEach(([target, type, l]) => call(() => {
        const ev = new Event(type);
        typeof l === 'function' ? l.call(target, ev) : l.handleEvent(ev);
      }));
      while ((fn = fns.shift())) call(fn);
      busy = false;
      if (next.length) {
        const more = entries.filter(e => next.includes(e));
        next = [];
        fns = nextFns;
        nextFns = [];
        start(more);
      } else if (entries.every(e => e.state)) observer.disconnect();
    });
  };
  // While a batch runs, what it lacks waits for the next one, and so does
  // `fn` whenever there is one: what it needs may already wait there.
  const need = (list, fn) => {
    if (busy) {
      list.forEach(e => { e.state = 'queued'; next.push(e); });
      remember();
      if (fn) (next.length ? nextFns : fns).push(fn);
    } else if (list.length) {
      if (fn) fns.push(fn);
      start(list);
    } else if (fn) call(fn);
  };
  // What was added, each outermost root once; many roots (a table's rows
  // sorted) cost less as one look at the whole page.
  const seen = records => {
    const roots = new Set(), list = [];
    records.forEach(r => r.addedNodes.forEach(n => {
      if (n.nodeType === 1 && !/^(SCRIPT|STYLE|LINK|TEMPLATE)$/.test(n.tagName)) roots.add(n);
    }));
    if (roots.size > 64) roots.clear(), roots.add(document.body);
    roots.forEach(root => {
      for (let p = root.parentElement; p; p = p.parentElement) if (roots.has(p)) return;
      if (!root.isConnected) return;
      wanted(root).forEach(e => list.includes(e) || list.push(e));
    });
    if (list.length) need(entries.filter(e => list.includes(e)));
  };
  const begin = () => {
    if (entries) return;
    const t = document.getElementById('htmxo-scripts');
    entries = t ? Array.from(t.content.children, node => ({
      node, name: node.dataset.htmxoBlock, uses: node.dataset.htmxoUses, with: node.dataset.htmxoWith,
      needs: (node.dataset.htmxoNeeds || '').split(' ').filter(Boolean),
    })) : [];
    named = new Map(entries.map(e => [e.name, e]));
    entries.forEach(e => { if (e.with && !named.has(e.with)) e.with = undefined; });
    remember();
    observer = new MutationObserver(seen);
    observer.observe(document.documentElement, {childList: true, subtree: true});
    start(wanted(document.body));
  };
  window.htmxoReady = fn => entries ? need(wanted(document.body), fn) : fns.push(fn);
  const painted = () => document.visibilityState === 'hidden' ? setTimeout(begin) :
    requestAnimationFrame(() => setTimeout(begin));
  document.readyState === 'loading' ? listen.call(document, 'DOMContentLoaded', painted) : painted();
})();
""")
