# Quick start after an edit

Building a large service package can take minutes. When an edit changed only
functions, a new process can start from the image the package already has: it
loads that image, then the changed functions, and only then serves. From
HTMXObjects 0.1.321 on, [`ServiceQuickStart`](@ref) prepares such a process.
Nothing changes in the process that is running.

## Replacing with the edited functions, then with the build

```@example service-quick-start
using HTMXObjects

function replace_after_edit!(front, launch; built=nothing)
    quick = ServiceQuickStart(launch, :ReaderService; built)
    try
        if isempty(quick.refused)
            replace_service!(front, :reader; launch=quick)
        else
            @info "The edit needs a full build" quick.refused
        end
    finally
        close(quick)
    end
    replace_service!(front, :reader; launch)
end
nothing # hide
```

The first replacement skips `build`. The second builds the package and replaces
the quick-started process, which keeps answering until then. The first receipt's
`quick` names the package and its `changes`; it is `nothing` for a process that
runs a complete build.

The build compiles the methods the old processes had to compile
([Replacing a service](service-replace.md)). From HTMXObjects 0.1.322 on, the
quick-started process takes over the first one's list (`receipt.methods.list` is
`:kept`) and passes it on with its own.

`quick.changes` and `quick.refused` are known before anything is replaced. An
error while the changes are loaded, such as an added constant whose value
throws, is a [`ServiceLaunchError`](@ref) with the process's log.

The new source may be in another directory, as when each release has its own.
Launch the new release's project, and pass the directory of the package the image
was built from as `built`.

## What can start quickly

The image keeps the source it was built from. A quick start compares that with
the present source, definition by definition, so comments and moved functions do
not count. It loads changed and added functions, and added constants and types.

It refuses, and names the definition, when the edit

- changes or removes a route, a property, a constant, a type or a macro;
- removes a method, also by changing the arguments of a function;
- adds a method to another module's function, or changes an import or another
  top-level expression;
- changes a function that ran while the package was built, such as `label` in
  `const LABELS = Dict(k => label(k) for k in 1:2)`: the image holds its result;
- changes a function that `__init__` can reach by name, since that ran already
  when the changes are loaded;
- comes with another version of a package the service depends on, or another
  file the build read.

The package must call [`precompile_service`](@ref) in its
[workload](service-packages.md): it records which functions ran before it. Call
it last, because what follows it is searched by name, as `__init__` is.
[`reflect`](@ref) and [`select_routes`](@ref) only read the routes, so a function
that filters `reflect(Reader)` for the manifest reaches none of them.

## Making a package start quickly

Keep `__init__` small. Start loops, open files and fill caches from a function
the entry script calls before [`run_service`](@ref). A quick start has loaded the
changes by then, so that function and everything it calls may change.

A constant that only holds a function, such as `const CACHE = Cache(render)`,
does not run it, so `render` may change.

Changed functions compile when they are first called. Send their pages as `warm`
requests to have that done before the switch.
