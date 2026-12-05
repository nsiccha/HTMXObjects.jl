using TestItemRunner

@testitem "caller faults are recorded like server faults, with their status" tags=[:unit, :server] begin
    using HTMXObjects, HTTP, Logging
    import HTMXObjects: h

    hooked = String[]
    @htmx struct CallerFaultApp
        __on_error__ = (err, uid, path) -> push!(hooked, uid)
        @get fault_needs(; n::Int) = h.p("n=$n")
        @get fault_boom() = error("server fault")
        @post fault_save() = h.p("saved")
        @post fault_pin(; pinniness::Int) = h.p("pinniness=$pinniness")
    end
    route!(CallerFaultApp())
    hx = ["HX-Request" => "true"]
    form = ["Content-Type" => "application/x-www-form-urlencoded"]
    old_dir = HTMXObjects.ERROR_DIR[]
    mktempdir() do dir
        HTMXObjects.ERROR_DIR[] = dir
        recorded(r) = HTTP.header(r, "X-HTMXO-Error-Id", "")
        log_of(r) = read(joinpath(dir, recorded(r) * ".log"), String)
        header_of(r) = first(split(log_of(r), "\n\n"))
        try
            missing_n = @test_logs (:error, r"HTMXObjects caught an error") match_mode=:any dispatch(:GET, "/fault_needs")
            @test missing_n.status == 400
            body = String(missing_n.body)
            @test contains(body, "<header>Bad Request</header>")
            @test contains(body, "Missing required parameter: n")
            @test !isempty(recorded(missing_n))
            @test contains(body, "Error ID: <code>$(recorded(missing_n))</code>")
            head = header_of(missing_n)
            @test contains(head, "\nstatus:    400\n")
            @test contains(head, "\nmethod:    GET\ntarget:    /fault_needs")
            @test !contains(head, "page:") && !contains(head, "body_params:")
            @test contains(log_of(missing_n), "Missing required parameter: n")

            # An htmx request names the page, the sending element and the
            # swap target; a form post names the fields its body carried.
            context = vcat(hx, form, ["HX-Current-URL" => "http://app.test/report?k=4",
                "HX-Trigger" => "pin-form", "HX-Target" => "pin-panel"])
            posted = dispatch(:POST, "/fault_pin"; body="pinness=3&dataset=a", headers=context)
            @test posted.status == 200
            @test contains(String(posted.body), "aria-invalid=\"true\"")
            head = header_of(posted)
            @test contains(head, "\nstatus:    400\nmethod:    POST\ntarget:    /fault_pin\n")
            @test contains(head, "\npage:      http://app.test/report?k=4\n")
            @test contains(head, "\ntrigger:   pin-form\n")
            @test contains(head, "\nswap_target: pin-panel\n")
            @test endswith(head, "\nbody_params: dataset, pinness")
            @test !contains(head, "=3")
            empty_post = dispatch(:POST, "/fault_pin"; headers=vcat(hx, form))
            @test endswith(header_of(empty_post), "\nbody_params: (none)")

            # A late poll of a mutation whose result the server no longer holds.
            spent = "/fault_save?__htmxo_poll=1&__htmxo_operation=$(repeat("0", 64))&__htmxo_verb=POST"
            gone = dispatch(:GET, spent; headers=hx)
            @test gone.status == 286
            @test contains(String(gone.body), "Result unavailable")
            @test contains(header_of(gone), "\nstatus:    410\n")
            gone_plain = dispatch(:GET, spent)
            @test gone_plain.status == 410
            @test !isempty(recorded(gone_plain))

            boom = dispatch(:GET, "/fault_boom")
            @test boom.status == 500
            @test contains(header_of(boom), "\nstatus:    500\n")
            uids = recorded.([missing_n, posted, empty_post, gone, gone_plain, boom])
            @test allunique(uids)
            @test sort(readdir(dir)) == sort(uids .* ".log")
            @test hooked == uids

            # A raw upload is named by its size and type, never printed, also
            # when labelled urlencoded (curl's `--data-binary @file` default):
            # split on `&` and `=` its text would read as field names, and its
            # blank lines would end the header (snag `error-log-body-p-d870da7d`).
            upload = "# Notes\n\nCollect & measure: a=b, then report.\n"
            for (headers, label) in ((form, "application/x-www-form-urlencoded"),
                    (Pair{String,String}[], "no Content-Type"),
                    (["Content-Type" => "text/markdown"], "text/markdown"))
                local raw = dispatch(:POST, "/fault_pin"; body=upload, headers)
                @test raw.status == 400
                @test endswith(header_of(raw), "\nbody_params: (raw body, $(sizeof(upload)) bytes, $label)")
                @test !contains(log_of(raw), "Collect") && !contains(log_of(raw), "measure")
            end
            @test endswith(header_of(dispatch(:POST, "/fault_pin"; body=UInt8[0x89, 0x50],
                headers=["Content-Type" => "image/png"])), "\nbody_params: (raw body, 2 bytes, image/png)")
            # A form stays a form: a lenient client's raw space in a value, an
            # empty value. A decoded line break in a name stays on its line.
            lenient = dispatch(:POST, "/fault_pin"; body="pinness=3&note=a dup&x=", headers=form)
            @test endswith(header_of(lenient), "\nbody_params: note, pinness, x")
            broken = dispatch(:POST, "/fault_pin"; body="a%0Ab=1", headers=form)
            @test endswith(header_of(broken), "\nbody_params: a\\nb")
            # A body that does not parse is named by its format and size: the
            # parser's reason can quote it (JSON.jl shows the bytes at the fault).
            json = "{\"note\": \"private words\", oops}"
            bad_json = dispatch(:POST, "/fault_pin"; body=json,
                headers=["Content-Type" => "application/json"])
            @test endswith(header_of(bad_json), "\nbody_params: (unreadable application/json body, $(sizeof(json)) bytes)")
            @test !contains(header_of(bad_json), "private")
            bad_multipart = dispatch(:POST, "/fault_pin"; body="private words",
                headers=["Content-Type" => "multipart/form-data; boundary=b"])
            @test endswith(header_of(bad_multipart), "\nbody_params: (unreadable multipart/form-data body, 13 bytes)")
            shape(s) = HTMXObjects._form_encoded_shape(codeunits(s))
            @test all(shape, ("", "a=1", "a=1&b=", "&a=1&&b=2&", "first+name=x&note=a dup",
                              "a=b=c", "q=50%", "name=M%C3%BCller", "name=Müller"))
            @test !any(shape, ("Collect & measure", "a=1\nb=2", "a=1\r\n", "flag", "a=1&flag",
                               "first name=x", "a=1\tb", "\x7f=1"))
        finally
            HTMXObjects.ERROR_DIR[] = old_dir
        end
    end
    # A refused resource operation is a caller fault titled with its reason
    # phrase and ending in its error id; a 4xx with no standard phrase reads
    # under a plain title.
    refused = repr("text/html", HTMXObjects._invoke_error_handler(
        nothing, HTMXObjects._resource_refused(409, "Conflict"), "u409", nothing))
    @test contains(refused, "<header>Conflict</header>")
    @test contains(refused, "resource operation refused (409): Conflict")
    @test contains(refused, "<p>Error ID: <code>u409</code></p>")
    @test !contains(refused, "Something went wrong")
    unnamed = repr("text/html", HTMXObjects._invoke_error_handler(
        nothing, CallerFault(499, "client closed"), "u499", nothing))
    @test contains(unnamed, "<header>Request refused</header>")
    # `record_error` (a caught, recovered-from error) names no status.
    mktempdir() do dir
        HTMXObjects.ERROR_DIR[] = dir
        try
            uid, path = @test_logs (:error, r"HTMXObjects caught an error") match_mode=:any record_error(
                ErrorException("handled"), backtrace(), nothing)
            @test !contains(read(path, String), "status:")
        finally
            HTMXObjects.ERROR_DIR[] = old_dir
        end
    end
end

# A submitted value its declared type rejects is a caller fault wherever it is
# converted: a keyword, a path parameter, `@param`, `@header`, an indexed
# mount segment. Before, only a closed domain (`Bool`, an `Enum`) answered 400;
# `?n=abc` for `n::Int` was a recorded 500, before the route body could run
# (snag unparseable-type-9e5d9bc6: the KB's `version::Int` keyword woke its
# error triage for a caller slip). A type with no `parse` method at all is the
# declaration's fault, and is the server-fault control.
@testitem "a submitted value its declared type rejects is a 400, recorded with its status" tags=[:unit, :server] begin
    using HTMXObjects, HTTP, Logging
    import HTMXObjects: h

    struct BadValueUnparsed end
    @enum BadValueStage draft final
    @htmx struct BadValueChain
        chain::Any
        @get index() = h.p("chain=$(chain)")
    end
    hooked = String[]
    @htmx struct BadValueApp
        __on_error__ = (err, uid, path) -> push!(hooked, uid)
        @param bv_k::Int = 0
        @header x_bv_count::Int = 0
        @get bv_last(; n::Int=-1) = h.p("n=$n")
        @post bv_trees(; version::Int=-1) = h.p("version=$version")
        @get bv_item(id::Int) = h.p("id=$id")
        @get bv_small(; b::UInt8=0x00) = h.p("b=$b")
        @get bv_ratio(; r::Float64=0.0) = h.p("r=$r")
        @get bv_many(; xs::Vector{Int}=Int[]) = h.p("xs=$xs")
        @get bv_flag(; f::Bool=false) = h.p("f=$f")
        @get bv_param() = h.p("k=$(bv_k)")
        @get bv_header() = h.p("count=$(x_bv_count)")
        @post bv_upload(; file::Upload) = h.p("file=$(file.filename)")
        @get bv_unparsed(; x::BadValueUnparsed) = h.p("unreachable")
        @include bv_chains(chain::Integer) = BadValueChain(chain)
        @include bv_stages(stage::BadValueStage) = BadValueChain(stage)
    end
    route!(BadValueApp())
    form = ["Content-Type" => "application/x-www-form-urlencoded"]
    body_text(r) = String(r.body isa AbstractString ? r.body : copy(r.body))
    old_dir = HTMXObjects.ERROR_DIR[]
    mktempdir() do dir
        HTMXObjects.ERROR_DIR[] = dir
        try
            # The answer names the parameter, the submitted value and the type.
            rejected = [
                (dispatch(:GET, "/bv_last?n=abc"), "parameter n: &quot;abc&quot;; expected Int64"),
                (dispatch(:POST, "/bv_trees"; body="version=unknown", headers=form),
                 "parameter version: &quot;unknown&quot;; expected Int64"),
                (dispatch(:GET, "/bv_item/abc"), "parameter id: &quot;abc&quot;; expected Int64"),
                (dispatch(:GET, "/bv_small?b=300"), "expected UInt8 (overflow parsing"),
                (dispatch(:GET, "/bv_ratio?r=x"), "parameter r: &quot;x&quot;; expected Float64"),
                (dispatch(:GET, "/bv_many?xs=1&xs=z"), "expected Vector{Int64}"),
                (dispatch(:GET, "/bv_last?n=1&n=2"), "expected one value, got 2"),
                (dispatch(:GET, "/bv_param?bv_k=abc"), "parameter bv_k: &quot;abc&quot;"),
                (dispatch(:GET, "/bv_header"; headers=["X-BV-Count" => "abc"]),
                 "parameter x_bv_count: &quot;abc&quot;"),
                (dispatch(:POST, "/bv_upload"; body="file=notes.txt", headers=form),
                 "expected an uploaded file"),
                (dispatch(:GET, "/bv_chains/abc"), "parameter chain: &quot;abc&quot;; expected Integer"),
                # A closed domain still lists what is allowed instead of a type.
                (dispatch(:GET, "/bv_flag?f=maybe"), "allowed values: false, true"),
                (dispatch(:GET, "/bv_stages/nope"),
                 "parameter stage: &quot;nope&quot;; allowed values: &quot;draft&quot;, &quot;final&quot;"),
            ]
            status_of(uid) = match(r"\nstatus: +(\d+)\n", read(joinpath(dir, uid * ".log"), String))[1]
            for (response, message) in rejected
                @test response.status == 400
                uid = HTTP.header(response, "X-HTMXO-Error-Id", "")
                @test status_of(uid) == "400"
                @test contains(body_text(response), "<header>Bad Request</header>")
                @test contains(body_text(response), message)
                @test contains(body_text(response), "Error ID: <code>$uid</code>")
            end
            fragment = dispatch(:GET, "/bv_last?n=abc"; headers=["HX-Request" => "true"])
            @test fragment.status == 200
            @test contains(body_text(fragment), "aria-invalid=\"true\"")
            @test status_of(HTTP.header(fragment, "X-HTMXO-Error-Id", "")) == "400"
            @test length(readdir(dir)) == length(rejected) + 1
            @test length(hooked) == length(rejected) + 1

            # Valid values still reach the bodies.
            @test contains(body_text(dispatch(:GET, "/bv_last?n=5")), "n=5")
            @test contains(body_text(dispatch(:GET, "/bv_item/7")), "id=7")
            @test contains(body_text(dispatch(:GET, "/bv_chains/3")), "chain=3")
            @test contains(body_text(dispatch(:GET, "/bv_stages/final")), "chain=final")
            @test contains(body_text(dispatch(:GET, "/bv_header"; headers=["X-BV-Count" => "4"])), "count=4")

            # A declared type that cannot be parsed from text at all is the
            # server's fault: a 500.
            unparsed = dispatch(:GET, "/bv_unparsed?x=a")
            @test unparsed.status == 500
            uid = HTTP.header(unparsed, "X-HTMXO-Error-Id", "")
            @test status_of(uid) == "500"
            @test last(hooked) == uid
        finally
            HTMXObjects.ERROR_DIR[] = old_dir
        end
    end
end

# A multipart file part where a non-file type is declared is the mirror of a
# text value for an `Upload`: the request sent the wrong kind of value, a 400.
# Before, no conversion existed, so `command::String` given
# `curl -F command=@script.sh` was a recorded 500 `MethodError` (snag
# upload-sent-wher-e5171211: the KB's `POST /mac_jobs`). A file for a single
# element-typed Vector converts as its element, and a type the file already is
# keeps it.
@testitem "a file part for a non-file type is a 400; file types still receive it" tags=[:unit, :server] begin
    using HTMXObjects, HTTP, Logging
    import HTMXObjects: h

    @enum FilePartStage fp_draft fp_final
    @htmx struct FilePartApp
        @post fp_text(; command::String="") = h.p("command=$(repr(command))")
        @post fp_note(; note::MultilineText=MultilineText()) = h.p("note=$(repr(String(note)))")
        @post fp_int(; n::Int=0) = h.p("n=$n")
        @post fp_flag(; f::Bool=false) = h.p("f=$f")
        @post fp_stage(; stage::FilePartStage=fp_draft) = h.p("stage=$stage")
        @post fp_sym(; s::Symbol=:none) = h.p("s=$s")
        @post fp_list(; outputs::Vector{String}=String[]) = h.p("outputs=$(join(outputs, ","))")
        @post fp_file(; file::Upload) = h.p("file=$(file.filename)")
        @post fp_files(; files::Vector{Upload}=Upload[]) =
            h.p("files=$(join((f.filename for f in files), ",")) $(nameof(eltype(files)))")
        @post fp_bare(; xs::Vector=String[]) = h.p("xs=$(length(xs)) $(nameof(eltype(xs)))")
        @post fp_any(; x::Any=nothing) = h.p("x=$(nameof(typeof(x)))")
        @post fp_untyped(; x=nothing) = h.p("x=$(nameof(typeof(x)))")
    end
    route!(FilePartApp())
    boundary = "htmxoFilePartBoundary"
    function multipart(parts)
        mp = IOBuffer()
        for (name, value) in parts
            print(mp, "--", boundary, "\r\n")
            if value isa Tuple
                print(mp, "Content-Disposition: form-data; name=\"", name, "\"; filename=\"", value[1],
                      "\"\r\nContent-Type: application/octet-stream\r\n\r\n", value[2], "\r\n")
            else
                print(mp, "Content-Disposition: form-data; name=\"", name, "\"\r\n\r\n", value, "\r\n")
            end
        end
        print(mp, "--", boundary, "--\r\n")
        take!(mp)
    end
    post(path, parts) = dispatch(:POST, path;
        headers=["Content-Type" => "multipart/form-data; boundary=$(boundary)"], body=multipart(parts))
    body_text(r) = String(r.body isa AbstractString ? r.body : copy(r.body))
    script = ("script.sh", "echo hi\n")
    other = ("run.sh", "ls\n")
    file_repr = "Upload(&quot;script.sh&quot;, &quot;application/octet-stream&quot;, 8 bytes)"
    old_dir = HTMXObjects.ERROR_DIR[]
    mktempdir() do dir
        HTMXObjects.ERROR_DIR[] = dir
        try
            rejected = [
                (post("/fp_text", ["command" => script]),
                 "parameter command: $(file_repr); expected String (got an uploaded file; send its content as a text field instead)"),
                (post("/fp_note", ["note" => script]), "MultilineText (got an uploaded file"),
                (post("/fp_int", ["n" => script]), "parameter n: $(file_repr); expected Int64 (got an uploaded file"),
                (post("/fp_sym", ["s" => script]), "expected Symbol (got an uploaded file"),
                (post("/fp_list", ["outputs" => script]), "expected Vector{String} (got an uploaded file"),
                (post("/fp_list", ["outputs" => script, "outputs" => other]),
                 "expected Vector{String} (got an uploaded file"),
                (post("/fp_list", ["outputs" => "a", "outputs" => script]),
                 "expected Vector{String} (got an uploaded file"),
                (post("/fp_text", ["command" => script, "command" => other]), "expected one value, got 2"),
                # A closed domain lists what is allowed instead of a type.
                (post("/fp_flag", ["f" => script]), "parameter f: $(file_repr); allowed values: false, true"),
                (post("/fp_stage", ["stage" => script]), "parameter stage: $(file_repr); allowed values: "),
            ]
            status_of(uid) = match(r"\nstatus: +(\d+)\n", read(joinpath(dir, uid * ".log"), String))[1]
            for (response, message) in rejected
                @test response.status == 400
                @test status_of(HTTP.header(response, "X-HTMXO-Error-Id", "")) == "400"
                @test contains(body_text(response), "<header>Bad Request</header>")
                @test contains(body_text(response), message)
            end

            # Text parts and the types a file already is still reach the bodies.
            accepted = [
                (post("/fp_text", ["command" => "echo hi"]), "command=&quot;echo hi&quot;"),
                (post("/fp_list", ["outputs" => "a", "outputs" => "b"]), "outputs=a,b"),
                (post("/fp_file", ["file" => script]), "file=script.sh"),
                (post("/fp_files", ["files" => script]), "files=script.sh Upload"),
                (post("/fp_files", ["files" => script, "files" => other]), "files=script.sh,run.sh Upload"),
                (post("/fp_bare", ["xs" => script]), "xs=1 Upload"),
                (post("/fp_any", ["x" => script]), "x=Upload"),
                (post("/fp_untyped", ["x" => script]), "x=Upload"),
            ]
            for (response, message) in accepted
                @test response.status == 200
                @test contains(body_text(response), message)
            end
            # The mirror, unchanged: text where a file is declared.
            text_for_file = post("/fp_file", ["file" => "notes.txt"])
            @test text_for_file.status == 400
            @test contains(body_text(text_for_file), "expected an uploaded file, got a text value")
        finally
            HTMXObjects.ERROR_DIR[] = old_dir
        end
    end
end

# An `__error__` hook that returns a `MIMEResponse` answers with it: a JSON
# API's error stays JSON, with the status the error would have had (500 for a
# server fault, 400 for a caller fault), instead of the escaped repr inside the
# page shell (snag json-api-errors-056cb64e). An `HTTP.Response` from the hook
# is the control: it keeps the status it chose.
@testitem "an __error__ hook's MIMEResponse is the answer, with the error's status" tags=[:unit, :server] begin
    using HTMXObjects, HTTP, Logging
    import HTMXObjects: h

    json_error(err) = MIMEResponse("application/json", "{\"error\":\"unknown item\"}")
    @htmx struct JsonErrorApp
        __error__ = json_error
        __page__(content) = htmx(h.main(content))
        "One item"
        @get json_item(k::String) = k == "a" ?
            MIMEResponse("application/json", "{\"k\":\"a\"}") :
            throw(ArgumentError("unknown item $k"))
        @direct @get json_needs(; n::Int) = MIMEResponse("application/json", "{\"n\":$n}")
    end
    @htmx struct OwnStatusErrorApp
        __error__ = err -> HTTP.Response(404, ["Content-Type" => "application/json"];
                                         body="{\"error\":\"gone\"}")
        @get own_status_item() = throw(ArgumentError("unknown"))
    end
    route!(JsonErrorApp())
    route!(OwnStatusErrorApp())
    content_type(r) = HTTP.header(r, "Content-Type")
    hx = ["HX-Request" => "true"]
    old_dir = HTMXObjects.ERROR_DIR[]
    mktempdir() do dir
        HTMXObjects.ERROR_DIR[] = dir
        try
            ok = dispatch(:GET, "/json_item/a")
            @test (ok.status, content_type(ok), String(ok.body)) ==
                (200, "application/json", "{\"k\":\"a\"}")

            for target in ("/json_item/b", "/json_item/b?plain")
                fault = @test_logs (:error,) match_mode=:any dispatch(:GET, target)
                @test fault.status == 500
                @test content_type(fault) == "application/json"
                @test String(fault.body) == "{\"error\":\"unknown item\"}"
                uid = HTTP.header(fault, "X-HTMXO-Error-Id", "")
                @test isfile(joinpath(dir, "$uid.log"))
            end

            missing_n = @test_logs (:error,) match_mode=:any dispatch(:GET, "/json_needs")
            @test missing_n.status == 400
            @test content_type(missing_n) == "application/json"
            @test String(missing_n.body) == "{\"error\":\"unknown item\"}"
            @test isfile(joinpath(dir, HTTP.header(missing_n, "X-HTMXO-Error-Id", "") * ".log"))

            swapped = @test_logs (:error,) match_mode=:any dispatch(:GET, "/json_needs"; headers=hx)
            @test (swapped.status, content_type(swapped)) == (200, "application/json")

            own = @test_logs (:error,) match_mode=:any dispatch(:GET, "/own_status_item")
            @test (own.status, String(own.body)) == (404, "{\"error\":\"gone\"}")
        finally
            HTMXObjects.ERROR_DIR[] = old_dir
        end
    end
end

@testitem "an error hook delegates selectively without recording or notifying twice" tags=[:unit, :server] begin
    using HTMXObjects, HTTP, Logging
    import HTMXObjects: h, _invoke_error_handler, to_markdown_string

    struct StoragePressure <: Exception end
    Base.showerror(io::IO, ::StoragePressure) = print(io, "synthetic storage pressure")
    captured = Any[]
    rendered = String[]
    function selective_error(err, uid)
        push!(rendered, uid)
        unwrap_error(err) isa StoragePressure ?
            HTTP.Response(503, ["Retry-After" => "30", "Content-Type" => "text/plain"];
                          body="Retry later; error id=$uid") : default_error()
    end
    @htmx struct SelectiveErrorApp
        __error_texts__ = error_texts(:de)
        __show_error_cause__ = true
        __on_error__ = (err, uid, path) -> push!(captured, (; err, uid, path))
        __error__(err, uid) = selective_error(err, uid)
        __page__(body) = h.main(body)
        @direct @get fallback_transient() = throw(StoragePressure())
        @direct @get fallback_server() = error("ordinary failure")
        @direct @get fallback_caller() = throw(CallerFault(409, "request conflict"; param=:n))
        @direct @get fallback_missing(; n::Int) = h.p(n)
    end
    @htmx struct EmptyErrorApp
        __error__ = err -> nothing
        @direct @get fallback_empty() = error("still empty")
    end
    app = SelectiveErrorApp()
    route!(app)
    route!(EmptyErrorApp())
    standard = (; __error_texts__=error_texts(:de), __show_error_cause__=true)
    old_dir = HTMXObjects.ERROR_DIR[]
    mktempdir() do dir
        HTMXObjects.ERROR_DIR[] = dir
        try
            quiet(target; headers=Pair{String,String}[]) =
                with_logger(NullLogger()) do; dispatch(:GET, target; headers); end
            for headers in (Pair{String,String}[], ["HX-Request" => "true"])
                for suffix in ("", "?plain")
                    before = length(readdir(dir))
                    resp = quiet("/fallback_transient" * suffix; headers)
                    uid = HTTP.header(resp, "X-HTMXO-Error-Id", "")
                    @test resp.status == 503
                    @test HTTP.header(resp, "Retry-After") == "30"
                    @test HTTP.header(resp, "Content-Type") == "text/plain"
                    @test String(resp.body) == "Retry later; error id=$uid"
                    @test unwrap_error(last(captured).err) isa StoragePressure
                    @test last(captured).uid == uid == last(rendered)
                    @test occursin(r"\nstatus: +500\n", read(last(captured).path, String))
                    @test length(readdir(dir)) == length(captured) == length(rendered) == before + 1
                end
                for (target, status) in (("/fallback_server", 500), ("/fallback_caller", 409),
                                         ("/fallback_missing", 400))
                    for suffix in ("", "?plain")
                        before = length(readdir(dir))
                        resp = quiet(target * suffix; headers)
                        uid = HTTP.header(resp, "X-HTMXO-Error-Id", "")
                        @test resp.status == (isempty(headers) ? status : 200)
                        @test last(captured).uid == uid == last(rendered)
                        # Same exception, uid, log and settings through the unhooked
                        # renderer: the fallback must preserve every byte of its article.
                        c = last(captured)
                        article = _invoke_error_handler(standard, c.err, c.uid, c.path)
                        expected = isempty(suffix) ? repr("text/html",
                            isempty(headers) ? h.main(article) : article) : to_markdown_string(article)
                        @test String(resp.body) == expected
                        @test occursin(uid, expected)
                        if isempty(suffix) && target != "/fallback_server"
                            @test HTTP.header(resp, "X-HTMXO-Error-Param") == "n"
                        end
                        @test occursin(Regex("\\nstatus: +$status\\n"), read(c.path, String))
                        @test length(readdir(dir)) == length(captured) == length(rendered) == before + 1
                    end
                end
            end
            before = length(readdir(dir))
            panel = with_logger(NullLogger()) do
                safely(; obj=app) do
                    error("one panel failed")
                end
            end
            c = last(captured)
            @test repr("text/html", panel) == repr("text/html",
                _invoke_error_handler(standard, c.err, c.uid, c.path))
            @test length(readdir(dir)) == length(captured) == length(rendered) == before + 1

            empty = quiet("/fallback_empty")
            @test empty.status == 500
            @test isempty(String(empty.body))
            @test isfile(joinpath(dir, HTTP.header(empty, "X-HTMXO-Error-Id") * ".log"))
        finally
            HTMXObjects.ERROR_DIR[] = old_dir
        end
    end
    # One-argument value hooks use the same delegation without changing arity.
    value_hook = (; __error__=err -> default_error())
    @test repr("text/html", _invoke_error_handler(value_hook, ErrorException("x"), "u1", nothing)) ==
        repr("text/html", _invoke_error_handler(nothing, ErrorException("x"), "u1", nothing))
end

@testitem "a route body's CallerFault is answered and recorded with its status" tags=[:unit, :server] begin
    using HTMXObjects, HTTP, Logging
    import HTMXObjects: h

    hooked = String[]
    @htmx struct CallerFaultRouteApp
        __on_error__ = (err, uid, path) -> push!(hooked, uid)
        "One probe"
        @get cf_probe(kenn::String) = kenn == "a1" ? h.p("probe a1") :
            throw(CallerFault(404, "unknown probe $kenn"))
        @get cf_window(; p_min::Float64=0.0) = 0 <= p_min <= 1 ? h.p("p_min=$p_min") :
            throw(CallerFault(400, "p_min must be in [0, 1], got $p_min"))
    end
    json_fault(err) = let fault = unwrap_error(err)
        MIMEResponse("application/json",
            "{\"status\":$(fault.status),\"error\":\"$(fault.message)\"}")
    end
    @htmx struct CallerFaultJsonApp
        __error__ = json_fault
        @direct @get cf_json(kenn::String) = throw(CallerFault(404, "unknown probe $kenn"))
    end
    route!(CallerFaultRouteApp())
    route!(CallerFaultJsonApp())
    hx = ["HX-Request" => "true"]
    old_dir = HTMXObjects.ERROR_DIR[]
    mktempdir() do dir
        HTMXObjects.ERROR_DIR[] = dir
        try
            @test contains(String(dispatch(:GET, "/cf_probe/a1").body), "probe a1")

            status_of(r) = match(r"\nstatus: +(\d+)\n",
                read(joinpath(dir, HTTP.header(r, "X-HTMXO-Error-Id", "") * ".log"), String))[1]
            missing_probe = @test_logs (:error,) match_mode=:any dispatch(:GET, "/cf_probe/zz")
            @test missing_probe.status == 404
            body = String(missing_probe.body)
            @test contains(body, "<header>Not Found</header>")
            @test contains(body, "unknown probe zz")
            @test contains(body, "Error ID: <code>$(HTTP.header(missing_probe, "X-HTMXO-Error-Id", ""))</code>")
            @test status_of(missing_probe) == "404"

            plain = @test_logs (:error,) match_mode=:any dispatch(:GET, "/cf_probe/zz?plain")
            @test plain.status == 404
            @test contains(String(plain.body), "unknown probe zz")

            swapped = @test_logs (:error,) match_mode=:any dispatch(:GET, "/cf_probe/zz"; headers=hx)
            @test swapped.status == 200
            @test status_of(swapped) == "404"
            @test contains(String(swapped.body), "aria-invalid=\"true\"")
            @test contains(String(swapped.body), "unknown probe zz")

            out_of_range = @test_logs (:error,) match_mode=:any dispatch(:GET, "/cf_window?p_min=2")
            @test out_of_range.status == 400
            @test status_of(out_of_range) == "400"
            @test contains(String(out_of_range.body), "<header>Bad Request</header>")
            @test contains(String(out_of_range.body), "p_min must be in [0, 1], got 2.0")

            json = @test_logs (:error,) match_mode=:any dispatch(:GET, "/cf_json/zz")
            @test (json.status, HTTP.header(json, "Content-Type"), String(json.body)) ==
                (404, "application/json", "{\"status\":404,\"error\":\"unknown probe zz\"}")
            @test status_of(json) == "404"

            # Five recorded answers; the JSON app defines no `__on_error__`.
            @test length(readdir(dir)) == 5
            @test length(hooked) == 4
        finally
            HTMXObjects.ERROR_DIR[] = old_dir
        end
    end
    # refused: a non-4xx status is not a caller fault; a server fault stays an
    # ordinary, recorded exception (user decision 0jvov7q, option 1).
    @test_throws ArgumentError CallerFault(500, "upstream down")
    @test_throws ArgumentError CallerFault(302, "moved")
    @test sprint(showerror, CallerFault(404, "unknown probe zz")) == "unknown probe zz"
end

# A failed polled operation answers with Treebars' failure terminal, which
# records the error itself (through `safely`) rather than through
# `_route_error_response`. The answer still carries what a route error's does:
# the recorded uid as `X-HTMXO-Error-Id`, and the runtime ledger's error note.
# Without the header, a failed htmx answer (a 200 or 286 the page swaps in)
# reads as content (snag htmx-terminal-er-93025c20). The fixture covers all
# three transports: a poll of a retained operation, the request that started
# the operation, and a poll that heals an unknown token into a fresh one. For
# the last two, a wrapped `_operation_polling_impl` lets the operation fail
# before Treebars renders the answer, the way a slow failure past the grace
# budget does in a live app.
@testitem "a failed polled operation's answer carries its recorded error id" tags=[:unit, :server, :semantic] begin
    using HTMXObjects, HTTP, Treebars
    import HTMXObjects: _clear_operation_polls!, _operation_polling_impl
    @test Base.get_extension(HTMXObjects, :HTMXObjectsTreebarsExt) !== nothing

    hooked = String[]
    doom_gate = Base.Event()
    @htmx struct FailedPollApp
        __on_error__ = (err, uid, path) -> push!(hooked, uid)
        "Compute the doomed report"
        @get doomed_report() = (wait(doom_gate); error("report exploded"))
    end
    @htmx struct FailedInlineApp
        __on_error__ = (err, uid, path) -> push!(hooked, uid)
        "Compute the instant failure"
        @get doomed_now() = error("failed at once")
    end
    tracker = RuntimeTracker(; record_polls=true)
    _clear_operation_polls!()
    route!(FailedPollApp())
    route!(FailedInlineApp(); operation_policy=OperationPolicy(:polling))
    app = track_requests(HTMXObjects.ROUTER; tracker)
    hx_get(target) = app(HTTP.Request("GET", target, ["HX-Request" => "true"], UInt8[]))
    body(r) = String(HTMXObjects._message_body_bytes(r))
    running(r) = contains(body(r), "hx-trigger=\"every ")
    # The snapshot lists requests newest first.
    newest_record(kind) = first(filter(r -> r.kind === kind, runtime_snapshot(tracker).history))
    function recorded(answer, dir)
        uid = HTTP.header(answer, "X-HTMXO-Error-Id", "")
        !isempty(uid) &&
            contains(body(answer), "class=\"treebar-terminal\"") &&
            contains(body(answer), "Error ID: <code>$uid</code>") &&
            "$uid.log" in readdir(dir) && last(hooked) == uid
    end

    old_dir = HTMXObjects.ERROR_DIR[]
    mktempdir() do dir
        HTMXObjects.ERROR_DIR[] = dir
        try
            # A poll of a retained operation that has failed since.
            started = hx_get("/doomed_report")
            @test running(started)
            @test !HTTP.hasheader(started, "X-HTMXO-Error-Id")
            url = replace(only(match(r"hx-get=\"([^\"]*__htmxo_poll=1[^\"]*)\"",
                                     body(started)).captures), "&amp;" => "&")
            notify(doom_gate)
            failed = nothing
            for _ in 1:400
                answer = hx_get(url)
                running(answer) || (failed = answer; break)
                sleep(0.025)
            end
            @test failed.status == 286
            @test recorded(failed, dir)
            uid = HTTP.header(failed, "X-HTMXO-Error-Id")
            @test contains(newest_record(:poll).error, "report exploded [error $uid]")

            # The request that started the operation, and a heal.
            old_polling = _operation_polling_impl[]
            _operation_polling_impl[] = (render, started, args...) -> begin
                timedwait(() -> isready(started), 10.0; pollint=0.005)
                old_polling(render, started, args...)
            end
            try
                inline = hx_get("/doomed_now")
                @test inline.status == 200
                @test recorded(inline, dir)
                uid = HTTP.header(inline, "X-HTMXO-Error-Id")
                @test contains(newest_record(:htmx).error, "failed at once [error $uid]")

                healed = hx_get("/doomed_now?__htmxo_poll=1&__htmxo_operation=$(repeat("0", 64))")
                @test healed.status == 286
                @test recorded(healed, dir)
                uid = HTTP.header(healed, "X-HTMXO-Error-Id")
                @test contains(newest_record(:poll).error, "failed at once [error $uid]")
            finally
                _operation_polling_impl[] = old_polling
            end
        finally
            HTMXObjects.ERROR_DIR[] = old_dir
        end
    end

    # The answer follows `_route_error_response`'s rule: htmx keeps the
    # swapping status, any other request takes the error's own, a caller fault
    # included, and every noted failure carries its id. Without a noted failure
    # the answer is untouched.
    function stamped(headers, err, uid)
        req = HTTP.Request("GET", "/doomed_now", headers, UInt8[])
        isnothing(err) || HTMXObjects._note_operation_failure!(req, err, uid)
        answer = HTMXObjects._stamp_operation_headers(
            req, HTTP.Response(200, "terminal"), false)
        (answer.status, HTTP.header(answer, "X-HTMXO-Error-Id", ""))
    end
    hx = ["HX-Request" => "true"]
    page = Pair{String,String}[]
    @test stamped(hx, ErrorException("x"), "abc") == (200, "abc")
    @test stamped(page, ErrorException("x"), "abc") == (500, "abc")
    @test stamped(page, CallerFault(404, "gone"), "def") == (404, "def")
    @test stamped(hx, nothing, nothing) == (200, "")
end

@testitem "error articles speak the root's error_texts and keep the error id" tags=[:unit, :server] begin
    using HTMXObjects, HTTP, Logging
    import HTMXObjects: h

    @htmx struct ErrorTextsChild
        @get et_child_boom() = error("child server fault")
    end
    @htmx struct ErrorTextsApp
        __error_texts__ = error_texts(:de)
        __page__(content) = htmx(h.main(content))
        @get et_boom() = error("server fault")
        @get et_probe(kenn::String) = throw(CallerFault(404, "Sonde $kenn unbekannt"))
        @get et_needs(; n::Int) = h.p("n=$n")
        @get et_flag(; b::Bool) = h.p("b=$b")
        @include et_sub = ErrorTextsChild()
    end
    @htmx struct ErrorTextsEnglishApp
        @get en_boom() = error("server fault")
        @get en_needs(; n::Int) = h.p("n=$n")
    end
    route!(ErrorTextsApp())
    route!(ErrorTextsEnglishApp())
    hx = ["HX-Request" => "true"]
    quiet(path; headers=[]) = with_logger(NullLogger()) do
        dispatch(:GET, path; headers)
    end
    old_dir = HTMXObjects.ERROR_DIR[]
    mktempdir() do dir
        HTMXObjects.ERROR_DIR[] = dir
        try
            page = quiet("/et_boom")
            @test page.status == 500
            uid = HTTP.header(page, "X-HTMXO-Error-Id", "")
            @test !isempty(uid) && isfile(joinpath(dir, "$uid.log"))
            @test contains(String(page.body), "<article aria-invalid=\"true\"><header>Fehler</header>" *
                "<p>Etwas ist schiefgegangen. Fehler-ID: <code>$uid</code></p></article>")
            plain = quiet("/et_boom?plain")
            plain_uid = HTTP.header(plain, "X-HTMXO-Error-Id", "")
            @test contains(String(plain.body), "### Fehler")
            @test contains(String(plain.body), "Etwas ist schiefgegangen. Fehler-ID: `$plain_uid`")

            child = quiet("/et_sub/et_child_boom"; headers=hx)
            child_uid = HTTP.header(child, "X-HTMXO-Error-Id", "")
            @test !isempty(child_uid)
            @test contains(String(child.body), "<header>Fehler</header><p>Etwas ist schiefgegangen. " *
                "Fehler-ID: <code>$child_uid</code></p>")

            probe = quiet("/et_probe/x"; headers=hx)
            @test contains(String(probe.body), "<header>Nicht gefunden</header><p>Sonde x unbekannt</p>" *
                "<p>Fehler-ID: <code>$(HTTP.header(probe, "X-HTMXO-Error-Id", ""))</code></p></article>")
            needs = quiet("/et_needs")
            @test needs.status == 400
            @test contains(String(needs.body), "<header>Ungültige Anfrage</header><p>Pflichtangabe fehlt: n</p>")
            flag = quiet("/et_flag?b=maybe"; headers=hx)
            @test contains(String(flag.body),
                "<p>Ungültiger Wert für b: &quot;maybe&quot;; zulässige Werte: false, true</p>")
            # A value the declared type rejects names the type in the app's
            # words; the parser's reason stays as Julia writes it.
            unparsed = quiet("/et_needs?n=abc")
            @test unparsed.status == 400
            @test contains(String(unparsed.body),
                "<header>Ungültige Anfrage</header><p>Ungültiger Wert für n: &quot;abc&quot;; erwartet Int64 (")
            @test contains(String(unparsed.body),
                "<p>Fehler-ID: <code>$(HTTP.header(unparsed, "X-HTMXO-Error-Id", ""))</code></p>")

            english = quiet("/en_boom")
            english_uid = HTTP.header(english, "X-HTMXO-Error-Id", "")
            @test String(english.body) == "<article aria-invalid=\"true\"><header>Error</header>" *
                "<p>Something went wrong. Error ID: <code>$english_uid</code></p></article>"
            en_needs = quiet("/en_needs")
            # The article names the missing parameter (0.1.93), for a page to mark its field.
            @test String(en_needs.body) == "<article aria-invalid=\"true\" data-htmxo-param=\"n\"><header>Bad Request</header>" *
                "<p>Missing required parameter: n</p>" *
                "<p>Error ID: <code>$(HTTP.header(en_needs, "X-HTMXO-Error-Id", ""))</code></p></article>"
        finally
            HTMXObjects.ERROR_DIR[] = old_dir
        end
    end
    # Logs, `?error` and stack traces stay English whatever the app speaks.
    @test sprint(showerror, HTMXObjects.MissingRequiredParam(:n)) == "Missing required parameter: n"
    @test sprint(showerror, HTMXObjects.InvalidDomainValue(:b, "maybe", (false, true))) ==
        "Invalid value for parameter b: \"maybe\"; allowed values: false, true"
    @test sprint(showerror, HTMXObjects.OperationResultUnavailable(:save, :POST)) ==
        "The result of this POST save submission is no longer available. It ran at most once " *
        "and was not repeated; reload to see the current state."
end

# `error_texts` follows `table_texts`: keyword overrides, a status table merged
# into the locale's, and loud refusals for a text that would lose meaning.
@testitem "error_texts takes overrides and refuses texts that lose meaning" tags=[:unit] begin
    using HTMXObjects
    import HTMXObjects: _invoke_error_handler, _reason_phrase, _caller_fault_message

    de = error_texts(:de)
    @test de == error_texts(:de) && error_texts() == HTMXObjects._EN_ERROR_TEXTS
    @test _reason_phrase(de, 404) == "Nicht gefunden" && _reason_phrase(de, 400) == "Ungültige Anfrage"
    @test _reason_phrase(de, 299) === nothing
    # Every status the English table names has a German phrase.
    @test first.(de.reasons) == first.(error_texts(:en).reasons)
    custom = error_texts(:de; reasons=Dict(404 => "Unbekannt"),
        server_fault="Ein Fehler ist aufgetreten ({id}); bitte melden: {id}")
    @test _reason_phrase(custom, 404) == "Unbekannt" && _reason_phrase(custom, 400) == "Ungültige Anfrage"
    @test repr("text/html", _invoke_error_handler(nothing, ErrorException("x"), "u9", nothing)) ==
        "<article aria-invalid=\"true\"><header>Error</header><p>Something went wrong. Error ID: <code>u9</code></p></article>"
    @test repr("text/html", HTMXObjects._default_error_render("u9", nothing, custom)) ==
        "<article aria-invalid=\"true\"><header>Fehler</header><p>Ein Fehler ist aufgetreten (" *
        "<code>u9</code>); bitte melden: <code>u9</code></p></article>"
    @test _caller_fault_message(HTMXObjects.OperationStalled("Fit", :POST, 75.0, 60.0, nothing), de) ==
        "Fit läuft seit 1 min 15 s, länger als die Grenze von 1 min, daher wartet diese Seite nicht mehr " *
        "darauf. Die Berechnung wurde nicht abgebrochen und kann im Hintergrund noch fertig werden. " *
        "Die POST-Übermittlung wurde nicht wiederholt; laden Sie die Seite neu, um den aktuellen Stand zu sehen."
    # A 4xx with no reason phrase reads under the plain `refused` title.
    @test contains(repr("text/html", HTMXObjects._invoke_error_handler(
        nothing, CallerFault(499, "abgebrochen"), "u1", nothing)), "<header>Request refused</header>")
    # refused: the article must keep the recorded error id that ties it to its log (snag error-articles-i-c4c9b7f6)
    @test_throws ArgumentError error_texts(:de; server_fault="Etwas ist schiefgegangen.")
    # refused: a caller fault's article must keep its error id too (decision `06kz9d3`)
    @test_throws ArgumentError error_texts(:de; error_id="Fehler")
    @test_throws ArgumentError error_texts(:fr)
    @test_throws ArgumentError error_texts(:de; bogus="x")
    @test_throws ArgumentError error_texts(:de; missing_param="{param} fehlt")
    # refused: a misspelt setting must not silently answer in English
    @test_throws ArgumentError HTMXObjects._error_texts_value(:de)
end

# A custom `__error__` hook that takes two arguments also receives the
# recorded error id (a caller fault's too), so a hook in
# the app's own wording — or a JSON API's error body — keeps it. A
# one-argument hook is called as before (snag error-articles-i-c4c9b7f6).
@testitem "a two-argument __error__ hook receives the recorded error id" tags=[:unit, :server] begin
    using HTMXObjects, HTTP, Logging
    import HTMXObjects: h

    @htmx struct TwoArgHookApp
        __error__(err, uid) = h.p("id=", something(uid, "none"))
        @get two_boom() = error("server fault")
        @get two_probe(kenn::String) = throw(CallerFault(404, "unknown $kenn"))
    end
    one_arg(err) = h.p("one argument")
    @htmx struct OneArgHookApp
        __error__ = one_arg
        @get one_boom() = error("server fault")
    end
    @htmx struct OneArgMethodHookApp
        __error__(err) = h.p("one-argument method")
        @get one_method_boom() = error("server fault")
    end
    two_args(err, uid) = h.p("value id=", something(uid, "none"))
    @htmx struct TwoArgValueHookApp
        __error__ = two_args
        @get two_value_boom() = error("server fault")
    end
    route!(TwoArgValueHookApp())
    route!(TwoArgHookApp())
    route!(OneArgHookApp())
    route!(OneArgMethodHookApp())
    old_dir = HTMXObjects.ERROR_DIR[]
    mktempdir() do dir
        HTMXObjects.ERROR_DIR[] = dir
        try
            boom = with_logger(NullLogger()) do; dispatch(:GET, "/two_boom"); end
            uid = HTTP.header(boom, "X-HTMXO-Error-Id", "")
            @test !isempty(uid) && contains(String(boom.body), "<p>id=$uid</p>")
            probe = with_logger(NullLogger()) do; dispatch(:GET, "/two_probe/x"); end
            probe_uid = HTTP.header(probe, "X-HTMXO-Error-Id", "")
            @test probe.status == 404 && !isempty(probe_uid) &&
                contains(String(probe.body), "<p>id=$probe_uid</p>")
            one = with_logger(NullLogger()) do; dispatch(:GET, "/one_boom"); end
            @test one.status == 500 && contains(String(one.body), "<p>one argument</p>")
            method = with_logger(NullLogger()) do; dispatch(:GET, "/one_method_boom"); end
            @test method.status == 500 && contains(String(method.body), "<p>one-argument method</p>")
            value = with_logger(NullLogger()) do; dispatch(:GET, "/two_value_boom"); end
            value_uid = HTTP.header(value, "X-HTMXO-Error-Id", "")
            @test !isempty(value_uid) && contains(String(value.body), "<p>value id=$value_uid</p>")
        finally
            HTMXObjects.ERROR_DIR[] = old_dir
        end
    end
    # `__error__ = rethrow` keeps its one-argument call.
    @test !applicable(rethrow, ErrorException("x"), "u1")
end
