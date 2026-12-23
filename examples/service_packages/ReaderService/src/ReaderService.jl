"""
The reader service: it forecasts from the writer's totals, which it reads
through the writer's route, never by loading the writer's code.
"""
module ReaderService

using HTMXObjects
using PrecompileTools: @compile_workload
using SharedCore: calibration
import JSON

# A function, not part of the route: an edit to it starts without a build
# (`ServiceQuickStart`), while a changed route needs one.
forecast_total(total, scale) = calibration(total) * scale

@htmx struct Reader
    @param scale::Float64 = 2.0
    @fresh @get status() = JSONResponse((; service="reader", pid=getpid()))
    @fresh @get forecast() = begin
        response = dispatch(:GET, "/assess"; headers=["Accept" => "application/json"])
        response.status == 200 || return response
        assessment = JSON.parse(String(response.body))
        JSONResponse((; sequence=assessment["sequence"],
                        forecast=forecast_total(Float64(assessment["total"]), scale)))
    end
end

"The reader calls the writer's `GET /assess`; the plan finds the service that executes it."
manifest() = service_manifest(Reader; name=:reader, forwards=["GET /assess"])

@compile_workload precompile_service(Reader, manifest())

end
