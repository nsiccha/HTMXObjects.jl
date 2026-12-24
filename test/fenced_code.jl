using TestItemRunner

@testitem "fenced_code_lines follows CommonMark's fences" tags=[:unit] begin
    using HTMXObjects

    # The lines of `text` that are code, by number.
    code(text) = findall(fenced_code_lines(text))
    @test length(fenced_code_lines("")) == 1 && isempty(code("a\nb"))
    @test code("a\n```\nx\n```\nb") == 2:4
    # Text after the backticks closes nothing: a block can show a fence.
    @test code("```\n```julia\nx\n```\nb") == 1:4
    @test code("````\n```\nx\n```\n````\nb") == 1:5
    @test code("~~~ a `b`\n```\n~~~\nb") == 1:3
    # A backtick in the info string makes it inline code.
    @test isempty(code("```x``` is code\nb\nc"))
    # A longer fence closes too; an open one runs to the end.
    @test code("```\nx\n`````\nb") == 1:3
    @test code("a\n```\nx\ny") == 2:4
    # Four spaces make no fence, and indented code has none.
    @test code("```\nx\n    ```\n```\nb") == 1:4
    @test isempty(code("a\n\n    ```\n    x\n"))
    # In a list item and a quote, which also end a block.
    @test code("- a\n  ```\n  x\n  ```\n- b") == 2:4
    @test code("> ```\n> x\n\nb") == 1:2
    # Pandoc's divs and Windows line ends.
    @test code("::: {.note}\n```\nx\n```\n:::\nb") == 2:4
    @test code("::: {.note}\ntext\n\n```{=typst}\n:::\n```\n\n:::") == 4:6
    @test code("a\r\n```\r\nx\r\n```\r\nb") == 2:4
end

@testitem "a report's checks leave a fence inside a code block alone" tags=[:unit] begin
    using HTMXObjects

    shown = "```md\n```julia\n---\nx: 1\n---\n{#fig-a}\n```\n"
    @test HTMXObjects._markdown_metadata_block("text\n\n" * shown) === nothing
    @test HTMXObjects._markdown_metadata_block("---\nx: 1\n---\n") == 1
    @test HTMXObjects._state_copy_ids(shown * "![a](b){#fig-b}", 2) == shown * "![a](b){#fig-b-state-2}"
    @test !HTMXObjects._markdown_contents("```md\n```julia\n::: {.htmxo-contents}\n```\n")
    @test HTMXObjects._markdown_contents("::: {.htmxo-contents}\n:::\n")
end
