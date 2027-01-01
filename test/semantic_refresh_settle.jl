using TestItemRunner

@testmodule SemanticRefreshSettleFixtures begin
    using HTMXObjects, HTTP, Sockets
    using HTMXObjects.DynamicObjects: option_domain
    export SettleLimitApp, SettlePlainDepApp, SettleSidebarHelpApp, run_settle_browser

    @htmx struct SettleLimitApp
        @param limit::Int = 10
        @param count::Int = 5
        @param note::String = "a"
        @param items::Records = Records(:count, :note; check=:line, presets=[(count=5,), (count=2,)])
        line = begin
            count > limit && throw(CallerFault(400, "Over the limit"; param=:count))
            string(limit, "/", count, "/", note)
        end
        @get series() = h.p(join((r.value for r in checked_records(items)), "|"))
        @get index() = semantic_app(__self__; presentation=:tabs, active=:series,
                                    select=e -> e.name !== :index)
    end

    @htmx struct SettlePlainDepApp
        @param group::String = "a"
        @options(group) = option_domain(["a" => "A", "b" => "B", "c" => "C"])
        @param choice::String = group * "1"
        @options(choice) = option_domain([group * "1" => group * "1", group * "2" => group * "2"])
        @get view() = h.p(group, ":", choice)
        @get index() = semantic_app(__self__; presentation=:tabs, active=:view,
                                    select=e -> e.name !== :index)
    end

    @htmx struct SettleSidebarHelpApp
        @param mode::String = "a"
        @options(mode) = option_domain(["a" => "A", "b" => "B"])
        @param level::Int = mode == "a" ? 1 : 10
        @options(level) = option_domain(mode == "a" ? [1 => "1", 2 => "2"] : [10 => "10", 20 => "20"])
        @resets(level) = mode
        @help(level) = "level=$(level)"
        @get one() = h.p("one:", mode, ":", level)
        @get two() = h.p("two:", mode, ":", level)
        @get index() = semantic_app(__self__; presentation=:tabs, active=:one,
                                    select=e -> e.name !== :index)
    end

    function run_settle_browser(app, driver::AbstractString; timeout=45)
        route!(app; operation_policy=:blocking)
        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"), Some(nothing))
        isnothing(chrome) && error("HTMXO_BROWSER_TESTS=1 requires google-chrome or chromium")
        receipt = Channel{String}(1)
        assets = Dict(
            "/test-assets/htmx.min.js" => read(HTMXObjects._vendor_file(:htmx), String),
            "/test-assets/_hyperscript.min.js" => read(HTMXObjects._vendor_file(:hyperscript), String),
        )
        body = String(HTMXObjects._message_body_bytes(dispatch(:GET, "/"; headers=["HX-Request" => "true"])))
        page = repr("text/html", htmx(Raw(body), h.script(Raw(driver));
            assets="/test-assets", sse_version=nothing, ws_version=nothing,
            preload_version=nothing, pico_version=nothing,
            feedback=false, compose=false, overlay=false))
        socket = listen(Sockets.localhost, 0)
        port = Int(getsockname(socket)[2])
        close(socket)
        server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
            target = HTTP.URI(req.target).path
            target == "/" && return HTTP.Response(200, ["Content-Type" => "text/html"], page)
            if haskey(assets, target)
                return HTTP.Response(200, ["Content-Type" => "application/javascript"], assets[target])
            end
            target == "/favicon.ico" && return HTTP.Response(204)
            if target == "/complete"
                isready(receipt) || put!(receipt, String(req.target))
                return HTTP.Response(204)
            end
            dispatch(req.method, req.target; headers=collect(req.headers),
                     body=HTMXObjects._request_body_bytes(req))
        end
        try
            mktempdir() do profile
                cmd = `$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --user-data-dir=$profile http://127.0.0.1:$port/`
                process = run(pipeline(cmd; stdout=devnull, stderr=devnull); wait=false)
                try
                    timedwait(() -> isready(receipt) || process_exited(process), timeout; pollint=0.05)
                    isready(receipt) ? Dict(HTTP.URIs.queryparams(HTTP.URI(take!(receipt)))) :
                                       Dict("timeout" => "true")
                finally
                    process_exited(process) || kill(process)
                    wait(process)
                end
            end
        finally
            close(server)
        end
    end
end

@testitem "semantic_refresh_script settles control redraws synchronously without forbidden shell literals" tags=[:unit, :semantic] begin
    using HTMXObjects

    refresh = HTMXObjects._runtime_text(:semantic_refresh)
    @test contains(refresh, "settle:0s")
    helpers = [m[1] for m in eachmatch(r"^  function ([\w$]+)\("m, refresh)]
    @test "swapOf" in helpers
    @test allunique(helpers)
    for forbidden in ("hx-trigger=\"load\"", "treebar-", "htmx-ext-sse")
        @test !contains(refresh, forbidden)
    end
end

@testitem "changing an input immediately after a controls redraw still redraws dependent controls and help in a browser" setup=[SemanticRefreshSettleFixtures] tags=[:browser, :semantic] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using HTMXObjects

        # 1. Checked Records in an operation form (`SettleLimitApp`), with both
        #    default settle delay (20 ms) and a raised 300 ms delay: changing
        #    `limit` on the next turn after `afterSwap` must still redraw the
        #    controls and mark `items.1.count` invalid.
        for delay in (20, 300)
            driver = """
            window.addEventListener('load', async () => {
              htmx.config.defaultSettleDelay = $(delay);
              const field = name => document.querySelector('[name="' + name + '"]:not([type="hidden"])');
              const result = () => document.querySelector('[data-htmxo-follow="/series"]').textContent;
              const type = (name, value) => {
                const c = field(name); c.value = value;
                c.dispatchEvent(new Event('input', {bubbles: true}));
                c.dispatchEvent(new Event('change', {bubbles: true}));
              };
              const until = async (fn, ms=5000) => {
                const end = Date.now() + ms;
                while (!fn()) { if (Date.now() > end) return false; await new Promise(r => setTimeout(r, 20)); }
                return true;
              };
              const out = {};
              try {
                await until(() => result() === '10/5/a|10/2/a', 10000);
                let fired = false;
                document.addEventListener('htmx:afterSwap', e => {
                  const p = (e.detail && e.detail.requestConfig && e.detail.requestConfig.path) || '';
                  if (!fired && p.includes('__htmxo_form=')) {
                    fired = true;
                    setTimeout(() => {
                      const controls = document.querySelector('.htmxo-semantic-controls');
                      out.controlsAdded = String(controls.classList.contains('htmx-added') ||
                        controls.classList.contains('htmx-settling'));
                      type('limit', '3');
                    }, 0);
                  }
                });
                type('limit', '30');
                out.result = String(await until(() => result() === '3/2/a', 5000));
                out.fault = String(await until(() => field('items.1.count').getAttribute('aria-invalid') === 'true', 3000));
                // Rapid follow-up without any htmx-added wait clears the fault.
                type('limit', '40');
                out.cleared = String(await until(() => result() === '40/5/a|40/2/a' &&
                  !field('items.1.count').hasAttribute('aria-invalid'), 5000));
              } catch (e) { out.error = String(e); }
              fetch('/complete?' + new URLSearchParams(out));
            });
            """
            @test run_settle_browser(SettleLimitApp(), driver) ==
                Dict("controlsAdded" => "false", "result" => "true", "fault" => "true", "cleared" => "true")
        end

        # 2. Plain dependent `@options` control (no Records, no `@resets`).
        plain_driver = raw"""
        window.addEventListener('load', async () => {
          const result = () => document.querySelector('[data-htmxo-follow="/view"]').textContent;
          const choose = (name, val) => {
            const el = document.querySelector('[name="' + name + '"][value="' + val + '"]');
            el.checked = true;
            el.dispatchEvent(new Event('change', {bubbles: true}));
          };
          const options = name => Array.from(document.querySelectorAll('[name="' + name + '"]')).map(c => c.value).join(',');
          const until = async (fn, ms=5000) => {
            const end = Date.now() + ms;
            while (!fn()) { if (Date.now() > end) return false; await new Promise(r => setTimeout(r, 20)); }
            return true;
          };
          const out = {};
          try {
            await until(() => result() === 'a:a1', 10000);
            let fired = false;
            document.addEventListener('htmx:afterSwap', e => {
              const p = (e.detail && e.detail.requestConfig && e.detail.requestConfig.path) || '';
              if (!fired && p.includes('__htmxo_form=')) {
                fired = true;
                setTimeout(() => choose('group', 'c'), 0);
              }
            });
            choose('group', 'b');
            out.opts = String(await until(() => options('choice') === 'c1,c2', 3000));
            out.result = String(await until(() => result() === 'c:c1', 3000));
          } catch (e) { out.error = String(e); }
          fetch('/complete?' + new URLSearchParams(out));
        });
        """
        @test run_settle_browser(SettlePlainDepApp(), plain_driver) ==
            Dict("opts" => "true", "result" => "true")

        # 3. Shared sidebar control whose own `@help` reads its own field:
        #    changing `level` immediately after `mode` redraws it must still
        #    update the help text, and a rapid follow-up change of `mode`
        #    must still redraw `level`.
        sidebar_driver = raw"""
        window.addEventListener('load', async () => {
          const result = () => document.querySelector('[data-htmxo-follow="/one"]').textContent;
          const choose = (name, val) => {
            const el = document.querySelector('[name="' + name + '"][value="' + val + '"]');
            el.checked = true;
            el.dispatchEvent(new Event('change', {bubbles: true}));
          };
          const options = name => Array.from(document.querySelectorAll('[name="' + name + '"]')).map(c => c.value).join(',');
          const helpText = () => {
            const r = document.querySelector('[name="level"]').closest('.htmxo-semantic-context-control');
            return r ? r.querySelector('.htmxo-help').textContent : '';
          };
          const until = async (fn, ms=5000) => {
            const end = Date.now() + ms;
            while (!fn()) { if (Date.now() > end) return false; await new Promise(r => setTimeout(r, 20)); }
            return true;
          };
          const out = {};
          try {
            await until(() => result() === 'one:a:1', 10000);
            let swaps = 0;
            document.addEventListener('htmx:afterSwap', e => {
              const p = (e.detail && e.detail.requestConfig && e.detail.requestConfig.path) || '';
              if (p.includes('__htmxo_form=') && !p.includes('__htmxo_help=')) {
                swaps++;
                if (swaps === 1) setTimeout(() => choose('level', '20'), 0);
                else if (swaps === 2) setTimeout(() => choose('level', '2'), 0);
              }
            });
            choose('mode', 'b');
            out.help = String(await until(() => helpText() === 'level=20', 3000));
            out.result = String(await until(() => result() === 'one:b:20', 3000));
            choose('mode', 'a');
            out.back = String(await until(() => options('level') === '1,2' &&
              helpText() === 'level=2' && result() === 'one:a:2', 3000));
          } catch (e) { out.error = String(e); }
          fetch('/complete?' + new URLSearchParams(out));
        });
        """
        @test run_settle_browser(SettleSidebarHelpApp(), sidebar_driver) ==
            Dict("help" => "true", "result" => "true", "back" => "true")
    end
end
