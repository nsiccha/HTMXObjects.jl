using TestItemRunner

# An `outerHTML` (or outer `morph`) target whose slow `:auto` route answers a
# progress poller used to lose its `id` while polling, so a second request
# aimed at `#id` ended in `htmx:targetError` and the page stayed on the first
# answer (snag `a-slow-answer-s-dfd474c2`). The poller wrapper now borrows the
# replaced element's `id` until the answer lands, releases it cleanly on
# unwrap, replacement, `putBack`, or a kept-tree terminal, re-resolves a
# detached `#id` target if an earlier swap replaced it in flight, and keeps the
# newest replacing request winning.
@testmodule OuterPollerTargetFixtures begin
    using HTMXObjects, HTTP, Treebars
    import HTMXObjects: h, Raw

    export OuterPollerApp, OuterPollerKeptApp, reset_outer_poller!,
        release_outer_op!, wait_outer_entered!, release_outer_hold!,
        wait_outer_held!, hold_outer_middleware

    const state_lock = ReentrantLock()
    const op_gates = Dict{String,Base.Event}()
    const op_entered = Dict{String,Base.Event}()
    const req_holds = Dict{String,Base.Event}()
    const req_held = Dict{String,Base.Event}()

    function reset_outer_poller!()
        lock(state_lock) do
            foreach(notify, values(op_gates))
            foreach(notify, values(op_entered))
            foreach(notify, values(req_holds))
            foreach(notify, values(req_held))
            empty!(op_gates); empty!(op_entered)
            empty!(req_holds); empty!(req_held)
        end
        HTMXObjects._clear_operation_polls!()
        nothing
    end

    op_gate(key) = lock(() -> get!(Base.Event, op_gates, key), state_lock)
    entered_ev(key) = lock(() -> get!(Base.Event, op_entered, key), state_lock)
    hold_gate(key) = lock(() -> get!(Base.Event, req_holds, key), state_lock)
    held_ev(key) = lock(() -> get!(Base.Event, req_held, key), state_lock)

    release_outer_op!(key) = notify(op_gate(key))
    wait_outer_entered!(key) = timedwait(() -> entered_ev(key).set, 15; pollint=0.01) === :ok
    release_outer_hold!(key) = notify(hold_gate(key))
    wait_outer_held!(key) = timedwait(() -> held_ev(key).set, 15; pollint=0.01) === :ok

    # Hold the HTTP request itself before routing so an earlier swap can detach
    # its captured target (or finish ahead of its grace window) while the XHR
    # is genuinely in flight.
    function hold_outer_middleware(handler)
        req -> begin
            target = String(req.target)
            uri = HTTP.URI(target)
            if (uri.path == "/preview" || uri.path == "/append_log") &&
                    !contains(target, "__htmxo_poll")
                val = get(HTTP.queryparams(uri), "val", "")
                if startswith(val, "holdreq:") || startswith(val, "holdpoller:") ||
                        startswith(val, "holdlog:")
                    notify(held_ev(val))
                    wait(hold_gate(val))
                end
            end
            handler(req)
        end
    end

    function slow_preview_body(key)
        if startswith(key, "fast:") || startswith(key, "holdreq:")
            return h.div("preview:$key"; id="preview", class="preview-box")
        elseif key == "boom"
            notify(entered_ev(key))
            wait(op_gate(key))
            error("kaboom")
        else
            notify(entered_ev(key))
            wait(op_gate(key))
            return h.div("preview:$key"; id="preview", class="preview-box")
        end
    end

    const PROBE_SCRIPT = h.script(Raw(raw"""
    window.__outerErrors = [];
    window.__outerTargetErrors = [];
    window.__outerClassFlashes = [];
    window.addEventListener('error', function(e) {
      window.__outerErrors.push(String(e.message || e));
    });
    document.addEventListener('htmx:targetError', function(e) {
      window.__outerTargetErrors.push(String((e.detail && e.detail.target) || ''));
    });
    document.addEventListener('htmx:afterSwap', function(e) {
      var el = e.detail && e.detail.elt;
      if (el && el.id === 'preview' && !el.querySelector('.treebar-poller-inner') &&
          el.classList && el.classList.contains('treebar-poller')) {
        window.__outerClassFlashes.push(el.className);
      }
    });
    """))

    @htmx struct OuterPollerApp
        __page__(body) = htmx(body; idiomorph_version="0.8.0",
            assets=:vendor, runtime=:linked,
            sse_version=nothing, ws_version=nothing, preload_version=nothing,
            hyperscript_version=nothing, pico_version=nothing,
            feedback=false, compose=false, overlay=false,
            extra_head=(PROBE_SCRIPT,))

        @get index() = h.main(
            h.form(; id="f1")(
                h.select(
                    h.option("start"; value="start"),
                    h.option("slow1"; value="slow1"),
                    h.option("slow2"; value="slow2"),
                    h.option("slow3"; value="slow3"),
                    h.option("fast:4"; value="fast:4"),
                    h.option("slow5"; value="slow5"),
                    h.option("holdreq:6"; value="holdreq:6"),
                    h.option("boom"; value="boom"),
                    h.option("fast:9"; value="fast:9");
                    id="s1", name="val",
                    hx_get=__self__/"preview", hx_target="#preview",
                    hx_swap="outerHTML", hx_trigger="change from:closest form")),
            h.button("hold7"; id="btn-hold7", type="button",
                hx_get=string(__self__/"preview", "?val=holdpoller:7"), hx_target="#preview",
                hx_swap="outerHTML"),
            h.button("fast8"; id="btn-fast8", type="button",
                hx_get=string(__self__/"preview", "?val=fast:8"), hx_target="#preview",
                hx_swap="outerHTML"),
            h.div("start"; id="preview", class="preview-box"),
            h.form(; id="f-morph")(
                h.select(
                    h.option("m0"; value="m0"),
                    h.option("m1"; value="m1"),
                    h.option("m2"; value="m2");
                    id="s-morph", name="val",
                    hx_get=__self__/"morph_preview", hx_target="#morph-box",
                    hx_swap="morph:outerHTML", hx_trigger="change from:closest form")),
            h.section("morph:start"; id="morph-box", class="m-box"),
            h.form(; id="f-live")(
                h.select(
                    h.option("l0"; value="l0"),
                    h.option("l1"; value="l1"),
                    h.option("l2"; value="l2");
                    id="s-live", name="val",
                    hx_get=__self__/"live_preview", hx_target="#live-empty",
                    hx_swap="outerHTML", hx_trigger="change from:closest form")),
            h.div(; id="live-empty", data_htmxo_live=""),
            h.button("log1"; id="btn-log1", type="button",
                hx_get=string(__self__/"append_log", "?val=holdlog:1"), hx_target="#append-log",
                hx_swap="beforeend"),
            h.button("log2"; id="btn-log2", type="button",
                hx_get=string(__self__/"append_log", "?val=fastlog:2"), hx_target="#append-log",
                hx_swap="beforeend"),
            h.ul(; id="append-log"))

        "Render the preview"
        @fresh @get preview(; val::String="start") = slow_preview_body(val)

        "Render the morph preview"
        @fresh @get morph_preview(; val::String="m0") = begin
            notify(entered_ev("morph:$val"))
            wait(op_gate("morph:$val"))
            h.section("morph:$val"; id="morph-box", class="m-box")
        end

        "Render the live preview"
        @fresh @get live_preview(; val::String="l0") = begin
            notify(entered_ev("live:$val"))
            wait(op_gate("live:$val"))
            h.div("live:$val"; id="live-empty", data_htmxo_live="", class="live-box")
        end

        "Append a log entry"
        @fresh @get append_log(; val::String="") = h.li(val)
    end

    @htmx struct OuterPollerKeptApp
        __page__(body) = htmx(body;
            assets=:vendor, runtime=:linked,
            sse_version=nothing, ws_version=nothing, preload_version=nothing,
            hyperscript_version=nothing, pico_version=nothing,
            feedback=false, compose=false, overlay=false,
            extra_head=(PROBE_SCRIPT,))

        @get index() = h.main(
            h.form(; id="f-kept")(
                h.select(
                    h.option("k0"; value="k0"),
                    h.option("k1"; value="k1"),
                    h.option("k2"; value="k2");
                    id="s-kept", name="val",
                    hx_get=__self__/"kept_preview", hx_target="#kept-preview",
                    hx_swap="outerHTML", hx_trigger="change from:closest form")),
            h.div("kept:start"; id="kept-preview", class="preview-box"))

        "Render the kept preview"
        @get kept_preview(; val::String="k0") = begin
            notify(entered_ev("kept:$val"))
            wait(op_gate("kept:$val"))
            h.div("kept:$val"; id="kept-preview", class="preview-box")
        end
    end
end

@testitem "auto_terminal_script borrows outerHTML target id and orders requests" tags=[:unit, :semantic] begin
    using HTMXObjects, Treebars
    @test Base.get_extension(HTMXObjects, :HTMXObjectsTreebarsExt) !== nothing
    html = repr("text/html", HTMXObjects.auto_terminal_script())
    @test contains(html, "__htmxoBorrowedId")
    @test contains(html, "releaseBorrowedId")
    @test contains(html, "isOuterSwap")
    @test contains(html, "relayBeforeSwap")
end

@testitem "slow outerHTML target keeps its id and newest answer while polling" setup=[OuterPollerTargetFixtures] tags=[:browser, :semantic] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using HTMXObjects, HTMXObjects.BrowserChecks, HTTP, Sockets, Treebars
        @test Base.get_extension(HTMXObjects, :HTMXObjectsTreebarsExt) !== nothing

        function run_main_scenarios(; operation_stream::Bool)
            reset_outer_poller!()
            route!(OuterPollerApp(); operation_policy=OperationPolicy(:auto; grace_period=0.05))
            vendorfiles()
            server = serve(; host="127.0.0.1", port=0, listenany=true, async=true,
                middleware=[hold_outer_middleware],
                operation_stream, operation_log=nothing, access_log=nothing)
            port = HTTP.port(server)
            try
                with_browser() do b
                    @test open_page(b, "http://127.0.0.1:$port/";
                        ready="window.htmx && window.Idiomorph && window.__htmxoAutoTerminal")
                    choose(sel, val) = evaluate(b, """
                        (function() {
                          var el = document.getElementById($(repr(sel)));
                          el.value = $(repr(val));
                          el.dispatchEvent(new Event('change', { bubbles: true }));
                        })()
                    """)
                    poller_token(sel) = evaluate(b, """
                        (function() {
                          var p = document.querySelector($(repr(sel)) + ' .treebar-poller-inner[hx-get*="__htmxo_poll"]');
                          if (!p) return null;
                          var m = /[?&]__htmxo_operation=([^&#]+)/.exec(p.getAttribute('hx-get') || '');
                          return m ? m[1] : null;
                        })()
                    """)

                    # 1. Exact snag: outerHTML slow -> slow while polling.
                    choose("s1", "slow1")
                    @test wait_outer_entered!("slow1")
                    @test wait_for(b, "Boolean(document.querySelector('.treebar-poller-inner[hx-get*=\"__htmxo_poll\"]'))")
                    @test evaluate(b, "Boolean(document.getElementById('preview'))") === true
                    @test evaluate(b, "document.getElementById('preview').classList.contains('treebar-poller')") === true
                    @test evaluate(b, "document.querySelectorAll('[id=\"preview\"]').length") == 1
                    tok1 = poller_token("#preview")
                    @test tok1 !== nothing

                    choose("s1", "slow2")
                    @test wait_outer_entered!("slow2")
                    @test wait_for(b, "Boolean(document.querySelector('#preview .treebar-poller-inner[hx-get*=\"__htmxo_poll\"]')) && !document.querySelector('#preview .treebar-poller-inner').getAttribute('hx-get').includes($(repr(tok1)))")
                    @test evaluate(b, "window.__outerTargetErrors.length") == 0
                    @test evaluate(b, "document.querySelectorAll('[id=\"preview\"]').length") == 1
                    @test evaluate(b, "document.querySelectorAll('.treebar-poller').length") == 1

                    # Older op finishing first must not overwrite newer poller.
                    release_outer_op!("slow1")
                    sleep(0.25)
                    @test evaluate(b, "Boolean(document.querySelector('#preview .treebar-poller-inner[hx-get*=\"__htmxo_poll\"]'))") === true
                    release_outer_op!("slow2")
                    @test wait_for(b, "document.getElementById('preview') && document.getElementById('preview').textContent === 'preview:slow2' && !document.querySelector('.treebar-poller')")
                    @test evaluate(b, "document.getElementById('preview').className") == "preview-box"
                    @test evaluate(b, "document.querySelectorAll('[id=\"preview\"]').length") == 1

                    # 2. Slow -> fast inline answer replaces poller without class flash; late op1 ignored.
                    choose("s1", "slow3")
                    @test wait_outer_entered!("slow3")
                    @test wait_for(b, "Boolean(document.querySelector('#preview .treebar-poller-inner[hx-get*=\"__htmxo_poll\"]'))")
                    choose("s1", "fast:4")
                    @test wait_for(b, "document.getElementById('preview') && document.getElementById('preview').textContent === 'preview:fast:4' && !document.querySelector('.treebar-poller')")
                    release_outer_op!("slow3")
                    sleep(0.25)
                    @test evaluate(b, "document.getElementById('preview').textContent") == "preview:fast:4"
                    @test evaluate(b, "document.getElementById('preview').className") == "preview-box"
                    @test evaluate(b, "window.__outerClassFlashes.length") == 0

                    # 3. Poller 1 finishes while request 2 is still in flight (detached target re-resolution).
                    choose("s1", "slow5")
                    @test wait_outer_entered!("slow5")
                    @test wait_for(b, "Boolean(document.querySelector('#preview .treebar-poller-inner[hx-get*=\"__htmxo_poll\"]'))")
                    choose("s1", "holdreq:6")
                    @test wait_outer_held!("holdreq:6")
                    release_outer_op!("slow5")
                    @test wait_for(b, "document.getElementById('preview') && document.getElementById('preview').textContent === 'preview:slow5' && !document.querySelector('.treebar-poller')")
                    release_outer_hold!("holdreq:6")
                    @test wait_for(b, "document.getElementById('preview') && document.getElementById('preview').textContent === 'preview:holdreq:6'")

                    # 4. Grace-window race: two distinct controls target #preview;
                    # request 2 (fast) lands before held request 1's poller returns.
                    evaluate(b, "document.getElementById('btn-hold7').click()")
                    @test wait_outer_held!("holdpoller:7")
                    evaluate(b, "document.getElementById('btn-fast8').click()")
                    @test wait_for(b, "document.getElementById('preview') && document.getElementById('preview').textContent === 'preview:fast:8'")
                    release_outer_hold!("holdpoller:7")
                    @test wait_outer_entered!("holdpoller:7")
                    sleep(0.25)
                    release_outer_op!("holdpoller:7")
                    sleep(0.25)
                    @test evaluate(b, "document.getElementById('preview').textContent") == "preview:fast:8"
                    @test evaluate(b, "document.querySelectorAll('.treebar-poller').length") == 0

                    # 5. morph:outerHTML across a different tag (<section> -> <div.treebar-poller> -> <section>).
                    choose("s-morph", "m1")
                    @test wait_outer_entered!("morph:m1")
                    @test wait_for(b, "Boolean(document.querySelector('#morph-box .treebar-poller-inner[hx-get*=\"__htmxo_poll\"]'))")
                    @test evaluate(b, "document.querySelectorAll('[id=\"morph-box\"]').length") == 1
                    mtok1 = poller_token("#morph-box")
                    choose("s-morph", "m2")
                    @test wait_outer_entered!("morph:m2")
                    @test wait_for(b, "Boolean(document.querySelector('#morph-box .treebar-poller-inner[hx-get*=\"__htmxo_poll\"]')) && !document.querySelector('#morph-box .treebar-poller-inner').getAttribute('hx-get').includes($(repr(mtok1)))")
                    release_outer_op!("morph:m1")
                    sleep(0.2)
                    release_outer_op!("morph:m2")
                    @test wait_for(b, "document.getElementById('morph-box') && document.getElementById('morph-box').textContent === 'morph:m2' && !document.querySelector('#morph-box.treebar-poller')")
                    @test evaluate(b, "document.getElementById('morph-box').tagName") == "SECTION"
                    @test evaluate(b, "document.getElementById('morph-box').className") == "m-box"

                    # 6. First slow load of an empty data-htmxo-live outerHTML target.
                    choose("s-live", "l1")
                    @test wait_outer_entered!("live:l1")
                    @test wait_for(b, "Boolean(document.querySelector('#live-empty .treebar-poller-inner[hx-get*=\"__htmxo_poll\"]'))")
                    ltok1 = poller_token("#live-empty")
                    choose("s-live", "l2")
                    @test wait_outer_entered!("live:l2")
                    @test wait_for(b, "Boolean(document.querySelector('#live-empty .treebar-poller-inner[hx-get*=\"__htmxo_poll\"]')) && !document.querySelector('#live-empty .treebar-poller-inner').getAttribute('hx-get').includes($(repr(ltok1)))")
                    release_outer_op!("live:l1")
                    sleep(0.2)
                    release_outer_op!("live:l2")
                    @test wait_for(b, "document.getElementById('live-empty') && document.getElementById('live-empty').textContent === 'live:l2' && !document.querySelector('.treebar-poller')")
                    @test wait_for(b, "document.getElementById('live-empty').hasAttribute('data-htmxo-live-settled')")

                    # 7. Failed slow op keeps borrowed id on .treebar-terminal so a later change recovers.
                    choose("s1", "boom")
                    @test wait_outer_entered!("boom")
                    @test wait_for(b, "Boolean(document.querySelector('#preview .treebar-poller-inner[hx-get*=\"__htmxo_poll\"]'))")
                    release_outer_op!("boom")
                    @test wait_for(b, "Boolean(document.querySelector('#preview.treebar-terminal article[aria-invalid=\"true\"]'))")
                    @test evaluate(b, "document.querySelectorAll('[id=\"preview\"]').length") == 1
                    choose("s1", "fast:9")
                    @test wait_for(b, "document.getElementById('preview') && document.getElementById('preview').textContent === 'preview:fast:9' && !document.querySelector('.treebar-terminal')")

                    # 8. Non-replacing swap (beforeend) never drops an older request.
                    evaluate(b, "document.getElementById('btn-log1').click()")
                    @test wait_outer_held!("holdlog:1")
                    evaluate(b, "document.getElementById('btn-log2').click()")
                    @test wait_for(b, "document.querySelectorAll('#append-log li').length === 1")
                    release_outer_hold!("holdlog:1")
                    @test wait_for(b, "document.querySelectorAll('#append-log li').length === 2")
                    @test evaluate(b, "Array.from(document.querySelectorAll('#append-log li')).map(n => n.textContent).sort()") == Any["fastlog:2", "holdlog:1"]

                    @test evaluate(b, "window.__outerTargetErrors") == Any[]
                    @test evaluate(b, "window.__outerErrors") == Any[]
                end
            finally
                close(server)
                reset_outer_poller!()
            end
        end

        run_main_scenarios(; operation_stream=true)
        run_main_scenarios(; operation_stream=false)

        # 9. keep_terminal_tree=true: keeps borrowed id while polling, drops it on terminal so id stays unique.
        reset_outer_poller!()
        route!(OuterPollerKeptApp(); prefix="/kept",
            operation_policy=OperationPolicy(:auto; grace_period=0.05, keep_terminal_tree=true))
        vendorfiles()
        server = serve(; host="127.0.0.1", port=0, listenany=true, async=true,
            operation_stream=true, operation_log=nothing, access_log=nothing)
        port = HTTP.port(server)
        try
            with_browser() do b
                @test open_page(b, "http://127.0.0.1:$port/kept";
                    ready="window.htmx && window.__htmxoAutoTerminal")
                choose(val) = evaluate(b, """
                    (function() {
                      var el = document.getElementById('s-kept');
                      el.value = $(repr(val));
                      el.dispatchEvent(new Event('change', { bubbles: true }));
                    })()
                """)
                choose("k1")
                @test wait_outer_entered!("kept:k1")
                @test wait_for(b, "Boolean(document.querySelector('#kept-preview .treebar-poller-inner[hx-get*=\"__htmxo_poll\"]'))")
                tok1 = evaluate(b, """
                    (function() {
                      var p = document.querySelector('#kept-preview .treebar-poller-inner[hx-get*="__htmxo_poll"]');
                      var m = p && /[?&]__htmxo_operation=([^&#]+)/.exec(p.getAttribute('hx-get') || '');
                      return m ? m[1] : null;
                    })()
                """)
                choose("k2")
                @test wait_outer_entered!("kept:k2")
                @test wait_for(b, "Boolean(document.querySelector('#kept-preview .treebar-poller-inner[hx-get*=\"__htmxo_poll\"]')) && !document.querySelector('#kept-preview .treebar-poller-inner').getAttribute('hx-get').includes($(repr(tok1)))")
                release_outer_op!("kept:k1")
                sleep(0.2)
                release_outer_op!("kept:k2")
                kept_ok = wait_for(b, "Boolean(document.querySelector('.treebar-terminal details.treebar-frozen')) && document.getElementById('kept-preview') && document.getElementById('kept-preview').textContent === 'kept:k2'")
                kept_ok || @info "kept DOM" main=evaluate(b, "document.querySelector('main').innerHTML")
                @test kept_ok
                # Outer .treebar-terminal released its borrowed id -> exactly one #kept-preview.
                @test evaluate(b, "document.querySelectorAll('[id=\"kept-preview\"]').length") == 1
                @test evaluate(b, "document.getElementById('kept-preview').classList.contains('treebar-terminal')") === false
                @test evaluate(b, "document.querySelector('.treebar-terminal').hasAttribute('id')") === false
                @test evaluate(b, "window.__outerTargetErrors") == Any[]
                @test evaluate(b, "window.__outerErrors") == Any[]
            end
        finally
            close(server)
            reset_outer_poller!()
        end
    end
end
