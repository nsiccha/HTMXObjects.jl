"""
Drive a page in a real Chrome from a test or a script: `using HTMXObjects.BrowserChecks`.

    using HTMXObjects.BrowserChecks

    with_browser(; window_size=(1200, 900)) do b
        open_page(b, "http://127.0.0.1:8080/"; ready="window.htmx")
        press(b, "Tab")
        evaluate(b, "document.activeElement.id")          # "search"
        wait_for(b, "document.querySelector('#result')")   # true, or false after 15 s
        screenshot(b, "page.png")
    end

`with_browser` starts a headless Chrome of its own, on a free port and with an empty profile, and ends it with all it started.
Two checks can run at the same time, and neither can reach the other's browser
or your own.

- `open_page(b, url; ready="true", seconds=15)` opens `url` and waits until it
  has loaded and `ready` holds; it returns whether it did.
- `evaluate(b, js)` runs `js`, waits for a promise, and returns its value as JSON
  has it (`nothing` for `undefined`). A script that throws is an error here.
- `wait_for(b, js; seconds=15)` waits until `js` is truthy; `true`, or `false`
  when the time is up.
- `press(b, key; modifiers=0)` presses a key as the keyboard does: `"Tab"`,
  `"Enter"`, `" "`, `"Escape"`, an arrow (`"ArrowLeft"`), `"Home"`, `"End"` or
  one character. `modifiers` adds 1 for Alt, 2 for Ctrl, 4 for Meta, 8 for Shift.
- `type_text(b, text)` enters `text` where the focus is.
- `mouse_click(b, x, y; modifiers=0, hold=0)` clicks at a place in the window, with
  the button down for `hold` seconds.
- `screenshot(b, path; whole_page=false)` writes a PNG and returns `path`.
- `devtools(b, method; params...)` calls any method of Chrome's DevTools protocol
  and returns its result: `devtools(b, "Emulation.setDeviceMetricsOverride";
  width=400, height=800, deviceScaleFactor=1, mobile=true)`.
"""
module BrowserChecks

using Base64: base64decode
using ..HTTP, ..JSON
import .._stop_command

export Browser, with_browser, open_page, evaluate, wait_for, press, type_text, mouse_click, screenshot, devtools

"A page of the Chrome that `with_browser` started."
struct Browser
    ws::Any
    next::Base.RefValue{Int}
    on_event::Any
end
Browser(ws, next=Ref(0); on_event=nothing) = Browser(ws, next, on_event)

"""
    with_browser(f; window_size=(1200, 900), options=``, on_event=nothing, wall_seconds=600, chrome=nothing)

Start a headless Chrome, call `f(b)` with its page, and end it, whatever `f`
does; return `f`'s value. `BrowserChecks` lists the functions `b` goes to.

`options` are more arguments for Chrome, such as `--hide-scrollbars`.
`on_event(method, params)` receives what Chrome reports while a call waits for
its answer, once `devtools(b, "Network.enable")` or the like asked for it. A
check that takes longer than `wall_seconds` is ended with an error, also when
Chrome itself no longer answers. `chrome` is the program; without it `google-chrome`,
`chromium` and `chrome` are looked up, and none is an error.

Chrome's sandbox is off, which many servers and containers need: open your own
pages with it, not strange ones.
"""
function with_browser(f; window_size=(1200, 900), options::Cmd=``, on_event=nothing, wall_seconds::Real=600,
                      chrome::Union{Nothing,AbstractString}=nothing)
    program = _chrome(chrome)
    width, height = window_size
    mktempdir() do profile
        written = joinpath(profile, "chrome.log")
        cmd = `$program --headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --password-store=basic
               --use-mock-keychain --window-size=$width,$height --remote-debugging-port=0
               --remote-allow-origins=\* --user-data-dir=$profile $options about:blank`
        process = run(pipeline(Cmd(cmd; detach=true); stdout=written, stderr=written); wait=false)
        late = Ref(false)
        limit = Timer(wall_seconds) do _
            late[] = true
            _stop_command(process)
        end
        value = Ref{Any}(nothing)
        try
            HTTP.WebSockets.open(_page_socket(process, profile, written); suppress_close_error=true) do ws
                value[] = f(Browser(ws; on_event))
            end
        catch
            late[] || rethrow()
        finally
            close(limit)
            _stop_command(process; seconds=5)
        end
        late[] && error("with_browser: the check was still running after $wall_seconds s, so Chrome was ended")
        value[]
    end
end

function _chrome(chrome)
    names = isnothing(chrome) ? ("google-chrome", "chromium", "chrome") : (chrome,)
    for name in names
        program = Sys.which(name)
        isnothing(program) || return program
    end
    error("with_browser: no Chrome found (looked for $(join(names, ", "))); install one or pass its path as `chrome=`")
end

# The address of the page Chrome opened, once it has written the port it chose.
function _page_socket(process, profile, written)
    active = joinpath(profile, "DevToolsActivePort")
    timedwait(() -> process_exited(process) || isfile(active) && countlines(active) >= 2, 30; pollint=0.05)
    isfile(active) || error("with_browser: Chrome did not start:\n$(read(written, String))")
    targets = JSON.parse(String(HTTP.get("http://127.0.0.1:$(readline(active))/json/list").body))
    first(t["webSocketDebuggerUrl"] for t in targets if t["type"] == "page")
end

# One call: the answer as Chrome wrote it, after the events that came before it.
function _call(b::Browser, method, params::AbstractString)
    id = b.next[] += 1
    HTTP.WebSockets.send(b.ws, "{\"id\":$id,\"method\":$(JSON.json(method)),\"params\":$params}")
    while true
        reply = String(HTTP.WebSockets.receive(b.ws))
        startswith(reply, "{\"id\":$id,") && return reply
        isnothing(b.on_event) && continue
        event = JSON.parse(reply)
        haskey(event, "method") && b.on_event(event["method"], get(event, "params", nothing))
    end
end

"""
    devtools(b, method; params...)

Call a method of Chrome's DevTools protocol and return its result.
"""
function devtools(b::Browser, method::AbstractString; params...)
    answer = JSON.parse(_call(b, method, JSON.json(Dict{String,Any}(string(k) => v for (k, v) in params))))
    haskey(answer, "error") && error("$method: $(JSON.json(answer["error"]))")
    answer["result"]
end

"""
    evaluate(b, js)

Run `js` in the page and return its value; a promise is waited for.
"""
function evaluate(b::Browser, js::AbstractString)
    answer = devtools(b, "Runtime.evaluate"; expression=js, returnByValue=true, awaitPromise=true)
    haskey(answer, "exceptionDetails") && error("$js: $(JSON.json(answer["exceptionDetails"]))")
    get(answer["result"], "value", nothing)
end

"""
    wait_for(b, js; seconds=15) -> Bool

Wait until `js` is truthy in the page.
"""
wait_for(b::Browser, js::AbstractString; seconds::Real=15) =
    timedwait(() -> _holds(b, js), seconds; pollint=0.05) === :ok

# A page that is being replaced has no context to ask for a moment.
_holds(b, js) =
    try
        evaluate(b, "Boolean($js)") === true
    catch e
        e isa ErrorException && occursin("context", e.msg) || rethrow()
        false
    end

"""
    open_page(b, url; ready="true", seconds=15) -> Bool

Open `url` and wait until it has loaded and the script `ready` is truthy.
"""
function open_page(b::Browser, url::AbstractString; ready::AbstractString="true", seconds::Real=15)
    evaluate(b, "window.htmxoLeft = true")
    opened = devtools(b, "Page.navigate"; url)
    isempty(something(get(opened, "errorText", nothing), "")) || error("open_page: $url: $(opened["errorText"])")
    # Another place on the same page has no new document to wait for.
    fresh = haskey(opened, "loaderId") ? "!window.htmxoLeft && " : ""
    wait_for(b, "$(fresh)document.readyState === 'complete' && ($ready)"; seconds)
end

const _KEYS = Dict("Tab" => (9, "Tab", "\t"), "Enter" => (13, "Enter", "\r"), " " => (32, "Space", " "),
    "Escape" => (27, "Escape", ""), "ArrowLeft" => (37, "ArrowLeft", ""), "ArrowUp" => (38, "ArrowUp", ""),
    "ArrowRight" => (39, "ArrowRight", ""), "ArrowDown" => (40, "ArrowDown", ""),
    "Home" => (36, "Home", ""), "End" => (35, "End", ""))

"""
    press(b, key; modifiers=0)

Press and release a key, as the keyboard does. `modifiers` adds the keys held
meanwhile: Alt 1, Ctrl 2, Cmd 4, Shift 8.
"""
function press(b::Browser, key::AbstractString; modifiers::Integer=0)
    number, code, text = get(_KEYS, key) do
        length(key) == 1 || throw(ArgumentError("press: unknown key $(repr(key)); it is one character or one of " *
            join(sort!(repr.(keys(_KEYS))), ", ")))
        (Int(uppercase(only(key))), "", String(key))
    end
    common = (; key, code, windowsVirtualKeyCode=number, modifiers)
    isempty(text) ? devtools(b, "Input.dispatchKeyEvent"; type="rawKeyDown", common...) :
        devtools(b, "Input.dispatchKeyEvent"; type="keyDown", text, common...)
    devtools(b, "Input.dispatchKeyEvent"; type="keyUp", common...)
    nothing
end

"""
    type_text(b, text)

Enter `text` where the focus is, as a paste or an input method does.
"""
type_text(b::Browser, text::AbstractString) = (devtools(b, "Input.insertText"; text); nothing)

"""
    mouse_click(b, x, y; modifiers=0, hold=0)

Click with the left button at a place in the window. `modifiers` adds the keys
held meanwhile, as in [`press`](@ref): Alt 1, Ctrl 2, Cmd 4, Shift 8. `hold` is
how many seconds the button stays down.
"""
function mouse_click(b::Browser, x::Real, y::Real; modifiers::Integer=0, hold::Real=0)
    click(type) = devtools(b, "Input.dispatchMouseEvent"; type, x, y, button="left", clickCount=1, modifiers)
    click("mousePressed")
    hold > 0 && sleep(hold)
    click("mouseReleased")
    nothing
end

"""
    screenshot(b, path; whole_page=false) -> path

Write what the window shows, or the whole page, to a PNG file.
"""
function screenshot(b::Browser, path::AbstractString; whole_page::Bool=false)
    shot = devtools(b, "Page.captureScreenshot"; format="png", captureBeyondViewport=whole_page)
    write(path, base64decode(shot["data"]))
    path
end

end # module
