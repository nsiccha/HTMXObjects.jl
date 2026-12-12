using Pkg

include("provision.jl")
Pkg.test(; checkout_test_options()..., test_args=ARGS)
