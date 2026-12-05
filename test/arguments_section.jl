using TestItemRunner

# A route docstring's `# Arguments` entries document its parameters for
# `reflect`, OpenAPI and generated form labels. An entry continued on further
# lines, or naming several parameters, used to lose its text: only the first
# line of a ``- `name`: text`` entry was read (snag `reflect-openapi-96583455`).

@testitem "# Arguments entries keep continuation lines, several names and paragraphs" tags=[:unit] begin
    using HTMXObjects: _arguments_section, _parse_arguments_section

    doc = """
    List runs.

    # Arguments
    - `workflow`: workflow name or file filter (optional, unfiltered when empty;
      name, file and id selectors resolve to the same workflow and build the
      identical request).
    - `model`, `effort`: new config.
    - `n::Integer=1`: the Julia manual's typed spelling.
    - `lazy`: a continuation line
    need not be indented.
    - `note`:
      Label on the next line

      Help after a blank line.
    """
    docs = _parse_arguments_section(doc)
    @test docs[:workflow] == "workflow name or file filter (optional, unfiltered when empty; " *
                             "name, file and id selectors resolve to the same workflow and " *
                             "build the identical request)."
    @test docs[:model] == docs[:effort] == "new config."
    @test docs[:n] == "the Julia manual's typed spelling."
    @test docs[:lazy] == "a continuation line need not be indented."
    @test docs[:note] == "Label on the next line\n\nHelp after a blank line."
    @test sort!(collect(keys(docs))) == [:effort, :lazy, :model, :n, :note, :workflow]
    # A section of entries alone leaves the summary as the whole description.
    @test strip(join(_arguments_section(doc).rest, '\n')) == "List runs."

    # The section ends at the next heading; a later `# Arguments` section counts too.
    two = "S.\n\n# Arguments\n- `a`: A\n\n# Returns\nR\n\n# Arguments\n- `b`: B\n"
    @test _parse_arguments_section(two) == Dict(:a => "A", :b => "B")
    @test strip(join(_arguments_section(two).rest, '\n')) == "S.\n\n# Returns\nR"
end

@testitem "# Arguments lines that are no entry stay in the description" tags=[:unit] begin
    using HTMXObjects: _arguments_section

    doc = """
    Update a pin.

    # Arguments
    - `scope`: what the pin covers.
    - `chosen` + `reasoning`: record a call already made.
    - `model=fable-soft`: a soft pin
      that continues.

    When `scope` is given, the response names it.

    # Returns
    The pin.
    """
    section = _arguments_section(doc)
    # Only `- `name`: …` heads are entries; the other items name no parameter.
    @test section.docs == Dict(:scope => "what the pin covers.")
    # Nothing else is dropped: the other items and the prose after the list
    # stay under the heading, and the entry's lines go to its parameter alone.
    @test strip(join(section.rest, '\n')) == """
        Update a pin.

        # Arguments
        - `chosen` + `reasoning`: record a call already made.
        - `model=fable-soft`: a soft pin
          that continues.

        When `scope` is given, the response names it.

        # Returns
        The pin."""
end

@testitem "reflect, OpenAPI and generated labels read whole # Arguments entries" tags=[:unit, :semantic] begin
    using HTMXObjects, HTTP

    @htmx struct ArgumentDocsApp
        """
        Pick a workflow.

        # Arguments
        - `workflow`: workflow name or file filter (optional;
          name, file and id resolve alike).
        - `model`, `effort`: new config.

        Unknown names answer 400.
        """
        @get pick(; workflow::String="", model::String="", effort::String="") =
            h.p("$workflow $model $effort")
        """
        Send note

        # Arguments
        - `note`: What looks wrong

          Say what you expected instead.
        """
        @post send(; note::String) = note
    end
    @htmx struct ArgumentDocsHost
        @include ops = ArgumentDocsApp()
    end

    route = only(filter(r -> r.name === :pick, HTMXObjects.reflect(ArgumentDocsApp)))
    param(name) = only(filter(p -> p.name === name, route.params))
    @test param(:workflow).doc ==
        "workflow name or file filter (optional; name, file and id resolve alike)."
    @test param(:model).doc == param(:effort).doc == "new config."

    doc = HTMXObjects.openapi(ArgumentDocsApp)
    op = doc.paths["/pick"]["get"]
    described(name) = only(filter(p -> p.name == name, op.parameters)).schema.description
    @test described("workflow") == param(:workflow).doc
    @test described("effort") == "new config."
    @test op.summary == "Pick a workflow."
    # The prose after the list is no parameter's, so it stays in the operation.
    @test op.description == "Pick a workflow.\n\n# Arguments\n\nUnknown names answer 400."
    @test !haskey(doc.paths["/send"]["post"], :description)

    # A generated control's label is the entry's first paragraph; a paragraph
    # indented under it after a blank line is its help text.
    html = repr("text/html", semantic_app(ArgumentDocsHost()))
    @test contains(html, "What looks wrong")
    @test occursin(r"<small[^>]*class=\"htmxo-help\"[^>]*>Say what you expected instead\.</small>", html)
    # The help paragraph is not part of the label too.
    @test count("Say what you expected instead.", html) == 1
end
