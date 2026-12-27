using TestItemRunner

@testitem "a numbered SemanticCode says and marks its source lines in every format" tags=[:unit, :semantic] begin
    using HTMXObjects
    html(x) = repr("text/html", x)
    md(x) = HTMXObjects.to_markdown_string(x)
    plain(x) = repr("text/plain", x)
    source = "x = 1\ny = 2\nz = x + y"
    fence = "```julia\n$source\n```"

    # Without the keywords nothing changes, in any format.
    bare = SemanticCode(:julia, source)
    @test html(bare) == "<pre><code class=\"language-julia\">$source</code></pre>"
    @test md(bare) == fence && plain(bare) == source

    # The numbers and marks stand beside `<code>`, which holds the source alone.
    code = SemanticCode(:julia, source; first_line=41, mark=42:43)
    @test html(code) == "<div class=\"htmxo-code-lines\" role=\"figure\" aria-label=\"Lines 41–43, marked 42–43\">" *
        "<div class=\"htmxo-code-gutter\" aria-hidden=\"true\"><span data-htmxo-line=\"41\"></span>" *
        "<span data-htmxo-line=\"42\" data-htmxo-mark=\"\"></span><span data-htmxo-line=\"43\" data-htmxo-mark=\"\"></span></div>" *
        "<pre><code class=\"language-julia\">$source</code></pre></div>"
    # The other formats say the lines before the source, which stays unnumbered.
    @test md(code) == "Lines 41–43, marked 42–43:\n\n$fence"
    @test plain(code) == "Lines 41–43, marked 42–43:\n\n$source"
    hxml = repr("application/vnd.hyperview+xml", code)
    @test contains(hxml, "Lines 41–43, marked 42–43:") && !contains(hxml, "data-htmxo-line")

    # Either keyword numbers the block; one line is one line.
    @test md(SemanticCode(:julia, source; first_line=41)) == "Lines 41–43:\n\n$fence"
    @test md(SemanticCode(:julia, source; mark=2)) == "Lines 1–3, marked 2:\n\n$fence"
    @test html(SemanticCode(:julia, source; mark=2)) == html(SemanticCode(:julia, source; first_line=1, mark=2:2))
    @test md(SemanticCode(:julia, "x"; first_line=7)) == "Line 7:\n\n```julia\nx\n```"
    de = SemanticCode(:julia, source; first_line=41, mark=42:43, texts=semantic_texts(:de))
    @test startswith(md(de), "Zeilen 41–43, markiert 42–43:\n") && contains(html(de), "aria-label=\"Zeilen 41–43, markiert 42–43\"")

    # The first marked line has an address when the block has one, and only it.
    anchored = SemanticCode(:julia, source; anchor="k1", first_line=41, mark=42:43)
    @test startswith(html(anchored), "<div ") && contains(html(anchored), "id=\"k1\"")
    @test count("id=\"", html(anchored)) == 2
    @test contains(html(anchored), "<span data-htmxo-line=\"42\" data-htmxo-mark=\"\" id=\"k1-L42\"></span>")
    @test md(anchored) == "::: {#k1}\n<span id=\"k1-L42\"></span>Lines 41–43, marked 42–43:\n\n$fence\n:::"
    @test !contains(html(code), " id=") && !contains(html(SemanticCode(:julia, source; anchor="k1", first_line=41)), "-L")
end

@testitem "a numbered SemanticCode counts the lines a browser shows" tags=[:unit, :semantic] begin
    using HTMXObjects
    rows(text) = count("data-htmxo-line=", repr("text/html", SemanticCode(:julia, text; first_line=1)))
    for (text, n) in ("x" => 1, "x\n" => 1, "" => 0, "\n" => 1, "x\n\n" => 2, "\n\nx" => 3, "a\n\nb\n" => 3,
                      "a\r\nb\r\n" => 2, "a\r\nb" => 2, "\r\n" => 1, "a\rb" => 2, "ä\n😀\n漢字" => 3)
        @test rows(text) == n
    end
    # No line, no words about lines.
    @test HTMXObjects.to_markdown_string(SemanticCode(:julia, ""; first_line=1)) == "```julia\n\n```"
end

@testitem "a numbered SemanticCode refuses lines it does not show" tags=[:unit, :semantic] begin
    using HTMXObjects
    message(f) = try f(); "" catch e; e isa ArgumentError ? e.msg : rethrow() end
    three = "a\nb\nc\n"
    @test contains(message(() -> SemanticCode(:julia, three; first_line=0)), "got 0")
    @test contains(message(() -> SemanticCode(:julia, three; mark=2:1)), "empty range")
    for mark in (40, 44, 40:41, 43:44, 1:2)
        @test contains(message(() -> SemanticCode(:julia, three; first_line=41, mark)), "outside the lines shown, 41:43")
    end
    @test contains(message(() -> SemanticCode(:julia, ""; mark=1)), "no lines")
    @test SemanticCode(:julia, three; first_line=41, mark=41:43).mark == 41:43
end

@testitem "SemanticCode takes text in no language" tags=[:unit, :semantic] begin
    using HTMXObjects
    for none in (nothing, "")
        @test repr("text/html", SemanticCode(none, "a < b")) == "<pre><code>a &lt; b</code></pre>"
        @test HTMXObjects.to_markdown_string(SemanticCode(none, "a < b")) == "```\na < b\n```"
        @test contains(repr("text/html", SemanticCode(none, "a"; first_line=3)), "<pre><code>a</code></pre>")
    end
end

@testitem "a PDF report links to the first marked line of a SemanticCode" tags=[:quarto] begin
    if get(ENV, "HTMXO_QUARTO_TESTS", "") != "1"
        @test_skip true
    else
        using HTMXObjects
        # Typst refuses a link to a label that does not exist.
        md = HTMXObjects.to_markdown_string(SemanticSection("Code", SemanticLink("line 42", "#k1-L42"),
            SemanticCode(:julia, "x = 1\ny = 2\nz = x + y"; anchor="k1", first_line=41, mark=42:43)))
        mktempdir() do dir
            @test isfile(pdf_report(md, joinpath(dir, "code.pdf"); title="Code", lang="en-GB"))
        end
    end
end

@testitem "line numbers and marks hold through highlighting and swaps in Chrome" tags=[:browser] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "0") != "1"
        @test_skip false
    else
        using HTMXObjects, HTTP, Sockets
        using HTMXObjects.BrowserChecks
        served = Dict(f => read(p) for pkg in keys(HTMXObjects._VENDOR_ASSETS)
                      for (f, p) in HTMXObjects._vendor_files(pkg))
        source = "x = 1\ny = 2\nz = x + y"
        example(; kw...) = SemanticCode(:julia, source; first_line=41, mark=42:43, kw...)
        tokens = "s = \"\"\"\none\n\ntwo\n\"\"\"\n#= a\ncomment =#\nstruct Point end\n"
        glyphs = "a = \"😀 👩‍🔬\"\nb = \"漢字かな\"\nc = \"ä ∑ ⟨x⟩\"\nd = 4\n"
        long = "short = 1\nlong = [" * join(1:200, ", ") * "]\nlast = 3\n"
        tall = join(("line_$i = $i" for i in 1:300), '\n')
        blocks = ("example" => example(), "tokens" => SemanticCode(:julia, tokens; first_line=9, mark=11:15),
            "glyphs" => SemanticCode(:julia, glyphs; first_line=99, mark=100:102),
            "long" => SemanticCode(:julia, long; mark=2),
            "windows" => SemanticCode(:julia, "a = 1\r\n\r\nb = 2\r\n"; first_line=5, mark=7),
            "unknown" => SemanticCode(:nosuchlanguage, source; first_line=41, mark=42:43),
            "none" => SemanticCode(nothing, source; first_line=41, mark=42:43),
            "tall" => SemanticCode(:julia, tall; anchor="k1", mark=250:251))
        page = htmx((h.div(block; id) for (id, block) in blocks)..., h.div(; id="target"), h.textarea(; id="paste");
            assets=:vendor, pico_version=HTMXObjects._PICO_VERSION, hyperscript_version=nothing, feedback=false, compose=false)
        # A page with nothing but the block's own rules.
        bare = h.html(h.head(syntax_styles()), h.body(h.div(example(); id="example")))
        grammar = Base.Event()  # the Julia grammar arrives when the test says so
        socket = listen(Sockets.localhost, 0)
        port = Int(getsockname(socket)[2]); close(socket)
        server = HTTP.serve!("127.0.0.1", port; verbose=false) do req
            path = HTTP.URI(req.target).path
            answer(x) = HTTP.Response(200, ["Content-Type" => "text/html; charset=utf-8"], repr("text/html", x))
            path == "/" && return answer(page)
            path == "/bare" && return answer(bare)
            path == "/fragment" && return answer(example())
            file = replace(path, r"^/vendor/" => "")
            haskey(served, file) || return HTTP.Response(404)
            endswith(file, "prism-julia.min.js") && wait(grammar)
            HTTP.Response(200, ["Content-Type" => HTMXObjects._static_content_type(file)], served[file])
        end
        # What a block shows: its numbers, which are marked, its text, and how
        # far (px) each number and band is from the middle of its line.
        script = raw"""
        window.block = function (id) {
          const root = document.getElementById(id), code = root.querySelector('pre > code');
          const rows = Array.from(root.querySelectorAll('.htmxo-code-gutter > span'));
          const text = code.textContent, walker = document.createTreeWalker(code, NodeFilter.SHOW_TEXT), nodes = [];
          for (let at = 0; walker.nextNode(); at += walker.currentNode.length) nodes.push([at, walker.currentNode]);
          const place = at => { const [start, node] = nodes.filter(n => n[0] <= at).pop(); return [node, at - start]; };
          const middle = r => r.top + r.height / 2;
          let at = 0, off = 0, band = 0;
          text.replace(/\n$/, '').split('\n').forEach(function (line, i) {
            const row = rows[i].getBoundingClientRect();
            if (line) {
              const range = document.createRange();
              range.setStart(...place(at)); range.setEnd(...place(at + line.length - 1));
              range.setEnd(range.endContainer, range.endOffset + 1);
              for (const r of range.getClientRects()) if (r.height) off = Math.max(off, Math.abs(middle(r) - middle(row)));
            }
            if (rows[i].hasAttribute('data-htmxo-mark')) {
              const own = getComputedStyle(rows[i], '::before'), box = rows[i].closest('.htmxo-code-lines').getBoundingClientRect();
              band = Math.max(band, Math.abs(box.top + parseFloat(own.top) - row.top), Math.abs(parseFloat(own.height) - row.height),
                Math.abs(parseFloat(own.width) - box.width));
            }
            at += line.length + 1;
          });
          return { gutters: root.querySelectorAll('.htmxo-code-gutter').length, numbers: rows.map(r => r.dataset.htmxoLine),
            marked: rows.filter(r => r.hasAttribute('data-htmxo-mark')).map(r => r.dataset.htmxoLine),
            text, tokens: code.querySelectorAll('.token').length, off, band,
            shown: rows.length ? getComputedStyle(rows[0], '::after').content : '' };
        };
        window.contrast = function (id) {
          const canvas = document.createElement('canvas').getContext('2d', { willReadFrequently: true });
          const light = function (color) {
            canvas.fillStyle = color; canvas.fillRect(0, 0, 1, 1);
            const [r, g, b] = Array.from(canvas.getImageData(0, 0, 1, 1).data).map(c => (c /= 255) <= 0.03928 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4);
            return 0.2126 * r + 0.7152 * g + 0.0722 * b;
          };
          const ratio = (a, b) => { const [lo, hi] = [light(a), light(b)].sort((x, y) => x - y); return (hi + 0.05) / (lo + 0.05); };
          const root = document.getElementById(id), row = root.querySelector('[data-htmxo-mark]');
          const plain = getComputedStyle(root.querySelector('.htmxo-code-lines')).backgroundColor, mark = getComputedStyle(row, '::before').backgroundColor;
          const colors = [row, root.querySelector('code'), ...root.querySelectorAll('.token')].map(e => getComputedStyle(e).color);
          return { least: Math.min(...colors.flatMap(c => [ratio(c, mark), ratio(c, plain)])), edge: ratio(getComputedStyle(row, '::before').borderLeftColor, plain), mark, plain };
        };
        """
        shows(b, id, numbers, marked, text) = begin
            s = evaluate(b, "block('$id')")
            ok = s["gutters"] == 1 && s["numbers"] == string.(numbers) && s["marked"] == string.(marked) &&
                s["text"] == text && s["off"] <= 1 && s["band"] <= 0.1 && s["shown"] == "\"$(first(numbers))\""
            ok || @info "block $id" s
            ok
        end
        try
            with_browser(; window_size=(900, 700)) do b
                # `open_page` waits for the load event, which the held grammar keeps back.
                devtools(b, "Page.navigate"; url="http://127.0.0.1:$port/")
                @test wait_for(b, "window.Prism && window.Prism.highlightElement && window.htmx && document.getElementById('paste')")
                evaluate(b, script)
                everything() = (shows(b, "example", 41:43, 42:43, source) && shows(b, "tokens", 9:16, 11:15, tokens) &&
                    shows(b, "glyphs", 99:102, 100:102, glyphs) && shows(b, "long", 1:3, 2:2, long) &&
                    shows(b, "windows", 5:7, 7:7, "a = 1\n\nb = 2\n") && shows(b, "unknown", 41:43, 42:43, source) &&
                    shows(b, "none", 41:43, 42:43, source) && shows(b, "tall", 1:300, 250:251, tall))
                # Before the grammar arrives, and after it.
                @test evaluate(b, "document.querySelectorAll('.token').length") == 0
                @test everything()
                # The measure sees a number that is not at its line.
                lead(value) = evaluate(b, "document.querySelector('#example code').style.setProperty('line-height', '$value', 'important')")
                lead("2")
                @test evaluate(b, "block('example').off") > 5
                lead("")
                notify(grammar)
                @test wait_for(b, "['example', 'tokens', 'glyphs', 'long', 'tall'].every(id => block(id).tokens)")
                @test evaluate(b, "Array.from(document.querySelectorAll('#tokens .token')).filter(t => t.textContent.includes('\\n')).length") == 2
                @test everything()
                @test evaluate(b, "block('unknown').tokens + block('none').tokens") == 0
                @test evaluate(b, "document.querySelector('#none code').className") == ""

                # Swapped in, swapped again, and settled again and again.
                for _ in 1:2
                    evaluate(b, "document.getElementById('target').replaceChildren(); htmx.ajax('GET', '/fragment', { target: '#target' })")
                    @test wait_for(b, "document.querySelector('#target .token')") && shows(b, "target", 41:43, 42:43, source)
                end
                evaluate(b, "for (let i = 0; i < 5; i++) for (const e of [document.body, document.getElementById('target')]) htmx.trigger(e, 'htmx:afterSettle')")
                @test shows(b, "target", 41:43, 42:43, source) && everything()

                # The code scrolls sideways; the numbers stay where they are.
                left = "document.querySelector('#long .htmxo-code-gutter').getBoundingClientRect().left"
                before = evaluate(b, left)
                @test evaluate(b, "(p => (p.scrollLeft = 1e6, p.scrollLeft))(document.querySelector('#long pre'))") > 500
                @test evaluate(b, left) == before && shows(b, "long", 1:3, 2:2, long)
                @test evaluate(b, "document.documentElement.scrollWidth <= innerWidth")

                # A selection over the whole block copies the source alone.
                for (id, text) in ("target" => source, "tokens" => tokens)
                    evaluate(b, "document.getElementById('paste').value = ''; document.activeElement.blur(); getSelection().selectAllChildren(document.getElementById('$id'))")
                    key(k, command) = devtools(b, "Input.dispatchKeyEvent"; type="keyDown", key=k, modifiers=2, commands=[command])
                    key("c", "copy")
                    evaluate(b, "document.getElementById('paste').focus()")
                    key("v", "paste")
                    @test wait_for(b, "document.getElementById('paste').value")
                    @test rstrip(evaluate(b, "document.getElementById('paste').value"), '\n') == rstrip(text, '\n')
                end

                # The first marked line can be scrolled to, by its address or as an element.
                seen = "(r => r.top >= 0 && r.bottom <= innerHeight)(document.querySelector('#tall [data-htmxo-line=\"250\"]').getBoundingClientRect())"
                evaluate(b, "scrollTo(0, 0)")
                @test !evaluate(b, seen)
                evaluate(b, "location.hash = '#k1-L250'")
                @test wait_for(b, seen)
                evaluate(b, "scrollTo(0, 0); document.querySelector('#tall [data-htmxo-mark]').scrollIntoView()")
                @test wait_for(b, seen)

                # Code that fits its block has nothing to scroll.
                fits = "(p => p.scrollWidth === p.clientWidth)(document.querySelector('#example pre'))"
                @test evaluate(b, fits)

                for theme in ("light", "dark")
                    evaluate(b, "document.documentElement.setAttribute('data-theme', '$theme')")
                    for id in ("example", "tokens", "none")
                        c = evaluate(b, "contrast('$id')")
                        @test c["least"] >= 4.5 && c["edge"] >= 3 && c["mark"] != c["plain"]
                    end
                end

                # Without Pico the block lays itself out.
                @test open_page(b, "http://127.0.0.1:$port/bare")
                evaluate(b, script)
                @test shows(b, "example", 41:43, 42:43, source) && evaluate(b, fits)
            end
        finally
            notify(grammar)
            close(server)
        end
    end
end
