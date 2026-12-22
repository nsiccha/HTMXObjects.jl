using SelectiveTests: run_test_items
import Dates, Test

# `HTMXO_TEST_PROGRESS=1` (set in CI) prints each test item as it starts,
# so a run that hangs or is cut off by a timeout names the item it was in;
# the summary table alone only appears once every item has finished.
const _HTMXO_PROGRESS = get(ENV, "HTMXO_TEST_PROGRESS", "") == "1"
function _htmxo_testset(description; verbose=false)
    if _HTMXO_PROGRESS
        println(stdout, "[", Dates.format(Dates.now(), "HH:MM:SS"), "] ▶ ", description)
        flush(stdout)
    end
    Test.DefaultTestSet(description; verbose)
end

run_test_items(; root=dirname(@__DIR__), item_flag="--htmxo-test", verbose=true,
               testset=_htmxo_testset)
