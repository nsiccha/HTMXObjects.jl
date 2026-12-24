using TestItemRunner

@testitem "BrowserChecks drives a page and ends its Chrome" tags=[:browser] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "0") != "1"
        @test_skip false
    else
        using HTMXObjects.BrowserChecks
        mktempdir() do dir
            page, second = joinpath(dir, "page.html"), joinpath(dir, "second.html")
            write(page, "<!DOCTYPE html><title>One</title><input id=\"text\"><button id=\"b\" onclick=\"document.title='Pressed'\">Go</button><p id=\"far\">x</p>")
            write(second, "<!DOCTYPE html><title>Two</title><script>setTimeout(() => window.late = true, 300)</script>")
            answer = with_browser(; window_size=(640, 480)) do b
                @test open_page(b, "file://$page")
                # A value comes back as JSON has it.
                @test evaluate(b, "({ n: 1.5, l: [true, null], s: 'a \"b\" \\\\ c' })") == Dict("n" => 1.5, "l" => [true, nothing], "s" => "a \"b\" \\ c")
                @test evaluate(b, "undefined") === nothing && evaluate(b, "Promise.resolve(3)") == 3
                @test_throws ErrorException evaluate(b, "nothing.here")
                @test evaluate(b, "innerWidth") <= 640
                evaluate(b, "document.getElementById('text').focus()")
                type_text(b, "ab")
                press(b, "c")
                @test evaluate(b, "document.getElementById('text').value") == "abc"
                @test_throws ArgumentError press(b, "F1")
                box = evaluate(b, "(r => [r.x + r.width / 2, r.y + r.height / 2])(document.getElementById('b').getBoundingClientRect())")
                mouse_click(b, box...)
                @test wait_for(b, "document.title === 'Pressed'") && !wait_for(b, "false"; seconds=0.3)
                shot = screenshot(b, joinpath(dir, "shot.png"))
                @test read(shot)[1:4] == UInt8[0x89, 0x50, 0x4e, 0x47]
                # The next page, not what is left of this one; a place on it is no new page.
                @test open_page(b, "file://$second"; ready="window.late") && evaluate(b, "document.title") == "Two"
                @test open_page(b, "file://$second#x") && evaluate(b, "location.hash") == "#x"
                "done"
            end
            @test answer == "done"
            # What Chrome reports reaches `on_event`.
            events = String[]
            with_browser(; on_event=(method, params) -> push!(events, method)) do b
                devtools(b, "Page.enable")
                open_page(b, "file://$page")
            end
            @test "Page.loadEventFired" in events
            # A check that does not end is ended, and an error in it is its own.
            started = time()
            late = try with_browser(b -> evaluate(b, "new Promise(() => {})"); wall_seconds=3) catch e e end
            @test late isa ErrorException && contains(late.msg, "still running after 3 s") && time() - started < 40
            @test_throws DivideError with_browser(b -> div(1, 0))
            missing_chrome = try with_browser(identity; chrome="htmxo-no-such-chrome") catch e e end
            @test missing_chrome isa ErrorException && contains(missing_chrome.msg, "htmxo-no-such-chrome")
        end
    end
end
