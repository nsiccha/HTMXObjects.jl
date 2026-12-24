# Only a compose form's own request clears its boxes. A button inside the form
# that sends a request of its own leaves the reader's text and stored draft
# alone, whatever its answer does to the page.

@testitem "a compose form is cleared by its own request, not by a button inside it, in a browser" setup=[ChromeDump] tags=[:browser, :integration] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using HTMXObjects, HTTP, Sockets
        import HTMXObjects: h, Raw

        chrome = something(Sys.which("google-chrome"), Sys.which("chromium"))
        htmx_js = read(HTMXObjects._vendor_file(:htmx), String)
        driver = h.script(Raw(raw"""
        window.addEventListener('load', async function () {
          const checks = [];
          const check = (name, ok) => checks.push([name, Boolean(ok)]);
          const sleep = ms => new Promise(r => setTimeout(r, ms));
          const until = async test => { for (let i = 0; i < 200; i++) { if (test()) return true; await sleep(20); } return false; };
          const box = name => document.querySelector('textarea[name="' + name + '"]');
          const draft = name => localStorage.getItem('draft-' + name);
          const type = (name, text) => { box(name).value = text; box(name).dispatchEvent(new Event('input', {bubbles: true})); };
          const kept = (name, text) => box(name).value === text && draft(name) === text;
          const errors = () => Array.from(document.querySelectorAll('.htmxo-toast-error span')).map(s => s.textContent);
          // Clicks `id` and waits until its request ended and every listener ran.
          let ended = 0;
          ['htmx:afterRequest'].forEach(n => document.addEventListener(n, () => { ended += 1; }));
          const click = async id => {
            const before = ended;
            document.getElementById(id).click();
            check(id + '-answered', await until(() => ended > before));
            await sleep(50);
          };
          try {
            type('note', 'newer note');
            type('other', 'newer other');
            check('drafts-stored', kept('note', 'newer note') && kept('other', 'newer other'));
            await click('inner');
            check('inner-keeps', kept('note', 'newer note') && kept('other', 'newer other'));
            // The answer takes the button away, so htmx repeats the event on
            // the nearest element left: the form itself.
            await click('vanishing');
            check('vanishing-gone', !document.getElementById('vanishing') && document.getElementById('vanished'));
            check('vanishing-keeps', kept('note', 'newer note') && kept('other', 'newer other'));
            // A failed inner request: the shell's toast with the reason.
            await click('refused');
            check('refused-keeps', kept('note', 'newer note') && kept('other', 'newer other'));
            check('refused-says-why', errors().length === 1 && errors()[0].includes('already stopped'));
            // One box and its draft, by hand.
            window.htmxoComposeClear(box('other'));
            check('clear-one', box('other').value === '' && draft('other') === null);
            check('clear-one-only', kept('note', 'newer note'));
            window.htmxoComposeClear(null);
            // The form's own failure keeps the text and says so.
            await click('send');
            check('failed-send-keeps', kept('note', 'newer note'));
            check('failed-send-says-so', errors().length === 2 && errors()[1].includes('your text is preserved'));
            // The form's own success clears: rendered text back, draft gone.
            await click('send');
            check('send-clears', box('note').value === 'as rendered' && draft('note') === null);
            // A form its own answer replaces: the new box starts empty.
            type('again', 'sent text');
            await click('replace');
            check('replaced', document.getElementById('replaced-form') !== null);
            check('replaced-empty', box('again').value === '' && draft('again') === null);
          } catch (err) {
            check('error: ' + String(err), false);
          }
          const result = document.createElement('pre'); result.id = 'checks';
          result.textContent = checks.map(([name, ok]) => name + ':' + ok).join('\n');
          document.body.appendChild(result);
        });
        """))
        replacing(id) = h.form(compose_box("again"; draft_key="draft-again"),
            h.button("Send"; type="submit", id="replace");
            id, class="htmxo-compose-form", hx_post="/replace", hx_swap="outerHTML")
        page = repr("text/html", htmx(h.main(
            h.form(compose_box("note"; value="as rendered", draft_key="draft-note"),
                compose_box("other"; draft_key="draft-other"),
                h.button("Save"; type="button", id="inner", hx_post="/inner", hx_swap="none"),
                h.button("Once"; type="button", id="vanishing", hx_post="/vanish",
                    hx_target="this", hx_swap="outerHTML"),
                h.button("Stop"; type="button", id="refused", hx_post="/refuse", hx_swap="none"),
                h.button("Send"; type="submit", id="send");
                id="main-form", class="htmxo-compose-form", hx_post="/send", hx_swap="none"),
            replacing("replacing-form"), driver);
            assets="/test-assets", sse_version=nothing, ws_version=nothing,
            preload_version=nothing, hyperscript_version=nothing,
            pico_version=nothing, feedback=false, overlay=false))
        posts = String[]
        answer(body; status=200, type="text/html") = HTTP.Response(status, ["Content-Type" => type], body)
        socket = listen(Sockets.localhost, 0)
        port = Int(getsockname(socket)[2])
        close(socket)
        server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
            path = HTTP.URI(req.target).path
            path == "/" && return answer(page)
            path == "/test-assets/htmx.min.js" && return answer(htmx_js; type="application/javascript")
            req.method == "POST" || return HTTP.Response(404)
            push!(posts, path)
            path == "/inner" && return answer("")
            path == "/vanish" && return answer("<span id=\"vanished\">done</span>")
            path == "/refuse" && return answer("already stopped"; status=409, type="text/plain")
            path == "/send" && return count(==("/send"), posts) == 1 ? answer("no"; status=500) : answer("")
            path == "/replace" && return answer(repr("text/html", replacing("replaced-form")))
            HTTP.Response(404)
        end
        try
            dom = mktempdir() do profile
                dump_dom(`$chrome --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --virtual-time-budget=20000 --dump-dom --user-data-dir=$profile http://127.0.0.1:$port/`)
            end
            checks = match(r"<pre id=\"checks\">(.*?)</pre>"s, dom)
            @test !isnothing(checks)
            lines = isnothing(checks) ? SubString{String}[] : split(checks[1], '\n')
            @test filter(!endswith(":true"), lines) == []
            @test length(lines) == 19
            @test posts == ["/inner", "/vanish", "/refuse", "/send", "/send", "/replace"]
        finally
            close(server)
        end
    end
end
