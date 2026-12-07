"""
    code_editor(value; name, label, source_id, language=:julia,
                diagnostics=(), readonly=false, rows=16, assets=true)

Render a labelled CodeMirror source editor with a native textarea fallback.

`name` is the form field name; `source_id` is a stable, page-unique source
identity, independent of the field name. Each editor owns its selection,
scroll position and undo history. Supported languages are `:julia`, `:stan`,
`:flatppl`, `:r`, `:python` and `:text`. Stan uses CodeMirror's C-like lexical
highlighter with Stan keywords; it does not validate the model. FlatPPL follows
the canonical grammar of `flatppl-grammars`, whose word lists it bundles: `#`
and `###` comments and `%` and `%%%` doc-comment prose read as comments,
distributions and predefined sets as types, and `~`, `=`, `:=`, `->` and the
model-building operations (`lawof`, `iid`, `bayesupdate`, …) as keywords. It
highlights; it does not parse the model. `readonly=true` keeps
selection, copying, search and diagnostic focus, while preventing user edits.

The component carries pinned, bundled assets by default, including in an
offline/static page. For several editors, put [`code_editor_assets`](@ref)`()`
in `htmx(...; extra_head=...)` once and pass `assets=false` to each editor.
`runtime=:linked` links those shared assets through the normal vendor mount.
No npm installation or CDN request is needed to use the component.

Enhanced editors submit their exact string through one named hidden input:
no trimming, Unicode normalization, or line-ending conversion. A bubbling
`input` event is emitted on that input for each document change, and `change`
on blur after a change. The visible textarea remains usable if the bundle
fails to load or initialize; native textareas and native HTML form submission
retain the browser's standard newline handling. Tab moves focus out of the
editor; Ctrl-[ / Ctrl-] indent, and the standard search/undo keys work.

Diagnostics are named tuples with `source_id`, `line`, `column`, `message`,
and optional `end_line`, `end_column`, `severity` (`"error"`, `"warning"`,
`"info"` or `"hint"`, default `"error"`). Lines and columns start at 1;
columns count Unicode scalar values, including combining marks individually,
not UTF-8 bytes, UTF-16 code units, graphemes or visual tab stops. Lines split
on LF; a CR is a scalar in its line. The end is exclusive and defaults to the
start (a point diagnostic). The position one past a line's last scalar is
valid, including an empty document's `(1, 1)`. A mismatched source, reversed
range or invalid coordinate rejects the entire diagnostic batch. Edits clear
diagnostics, so stale positions cannot focus unrelated text.

Browser API, on `window.htmxoCodeEditor`:
- `getValue(sourceId)` returns the exact string, or `null` for an absent or
  ambiguous source identity.
- `setValue(sourceId, value)` updates the document through its undo history
  and emits input; returns whether the source was uniquely found.
- `setDiagnostics(sourceId, diagnostics, value)` accepts results only when
  `value` exactly matches the current document. Returns `false` on invalid,
  stale or ambiguously addressed results, leaving the current batch unchanged.
- `focusDiagnostic(sourceId, index)` focuses the accepted diagnostic at the
  zero-based index and scrolls it into view; returns `false` after an edit or
  for an invalid index. The editor also renders labelled diagnostic buttons.
- `mount(root=document)` / `destroy(root)` are idempotent lifecycle hooks.
  HTMX swaps and native DOM insertion/removal are handled automatically.

Initialization failures emit `htmxo:code-editor-error` with `detail.error` and
log the error. A form reset restores the original value and diagnostics.
In Markdown/PDF, the component projects to its labelled code block.

```julia
code_editor("α = 1\\n"; name="body", label="Model source", source_id="model")
```
"""
function code_editor(value::AbstractString; name::AbstractString, label::AbstractString,
                     source_id::AbstractString, language::Symbol=:julia,
                     diagnostics=(), readonly::Bool=false, rows::Integer=16, assets::Bool=true)
    isempty(name) && throw(ArgumentError("code_editor: name must not be empty"))
    isempty(label) && throw(ArgumentError("code_editor: label must not be empty"))
    isempty(source_id) && throw(ArgumentError("code_editor: source_id must not be empty"))
    language in (:julia, :stan, :flatppl, :r, :python, :text) || throw(ArgumentError("code_editor: unsupported language $language"))
    rows > 0 || throw(ArgumentError("code_editor: rows must be positive"))
    # Encode the identity as hex so every label/input id is safe, deterministic
    # and collision-free even for punctuation, Unicode and hostile source names.
    id = "htmxo-code-" * bytes2hex(codeunits(source_id))
    config = JSON.json((; value=String(value), name, label, source_id,
                         label_id=id * "-label", language=String(language),
                         readonly, diagnostics=collect(diagnostics)))
    editor = h.div(; class="htmxo-code-editor", data_htmxo_code_editor=config,
                    style="--htmxo-code-rows: $rows")(
        h.label(label; id=id * "-label", var"for"=id, data_code_editor_label=""),
        # HTML strips the first LF immediately after <textarea>; supply that LF
        # explicitly so an actual leading newline in the value survives parsing.
        h.textarea("\n" * value; id, name, rows, readonly=readonly ? true : nothing,
                   spellcheck="false", autocomplete="off", autocapitalize="off", wrap="off"),
        h.div(; data_code_editor_host="", hidden=true)(),
        h.div(; class="htmxo-code-diagnostics", data_code_editor_diagnostics="", aria_live="polite")(),
        (assets ? html_only.(code_editor_assets()) : ())...)
    # Use the same HTML/Markdown projection convention as the existing controls.
    h.div(html_only(editor), markdown_only(to_markdown_string(h.div(h.p(label), h.pre(h.code(value; class="language-$language"))))))
end

"""
    code_editor_assets()

Return the shared stylesheet and bundled script for [`code_editor`](@ref).

Place them once in a page's `extra_head` when its editors use `assets=false`.
The ordinary runtime catalog supports inline, linked and static export modes.
The result is a tuple of nodes, as [`vendor_head`](@ref) returns: a hand-built
head splats it into its node, `h.head(h.meta(charset="utf-8"),
code_editor_assets()...)`, since only a node has an HTML rendering.
"""
code_editor_assets() = (code_editor_styles(), code_editor_script())

"""
    code_editor_script()

Return the bundled CodeMirror runtime and HTMX lifecycle/form adapter.
"""
code_editor_script() = h.script(Raw(read(joinpath(@__DIR__, "..", "assets", "code_editor", "bundle.js"), String)))

"""
    code_editor_styles()

Return the shared source-editor styles, following the page's light/dark theme.
"""
code_editor_styles() = h.style(Raw(raw"""
.htmxo-code-editor { min-width: 0; margin-bottom: 1rem; --ce-bg: #fff; --ce-fg: #202b38; --ce-gutter: #eef1f5; --ce-muted: #526170; --ce-active: #f0f4f8; --ce-selection: #b7d4ee; --ce-keyword: #6b25a5; --ce-string: #23653c; --ce-number: #8c4a0f; --ce-comment: #586574; }
[data-theme="dark"] .htmxo-code-editor { --ce-bg: #151c25; --ce-fg: #e2e8f0; --ce-gutter: #202b38; --ce-muted: #b2becd; --ce-active: #253244; --ce-selection: #385e82; --ce-keyword: #d3a9ff; --ce-string: #a0d8ad; --ce-number: #f0bd85; --ce-comment: #acb8c8; }
@media (prefers-color-scheme: dark) {
  :root:not([data-theme="light"]) .htmxo-code-editor:not([data-theme="light"]) { --ce-bg: #151c25; --ce-fg: #e2e8f0; --ce-gutter: #202b38; --ce-muted: #b2becd; --ce-active: #253244; --ce-selection: #385e82; --ce-keyword: #d3a9ff; --ce-string: #a0d8ad; --ce-number: #f0bd85; --ce-comment: #acb8c8; }
}
.htmxo-code-editor > label { display: block; font-weight: 600; margin-bottom: .35rem; }
.htmxo-code-editor textarea, .htmxo-code-editor .cm-editor { color: var(--ce-fg); background: var(--ce-bg); border: 1px solid var(--ce-muted); border-radius: .25rem; }
.htmxo-code-editor textarea { width: 100%; font-family: monospace; line-height: 1.5; }
.htmxo-code-editor [hidden] { display: none !important; }
.htmxo-code-editor .cm-editor { height: calc(var(--htmxo-code-rows, 16) * 1.5em + 1em); font-size: 1rem; }
.htmxo-code-editor .cm-scroller { overflow: auto; font-family: monospace; line-height: 1.5; }
.htmxo-code-editor .cm-content { padding: .5em 0; caret-color: var(--ce-fg); }
.htmxo-code-editor .cm-gutters { background: var(--ce-gutter); color: var(--ce-muted); border-right: 1px solid var(--ce-muted); }
.htmxo-code-editor .cm-activeLine, .htmxo-code-editor .cm-activeLineGutter { background: var(--ce-active); }
.htmxo-code-editor .cm-cursor { border-left-color: var(--ce-fg); }
.htmxo-code-editor .cm-selectionBackground, .htmxo-code-editor .cm-focused .cm-selectionBackground { background: var(--ce-selection); }
.htmxo-code-editor .cm-content ::selection { background: var(--ce-selection); }
.htmxo-code-editor .cm-panels, .htmxo-code-editor .cm-tooltip { background: var(--ce-gutter); color: var(--ce-fg); }
.htmxo-code-editor .cm-button { color: var(--ce-fg); background: var(--ce-gutter); border: 1px solid var(--ce-muted); }
.htmxo-code-editor .tok-keyword, .htmxo-code-editor .tok-typeName { color: var(--ce-keyword); }
.htmxo-code-editor .tok-string { color: var(--ce-string); }
.htmxo-code-editor .tok-number, .htmxo-code-editor .tok-bool { color: var(--ce-number); }
.htmxo-code-editor .tok-comment { color: var(--ce-comment); font-style: italic; }
.htmxo-code-diagnostics { display: grid; gap: .25rem; margin-top: .35rem; }
.htmxo-code-diagnostics:empty { display: none; }
.htmxo-code-diagnostics button { text-align: left; white-space: normal; color: var(--ce-fg); background: var(--ce-gutter); border: 1px solid var(--ce-muted); padding: .3rem .6rem; margin: 0; }
"""))
