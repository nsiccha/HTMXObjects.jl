# Testing

Check route responses without opening a socket, then discover the package's
documented test items for terminal or web execution.

## Response checks

```@example testing
using HTMXObjects
@htmx struct EchoRoutes
    @get index(; value::String="") = h.p(value)
end
route!(EchoRoutes(); prefix="/echo", operation_policy=:blocking);
response = dispatch(:GET, "/echo/?value=plasma");
body = String(response.body);
@assert response.status == 200
@assert body == "<p>plasma</p>"
foreach(println, pairs((status=response.status, body=body)))
```

The body check proves that the query reached the route. A status-only check
would also accept an empty paragraph or a response that ignored the query.
Use a distinct prefix for each fixture sharing the process router.

### Streaming responses

`dispatch` returns a raw streaming response without reading its source. With
HTTP.jl 2, read it through `HTTP.body_read!` and close it through
`HTTP.body_close!`. HTTP.jl 1 IO responses use Julia's `readbytes!` and `close`.
Always close the returned body in a `finally` block, including when a test
stops before EOF. EOF and read failures also close the source.

Public streams are checked while reading. A private opening marker split
across chunks still raises `PrivateContentEscaped` before that marker or the
content after it reaches the caller. Safe bytes returned by earlier reads
remain delivered, so checking the status alone cannot validate a stream.
Tests should assert the bytes they read and exercise close or EOF. Deferred
reads and cleanup keep the audience selected by `dispatch`, even from a task
with a different ambient audience. The checker buffers only a bounded chunk
and a possible marker prefix; it does not collect an unbounded stream.

## Test discovery

```@example testing
catalog = discover_test_items(pkgdir(HTMXObjects));
@assert isempty(catalog.errors) # hide
items = catalog.items;
@assert !isempty(items) # hide
item = first(items);
foreach(println, pairs((name=item.name, file=item.file, tags=item.tags)))
```

Discovery parses test metadata without importing test bodies into the web
process. Write a test description immediately before its `@testitem` declaration
so the description, name, tags and source location can be shown together.
HTMXObjects uses TestItems and TestItemRunner; its terminal selector lives in
`test/select.jl`.

The following shell commands select tests in a checkout. The docs build performs
discovery and response assertions only; it does not launch this test suite.

```sh
julia --project=. test/select.jl --list
julia --project=. test/select.jl --file=test/enum_params.jl
```

The selector runs `test/provision.jl` before forwarding arguments to `Pkg.test`.
When the checkout declares a Git source in `Project.toml`, setup replaces a
registry copy or an older Git revision in the active manifest. It keeps local
paths set by `Pkg.develop`. Run setup again after updating the checkout to
pick up changes such as the CommonMark fix for duplicate heading links.

Run `julia --project=. test/select.jl` without filters for the full suite.
The selector keeps Git dependencies used only by tests available in the
test sandbox. On Julia 1.10, calling `Pkg.test()` directly can discard the
source for `SelectiveTests` and fail before running any tests.

`--file`, `--name` and `--tag` choose test items, `--skip-tag` leaves some out,
and `--htmxo-test=<file>::<name>` takes one exact item. A repeated argument adds
alternatives; different arguments narrow each other. An unknown argument, a
value that no item has, and a choice without items are refused before any test
runs, also with `--list`. The arguments are those of
[SelectiveTests](https://github.com/nsiccha/SelectiveTests.jl)' `run_test_items`.

## Web runner

```@example testing
@htmx struct TestApp
    @include tests = TestRoutes(; project=pkgdir(HTMXObjects))
end
foreach(println, [(r.verb, r.path) for r in reflect(TestApp)])
```

The generated routes expose discovery, selection, execution state and captured
output. Test execution runs in a fresh Julia child process. The normal path is
`Pkg.test(test_args=...)`. If its sandbox setup fails in the supported cases,
the runner can execute `test/runtests.jl` under an instantiated `test/`
environment instead. Both paths keep test bodies out of the web process.

Only one child job runs per project at a time. Submitted identifiers are
validated against discovery before a child starts. Completed state belongs to
the web process; `test_clear_cache!` removes completed output and state.
The [testing reference](../reference/testing.md) documents the selection and
execution functions.

The [sample browser](../examples/sample-browser.md) checks inclusion, exclusion,
default selection and empty selection in one executed example.
