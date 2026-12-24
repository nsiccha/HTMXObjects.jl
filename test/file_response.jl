using TestItemRunner

@testitem "a FileResponse names its file whatever characters the name holds" tags=[:unit] begin
    using HTMXObjects, HTTP

    disposition(name; kwargs...) =
        HTTP.header(to_response(FileResponse(name, ""; kwargs...)), "Content-Disposition")
    @test disposition("report 2026-01.csv") == "attachment; filename=\"report 2026-01.csv\""
    @test disposition("report.pdf"; inline=true) == "inline; filename=\"report.pdf\""
    @test disposition("Größe.csv") ==
          "attachment; filename=\"Gr__e.csv\"; filename*=UTF-8''Gr%C3%B6%C3%9Fe.csv"
    # A name cannot end its quotes, the parameter or the header.
    hostile = "a\"; x=\\\"b\r\nSet-Cookie: c=1\t%41/é.txt"
    header = disposition(hostile)
    @test match(r"^attachment; filename=\"([^\"\\%\r\n]*)\"; filename\*=UTF-8''([A-Za-z0-9%._~-]*)$", header) !== nothing
    @test HTTP.URIs.unescapeuri(split(header, "UTF-8''")[2]) == hostile
    @test_throws ArgumentError FileResponse("", "x")
end

@testitem "a FileResponse takes its type from the name's extension" tags=[:unit] begin
    using HTMXObjects, HTTP

    type(name; kwargs...) = HTTP.header(to_response(FileResponse(name, ""; kwargs...)), "Content-Type")
    @test startswith(type("a.csv"), "text/csv")
    @test type("A.PDF") == "application/pdf"
    @test type("model.unknown-kind") == type("Makefile") == "application/octet-stream"
    @test type("a.csv"; type="text/plain") == type("a.csv"; type=MIME("text/plain")) == "text/plain"

    more = to_response(FileResponse("a.csv", UInt8[1, 2]; headers=("Cache-Control" => "no-store",)))
    @test HTTP.header(more, "Cache-Control") == "no-store" && more.body == UInt8[1, 2]
    @test_throws ArgumentError FileResponse("a.csv", ""; headers=["content-type" => "text/html"])
end

@testitem "a route's FileResponse is its final answer in every transport" setup=[HTMXOTestImports] tags=[:unit] begin
    using HTMXObjects, HTTP, JSON

    @htmx struct FileAnswers
        __page__(body) = h.html(h.body(h.main(body)))
        @get table() = FileResponse("Übersicht.csv", "a,b\n1,2\n")
        @get declared()::FileResponse = FileResponse("notes.txt", "n")
        @get rows(; file::Bool=false)::JSONResponse{Vector{Int}} =
            file ? FileResponse("rows.csv", "1\n") : [1]
        @get kept() = (send_ahead(h.p("part"); keep=true); FileResponse("a.txt", "a"))
        @get broken() = error("no file")
    end
    @htmx struct FileAnswersRoot
        @include files = FileAnswers()
        @include files_api = OpenAPIRoutes(; root=FileAnswers)
    end
    route!(FileAnswersRoot(); operation_policy=:blocking)
    for target in ("/files/table", "/files/table?plain")
        answer = dispatch(:GET, target)
        @test answer.status == 200 && String(answer.body) == "a,b\n1,2\n"
        @test startswith(HTTP.header(answer, "Content-Type"), "text/csv")
        @test contains(HTTP.header(answer, "Content-Disposition"), "filename*=UTF-8''%C3%9Cbersicht.csv")
    end
    @test String(dispatch(:GET, "/files/declared").body) == "n"
    @test String(dispatch(:GET, "/files/rows?file=true").body) == "1\n"
    @test JSON.parse(String(dispatch(:GET, "/files/rows").body)) == [1]
    @test HTMXObjects._declared_final_response((; output=(; type=FileResponse)))
    # Content cannot follow kept parts as a file.
    @test dispatch(:GET, "/files/kept"; headers=["Accept" => "text/markdown"]).status == 500
    @test_throws StaticExportRefused dispatch(:GET, "/files/table"; static=StaticExport())

    # The generated API description says the declared route answers with a file.
    schema = JSON.parse(String(dispatch(:GET, "/files_api").body))
    @test haskey(schema["paths"]["/declared"]["get"]["responses"]["200"]["content"], "*/*")

    # A recording gives the file the extension its name has.
    mktempdir() do dir
        saved = HTMXObjects._save_typed_response(dir, "/files/table", dispatch(:GET, "/files/table"))
        @test basename(saved) == "table.csv" && read(saved, String) == "a,b\n1,2\n"
    end
end
