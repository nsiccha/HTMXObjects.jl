"""
Code both services use. A change here rebuilds both service packages; a change
to one service package rebuilds only that package.
"""
module SharedCore

"The calibration the reader's forecast applies to the writer's totals."
calibration(value::Float64) = value * 1.5

"The deployment's resource names, declared once for every service."
const STREAM = :stream

end
