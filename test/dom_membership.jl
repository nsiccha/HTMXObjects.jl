@testitem "browser membership stays current through synchronous swaps and moves" setup=[ChromeDump] tags=[:unit, :browser] begin
    using HTMXObjects
    chrome = Sys.which("google-chrome")
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1" || isnothing(chrome)
        @test_skip false
    else
        driver = read(joinpath(@__DIR__, "support", "dom_membership.js"), String)
        page = "<!doctype html><html><head><script>" * HTMXObjects._dom_membership_text() *
            "</script></head><body><main id='fixture'><section id='left'><b id='a' class='member' data-key='a'></b></section>" *
            "<section id='right'><b id='b' class='member' data-key='b'></b></section></main>" *
            "<pre id='checks'></pre><script>" * driver * "</script></body></html>"
        mktempdir() do dir
            file = joinpath(dir, "membership.html")
            write(file, page)
            dom = dump_dom(`$chrome --headless=new --no-sandbox --disable-gpu --user-data-dir=$(joinpath(dir, "profile")) --virtual-time-budget=2000 --dump-dom file://$file`)
            @test occursin("data-done=\"true\"", dom)
            for name in ("initial-order", "replacement-before-observer", "attribute-removal", "attribute-addition",
                         "moved-subtree-order", "removed-subtree", "detached-attribute-change", "nested-additions",
                         "same-task-move", "observer-delivery", "no-document-rescans")
                @test occursin("\"$name\":true", dom)
            end
        end
    end
end
