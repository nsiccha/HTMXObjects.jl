using TestItemRunner

# A committed edit that draws a generated form's controls again keeps the
# keyboard focus on the field the reader was in (snag generated-inputs-0b3e1f6b):
# htmx returns the focus only to an element with the same id, and generated
# fields have none, so `semantic_refresh_script` finds the field again by name.

@testmodule ControlFocusFixtures begin
    using HTMXObjects
    using HTMXObjects.DynamicObjects: option_domain
    export FocusFormApp, FocusSidebarApp, FOCUS_PRELUDE

    const QUANTITY = Dict("pk" => "cmax", "pbmc" => "min_change")

    # One tab whose own form holds a choice another choice's options read: the
    # form's controls region is drawn again on `change`.
    @htmx struct FocusFormApp
        "Output"
        @param output::String = "pk"
        @options(output) = option_domain(["pk" => "PK", "pbmc" => "PBMC"])
        "Response quantity"
        @param response_quantity::String = QUANTITY[output]
        @options(response_quantity) = option_domain(output == "pk" ?
            ["cmin" => "Cmin", "cmax" => "Maximum", "auc" => "AUC"] :
            ["cmin" => "Cmin", "min_change" => "Maximal decrease", "auc" => "AUC"])
        "Fraction responding"
        @get responding() = h.p("responding:", output, ":", response_quantity; class="result")
        @get index() = semantic_app(__self__; presentation=:tabs, title="Criterion",
                                    select=entry -> entry.name !== :index)
    end

    # Shared inputs in the sidebar: `kind`'s options read `catalog`, so a
    # change of `catalog` draws `kind`'s region again.
    @htmx struct FocusSidebarApp
        @param catalog::String = "open"
        @options(catalog) = option_domain(["open" => "Open", "closed" => "Closed"])
        available = catalog == "open" ? ["a", "b"] : ["c", "d"]
        @param kind::String = "a"
        @options(kind) = option_domain(available)
        @get first_result() = h.p("first:", catalog, ":", kind; class="result")
        @get second_result() = h.p("second:", catalog, ":", kind; class="result")
        @get index() = semantic_app(__self__; presentation=:tabs, select=e -> e.name !== :index)
    end

    # Driver helpers: `until` polls a condition; `redrawn(el)` waits until a
    # swap has taken `el` off the page and htmx has settled the new content;
    # `field(name[, value])` is the visible field so named.
    const FOCUS_PRELUDE = raw"""
      const sleep = ms => new Promise(r => setTimeout(r, ms));
      // Generous: a slow host compiles each route on its first request.
      async function until(check, label) {
        const end = Date.now() + 45000;
        while (!check()) {
          if (Date.now() > end) throw new Error('timeout: ' + label);
          await sleep(25);
        }
      }
      async function redrawn(el, label) { await until(() => !el.isConnected, label); await sleep(200); }
      const field = (name, value) => document.querySelector('[name="' + name + '"]' +
        (value === undefined ? ':not([type="hidden"])' : '[value="' + value + '"]'));
      const result = prefix => Array.from(document.querySelectorAll('.result'))
        .map(r => r.textContent).find(t => t.startsWith(prefix)) || '';
      const changed = el => {
        el.dispatchEvent(new Event('input', {bubbles: true}));
        el.dispatchEvent(new Event('change', {bubbles: true}));
      };
      const report = out => fetch('/complete?' + new URLSearchParams(out));
    """
end

@testitem "a committed edit in a checked Records card keeps the focus and caret, in a browser" setup=[RecordsFixtures, ControlFocusFixtures] tags=[:browser, :semantic] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using HTMXObjects
        route!(CheckedApp(); operation_policy=:blocking)
        outcome = browser_outcome(FOCUS_PRELUDE * raw"""
        window.addEventListener('load', async () => {
          const out = {};
          const series = () => document.querySelector('[data-htmxo-follow="/series"]').textContent;
          try {
            await until(() => series() === 'runA|runB|runC', 'initial series');
            // Enter: the focus stays in the edited field while the list is drawn again.
            let old = field('samples.2.sample');
            old.focus(); old.value = 'Dx'; old.setSelectionRange(1, 1); changed(old);
            await redrawn(old, 'list after Enter');
            out.enter = String(document.activeElement === field('samples.2.sample') &&
              document.activeElement.selectionStart === 1 && document.activeElement.selectionEnd === 1);
            // Tab: `change` fires, then the focus moves to the next field, which is drawn again too.
            old = field('samples.1.sample');
            const next = field('samples.2.sample');
            old.focus(); old.value = 'E'; changed(old); next.focus();
            await redrawn(next, 'list after Tab');
            out.tabRedrawn = String(!old.isConnected);
            out.tab = String(document.activeElement === field('samples.2.sample'));
            // A focus the reader moved out of the list meanwhile stays where it is.
            old = field('samples.3.sample');
            const prefix = field('prefix');
            old.focus(); old.value = 'F'; changed(old); prefix.focus();
            await redrawn(old, 'list after leaving it');
            await until(() => series() === 'runE|runDx|runF', 'edits reach the result');
            out.left = String(document.activeElement === prefix);
          } catch (e) { out.error = String(e); }
          report(out);
        });
        """)
        @test outcome == Dict("enter"=>"true", "tabRedrawn"=>"true", "tab"=>"true", "left"=>"true")
    end
end

@testitem "an arrow key on a radio pill keeps the focus when its form's controls are drawn again, in a browser" setup=[RecordsFixtures, ControlFocusFixtures] tags=[:browser, :semantic] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using HTMXObjects
        route!(FocusFormApp(); operation_policy=:blocking)
        outcome = browser_outcome(FOCUS_PRELUDE * raw"""
        window.addEventListener('load', async () => {
          const out = {};
          try {
            await until(() => window.htmx && field('output', 'pbmc') &&
              document.querySelector('.htmxo-semantic-controls'), 'controls');
            await sleep(500);
            // An arrow key moves the check and the focus together.
            const old = field('output', 'pbmc');
            old.focus(); old.checked = true; changed(old);
            await redrawn(old, 'controls after the arrow key');
            await until(() => field('response_quantity', 'min_change'), 'options follow the output');
            out.redrawn = String(!old.isConnected);
            out.focus = String(document.activeElement === field('output', 'pbmc') &&
              document.activeElement.checked);
          } catch (e) { out.error = String(e); }
          report(out);
        });
        """)
        @test outcome == Dict("redrawn"=>"true", "focus"=>"true")
    end
end

@testitem "a focused choice whose option a shared input removed keeps the focus on its checked option, in a browser" setup=[RecordsFixtures, ControlFocusFixtures] tags=[:browser, :semantic] begin
    if get(ENV, "HTMXO_BROWSER_TESTS", "") != "1"
        @test_skip true
    else
        using HTMXObjects
        route!(FocusSidebarApp(); operation_policy=:blocking)
        outcome = browser_outcome(FOCUS_PRELUDE * raw"""
        window.addEventListener('load', async () => {
          const out = {};
          try {
            await until(() => result('first:') === 'first:open:a', 'initial result');
            // The catalog's arrow key keeps its own focus: its region is not drawn again.
            const closed = field('catalog', 'closed');
            const a = field('kind', 'a');
            closed.focus(); closed.checked = true; changed(closed);
            await redrawn(a, 'kinds after the catalog');
            out.own = String(closed.isConnected && document.activeElement === closed && !!field('kind', 'c'));
            // The focus sits on kind `c` when the catalog changes back: `c` is no longer
            // offered, so the focus goes to the option the redrawn choice checks.
            const c = field('kind', 'c');
            c.focus();
            const open = field('catalog', 'open'); open.checked = true; changed(open);
            await redrawn(c, 'kinds after the catalog changes back');
            out.redrawn = String(!c.isConnected);
            out.fallback = String(document.activeElement === field('kind', 'a') &&
              document.activeElement.checked);
          } catch (e) { out.error = String(e); }
          report(out);
        });
        """)
        @test outcome == Dict("own"=>"true", "redrawn"=>"true", "fallback"=>"true")
    end
end
