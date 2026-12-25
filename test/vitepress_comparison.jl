using TestItemRunner

@testitem "vitepress_theme_install copies the parts it is asked for" tags=[:unit] begin
    using HTMXObjects
    mktempdir() do dir
        theme = joinpath(dir, "theme")
        @test vitepress_theme_install(theme) == joinpath(theme, "htmxo-embed.ts")
        @test sort(readdir(theme)) == ["htmxo-embed.ts", "htmxo-gallery.css", "htmxo-syntax.css"]
        own = joinpath(dir, "own")
        @test vitepress_theme_install(own; parts=(:comparison,)) == joinpath(own, "backend-comparison.ts")
        @test sort(readdir(own)) == ["backend-comparison.css", "backend-comparison.ts"]
        @test_throws ArgumentError vitepress_theme_install(own; parts=(:comparison, :other))
        @test_throws ArgumentError vitepress_theme_install(own; parts=())
    end
end

@testitem "the documentation's comparison shows code blocks in tabs and side by side" tags=[:browser] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "0") != "1" || isnothing(Sys.which("node"))
        @test_skip false
    else
        using HTMXObjects, HTMXObjects.BrowserChecks
        # VitePress strips the types when it builds; Node does here.
        source = joinpath(HTMXObjects.vitepress_asset_dir(), "backend-comparison.ts")
        strip = "process.stdout.write(require('node:module').stripTypeScriptTypes(require('node:fs').readFileSync(process.argv[1], 'utf8')))"
        script = replace(read(`node -e $strip $source`, String), "import './backend-comparison.css'" => "", "export function" => "function",
            r"export\s*$"m => "")
        # VitePress' base stylesheet resets every element this way.
        reset = "@layer __vitepress_base { *, ::after, ::before, ::backdrop { box-sizing: border-box; margin: 0; padding: 0; border: 0 solid; } }"
        style = reset * read(joinpath(HTMXObjects.vitepress_asset_dir(), "backend-comparison.css"), String)
        block(id, text) = "<div class=\"language-$id\"><button class=\"copy\"></button><pre><code>$text</code></pre></div>"
        mktempdir() do dir
            page = joinpath(dir, "page.html")
            write(page, """<!DOCTYPE html><meta charset="utf-8"><style>$style</style><body>
                <div id="written" data-backend-comparison data-pane-labels="First|Second">$(block("julia", "one"))$(block("stan", "two"))</div>
                $(block("model-comparison", "Two programs\npanes: a|b:2"))$(block("julia", "aa"))$(block("julia", "b1"))$(block("julia", "b2"))
                <script type="module">$script
                setupBackendComparisons({ fence: 'model-comparison', labels: { a: 'Version A' }, defaultPanes: ['a', 'b'] });
                window.ready = true;</script></body>""")
            with_browser() do b
                @test open_page(b, "file://$page"; ready="window.ready")
                tabs(at) = evaluate(b, "Array.from(document.querySelectorAll('$at [role=tab]')).map(t => t.textContent).join('|')")
                shown(at) = evaluate(b, "Array.from(document.querySelectorAll('$at > [role=tabpanel]')).filter(p => !p.hidden).map(p => p.innerText.trim()).join('|')")
                @test tabs("#written") == "First|Second" && shown("#written") == "one"
                generated = "[data-comparison-title]"
                @test tabs(generated) == "Version A|b" && shown(generated) == "aa"
                @test evaluate(b, "document.querySelectorAll('.language-model-comparison').length") == 0
                evaluate(b, "document.querySelector('$generated [role=tab]').focus()")
                press(b, "ArrowRight")
                @test contains(shown(generated), "b1") && contains(shown(generated), "b2")
                evaluate(b, "document.querySelector('$generated .backend-comparison__expand').click()")
                @test evaluate(b, "document.querySelector('$generated dialog').open")
                @test evaluate(b, "Array.from(document.querySelectorAll('$generated dialog h3')).map(x => x.textContent).join('|')") == "Version A|b"
                # The dialog is centred in the window.
                @test evaluate(b, "(() => { const r = document.querySelector('$generated dialog').getBoundingClientRect(), gap = [r.left, innerWidth - r.right, r.top, innerHeight - r.bottom]; return gap[0] > 0 && gap[2] > 0 && Math.abs(gap[0] - gap[1]) < 1 && Math.abs(gap[2] - gap[3]) < 1; })()")
                press(b, "Escape")
                @test wait_for(b, "!document.querySelector('$generated dialog').open")
            end
        end
    end
end
