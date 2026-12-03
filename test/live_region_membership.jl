@testitem "live region updates only changed membership and dispatches to current fragments" setup=[HTMXOTestImports, ChromeDump] tags=[:unit, :browser, :sse] begin
    chrome = Sys.which("google-chrome")
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1" || isnothing(chrome)
        @test_skip false
    else
        mock = raw"""
        window.EventSource = class extends EventTarget {
          static CLOSED = 2;
          constructor(url) { super(); this.url = url; this.readyState = 1; }
          close() { this.closed = true; this.readyState = 2; }
        };
        """
        driver = read(joinpath(@__DIR__, "support", "live_region_membership.js"), String)
        page = "<!doctype html><html><head><base href='http://localhost/'>" *
            "<script>" * mock * "</script>" * repr("text/html", live_region_script()) *
            "</head><body><main id='region' data-htmxo-live-discover data-htmxo-live-base='/events'>" *
            repeat("<p><span>Unrelated roster content</span></p>", 4000) *
            "</main><pre id='checks'></pre><script>" * driver * "</script></body></html>"
        mktempdir() do dir
            file = joinpath(dir, "membership.html")
            write(file, page)
            dom = dump_dom(`$chrome --headless=new --no-sandbox --disable-gpu --user-data-dir=$(joinpath(dir, "profile")) --virtual-time-budget=5000 --dump-dom file://$file`)
            @test occursin("data-done=\"true\"", dom)
            for name in ("shared-key-stream", "content-update-no-region-scan", "content-update-keeps-stream",
                         "replacement-current-at-dispatch", "dispatch-no-region-scan", "same-key-keeps-stream",
                         "key-change-reconnects", "wire-name-index", "trigger-removal-unsubscribes",
                         "data-trigger-supported", "nested-region-owns-fragments", "move-transfers-ownership",
                         "move-dispatches-once", "same-batch-move-keeps-stream", "empty-region-closes-stream",
                         "removed-region-tears-down", "explicit-resync")
                @test occursin("\"$name\":true", dom)
            end
        end
    end
end
