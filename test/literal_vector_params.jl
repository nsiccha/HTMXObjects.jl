using TestItemRunner

@testmodule LiteralVectorFixtures begin
    using HTMXObjects, HTTP, JSON
    export LiteralVectors, send_values, decoded, form_query
    @htmx struct LiteralVectors
        @param context::Vector{String} = ["context default"]
        @param selected::Vector{String} = ["a"]
        @options(selected) = ["" => "Empty string", "a" => "A"]
        @get items(; x::Vector{String}=["default"]) =
            HTTP.Response(200, JSON.json((; x, context, selected)))
        @post items(; x::Vector{String}=["default"]) =
            HTTP.Response(200, JSON.json((; x, context, selected)))
        @get required(; x::Vector{String}) = HTTP.Response(200, JSON.json(x))
        @get scalar(; x::String="default") = x
        @get loose(; x="default") = repr(x)
        @get numbers(; x::Vector{Int}=[1]) = HTTP.Response(200, JSON.json(x))
        @get restore(; workspace_model::Vector{String}=String[], workspace_model_name::Vector{String}=String[]) =
            HTTP.Response(200, JSON.json((; workspace_model, workspace_model_name)))
    end
    form_query(pairs) = join((HTTP.URIs.escapeuri(k) * "=" * HTTP.URIs.escapeuri(v) for (k,v) in pairs), "&")
    function send_values(pairs; encoding=:query, path="/items", fallback="")
        req = if encoding === :query
            HTTP.Request("GET", path * "?" * form_query(pairs))
        elseif encoding === :form
            HTTP.Request("POST", path * fallback,
                ["Content-Type" => "application/x-www-form-urlencoded"], form_query(pairs))
        else
            boundary = "htmxoLiteralVectors"
            body = join(("--$boundary\r\nContent-Disposition: form-data; name=\"$k\"\r\n\r\n$v\r\n" for (k,v) in pairs)) * "--$boundary--\r\n"
            HTTP.Request("POST", path * fallback,
                ["Content-Type" => "multipart/form-data; boundary=$boundary"], body)
        end
        first(HTTP.Handlers.gethandler(HTMXObjects.ROUTER, req))(req)
    end
    decoded(response) = begin
        response.status == 200 || error("HTTP $(response.status): $(String(response.body))")
        JSON.parse(response.body)
    end
end

@testitem "offline computations distinguish literal string items empty collections and defaults" setup=[ChromeDump] tags=[:browser] begin
    using HTMXObjects, HTTP, JSON
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"), Some(nothing))
        binding = Dict("module" => "literal-module", "entry" => "echo", "property" => "echo",
            "inputs" => [Dict("param" => "x", "type" => "Vector{String}", "default" => ["default"]),
                         Dict("param" => "n", "type" => "Vector{Int64}", "default" => ["7"])])
        driver = h.script(Raw(raw"""
        window.addEventListener('load', async function() {
          const region = document.getElementById('literal-region'), results = [];
          region.addEventListener('htmxo:browser-computed', e => results.push(e.detail.results.echo));
          const cases = [[], [['x','']], [['x',''],['x','a'],['x','']],
            [['__htmxo_empty','x']], [['__htmxo_empty','x'],['__htmxo_empty','n']],
            [['x','a'],['n','']], [['x',''],['n','2'],['n','3']]];
          for (const pairs of cases) await window.__htmxoBrowserCompute(region, pairs);
          document.body.dataset.results = encodeURIComponent(JSON.stringify(results));
        });
        """))
        page = h.html(h.head(), h.body(
            h.script(Raw("export function echo(x, n) { return {x, n}; }");
                id="literal-module", type="text/plain", data_htmxo_browser_module=""),
            h.script(Raw(JSON.json(binding)); id="literal-binding", type="application/json"),
            h.div(h.div(; class="htmxo-browser-view", data_htmxo_variant="{}");
                id="literal-region", data_htmxo_browser="literal-binding"),
            HTMXObjects.semantic_browser_script(), driver))
        expected = [(; x=["default"], n=[7]), (; x=[""], n=[7]), (; x=["", "a", ""], n=[7]),
                    (; x=String[], n=[7]), (; x=String[], n=Int[]), (; x=["a"], n=Int[]),
                    (; x=[""], n=[2, 3])]
        mktempdir() do directory
            fixture = joinpath(directory, "offline.html")
            write(fixture, repr("text/html", page))
            dom = dump_dom(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --virtual-time-budget=2000 --dump-dom --user-data-dir=$(joinpath(directory, "profile")) $("file://" * fixture)`)
            @test contains(dom, "data-results=\"$(HTTP.URIs.escapeuri(JSON.json(expected)))\"")
            @test !contains(dom, "class=\"htmxo-browser-fault\"")
        end
    end
end

@testitem "literal string vectors distinguish omission empty items and empty collections in every form transport" setup=[LiteralVectorFixtures] tags=[:unit] begin
    using HTMXObjects, HTTP
    route!(LiteralVectors(); operation_policy=:blocking)
    for encoding in (:query, :form, :multipart)
        @testset "$encoding" begin
            @test decoded(send_values(Pair{String,String}[]; encoding))["x"] == ["default"]
            for values in ([""], ["", "x"], ["", ""], ["x", ""], ["α\r\nβ"], ["", "x", "", "x"])
                pairs = vcat(["x" => x for x in values], ["context" => x for x in values])
                value = decoded(send_values(pairs; encoding))
                @test value["x"] == values
                @test value["context"] == values
            end
            value = decoded(send_values(["__htmxo_empty" => "x", "__htmxo_empty" => "context", "__htmxo_empty" => "selected"]; encoding))
            @test value["x"] == value["context"] == value["selected"] == []
            @test decoded(send_values(["selected" => ""]; encoding))["selected"] == [""]
            @test decoded(send_values(["selected" => "", "selected" => "a"]; encoding))["selected"] == ["", "a"]
            for pairs in (["x" => "", "__htmxo_empty" => "x"], ["context" => "a", "__htmxo_empty" => "context"], ["__htmxo_empty" => ""], ["__htmxo_empty" => "__htmxo_empty"])
                @test send_values(pairs; encoding).status == 400
            end
            if encoding !== :query
                @test decoded(send_values(["__htmxo_empty" => "x"]; encoding, fallback="?x=fallback"))["x"] == []
                @test decoded(send_values(["x" => ""]; encoding, fallback="?__htmxo_empty=x"))["x"] == [""]
                @test decoded(send_values(["x" => "body"]; encoding, fallback="?__htmxo_empty=x"))["x"] == ["body"]
            end
        end
    end
    @test send_values(Pair{String,String}[]; path="/required").status == 400
    @test decoded(send_values(["x" => ""]; path="/required")) == [""]
    @test decoded(send_values(["__htmxo_empty" => "x"]; path="/required")) == []
    for path in ("/scalar", "/loose")
        @test send_values(["__htmxo_empty" => "x"]; path).status == 400
    end
    @test decoded(send_values(["x" => ""]; path="/numbers")) == []
    @test decoded(send_values(["__htmxo_empty" => "x"]; path="/numbers")) == []
    restored = decoded(send_values(["workspace_model" => "", "workspace_model_name" => "model"]; path="/restore"))
    @test restored["workspace_model"] == [""]
    @test restored["workspace_model_name"] == ["model"]
    # The raw readers still expose the literal wire fields.
    raw = HTTP.Request("POST", "/?__htmxo_empty=x", ["Content-Type" => "application/x-www-form-urlencoded"], "__htmxo_empty=x")
    @test queryparams(raw) == formparams(raw) == formdata(raw) == Dict("__htmxo_empty" => "x")
end

@testitem "generated links hidden fields and scoped addresses preserve literal vector values" setup=[LiteralVectorFixtures] tags=[:unit, :semantic] begin
    using HTMXObjects, HTTP
    route!(LiteralVectors(); operation_policy=:blocking)
    route = (; params=[(; name=:x, source=:query, type=Vector{String})])
    for value in (String[], [""], ["", "x", ""], ["α\r\nβ"])
        url = route_url(LiteralVectors(), :items; x=value)
        req = HTTP.Request("GET", url)
        @test decoded(first(HTTP.Handlers.gethandler(HTMXObjects.ROUTER, req))(req))["x"] == value
        nodes = hidden_inputs(; x=value)
        pairs = [string(HTMXObjects.HTMX.attrs(n)[:name]) => string(HTMXObjects.HTMX.attrs(n)[:value]) for n in nodes]
        @test decoded(send_values(pairs))["x"] == value
        @test HTMXObjects._semantic_address_wire(value) == value
        follow = HTMXObjects._semantic_follow_url("/items", LiteralVectors(), route,
            Dict(:x => value), [:x])
        req = HTTP.Request("GET", follow)
        @test decoded(first(HTTP.Handlers.gethandler(HTMXObjects.ROUTER, req))(req))["x"] == value
    end
    upload = Upload("x", "a.txt", "text/plain", UInt8[0x61])
    @test HTMXObjects._semantic_follow_url("/items", LiteralVectors(), route,
        Dict(:x => Any[upload, ""]), [:x]) == "/items?x="
    @test HTMXObjects._semantic_follow_url("/items", LiteralVectors(), route,
        Dict(:x => [upload]), [:x]) == "/items"
    @test query_url("/"; x=String[]) == "/?__htmxo_empty=x"
    @test query_url("/"; x=[""]) == "/?x="
    @test HTMXObjects._semantic_scoped_target("/?x=a&__htmxo_empty=first.x", "first") == "/?__htmxo_empty=x"
    @test HTMXObjects._semantic_scoped_target("/?__htmxo_empty=x&first.x=", "first") == "/?x="
    @test HTMXObjects._semantic_scoped_target("/?cards.1.x=a&__htmxo_empty=first.cards.1.x", "first") == "/?__htmxo_empty=cards.1.x"
end

@testitem "record vector fields preserve empty items and markers through record views" tags=[:unit, :semantic] begin
    using HTMXObjects, HTTP
    @htmx struct LiteralVectorRecords
        @param x::Vector{String} = ["default"]
        @options(x) = ["", "a", "default"]
        @param cards::Records = Records(:x)
        @get result() = repr([record_view(__self__, row).x for row in cards])
    end
    for value in (String[], [""], ["", "a"])
        url = query_url("/"; var"cards.1.x"=value)
        app = LiteralVectorRecords(; __req__=HTTP.Request("GET", url))
        @test only(app.cards).x == value
        @test record_view(app, only(app.cards)).x == value
        wire = HTMXObjects._records_wire_pairs(:cards, app.cards)
        copy = LiteralVectorRecords(; __req__=HTTP.Request("GET", "/?" * join((HTTP.URIs.escapeuri(k)*"="*HTTP.URIs.escapeuri(v) for (k,v) in wire), "&")))
        @test only(copy.cards).x == value
    end
end

@testitem "static pages restore empty string options separately from empty collections" setup=[ChromeDump] tags=[:browser] begin
    using HTMXObjects, HTTP, JSON
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"), Some(nothing))
        options = ["" => "Empty item", "a" => "A"]
        driver = h.script(Raw(raw"""
        window.addEventListener('load', function() {
          const form = document.querySelector('form'), data = new FormData(form);
          document.body.dataset.values = encodeURIComponent(JSON.stringify(data.getAll('x')));
          document.body.dataset.marker = String(data.getAll('__htmxo_empty').includes('x'));
        });
        """))
        content = h.form(choice_list((; x=["a"]), options; multiple=true), driver;
            data_htmxo_address="{\"x\":[\"a\"]}", data_htmxo_vectors="x")
        mktempdir() do directory
            fixture = joinpath(directory, "page.html")
            write(fixture, repr("text/html", htmx(content; pico_version=nothing,
                htmx_version=nothing, hyperscript_version=nothing, preload_version=nothing)))
            for (query, expected) in (("", ["a"]), ("?x=", [""]),
                                      ("?__htmxo_empty=x", String[]), ("?x=&x=a", ["", "a"]))
                dom = dump_dom(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --virtual-time-budget=1000 --dump-dom --user-data-dir=$(joinpath(directory, "profile")) $("file://" * fixture * query)`)
                @test contains(dom, "data-values=\"$(HTTP.URIs.escapeuri(JSON.json(expected)))\"")
                @test contains(dom, "data-marker=\"$(isempty(expected))\"")
            end
        end
    end
end
