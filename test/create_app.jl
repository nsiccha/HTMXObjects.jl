# What `create_app` writes: a package and an app that starts on this computer.

@testitem "a new app listens on this computer unless its variable says otherwise" tags=[:unit] begin
    using HTMXObjects
    mktempdir() do dir
        create_app(joinpath(dir, "NewApp.jl"); port=8123, setup=false)
        source = read(joinpath(dir, "NewApp.jl", "app", "main.jl"), String)
        # Run the start file against a stand-in for the generated package that
        # keeps what `serve` was asked for.
        function served(env...)
            sandbox = Module()
            Core.eval(sandbox, :(module NewApp
                const calls = Any[]
                terminate() = nothing
                serve(; kwargs...) = push!(calls, (; kwargs...))
            end))
            Core.eval(sandbox, :(const ARGS = String[]))
            withenv(env...) do
                Base.include_string(sandbox, replace(source, r"^using .*$"m => ""))
            end
            only(Base.invokelatest(getfield, Core.eval(sandbox, :NewApp), :calls))
        end
        @test served("NEWAPP_HOST" => nothing).host == "127.0.0.1"
        @test served("NEWAPP_HOST" => nothing).port == 8123
        @test served("NEWAPP_HOST" => "0.0.0.0").host == "0.0.0.0"
    end
end
