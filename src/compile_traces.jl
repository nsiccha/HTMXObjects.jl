"""
Reuse what an earlier process compiled: `using HTMXObjects.CompileTraces`.

`julia --trace-compile=<file>` writes one `precompile(Tuple{...})` statement for
each method a process compiles. A replacement that compiles the same methods
before it takes over answers its first requests at full speed.
`replace_service!` does this by itself; these are its parts, for a
server that starts its replacements in another way.

    using HTMXObjects.CompileTraces

    # in every process, once its packages are loaded
    write(trace * ".closures", trace_closures())

    # in the replacement
    list = translate_trace(readlines(old_trace), read(old_trace * ".closures", String))
    for s in list.statements
        time() < deadline || break
        compile_statement(s)
    end

- `trace_closures()` lists the closures of the loaded packages, one line each.
  Julia numbers closures, and an edit elsewhere in a module changes the
  numbers; the list says which code each number meant.
- `translate_trace(lines, closures="")` reads the statements in `lines`, in their
  order, and writes their closures' names as this process has them. It returns
  `(; statements, gone, rejected)`. Each statement is there once, with its `text`,
  whether it was `renamed` and its `index` among the statements given (blank and
  `#` lines do not count). `gone` counts those whose closure no longer exists and
  `rejected` the lines that are no such statement. Without `closures` no name
  changes.
- `compile_statement(s)` compiles one and returns `:compiled`, `:refused` when
  Julia did not compile it, or `:unresolved` when this process lacks a name in
  it. Julia compiles one method at a time, so several tasks are no faster.

A trace is read as data. Only names, literals and the forms that build a type are
accepted, and nothing in it is evaluated, so a damaged file cannot run anything.
"""
module CompileTraces

import ..HTMXObjects: _methods_packages, _methods_sites, _methods_site_line, _methods_translate,
    _methods_compile, _methods_roots

export trace_closures, translate_trace, compile_statement

"""
    trace_closures() -> String

The closures of the packages this process has loaded, for [`translate_trace`](@ref)
in a later one. Closures made afterwards are not in it.
"""
trace_closures() = join((_methods_site_line(s) * "\n" for s in _methods_sites(_methods_packages())))

"""
    translate_trace(lines, closures="") -> (; statements, gone, rejected)

The `precompile` statements in `lines`, a trace's lines or its whole text, with the
names this process gives their closures. `closures` is what
[`trace_closures`](@ref) wrote in the process that recorded them.
"""
translate_trace(lines, closures::AbstractString="") = translate_trace(join(lines, '\n'), closures)
function translate_trace(text::AbstractString, closures::AbstractString="")
    now = isempty(closures) ? _methods_sites(()) : _methods_sites(_methods_packages())
    _methods_translate(string(closures, '\n', text), now)
end

"""
    compile_statement(s) -> Symbol

Compile a statement of [`translate_trace`](@ref): `:compiled`, `:refused` or
`:unresolved`.
"""
compile_statement(s; roots=_methods_roots()) = _methods_compile(s.ex, roots)

end
