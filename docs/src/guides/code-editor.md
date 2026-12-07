# Source editors

`code_editor` supplies a CodeMirror 6 editor as a named string form field.
Each source card gets a stable, page-unique `source_id`; its `name` is the
parameter submitted by the surrounding form.

```@example source_editor
using HTMXObjects
source = "α = 1\n"
form = h.form(; hx_post="/compile", hx_target="#result")(
    code_editor(source; name="body", label="Model source", source_id="model"),
    h.button("Compile"; type="submit"))
@assert occursin("name=\"body\"", repr("text/html", form)) # hide
println("The form submits its source as body.")
```

The component supplies line numbers, highlighting, selection, copying,
undo/redo, search, labels and HTMX swap cleanup. Tab leaves the editor;
Ctrl-[ and Ctrl-] indent. `readonly=true` shows generated code with selection,
copying and search enabled. Languages are `:julia` (default), `:stan`,
`:flatppl`, `:r`, `:python` and `:text`; Stan and FlatPPL highlighting is
lexical, not model validation. FlatPPL's `#`/`###` comments and its `%`/`%%%`
doc-comment prose read as comments.

For several editors, pass `assets=false` and place `code_editor_assets()` in
`htmx(...; extra_head=...)` once; a hand-built head splats the tuple into its
`h.head(...)`. The assets are bundled and pinned, work
offline, and support the normal `runtime=:linked` vendor mount and static
export. A failed asset or initialization leaves a labelled native textarea
that remains editable and submits. Enhanced form fields preserve the exact
string, including mixed line endings; the native fallback follows the
browser's textarea and form newline rules.

Diagnostics use one-based lines and **Unicode scalar columns**, not Julia
byte indices, JavaScript UTF-16 offsets or visual tab stops. The exclusive
end defaults to the start, and one past the last scalar is a valid position.
Newlines are LF; CR remains a scalar. Every diagnostic names its source:

```@example source_editor
diagnostics = [(; source_id="model", line=1, column=1, end_column=2,
                 severity="warning", message="Check this variable")]
diagnostic_editor = code_editor(source; name="body", label="Model source", source_id="model",
            diagnostics)
@assert occursin("Check this variable", repr("text/html", diagnostic_editor)) # hide
println("The diagnostic identifies the first Unicode scalar in model.")
```

The component renders diagnostic buttons and refuses mismatched sources,
invalid coordinates and reversed ranges. Edits clear the diagnostic batch.
For asynchronous results, apply diagnostics only to the exact source that
produced them:

Read the exact source with `window.htmxoCodeEditor.getValue("model")`.
After the compiler returns, call
`window.htmxoCodeEditor.setDiagnostics("model", diagnostics, source)`;
it returns `false` if the document has changed. Call
`window.htmxoCodeEditor.focusDiagnostic("model", 0)` to reveal the first
accepted diagnostic (the index is zero-based).

`setValue(sourceId, value)` updates a document through its undo history.
Document changes emit bubbling `input` events on the named form field;
blur after changes emits `change`. Source identities must be unique:
ambiguous addressing fails instead of selecting another card. The component
owns no model validation, source-kind rules, compilation, sharing or layout.
For the full browser API and diagnostic schema, see [`code_editor`](@ref).
`EditorRoutes` remains the separate git-backed save/history route bundle.
